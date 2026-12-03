import Foundation

/// A machine AmSaber can reach over SSH. Identified by the address used to connect.
struct Server: Identifiable, Hashable, Codable {
    var id: String { host }
    var host: String              // IP or hostname used for ssh
    var name: String              // friendly name (AWS name, ssh alias or host)
    var user: String?             // ssh user if known
    var identityFile: String?     // ssh key if known
    var port: Int?                // ssh port if not 22
    var provider: Provider = .unknown
    var region: String?
    var plan: String?             // e.g. Lightsail bundle "small_3_0"
    var sources: Set<String> = [] // where we learned about it: "ssh config", "kamal:shop", "aws"

    enum Provider: String, Codable { case lightsail, ec2, unknown }
}

/// One deployed application: from a local Kamal config, or found on a server from its
/// containers' labels (Kamal, docker compose, Coolify, Docker Swarm / Dokploy).
struct AppDeployment: Identifiable, Hashable {
    enum Source: String, Hashable { case kamal, compose, coolify, swarm }

    var id: String { "\(source.rawValue):\(service)" }
    var service: String           // kamal "service", compose project, Coolify resource, swarm stack
    var projectPath: String       // folder that holds config/deploy.yml ("" when found on a server)
    var roles: [String: [String]] // role -> hosts
    var proxyHosts: [String]      // public domains
    var accessories: [Accessory]
    var unresolved: [String]      // ERB expressions we could not resolve (e.g. ENV["X"])
    var sshUser: String?
    var sshKeys: [String]
    var source: Source = .kamal
    var members: Set<String> = [] // container names seen on servers (label-detected apps)

    var hosts: [String] { Array(Set(roles.values.flatMap { $0 } + accessories.compactMap(\.host))).sorted() }

    struct Accessory: Hashable {
        var name: String
        var image: String
        var host: String?
        var container: String? = nil  // actual container name, when known from labels
        var kind: Kind { Kind(image: image) }

        enum Kind: String { case postgres, mysql, redis, sqlite, other
            init(image: String) {
                let i = image.lowercased()
                if i.contains("postgres") || i.contains("postgis") { self = .postgres }
                else if i.contains("mysql") || i.contains("mariadb") { self = .mysql }
                else if i.contains("redis") || i.contains("valkey") { self = .redis }
                else if i.contains("litestream") { self = .sqlite }
                else { self = .other }
            }
        }
    }

    /// Kamal names containers "<service>-…"; other apps own the containers their labels name.
    func owns(container name: String) -> Bool {
        members.contains(name) || (source == .kamal && name.hasPrefix("\(service)-"))
    }

    func containerName(for a: Accessory) -> String { a.container ?? "\(service)-\(a.name)" }

    /// The role a container plays in this app, or nil for accessories and containers it doesn't own.
    func role(of c: ContainerState) -> String? {
        guard owns(container: c.name), !accessories.contains(where: { containerName(for: $0) == c.name }) else { return nil }
        if source == .kamal {
            if c.labels["service"] == service, let r = c.labels["role"], !r.isEmpty { return r }
            let rest = c.name.dropFirst(service.count + 1)
            return roles.keys.sorted { $0.count > $1.count }.first { rest == $0 || rest.hasPrefix("\($0)-") }
        }
        return LabelDiscovery.classify(c).map { $0.part }
    }
}

// MARK: - Live state

struct ContainerState: Identifiable, Hashable {
    var id: String { name }
    var name: String
    var image: String
    var status: String            // "Up 7 minutes", "Exited (1) 3 hours ago"
    var running: Bool
    var cpuPercent: Double?
    var memBytes: Double?
    var memLimitBytes: Double?
    var created: Date?
    var labels: [String: String] = [:]
    var restarting: Bool { status.lowercased().hasPrefix("restarting") }
    var exitedWithError: Bool { status.hasPrefix("Exited") && !status.hasPrefix("Exited (0)") }
}

struct DatabaseState: Hashable {
    var container: String
    var kind: AppDeployment.Accessory.Kind
    var sizeBytes: Double?
    var connections: Int?
    var detail: String?
}

struct HostSnapshot {
    var at: Date
    var os: String?
    var cores: Int?
    var uptimeSeconds: Double?
    var load1: Double?
    var cpuPercent: Double?        // computed from /proc/stat deltas
    var memTotal: Double?          // bytes
    var memAvailable: Double?
    var diskTotal: Double?
    var diskUsed: Double?
    var containers: [ContainerState] = []
    var databases: [DatabaseState] = []
    var dockerError: String?
    var dockerAccess: String?                    // direct, sudo, none, missing
    var kamalRoutes: [String: [String]] = [:]   // kamal-proxy service ("shop-web") -> domains
    var fileRoutes: [String: [String]] = [:]    // Dokploy Traefik file (app name) -> domains

    var memUsedFraction: Double? {
        guard let t = memTotal, let a = memAvailable, t > 0 else { return nil }
        return (t - a) / t
    }
    var diskUsedFraction: Double? {
        guard let t = diskTotal, let u = diskUsed, t > 0 else { return nil }
        return u / t
    }
}

enum Health: Int, Comparable, Codable {
    case unknown = 0, ok = 1, warn = 2, critical = 3
    static func < (a: Health, b: Health) -> Bool { a.rawValue < b.rawValue }
}

struct Finding: Hashable, Identifiable {
    var id: String { "\(subject)|\(message)" }
    var health: Health
    var subject: String
    var message: String
    var fix: Fix? = nil

    enum Fix: Hashable { case freeSpace(host: String) }
}

struct HostStatus {
    var server: Server
    var snapshot: HostSnapshot?
    var reachable: Bool?
    var error: String?
    var lastAttempt: Date?
    var history: [Sample] = []

    struct Sample: Codable { var at: Date; var cpu: Double?; var mem: Double?; var disk: Double? }
}

struct Billing: Codable {
    struct MonthCost: Codable, Hashable { var month: String; var net: Double; var gross: Double }
    struct ServiceCost: Codable, Hashable { var service: String; var amount: Double }
    struct Budget: Codable, Hashable { var name: String; var limit: Double; var actual: Double; var forecast: Double? }

    var monthToDate: Double?        // net, after credits
    var monthToDateGross: Double?   // before credits
    var forecast: Double?
    var creditsThisMonth: Double?
    var creditsUsedTotal: Double?   // since the configured start date
    var months: [MonthCost] = []
    var byService: [ServiceCost] = []
    var budgets: [Budget] = []
    var currency = "USD"
    var fetchedAt: Date?
    var error: String?
}
