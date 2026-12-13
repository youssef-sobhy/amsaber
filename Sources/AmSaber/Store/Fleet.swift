import Foundation
import SwiftUI
import UserNotifications

/// Everything AmSaber knows, merged from ~/.ssh/config, Kamal configs and AWS,
/// refreshed on a timer. The UI only reads from here.
@MainActor
final class Fleet: ObservableObject {
    static let shared = Fleet()

    @Published private(set) var servers: [Server] = []
    @Published private(set) var apps: [AppDeployment] = []
    @Published private(set) var status: [String: HostStatus] = [:]          // host -> status
    @Published private(set) var sites: [String: SiteCheck] = [:]           // domain -> check
    @Published private(set) var billing = Billing()
    @Published private(set) var awsError: String?
    @Published private(set) var lastRefresh: Date?
    @Published private(set) var refreshing = false
    @Published private(set) var activity: [ActivityEvent] = []
    @Published private(set) var refreshCount = 0      // ticks on every completed check (for animations)
    @Published private(set) var discovering = false
    @Published private(set) var report = DiscoveryReport()
    @Published private(set) var candidates: [Server] = []   // every server found, watched or not
    @Published private(set) var booted = false        // first check finished: the start screen gives way to the dashboard
    @Published private(set) var checkingSites = false
    @Published private(set) var firstCheckDone = false   // the start screen shows the result, then gives way

    /// What setup shows while looking around.
    struct DiscoveryReport {
        var finished = false
        var sshConfig = 0
        var kamalApps = 0
        var aws: Int?
        var awsError: String?
        var suggestions: [Server] = []   // from known_hosts: offered, never watched unless picked
    }
    private let activityStore = ActivityStore()

    struct SiteCheck { var ok: Bool; var code: Int?; var ms: Int?; var error: String?; var at: Date; var dns: DNSState? = nil }

    private var ticks: [String: Probe.CPUTicks] = [:]
    private var sudoFailed = Set<String>()        // hosts where `sudo -n docker` didn't work: not retried until Refresh
    private var lastDatabaseCheck: [String: Date] = [:]
    private let databaseEvery: TimeInterval = 600
    private var configApps: [AppDeployment] = []
    private var labelApps: [String: [AppDeployment]] = [:]   // host -> apps found from container labels
    private var loop: Task<Void, Never>?
    private var lastHealth: [String: Health] = [:]
    private let settings = Prefs.shared
    private let history = HistoryStore()

    // MARK: Lifecycle

    func start() {
        guard loop == nil else { return }
        loadCachedBilling()
        activity = activityStore.load()
        for h in history.load() { status[h.key, default: HostStatus(server: Server(host: h.key, name: h.key))].history = h.value }
        loop = Task { [weak self] in
            await self?.discover()
            while !Task.isCancelled {
                // nothing is contacted until setup is done
                guard await MainActor.run(body: { self?.settings.onboarded ?? false }) else {
                    try? await Task.sleep(nanoseconds: 500_000_000); continue
                }
                await self?.pollAll()
                let wait = await MainActor.run { self?.settings.pollSeconds ?? 30 }
                try? await Task.sleep(nanoseconds: UInt64(max(10, wait) * 1_000_000_000))
            }
        }
    }

    func refreshNow() async {
        await discover()
        await pollAll()
    }

    // MARK: Inventory

