import Foundation

/// Finds apps on a server from the labels its containers carry, so apps show up without
/// a local config: Kamal (`service`/`role`), docker compose (`com.docker.compose.project`),
/// Coolify (`coolify.resourceName`) and Docker Swarm stacks/services (Dokploy).
enum LabelDiscovery {
    struct Match: Equatable {
        var source: AppDeployment.Source
        var app: String
        var part: String          // role, or accessory name
        var accessory: Bool
        var kamalAccessory = false // a Kamal accessory: its app is found by name prefix later
    }

    static func classify(_ c: ContainerState) -> Match? {
        let l = c.labels
        let isDB = AppDeployment.Accessory.Kind(image: c.image) != .other
        if let r = l["coolify.resourceName"], !r.isEmpty {
            let part = l["coolify.serviceName"] ?? l["com.docker.compose.service"] ?? (isDB ? AppDeployment.Accessory.Kind(image: c.image).rawValue : "app")
            return Match(source: .coolify, app: r, part: part, accessory: isDB)
        }
        if let s = l["service"], !s.isEmpty {
            if let role = l["role"], !role.isEmpty { return Match(source: .kamal, app: s, part: role, accessory: false) }
            // Kamal names an accessory's container after its service label
            if c.name == s { return Match(source: .kamal, app: s, part: s, accessory: true, kamalAccessory: true) }
        }
        if let p = l["com.docker.compose.project"], !p.isEmpty {
            return Match(source: .compose, app: p, part: l["com.docker.compose.service"] ?? c.name, accessory: isDB)
        }
        if let svc = l["com.docker.swarm.service.name"], !svc.isEmpty {
            if let ns = l["com.docker.stack.namespace"], !ns.isEmpty {
                let part = svc.hasPrefix("\(ns)_") ? String(svc.dropFirst(ns.count + 1)) : svc
                return Match(source: .swarm, app: ns, part: part, accessory: isDB)
            }
            return Match(source: .swarm, app: svc, part: isDB ? AppDeployment.Accessory.Kind(image: c.image).rawValue : "web", accessory: isDB)
        }
        return nil
    }

    /// Apps on one server, grouped from its containers, with domains from labels and proxy routes.
    static func apps(host: String, snapshot s: HostSnapshot) -> [AppDeployment] {
        var found = apps(host: host, containers: s.containers)
        // kamal-proxy names a route "<service>-<role>[-<destination>]"; the longest matching service wins
        for (route, domains) in s.kamalRoutes.sorted(by: { $0.key < $1.key }) {
            let i = found.indices.filter { found[$0].source == .kamal && route.hasPrefix(found[$0].service + "-") }
                .max { found[$0].service.count < found[$1].service.count }
            if let i { for d in domains where !found[i].proxyHosts.contains(d) { found[i].proxyHosts.append(d) } }
        }
        // Dokploy names its Traefik file after the app (the swarm service or compose project)
        for (name, domains) in s.fileRoutes.sorted(by: { $0.key < $1.key }) {
            if let i = found.firstIndex(where: { $0.source != .kamal && $0.service == name }) {
                for d in domains where !found[i].proxyHosts.contains(d) { found[i].proxyHosts.append(d) }
            }
        }
        return found
    }

    static func apps(host: String, containers: [ContainerState]) -> [AppDeployment] {
        var out: [String: AppDeployment] = [:]
        var order: [String] = []
        for c in containers {
            guard let m = classify(c) else { continue }
            let key = "\(m.source.rawValue):\(m.app)"
            if out[key] == nil {
                out[key] = AppDeployment(service: m.app, projectPath: "", roles: [:], proxyHosts: [], accessories: [],
                                         unresolved: [], sshUser: nil, sshKeys: [], source: m.source)
                order.append(key)
            }
            var a = out[key]!
            a.members.insert(c.name)
            if m.accessory {
                if !a.accessories.contains(where: { $0.name == m.part }) {
                    a.accessories.append(.init(name: m.part, image: c.image, host: host, container: c.name))
                }
            } else if a.roles[m.part] == nil {
                a.roles[m.part] = [host]
            }
            for d in domains(c.labels) where !a.proxyHosts.contains(d) { a.proxyHosts.append(d) }
            out[key] = a
        }
        return order.compactMap { out[$0] }
    }

