import Foundation

/// One read-only script per poll: system figures from /proc and df, containers from
/// docker, and size/connections from database containers. Nothing is installed.
///
/// Safe for production: every docker call has a time limit; `sudo -n` is only used when turned
/// on in Settings, and only until it has failed once (failed attempts land in the server's auth
/// log); databases are only queried when turned on, every 10 minutes, with a 5 s statement timeout.
enum Probe {
    /// - sudo: try `sudo -n docker` when plain `docker` isn't allowed
    /// - databases: query Postgres/Redis containers this time
    static func script(sudo: Bool, databases: Bool) -> String {
        "SUDO=\(sudo ? "try" : "no")\nDBS=\(databases ? 1 : 0)\n" + body
    }

    static let body = #"""
export LC_ALL=C
T=""; command -v timeout >/dev/null 2>&1 && T="timeout 10"
echo "##os"; ( . /etc/os-release 2>/dev/null; echo "$PRETTY_NAME" ); nproc 2>/dev/null
echo "##uptime"; cat /proc/uptime 2>/dev/null
echo "##load"; cat /proc/loadavg 2>/dev/null
echo "##stat"; head -1 /proc/stat 2>/dev/null
echo "##mem"; grep -E '^(MemTotal|MemAvailable):' /proc/meminfo 2>/dev/null
echo "##disk"; df -kP / 2>/dev/null | tail -1
D="$T docker"; ACCESS=direct
if ! command -v docker >/dev/null 2>&1; then ACCESS=missing
elif ! $D ps >/dev/null 2>&1; then
  ACCESS=none
  if [ "$SUDO" = try ] && $T sudo -n docker ps >/dev/null 2>&1; then D="$T sudo -n docker"; ACCESS=sudo; fi
fi
echo "##access"; echo "$ACCESS"
echo "##ps"; $D ps -a --format '{{.Names}}|{{.Image}}|{{.Status}}|{{.State}}|{{.CreatedAt}}|{{.Labels}}' 2>&1 | head -200
echo "##stats"; $D stats --no-stream --format '{{.Name}}|{{.CPUPerc}}|{{.MemUsage}}' 2>&1 | head -200
if [ "$DBS" = 1 ]; then
for c in $($D ps --format '{{.Names}}|{{.Image}}' 2>/dev/null | awk -F'|' 'tolower($2) ~ /postgres|postgis/ {print $1}'); do
  echo "##pg $c"
  $D exec -e PGAPPNAME=amsaber -e "PGOPTIONS=-c statement_timeout=5000" "$c" sh -c 'psql -U "${POSTGRES_USER:-postgres}" -d "${POSTGRES_DB:-postgres}" -At -F"|" -c "select (select sum(pg_database_size(datname)) from pg_database), (select count(*) from pg_stat_activity where datname is not null)"' 2>&1 | head -2
done
for c in $($D ps --format '{{.Names}}|{{.Image}}' 2>/dev/null | awk -F'|' 'tolower($2) ~ /redis|valkey/ {print $1}'); do
  echo "##redis $c"
  $D exec "$c" sh -c 'redis-cli info memory; redis-cli info clients' 2>&1 | grep -E '^(used_memory|connected_clients):' | head -2
done
fi
KP=$($D ps --format '{{.Names}}' 2>/dev/null | grep -x kamal-proxy | head -1)
if [ -n "$KP" ]; then
  echo "##kproxy"
  $D exec "$KP" kamal-proxy list --json 2>/dev/null || $D exec "$KP" kamal-proxy list 2>&1 | head -100
fi
if [ -d /etc/dokploy/traefik/dynamic ]; then
  for f in /etc/dokploy/traefik/dynamic/*.yml; do
    [ -r "$f" ] || continue
    echo "##route $(basename "$f" .yml)"; grep -o 'Host(`[^`]*`)' "$f" 2>/dev/null | head -20
  done
fi
echo "##end"
"""#

    struct CPUTicks { var busy: Double; var total: Double }

    /// Parses probe output. Returns the snapshot and the raw CPU counters (for deltas).
    static func parse(_ text: String, previous: CPUTicks?) -> (HostSnapshot, CPUTicks?) {
        var snap = HostSnapshot(at: Date())
        var sections: [String: [String]] = [:]
        var order: [String] = []
        var current = ""
        for line in text.components(separatedBy: "\n") {
            if line.hasPrefix("##") { current = String(line.dropFirst(2)); order.append(current); sections[current] = []; continue }
            if !current.isEmpty { sections[current, default: []].append(line) }
        }
        func lines(_ k: String) -> [String] { (sections[k] ?? []).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty } }

        let os = lines("os")
        snap.os = os.first
        if os.count > 1 { snap.cores = Int(os[1]) }
        if let u = lines("uptime").first?.split(separator: " ").first { snap.uptimeSeconds = Double(u) }
        if let l = lines("load").first?.split(separator: " ").first { snap.load1 = Double(l) }

        var ticks: CPUTicks?
        if let s = lines("stat").first {
            let n = s.split(separator: " ").dropFirst().compactMap { Double($0) }
            if n.count >= 4 {
                let idle = n[3] + (n.count > 4 ? n[4] : 0)
                let total = n.prefix(8).reduce(0, +)
                ticks = CPUTicks(busy: total - idle, total: total)
                if let p = previous, total > p.total {
                    snap.cpuPercent = max(0, min(100, (ticks!.busy - p.busy) / (total - p.total) * 100))
                }
            }
        }
        for l in lines("mem") {
            let parts = l.split(separator: " ", omittingEmptySubsequences: true)
            guard parts.count >= 2, let kb = Double(parts[1]) else { continue }
            if parts[0].hasPrefix("MemTotal") { snap.memTotal = kb * 1024 }
            if parts[0].hasPrefix("MemAvailable") { snap.memAvailable = kb * 1024 }
        }
        if let d = lines("disk").first {
            let p = d.split(separator: " ", omittingEmptySubsequences: true)
            if p.count >= 4, let total = Double(p[1]), let used = Double(p[2]) { snap.diskTotal = total * 1024; snap.diskUsed = used * 1024 }
        }

        snap.dockerAccess = lines("access").first
        let ps = lines("ps")
        if snap.dockerAccess == "missing" {
            snap.dockerError = "Docker isn't installed"
        } else if snap.dockerAccess == "none" {
            snap.dockerError = "No permission to read Docker"
        } else if let first = ps.first, !first.contains("|") {
            snap.dockerError = first.contains("command not found") || first.contains("not found") ? "Docker isn't installed" : first
        } else {
            var stats: [String: (Double?, Double?, Double?)] = [:]
            for l in lines("stats") {
                let p = l.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
                guard p.count >= 3 else { continue }
                let mem = p[2].components(separatedBy: " / ")
                stats[p[0]] = (Double(p[1].replacingOccurrences(of: "%", with: "")), bytes(mem.first), bytes(mem.count > 1 ? mem[1] : nil))
            }
            snap.containers = ps.compactMap { l in
                // labels come last and may contain "|" (Traefik rules), so split only 5 times
                let p = l.split(separator: "|", maxSplits: 5, omittingEmptySubsequences: false).map(String.init)
                guard p.count >= 4 else { return nil }
                let s = stats[p[0]]
                return ContainerState(name: p[0], image: p[1], status: p[2], running: p[3] == "running",
                                      cpuPercent: s?.0, memBytes: s?.1, memLimitBytes: s?.2,
                                      created: p.count > 4 ? dockerDate(p[4]) : nil,
                                      labels: p.count > 5 ? LabelDiscovery.parseLabels(p[5]) : [:])
            }
        }

        for key in order where key.hasPrefix("pg ") || key.hasPrefix("redis ") {
            let isPG = key.hasPrefix("pg ")
            let name = String(key.dropFirst(isPG ? 3 : 6))
            let body = lines(key)
            var db = DatabaseState(container: name, kind: isPG ? .postgres : .redis)
            if isPG {
                if let row = body.first, row.contains("|") {
                    let p = row.split(separator: "|").map(String.init)
                    db.sizeBytes = Double(p[0]); db.connections = p.count > 1 ? Int(p[1]) : nil
                } else { db.detail = body.first }
            } else {
                for l in body {
                    if l.hasPrefix("used_memory:") { db.sizeBytes = Double(l.dropFirst(12).trimmingCharacters(in: .whitespacesAndNewlines)) }
                    if l.hasPrefix("connected_clients:") { db.connections = Int(l.dropFirst(18).trimmingCharacters(in: .whitespacesAndNewlines)) }
                }
            }
            snap.databases.append(db)
        }

        snap.kamalRoutes = kamalRoutes(lines("kproxy"))
        for key in order where key.hasPrefix("route ") {
            let hosts = lines(key).flatMap { LabelDiscovery.domains(["traefik.http.routers.x.rule": $0]) }
            if !hosts.isEmpty { snap.fileRoutes[String(key.dropFirst(6)), default: []] += hosts }
        }
        return (snap, ticks)
    }

    /// `kamal-proxy list --json` (newer) or its table (older): service -> hosts.
    static func kamalRoutes(_ lines: [String]) -> [String: [String]] {
        guard let first = lines.first else { return [:] }
        if first.trimmingCharacters(in: .whitespaces).hasPrefix("{") {
            guard let obj = try? JSONSerialization.jsonObject(with: Data(lines.joined(separator: "\n").utf8)) as? [String: Any] else { return [:] }
            var out: [String: [String]] = [:]
            for (name, v) in obj {
                let hosts = ((v as? [String: Any])?["hosts"] as? [String]) ?? []
                if !hosts.isEmpty { out[name] = hosts }
            }
            return out
        }
        // Service  Host  Path  Target  State  TLS: hosts are joined with "," (no spaces); an empty
        // host cell shifts the columns, so the second column only counts when it looks like domains
        var out: [String: [String]] = [:]
        for l in lines.dropFirst() where !l.hasPrefix("Service") {
            let cols = l.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            guard cols.count >= 2, cols[1].contains("."), !cols[1].contains(":"), !cols[1].hasPrefix("/") else { continue }
            out[cols[0]] = cols[1].split(separator: ",").map(String.init)
        }
        return out
    }

    /// "2026-12-02 13:24:10 +0000 UTC" -> Date
    static func dockerDate(_ s: String) -> Date? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss Z"
        let parts = s.split(separator: " ")
        guard parts.count >= 3 else { return nil }
        return f.date(from: parts[0...2].joined(separator: " "))
    }

    /// Docker system df: what's using disk and what could be reclaimed. Docker measures every
    /// volume for this, which can take a while on big ones, so it only runs when asked.
    static func diskScript(sudo: Bool) -> String { "SUDO=\(sudo ? "try" : "no")\n" + diskBody }
    static let diskBody = #"""
T=""; command -v timeout >/dev/null 2>&1 && T="timeout 30"
D="$T docker"
if ! $D ps >/dev/null 2>&1; then if [ "$SUDO" = try ] && $T sudo -n docker ps >/dev/null 2>&1; then D="$T sudo -n docker"; fi; fi
$D system df --format '{{.Type}}|{{.TotalCount}}|{{.Active}}|{{.Size}}|{{.Reclaimable}}' 2>&1
"""#

    struct DiskUse: Identifiable { var id: String { type }; var type: String; var count: String; var active: String; var size: Double; var reclaimable: Double }

    static func parseDisk(_ text: String) -> [DiskUse] {
        text.split(separator: "\n").compactMap { l in
            let p = l.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
            guard p.count >= 5, let size = bytes(p[3]) else { return nil }
            let rec = bytes(String(p[4].split(separator: " ").first ?? "")) ?? 0
            return DiskUse(type: p[0], count: p[1], active: p[2], size: size, reclaimable: rec)
        }
    }

    /// "109.5MiB" -> bytes
    static func bytes(_ s: String?) -> Double? {
        guard let s = s?.trimmingCharacters(in: .whitespaces), !s.isEmpty else { return nil }
        let units: [(String, Double)] = [("TiB", 1_099_511_627_776), ("GiB", 1_073_741_824), ("MiB", 1_048_576), ("KiB", 1024),
                                         ("TB", 1e12), ("GB", 1e9), ("MB", 1e6), ("kB", 1e3), ("KB", 1e3), ("B", 1)]
        for (u, m) in units where s.hasSuffix(u) {
            return Double(s.dropLast(u.count)).map { $0 * m }
        }
        return Double(s)
    }
}