    func discover() async {
        discovering = true
        defer { discovering = false }
        sudoFailed = []
        var rep = DiscoveryReport()
        let roots = settings.scanRoots
        var found = await Task.detached { KamalDiscovery.load(roots: roots) }.value
        for i in found.indices {
            if let o = settings.hostOverrides[found[i].service], !o.isEmpty {
                found[i].roles = found[i].roles.mapValues { $0.isEmpty ? [o] : $0 }
                if found[i].roles.isEmpty { found[i].roles = ["web": [o]] }
                for a in found[i].accessories.indices where found[i].accessories[a].host == nil { found[i].accessories[a].host = o }
            }
        }
        var byHost: [String: Server] = [:]
        func merge(_ s: Server) {
            if var cur = byHost[s.host] {
                if cur.name == cur.host || s.provider != .unknown { cur.name = s.name }
                cur.user = cur.user ?? s.user
                cur.identityFile = cur.identityFile ?? s.identityFile
                if s.provider != .unknown { cur.provider = s.provider; cur.region = s.region; cur.plan = s.plan }
                cur.sources.formUnion(s.sources)
                byHost[s.host] = cur
            } else { byHost[s.host] = s }
        }
        let ssh = SSHConfig.load().filter { !SSHConfig.isGitHost($0.target, user: $0.user) && !SSHConfig.isGitHost($0.alias) }
        for e in ssh {
            merge(Server(host: e.target, name: e.alias == e.target ? e.target : e.alias, user: e.user, identityFile: e.identityFile, port: e.port, sources: ["ssh config"]))
        }
        rep.sshConfig = Set(ssh.map(\.target)).count
        rep.kamalApps = found.count
        for var s in settings.manualServers { s.sources = ["added"]; merge(s) }
        for app in found {
            for h in app.hosts {
                // Kamal connects as root unless the config names a user
                merge(Server(host: h, name: h, user: app.sshUser ?? "root", identityFile: app.sshKeys.first, sources: ["kamal:\(app.service)"]))
            }
        }
        if settings.awsEnabled {
            do {
                let aws = AWS(profile: settings.awsProfile, regions: settings.awsRegions)
                let machines = try await aws.servers()
                for s in machines { merge(s) }
                rep.aws = machines.count
                awsError = nil
            } catch { awsError = error.localizedDescription; rep.awsError = error.localizedDescription }
        }
        let known = Set(byHost.keys).union(ssh.map(\.alias))
        rep.suggestions = KnownHosts.load().filter { !known.contains($0.host) }.map {
            withUser(Server(host: $0.host, name: $0.host, user: nil, port: $0.port, sources: ["known_hosts"]))
        }
        for (host, s) in byHost { byHost[host] = withUser(s) }
        // A server known only by its address takes the name of the app it runs
        for (host, var s) in byHost where s.name == host {
            if let app = found.first(where: { $0.hosts.contains(host) }) { s.name = app.service; byHost[host] = s }
        }
        candidates = byHost.values.sorted { $0.name < $1.name }
        rep.finished = true
        report = rep
        configApps = found
        labelApps = [:]   // a manual refresh forgets apps that were removed on purpose
        for (h, st) in status { if let snap = st.snapshot { labelApps[h] = LabelDiscovery.apps(host: h, snapshot: snap) } }
        rebuildApps()
        servers = byHost.values.filter { !settings.hiddenHosts.contains($0.host) }.sorted {
            ($0.provider == .unknown ? 1 : 0, $0.name) < ($1.provider == .unknown ? 1 : 0, $1.name)
        }
        for s in servers { status[s.host, default: HostStatus(server: s)].server = s }
        let watched = Set(servers.map(\.host))
        status = status.filter { watched.contains($0.key) }
        labelApps = labelApps.filter { watched.contains($0.key) }
        rebuildApps()
        // costs load on their own; the start screen doesn't wait for Cost Explorer
        if settings.awsEnabled, billingIsStale { Task { await refreshBilling() } }
    }

    // MARK: Polling

    func pollAll() async {
        refreshing = true
        await withTaskGroup(of: Void.self) { g in
            for s in servers { g.addTask { await self.poll(s) } }
        }
        // Sites after servers, so domains found on the servers are checked in the same pass.
        // A slow site doesn't hold the start screen for more than 3s.
        if !firstCheckDone { Task { try? await Task.sleep(nanoseconds: 3_000_000_000); self.firstCheckDone = true } }
        checkingSites = true
        await withTaskGroup(of: Void.self) { g in
            for app in apps { for d in app.proxyHosts { g.addTask { await self.check(site: d, servers: app.hosts) } } }
        }
        checkingSites = false
        firstCheckDone = true
        lastRefresh = Date()
        refreshing = false
        refreshCount += 1
        history.save(status.mapValues(\.history))
        notifyChanges()
    }

