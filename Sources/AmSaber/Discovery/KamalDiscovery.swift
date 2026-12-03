import Foundation
import Yams

/// Finds Kamal configs (config/deploy*.yml) under the given folders and reads them
/// without executing anything: ERB is resolved for simple local assignments and
/// ENV["X"] lookups only; anything else is reported as unresolved.
enum KamalDiscovery {
    static let skip: Set<String> = ["node_modules", ".git", "vendor", "tmp", "log", "Pods", "build", "dist", ".build", "DerivedData"]

    static func findConfigs(in roots: [String], maxDepth: Int = 6) -> [URL] {
        var found: [URL] = []
        let fm = FileManager.default
        func walk(_ url: URL, _ depth: Int) {
            guard depth <= maxDepth,
                  let items = try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsPackageDescendants]) else { return }
            for item in items {
                let name = item.lastPathComponent
                let isDir = (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                if isDir {
                    if skip.contains(name) || (name.hasPrefix(".") && name != ".kamal") { continue }
                    if name == "config" {
                        let files = (try? fm.contentsOfDirectory(atPath: item.path)) ?? []
                        for f in files where f.hasPrefix("deploy") && f.hasSuffix(".yml") {
                            found.append(item.appendingPathComponent(f))
                        }
                    }
                    walk(item, depth + 1)
                }
            }
        }
        for root in roots { walk(URL(fileURLWithPath: NSString(string: root).expandingTildeInPath), 0) }
        return found
    }

    static func load(roots: [String], environment: [String: String] = ProcessInfo.processInfo.environment) -> [AppDeployment] {
        findConfigs(in: roots).compactMap { try? parse(url: $0, environment: environment) }
            // a deploy.<destination>.yml for the same service duplicates the base config
            .reduce(into: [String: AppDeployment]()) { acc, app in if acc[app.service] == nil { acc[app.service] = app } }
            .values.sorted { $0.service < $1.service }
    }

    static func parse(url: URL, environment: [String: String]) throws -> AppDeployment? {
        let text = try String(contentsOf: url, encoding: .utf8)
        let project = url.deletingLastPathComponent().deletingLastPathComponent()
        var env = environment
        for (k, v) in dotenv(at: project.appendingPathComponent(".env")) where env[k] == nil { env[k] = v }
        let (yaml, unresolved) = resolveERB(text, env: env)
        guard let root = try Yams.load(yaml: yaml) as? [String: Any], let service = root["service"] as? String else { return nil }

        var roles: [String: [String]] = [:]
        if let list = root["servers"] as? [Any] {
            roles["web"] = list.compactMap(hostString)
        } else if let map = root["servers"] as? [String: Any] {
            for (role, value) in map {
                if let list = value as? [Any] { roles[role] = list.compactMap(hostString) }
                else if let dict = value as? [String: Any], let hosts = dict["hosts"] as? [Any] { roles[role] = hosts.compactMap(hostString) }
            }
        }
        roles = roles.mapValues { $0.filter { !$0.isEmpty } }.filter { !$0.value.isEmpty }

        var proxyHosts: [String] = []
        if let proxy = root["proxy"] as? [String: Any] {
            if let h = proxy["host"] as? String { proxyHosts = h.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) } }
            if let hs = proxy["hosts"] as? [String] { proxyHosts += hs }
        }

        var accessories: [AppDeployment.Accessory] = []
        if let acc = root["accessories"] as? [String: Any] {
            for (name, value) in acc {
                guard let d = value as? [String: Any] else { continue }
                let host = (d["host"] as? String) ?? (d["hosts"] as? [Any])?.compactMap(hostString).first ?? (d["roles"] != nil ? roles["web"]?.first : nil)
                accessories.append(.init(name: name, image: d["image"] as? String ?? "", host: host?.isEmpty == true ? nil : host))
            }
        }

        // Kamal's generated template ("your-user/…", 192.168.0.1, example.com) isn't a deployment
        let image = root["image"] as? String ?? ""
        let allHosts = roles.values.flatMap { $0 }
        if image.hasPrefix("your-user/") || proxyHosts.contains(where: { $0.hasSuffix("example.com") })
            || (!allHosts.isEmpty && allHosts.allSatisfy { $0 == "192.168.0.1" || $0 == "192.168.0.2" }) { return nil }

        let ssh = root["ssh"] as? [String: Any]
        return AppDeployment(
            service: service,
            projectPath: project.path,
            roles: roles,
            proxyHosts: proxyHosts.filter { !$0.isEmpty },
            accessories: accessories.sorted { $0.name < $1.name },
            unresolved: unresolved,
            sshUser: ssh?["user"] as? String,
            sshKeys: (ssh?["keys"] as? [String]) ?? []
        )
    }

    private static func hostString(_ v: Any) -> String? {
        if let s = v as? String { return s.trimmingCharacters(in: .whitespaces) }
        if let d = v as? [String: Any], let k = d.keys.first { return k } // "- 1.2.3.4: tag"
        return nil
    }

    // MARK: ERB

    /// Resolves `<% x = "v" %>`, `<%= x %>` and `<%= ENV["X"] %>` / `ENV.fetch("X")`.
    /// Control flow (`<% unless … %>`) is dropped, keeping the enclosed text.
    static func resolveERB(_ text: String, env: [String: String]) -> (String, [String]) {
        var locals: [String: String] = [:]
        var unresolved: [String] = []
        let tag = try! NSRegularExpression(pattern: #"<%(=|-)?\s*(.*?)\s*-?%>"#, options: [.dotMatchesLineSeparators])
        let assign = try! NSRegularExpression(pattern: #"^([a-z_][a-zA-Z0-9_]*)\s*=\s*["'](.*)["']$"#)
        let envRef = try! NSRegularExpression(pattern: #"^ENV(?:\[|\.fetch\()\s*["']([A-Z0-9_]+)["']"#)
        let ns = text as NSString
        var out = ""
        var last = 0
        for m in tag.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            last = m.range.location + m.range.length
            let isOutput = m.range(at: 1).location != NSNotFound && ns.substring(with: m.range(at: 1)) == "="
            let code = ns.substring(with: m.range(at: 2))
            let c = code as NSString
            if !isOutput {
                if let a = assign.firstMatch(in: code, range: NSRange(location: 0, length: c.length)) {
                    locals[c.substring(with: a.range(at: 1))] = c.substring(with: a.range(at: 2))
                }
                continue
            }
            if let v = locals[code] { out += v; continue }
            if let e = envRef.firstMatch(in: code, range: NSRange(location: 0, length: c.length)) {
                let key = c.substring(with: e.range(at: 1))
                if let v = env[key] { out += v } else { unresolved.append("ENV[\"\(key)\"]") }
                continue
            }
            unresolved.append(code.count > 60 ? String(code.prefix(57)) + "…" : code)
        }
        out += ns.substring(from: last)
        return (out, Array(Set(unresolved)).sorted())
    }

    static func dotenv(at url: URL) -> [String: String] {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [:] }
        var out: [String: String] = [:]
        for line in text.components(separatedBy: .newlines) {
            let l = line.trimmingCharacters(in: .whitespaces)
            guard !l.hasPrefix("#"), let eq = l.firstIndex(of: "=") else { continue }
            let k = l[..<eq].replacingOccurrences(of: "export ", with: "").trimmingCharacters(in: .whitespaces)
            let v = l[l.index(after: eq)...].trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
            out[k] = v
        }
        return out
    }
}
