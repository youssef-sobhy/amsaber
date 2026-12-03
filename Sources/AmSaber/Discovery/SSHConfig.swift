import Foundation

/// Minimal reader for ~/.ssh/config: Host blocks with HostName, User, IdentityFile, Port,
/// following Include lines.
struct SSHConfigEntry: Hashable {
    var alias: String
    var hostName: String?
    var user: String?
    var identityFile: String?
    var port: Int?
    var target: String { hostName ?? alias }
}

enum SSHConfig {
    static let sshDir = NSString(string: "~/.ssh").expandingTildeInPath

    static func load(path: String = NSString(string: "~/.ssh/config").expandingTildeInPath) -> [SSHConfigEntry] {
        var seen = Set<String>()
        return load(path, seen: &seen)
    }

    private static func load(_ path: String, seen: inout Set<String>) -> [SSHConfigEntry] {
        guard seen.insert(path).inserted, seen.count < 50, let text = try? String(contentsOfFile: path, encoding: .utf8) else { return [] }
        var out: [SSHConfigEntry] = []
        for item in parse(text) {
            switch item {
            case .entry(let e): out.append(e)
            case .include(let pattern):
                for p in pattern.split(separator: " ").map(String.init) {
                    // relative includes are resolved against ~/.ssh, as ssh does
                    let full = p.hasPrefix("/") || p.hasPrefix("~") ? NSString(string: p).expandingTildeInPath : "\(sshDir)/\(p)"
                    for f in glob(full) { out += load(f, seen: &seen) }
                }
            }
        }
        return out
    }

    enum Item: Hashable { case entry(SSHConfigEntry), include(String) }

    static func parse(_ text: String) -> [Item] {
        var out: [Item] = []
        var current: [SSHConfigEntry] = []
        func flush() { out.append(contentsOf: current.map(Item.entry)); current = [] }
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            let parts = line.split(maxSplits: 1, whereSeparator: { $0 == " " || $0 == "\t" || $0 == "=" })
            guard parts.count == 2 else { continue }
            let key = parts[0].lowercased()
            let value = parts[1].trimmingCharacters(in: CharacterSet(charactersIn: " \"\t"))
            switch key {
            case "host":
                flush()
                // Skip wildcard patterns; they aren't concrete machines
                current = value.split(separator: " ").map(String.init).filter { !$0.contains("*") && !$0.contains("?") && !$0.hasPrefix("!") }
                    .map { SSHConfigEntry(alias: $0) }
            case "match":
                flush()
            case "include": out.append(.include(value))
            case "hostname": for i in current.indices { current[i].hostName = value }
            case "user": for i in current.indices { current[i].user = value }
            case "identityfile": for i in current.indices where current[i].identityFile == nil { current[i].identityFile = value }
            case "port": for i in current.indices { current[i].port = Int(value) }
            default: break
            }
        }
        flush()
        return out
    }

    static func entries(_ text: String) -> [SSHConfigEntry] {
        parse(text).compactMap { if case .entry(let e) = $0 { return e } else { return nil } }
    }

    private static func glob(_ pattern: String) -> [String] {
        var g = glob_t()
        defer { globfree(&g) }
        guard Darwin.glob(pattern, 0, nil, &g) == 0 else { return [] }
        return (0..<Int(g.gl_matchc)).compactMap { g.gl_pathv[$0].flatMap { String(cString: $0) } }.sorted()
    }

    /// Git hosting (github.com, `User git`) isn't a server to watch.
    static let gitHosts: Set<String> = ["github.com", "ssh.github.com", "gitlab.com", "altssh.gitlab.com", "bitbucket.org", "altssh.bitbucket.org",
                                        "codeberg.org", "git.sr.ht", "ssh.dev.azure.com", "vs-ssh.visualstudio.com", "heroku.com", "source.developers.google.com"]
    static func isGitHost(_ host: String, user: String? = nil) -> Bool {
        user == "git" || gitHosts.contains(host.lowercased())
    }
}

/// ~/.ssh/known_hosts: every server this Mac has connected to. Offered as suggestions only.
enum KnownHosts {
    static func load(path: String = NSString(string: "~/.ssh/known_hosts").expandingTildeInPath) -> [(host: String, port: Int?)] {
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return [] }
        return parse(text)
    }

    static func parse(_ text: String) -> [(host: String, port: Int?)] {
        var out: [(String, Int?)] = []
        var seen = Set<String>()
        for line in text.components(separatedBy: .newlines) {
            let l = line.trimmingCharacters(in: .whitespaces)
            // hashed entries (|1|…) can't be read; markers (@cert-authority) aren't hosts
            guard !l.isEmpty, !l.hasPrefix("#"), !l.hasPrefix("|"), !l.hasPrefix("@"), let first = l.split(separator: " ").first else { continue }
            for name in first.split(separator: ",").map(String.init) {
                var host = name, port: Int? = nil
                if name.hasPrefix("["), let close = name.firstIndex(of: "]") {
                    host = String(name[name.index(after: name.startIndex)..<close])
                    port = Int(name[close...].dropFirst(2))
                }
                guard !host.contains("*"), host != "localhost", host != "127.0.0.1", host != "::1",
                      !SSHConfig.isGitHost(host), seen.insert("\(host):\(port ?? 22)").inserted else { continue }
                out.append((host, port))
            }
        }
        return out
    }
}