    func finishBoot() {
        guard !booted else { return }
        withAnimation(.easeInOut(duration: 0.45)) { booted = true }
    }

    func poll(_ server: Server) async {
        let dbs = settings.databaseStats && Date().timeIntervalSince(lastDatabaseCheck[server.host] ?? .distantPast) >= databaseEvery
        let r = await SSH.script(server, Probe.script(sudo: settings.useSudo && !sudoFailed.contains(server.host), databases: dbs))
        var st = status[server.host] ?? HostStatus(server: server)
        st.lastAttempt = Date()
        let wasReachable = st.reachable
        if r.status == 0 || r.out.contains("##end") {
            var (snap, t) = Probe.parse(r.out, previous: ticks[server.host])
            ticks[server.host] = t
            if snap.dockerAccess == "none" { sudoFailed.insert(server.host) }
            if dbs { lastDatabaseCheck[server.host] = Date() } else if settings.databaseStats { snap.databases = st.snapshot?.databases ?? [] }
            updateLabelApps(host: server.host, snapshot: snap)
            if let old = st.snapshot {
                let changes = ActivityDiff.changes(old: old, new: snap, host: server.host, server: server.name, apps: apps)
                record(changes, notify: true)
            } else {
                record(ActivityDiff.history(snap, host: server.host, server: server.name, apps: apps), notify: false)
            }
            if wasReachable == false {
                record([.init(at: Date(), kind: .up, title: "\(server.name) is reachable again", detail: server.host, host: server.host)], notify: false)
            }
            st.snapshot = snap
            st.reachable = true
            st.error = nil
            st.history.append(.init(at: snap.at, cpu: snap.cpuPercent, mem: snap.memUsedFraction, disk: snap.diskUsedFraction))
            let cutoff = Date().addingTimeInterval(-7 * 86400)
            st.history.removeAll { $0.at < cutoff }
        } else {
            st.reachable = false
            st.error = SSHError.describe(r)
            if wasReachable == true {
                record([.init(at: Date(), kind: .down, title: "\(server.name) is unreachable", detail: st.error ?? "", host: server.host)], notify: false)
            }
        }
        status[server.host] = st
    }

    // MARK: Apps from labels

    /// An app whose containers disappear stays listed (and shows as down) until the next manual refresh.
    private func updateLabelApps(host: String, snapshot: HostSnapshot) {
        let now = LabelDiscovery.apps(host: host, snapshot: snapshot)
        let gone = (labelApps[host] ?? []).filter { old in !now.contains { $0.id == old.id } }.map { a -> AppDeployment in
            var a = a; a.members = []; return a
        }
        labelApps[host] = now + gone
        rebuildApps()
    }

    private func rebuildApps() {
        let merged = LabelDiscovery.merge(config: configApps, found: labelApps.keys.sorted().flatMap { labelApps[$0] ?? [] })
        if merged != apps { apps = merged }
    }

    // MARK: Activity

    func record(_ events: [ActivityEvent], notify: Bool) {
        guard !events.isEmpty else { return }
        let keys = Set(activity.compactMap(\.key))
        let fresh = events.filter { $0.key == nil || !keys.contains($0.key!) }
        guard !fresh.isEmpty else { return }
        activity = (fresh + activity).sorted { $0.at > $1.at }
        if activity.count > 500 { activity = Array(activity.prefix(500)) }
        activityStore.save(activity)
        if notify && settings.notify {
            for e in fresh where e.kind == .deploy || e.kind == .restarting { Notifier.send(title: e.title, body: e.detail) }
        }
    }

