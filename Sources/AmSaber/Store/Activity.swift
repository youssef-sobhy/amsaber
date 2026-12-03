import Foundation

/// Something that happened: a deploy, a container stopping, a server or site going down.
struct ActivityEvent: Codable, Identifiable, Hashable {
    enum Kind: String, Codable { case deploy, started, stopped, restarting, down, up, siteDown, siteUp, action }
    var id = UUID()
    var at: Date
    var kind: Kind
    var title: String
    var detail: String
    var host: String?
    var app: String?
    var key: String?     // for de-duplication (e.g. "deploy|<container>")
}

enum ActivityDiff {
    /// Kamal names app containers "<service>-<role>-<version>". Returns (role, version) for owned containers.
    static func roleAndVersion(_ name: String, app: AppDeployment) -> (String, String)? {
        guard app.source == .kamal, app.owns(container: name), name.hasPrefix(app.service + "-") else { return nil }
        let rest = name.dropFirst(app.service.count + 1)
        guard let dash = rest.lastIndex(of: "-") else { return nil }
        let version = rest[rest.index(after: dash)...]
        guard version.count >= 7, !version.contains("_") else { return nil }
        return (String(rest[..<dash]), String(version.prefix(7)))
    }

    /// Deploy history already on the server: Kamal keeps recent old versions as stopped containers.
    static func history(_ snap: HostSnapshot, host: String, server: String, apps: [AppDeployment]) -> [ActivityEvent] {
        snap.containers.compactMap { c in
            guard let at = c.created, let app = apps.first(where: { $0.owns(container: c.name) }),
                  let (role, ver) = roleAndVersion(c.name, app: app) else { return nil }
            return ActivityEvent(at: at, kind: .deploy, title: "Deployed \(app.service)", detail: "\(role) \(ver) on \(server)",
                                 host: host, app: app.service, key: "deploy|\(c.name)")
        }
    }

    /// Changes between two checks of the same server.
    static func changes(old: HostSnapshot, new: HostSnapshot, host: String, server: String, apps: [AppDeployment]) -> [ActivityEvent] {
        var out: [ActivityEvent] = []
        let before = Dictionary(old.containers.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
        var deployedApps = Set<String>()
        for c in new.containers where before[c.name] == nil {
            let app = apps.first { $0.owns(container: c.name) }
            if let app, let (role, ver) = roleAndVersion(c.name, app: app) {
                deployedApps.insert(app.service)
                out.append(.init(at: c.created ?? new.at, kind: .deploy, title: "Deployed \(app.service)", detail: "\(role) \(ver) on \(server)",
                                 host: host, app: app.service, key: "deploy|\(c.name)"))
            } else if c.running {
                out.append(.init(at: new.at, kind: .started, title: "Started \(c.name)", detail: server, host: host, app: app?.service))
            }
        }
        for c in new.containers {
            guard let was = before[c.name] else { continue }
            let app = apps.first { $0.owns(container: c.name) }
            // Kamal stops the previous version once a new one is up: that's a replacement, not a crash
            let replaced: Bool = {
                guard let app, let (role, _) = roleAndVersion(c.name, app: app) else { return false }
                return new.containers.contains { o in
                    o.running && o.name != c.name && roleAndVersion(o.name, app: app)?.0 == role && (o.created ?? .distantPast) >= (c.created ?? .distantPast)
                }
            }()
            if was.running && !c.running && !replaced && !(app.map { deployedApps.contains($0.service) } ?? false) {
                out.append(.init(at: new.at, kind: .stopped, title: "Stopped \(c.name)", detail: "\(c.status) on \(server)", host: host, app: app?.service))
            }
            if !was.running && c.running {
                out.append(.init(at: new.at, kind: .started, title: "Started \(c.name)", detail: server, host: host, app: app?.service))
            }
            if c.restarting && !was.restarting {
                out.append(.init(at: new.at, kind: .restarting, title: "\(c.name) keeps restarting", detail: server, host: host, app: app?.service))
            }
        }
        return out
    }
}

/// Keeps the last 500 events on disk.
final class ActivityStore {
    private let url = HistoryStore.dir.appendingPathComponent("activity.json")

    func load() -> [ActivityEvent] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .secondsSince1970
        return (try? dec.decode([ActivityEvent].self, from: data)) ?? []
    }

    func save(_ events: [ActivityEvent]) {
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .secondsSince1970
        if let data = try? enc.encode(Array(events.prefix(500))) { try? data.write(to: url, options: .atomic) }
    }
}