    /// Joins apps from local Kamal configs with apps found on servers. Same app on several
    /// servers becomes one app; a Kamal accessory joins the app whose service prefixes it.
    static func merge(config: [AppDeployment], found: [AppDeployment]) -> [AppDeployment] {
        var result = config
        func index(_ source: AppDeployment.Source, _ name: String) -> Int? {
            result.firstIndex { $0.source == source && $0.service == name }
        }
        func join(_ f: AppDeployment, into i: Int) {
            for (role, hosts) in f.roles {
                result[i].roles[role] = Array(Set((result[i].roles[role] ?? []) + hosts)).sorted()
            }
            result[i].members.formUnion(f.members)
            for acc in f.accessories {
                if let j = result[i].accessories.firstIndex(where: { $0.name == acc.name && ($0.host == nil || $0.host == acc.host) }) {
                    if result[i].accessories[j].host == nil { result[i].accessories[j].host = acc.host }
                    if result[i].accessories[j].container == nil { result[i].accessories[j].container = acc.container }
                } else {
                    result[i].accessories.append(acc)
                }
            }
            for d in f.proxyHosts where !result[i].proxyHosts.contains(d) { result[i].proxyHosts.append(d) }
        }

        let isLoneAccessory: (AppDeployment) -> Bool = { $0.source == .kamal && $0.roles.isEmpty && $0.accessories.count == 1 && $0.accessories[0].container == $0.service }
        for f in found where !isLoneAccessory(f) {
            if let i = index(f.source, f.service) { join(f, into: i) } else { result.append(f) }
        }
        for f in found where isLoneAccessory(f) {
            // "shop-db" belongs to "shop"; the longest matching service wins
            let parent = result.indices.filter { result[$0].source == .kamal && f.service.hasPrefix(result[$0].service + "-") }
                .max { result[$0].service.count < result[$1].service.count }
            if let p = parent {
                var acc = f.accessories[0]
                acc.name = String(f.service.dropFirst(result[p].service.count + 1))
                var g = f; g.accessories = [acc]; g.service = result[p].service
                join(g, into: p)
            } else if let i = index(.kamal, f.service) {
                join(f, into: i)
            } else {
                result.append(f)
            }
        }
        return result.sorted { ($0.service, $0.source.rawValue) < ($1.service, $1.source.rawValue) }
    }

    // MARK: Labels

    /// `docker ps --format '{{.Labels}}'` gives "k=v,k=v". Values can hold commas
    /// (Traefik rules), so a piece without its own key belongs to the previous value.
    static func parseLabels(_ s: String) -> [String: String] {
        var out: [String: String] = [:]
        var lastKey: String?
        let key = try! NSRegularExpression(pattern: #"^[A-Za-z0-9_.\-/]+="#)
        for piece in s.split(separator: ",", omittingEmptySubsequences: false).map(String.init) {
            let ns = piece as NSString
            if let m = key.firstMatch(in: piece, range: NSRange(location: 0, length: ns.length)) {
                let k = ns.substring(to: m.range.length - 1)
                out[k] = ns.substring(from: m.range.length)
                lastKey = k
            } else if let k = lastKey {
                out[k, default: ""] += "," + piece
            }
        }
        return out
    }

    /// Public domains from Traefik router rules (Host(`a`, `b`)) and caddy-docker-proxy labels.
    static func domains(_ labels: [String: String]) -> [String] {
        var out: [String] = []
        let hostRule = try! NSRegularExpression(pattern: #"Host\(([^)]*)\)"#)
        let tick = try! NSRegularExpression(pattern: #"`([^`]+)`"#)
        let caddyKey = try! NSRegularExpression(pattern: #"^caddy(_\d+)?$"#)
        func add(_ raw: String) {
            var d = raw.trimmingCharacters(in: .whitespaces)
            if let r = d.range(of: "://") { d = String(d[r.upperBound...]) }
            d = String(d.split(separator: "/").first ?? "").split(separator: ":").first.map(String.init) ?? ""
            guard d.contains("."), !d.contains("*"), !d.contains("{"), !d.contains("$"), !out.contains(d) else { return }
            out.append(d.lowercased())
        }
        for (k, v) in labels.sorted(by: { $0.key < $1.key }) {
            let vs = v as NSString
            if k.hasPrefix("traefik.http.routers."), k.hasSuffix(".rule") {
                for m in hostRule.matches(in: v, range: NSRange(location: 0, length: vs.length)) {
                    let inner = vs.substring(with: m.range(at: 1))
                    let ins = inner as NSString
                    for t in tick.matches(in: inner, range: NSRange(location: 0, length: ins.length)) { add(ins.substring(with: t.range(at: 1))) }
                }
            } else if caddyKey.firstMatch(in: k, range: NSRange(location: 0, length: (k as NSString).length)) != nil {
                for part in v.split(whereSeparator: { $0 == " " || $0 == "," }) { add(String(part)) }
            }
        }
        return out
    }
}