    // MARK: Actions (write operations, always confirmed in the UI first)

    struct ServerAction: Identifiable {
        let id = UUID()
        var title: String
        var command: String
        var server: Server
        var destructive: Bool
        var note: String? = nil
    }

    func run(_ a: ServerAction) async -> Shell.Result {
        let script = "D=docker; if ! docker ps >/dev/null 2>&1; then if sudo -n docker ps >/dev/null 2>&1; then D=\"sudo -n docker\"; fi; fi\n" +
            a.command.replacingOccurrences(of: "docker ", with: "$D ")
        let r = await SSH.script(a.server, script, timeout: 120)
        record([.init(at: Date(), kind: .action, title: a.title, detail: (r.status == 0 ? "Done" : "Failed") + " on \(a.server.name)", host: a.server.host)], notify: false)
        await poll(a.server)
        return r
    }

    func diskUse(_ server: Server) async -> [Probe.DiskUse] {
        Probe.parseDisk(await SSH.script(server, Probe.diskScript(sudo: settings.useSudo), timeout: 40).out)
    }

    func check(site domain: String, servers: [String] = []) async {
        guard let url = URL(string: "https://\(domain)/up") else { return }
        var req = URLRequest(url: url, timeoutInterval: 10)
        req.httpMethod = "GET"
        let t0 = Date()
        do {
            let (_, resp) = try await URLSession.shared.data(for: req)
            var code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if code == 404, let root = URL(string: "https://\(domain)/") {
                let (_, r2) = try await URLSession.shared.data(for: URLRequest(url: root, timeoutInterval: 10))
                code = (r2 as? HTTPURLResponse)?.statusCode ?? 0
            }
            let ms = Int(Date().timeIntervalSince(t0) * 1000)
            setSite(domain, SiteCheck(ok: code > 0 && code < 500, code: code, ms: ms, error: nil, at: Date(), dns: await dnsState(domain, servers)))
        } catch {
            setSite(domain, SiteCheck(ok: false, code: nil, ms: nil, error: error.localizedDescription, at: Date(), dns: await dnsState(domain, servers)))
        }
    }

    private func dnsState(_ domain: String, _ servers: [String]) async -> DNSState? {
        var serverIPs: [String] = []
        for h in servers { serverIPs += await DNS.resolve(h) }
        return DNS.state(domainIPs: await DNS.resolve(domain), serverIPs: serverIPs)
    }

    // MARK: Setup

    struct ConnectionTest: Equatable {
        enum Docker { case yes, sudo, none }
        var ok: Bool
        var docker: Docker?
        var message: String
        var keyRejected = false
        var unknownHostKey = false
    }

    /// One SSH round trip: can we log in, and can we read Docker?
    /// The server with the SSH user picked in the app, if any.
    func withUser(_ s: Server) -> Server {
        guard let u = settings.sshUsers[s.host] else { return s }
        var s = s; s.user = u.isEmpty ? nil : u; return s
    }

    /// Remembers the SSH user for a server and reconnects with it.
    func setUser(_ user: String, for host: String) async {
        let u = user.trimmingCharacters(in: .whitespaces)
        settings.sshUsers[host] = u
        if let i = settings.manualServers.firstIndex(where: { $0.host == host }) { settings.manualServers[i].user = u.isEmpty ? nil : u }
        await refreshNow()
    }

    func test(_ s: Server) async -> ConnectionTest {
        let sudo = settings.useSudo ? "elif sudo -n docker ps >/dev/null 2>&1; then echo sudo; " : ""
        let r = await SSH.script(s, "echo amsaber-ok; if docker ps >/dev/null 2>&1; then echo docker; \(sudo)else echo none; fi", timeout: 15)
        guard r.out.contains("amsaber-ok") else {
            return .init(ok: false, message: SSHError.describe(r), keyRejected: r.err.lowercased().contains("permission denied"),
                         unknownHostKey: SSHError.isUnknownHostKey(r))
        }
        if r.out.contains("\ndocker") { return .init(ok: true, docker: .yes, message: "Connected") }
        if r.out.contains("\nsudo") { return .init(ok: true, docker: .sudo, message: "Connected, Docker through sudo") }
        return .init(ok: true, docker: Optional.none, message: "Connected, can't read Docker")
    }

    /// Ends setup: watch the picked servers, hide the rest, keep added ones.
    func finishSetup(watch: Set<String>, add: [Server]) async {
        let unwatched = candidates.map(\.host).filter { !watch.contains($0) }
        settings.hiddenHosts = Array(Set(settings.hiddenHosts).subtracting(watch).union(unwatched)).sorted()
        var manual = settings.manualServers
        for s in add where watch.contains(s.host) { manual.removeAll { $0.host == s.host }; manual.append(s) }
        settings.manualServers = manual
        settings.onboarded = true
        await refreshNow()
    }

    func addServer(_ s: Server) async {
        var manual = settings.manualServers
        manual.removeAll { $0.host == s.host }
        manual.append(s)
        settings.manualServers = manual
        settings.hiddenHosts.removeAll { $0 == s.host }
        await refreshNow()
    }

    /// Added servers are forgotten; found ones are hidden (they'd be found again).
    func removeServer(_ host: String) async {
        if settings.manualServers.contains(where: { $0.host == host }) { settings.manualServers.removeAll { $0.host == host } }
        if candidates.contains(where: { $0.host == host && $0.sources != ["added"] }) && !settings.hiddenHosts.contains(host) { settings.hiddenHosts.append(host) }
        await refreshNow()
    }

    func unhide(_ host: String) async {
        settings.hiddenHosts.removeAll { $0 == host }
        await refreshNow()
    }

    private func setSite(_ d: String, _ c: SiteCheck) {
        if let old = sites[d], old.ok != c.ok {
            record([.init(at: Date(), kind: c.ok ? .siteUp : .siteDown, title: c.ok ? "\(d) is back" : "\(d) is down",
                          detail: c.code.map { "HTTP \($0)" } ?? (c.error ?? ""))], notify: false)
        }
        sites[d] = c
    }

    // MARK: Billing

    private var billingURL: URL { HistoryStore.dir.appendingPathComponent("billing.json") }
    // Cost Explorer charges $0.01 per request, so costs refresh once a day (or on demand)
    private var billingIsStale: Bool {
        !CommandLine.arguments.contains("--snapshot") && (billing.fetchedAt.map { Date().timeIntervalSince($0) > 24 * 3600 } ?? true)
    }

    func refreshBilling() async {
        do {
            let b = try await AWS(profile: settings.awsProfile, regions: settings.awsRegions).billing(creditsSince: settings.creditsSince)
            billing = b
            saveBilling()
        } catch {
            billing.error = error.localizedDescription
        }
    }

    private func saveBilling() {
        if let data = try? JSONEncoder().encode(billing) { try? data.write(to: billingURL) }
    }

    private func loadCachedBilling() {
        if let data = try? Data(contentsOf: billingURL), let b = try? JSONDecoder().decode(Billing.self, from: data) { billing = b }
    }

    // MARK: Health

    func findings(for host: String) -> [Finding] {
        guard let st = status[host] else { return [] }
        let name = st.server.name
        var f: [Finding] = []
        if st.reachable == false { f.append(.init(health: .critical, subject: name, message: st.error ?? "Unreachable over SSH")); return f }
        guard let s = st.snapshot else { return f }
        if let d = s.diskUsedFraction {
            if d >= 0.9 { f.append(.init(health: .critical, subject: name, message: "Disk \(pct(d)) full", fix: .freeSpace(host: host))) }
            else if d >= 0.8 { f.append(.init(health: .warn, subject: name, message: "Disk \(pct(d)) full", fix: .freeSpace(host: host))) }
        }
        if let m = s.memUsedFraction {
            if m >= 0.97 { f.append(.init(health: .critical, subject: name, message: "Memory \(pct(m)) used")) }
            else if m >= 0.9 { f.append(.init(health: .warn, subject: name, message: "Memory \(pct(m)) used")) }
        }
        let recent = st.history.suffix(3).compactMap(\.cpu)
        if recent.count == 3, recent.allSatisfy({ $0 >= 90 }) { f.append(.init(health: .warn, subject: name, message: "CPU over 90%")) }
        if let l = s.load1, let c = s.cores, l > Double(c) * 2 { f.append(.init(health: .warn, subject: name, message: String(format: "Load %.1f on %d cores", l, c))) }
        for c in s.containers where c.restarting { f.append(.init(health: .warn, subject: c.name, message: "Restarting")) }
        if let total = s.memTotal {
            for c in s.containers where c.running && !owned(c.name) && (c.memBytes ?? 0) > total * 0.15 {
                f.append(.init(health: .warn, subject: c.name, message: "Unknown container using \(bytes(c.memBytes ?? 0))"))
            }
        }
        if let e = s.dockerError, !e.contains("isn't installed") { f.append(.init(health: .warn, subject: name, message: "Docker: \(e)")) }
        return f
    }

    func findings(for app: AppDeployment) -> [Finding] {
        var f: [Finding] = []
        if app.hosts.isEmpty {
            let missing = app.unresolved.first { $0.hasPrefix("ENV") }.map { $0.replacingOccurrences(of: "ENV[\"", with: "").replacingOccurrences(of: "\"]", with: "") }
            f.append(.init(health: .warn, subject: app.service, message: "Missing server address" + (missing.map { " (\($0))" } ?? "")))
            return f
        }
        for (role, hosts) in app.roles {
            for h in hosts {
                guard let snap = status[h]?.snapshot else { continue }
                let mine = snap.containers.filter { app.role(of: $0) == role }
                // a compose/Coolify one-off (migrations, setup) that finished cleanly isn't down
                let finishedJob = app.source != .kamal && !mine.isEmpty && mine.allSatisfy { $0.status.hasPrefix("Exited (0)") }
                if !mine.contains(where: \.running) && !finishedJob {
                    f.append(.init(health: .critical, subject: app.service, message: "\(role) is down on \(status[h]?.server.name ?? h)"))
                }
            }
        }
        for a in app.accessories {
            guard let h = a.host, let snap = status[h]?.snapshot else { continue }
            let c = snap.containers.first { $0.name == app.containerName(for: a) }
            if c == nil || c?.running == false {
                f.append(.init(health: .critical, subject: app.service, message: "\(a.name) is down"))
            }
        }
        for d in app.proxyHosts {
            guard let s = sites[d] else { continue }
            if !s.ok { f.append(.init(health: .critical, subject: d, message: s.dns == .noRecord ? "No DNS record" : s.code.map { "HTTP \($0)" } ?? "Not responding")) }
            if case .elsewhere(let ips) = s.dns {
                let names = app.hosts.map { status[$0]?.server.name ?? $0 }.joined(separator: ", ")
                f.append(.init(health: .warn, subject: d, message: "Points to \(ips.joined(separator: ", ")), not \(names)"))
            }
        }
        return f
    }

    var allFindings: [Finding] {
        (servers.flatMap { findings(for: $0.host) } + apps.flatMap { findings(for: $0) }).sorted { $0.health > $1.health }
    }

    func health(host: String) -> Health {
        guard let st = status[host], st.reachable != nil else { return .unknown }
        return findings(for: host).map(\.health).max() ?? .ok
    }
    func health(app: AppDeployment) -> Health {
        let mine = findings(for: app).map(\.health) + app.hosts.map { health(host: $0) }.filter { $0 == .critical }
        if app.hosts.allSatisfy({ status[$0]?.snapshot == nil }) && mine.isEmpty { return .unknown }
        return mine.max() ?? .ok
    }
    var overall: Health {
        (servers.map { health(host: $0.host) } + apps.map { health(app: $0) }).max() ?? .unknown
    }

    func app(owning container: String) -> AppDeployment? {
        apps.filter { $0.owns(container: container) }.max { $0.service.count < $1.service.count }
    }
    func owned(_ container: String) -> Bool { app(owning: container) != nil || Fleet.tool(container) != nil }

    /// Containers that belong to the deploy tooling, not to an app.
    static func tool(_ name: String) -> (label: String, name: String)? {
        if name == "kamal-proxy" { return ("proxy", "kamal-proxy") }
        // `docker buildx` names its builder container buildx_buildkit_<builder>0; Kamal's builders start with "kamal-"
        if name.hasPrefix("buildx_buildkit_") { return ("builder", name.contains("kamal") ? "Kamal builder" : "Docker builder") }
        return nil
    }

    private func notifyChanges() {
        guard settings.notify else { return }
        var now: [String: Health] = [:]
        for s in servers { now["host:\(s.host)"] = health(host: s.host) }
        for a in apps { now["app:\(a.id)"] = health(app: a) }
        defer { lastHealth = now }
        guard !lastHealth.isEmpty else { return }
        for (k, h) in now {
            let before = lastHealth[k] ?? .unknown
            guard h != before, h == .critical || (before == .critical && h == .ok) else { continue }
            let app = apps.first { "app:\($0.id)" == k }
            let name = k.hasPrefix("host:") ? (status[String(k.dropFirst(5))]?.server.name ?? k) : (app?.service ?? k)
            let detail = k.hasPrefix("host:") ? findings(for: String(k.dropFirst(5))).first?.message : app.flatMap { findings(for: $0).first?.message }
            Notifier.send(title: h == .critical ? "\(name) is down" : "\(name) recovered", body: h == .critical ? (detail ?? "") : "")
        }
    }
}

enum SSHError {
    static func isUnknownHostKey(_ r: Shell.Result) -> Bool {
        let e = r.err.lowercased()
        return !e.contains("remote host identification has changed") && (e.contains("host key verification failed") || e.contains("host key is known"))
    }
    static func describe(_ r: Shell.Result) -> String {
        if r.timedOut { return "SSH timed out" }
        let e = r.err.lowercased()
        if e.contains("permission denied") { return "SSH key rejected. Add this Mac's public key to the server." }
        if e.contains("could not resolve") { return "Unknown host name" }
        if e.contains("connection refused") { return "SSH connection refused" }
        if e.contains("timed out") || e.contains("no route") { return "No response on SSH" }
        if e.contains("remote host identification has changed") { return "Host key changed. Not connecting." }
        if e.contains("host key verification failed") || e.contains("host key is known") { return "Unknown host key. Check and trust it first." }
        return r.err.split(separator: "\n").last.map(String.init) ?? "SSH failed (\(r.status))"
    }
}

enum Notifier {
    static func send(title: String, body: String) {
        guard Bundle.main.bundleIdentifier != nil else { return }
        let c = UNUserNotificationCenter.current()
        c.requestAuthorization(options: [.alert, .sound]) { ok, _ in
            guard ok else { return }
            let n = UNMutableNotificationContent()
            n.title = title; n.body = body; n.sound = .default
            c.add(UNNotificationRequest(identifier: UUID().uuidString, content: n, trigger: nil))
        }
    }
}

func pct(_ f: Double) -> String { "\(Int((f * 100).rounded()))%" }
func bytes(_ b: Double) -> String {
    if b < 1 { return "0" }
    let f = ByteCountFormatter(); f.countStyle = .memory; f.allowedUnits = [.useMB, .useGB, .useTB]
    return f.string(fromByteCount: Int64(b))
}
