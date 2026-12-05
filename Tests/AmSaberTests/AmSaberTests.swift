import XCTest
@testable import AmSaber

final class DiscoveryTests: XCTestCase {
    func testERBLocalsAndEnvResolve() {
        let yml = """
        <% host = "51.1.2.3" %>
        service: shop
        servers:
          web:
            - <%= host %>
          jobs:
            hosts:
              - <%= ENV["SHOP_IP"] %>
        registry:
          server: <%= `aws sts get-caller-identity`.strip %>.dkr.ecr
        """
        let (out, unresolved) = KamalDiscovery.resolveERB(yml, env: ["SHOP_IP": "9.9.9.9"])
        XCTAssertTrue(out.contains("- 51.1.2.3"))
        XCTAssertTrue(out.contains("- 9.9.9.9"))
        XCTAssertEqual(unresolved.count, 1, "backticks are never executed")
    }

    func testParsesRolesProxyAndAccessories() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("config"), withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("config/deploy.yml")
        try """
        service: shop
        image: me/shop
        servers:
          web:
            - 10.0.0.5
        proxy:
          host: shop.example.org
        ssh:
          user: ubuntu
        accessories:
          db:
            image: postgres:17
            host: 10.0.0.5
          cache:
            image: redis:7
            roles: [web]
        """.write(to: url, atomically: true, encoding: .utf8)
        let app = try XCTUnwrap(KamalDiscovery.parse(url: url, environment: [:]))
        XCTAssertEqual(app.roles["web"], ["10.0.0.5"])
        XCTAssertEqual(app.proxyHosts, ["shop.example.org"])
        XCTAssertEqual(app.sshUser, "ubuntu")
        XCTAssertEqual(app.accessories.map(\.name), ["cache", "db"])
        XCTAssertEqual(app.accessories.first { $0.name == "db" }?.kind, .postgres)
        XCTAssertEqual(app.accessories.first { $0.name == "cache" }?.host, "10.0.0.5")
        XCTAssertTrue(app.owns(container: "shop-web-abc"))
        XCTAssertFalse(app.owns(container: "shopping-web-abc"))
    }

    func testSkipsKamalTemplate() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("config"), withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("config/deploy.yml")
        try "service: backend\nimage: your-user/backend\nservers:\n  web:\n    - 192.168.0.1\nproxy:\n  host: app.example.com\n"
            .write(to: url, atomically: true, encoding: .utf8)
        XCTAssertNil(try KamalDiscovery.parse(url: url, environment: [:]))
    }

    func testSSHConfig() {
        let entries = SSHConfig.entries("""
        Host *
          ServerAliveInterval 30
        Host prod web1
          HostName 1.2.3.4
          User deploy
          IdentityFile ~/.ssh/prod
        Host 5.6.7.8
          User ubuntu
        """)
        XCTAssertEqual(entries.map(\.alias), ["prod", "web1", "5.6.7.8"])
        XCTAssertEqual(entries[0].target, "1.2.3.4")
        XCTAssertEqual(entries[0].user, "deploy")
        XCTAssertEqual(entries[2].target, "5.6.7.8")
    }
}

final class ProbeTests: XCTestCase {
    let sample = """
    ##os
    Ubuntu 24.04.5 LTS
    2
    ##uptime
    421000.50 800000.00
    ##load
    0.24 0.20 0.18 1/300 12345
    ##stat
    cpu  2000 0 1000 7000 0 0 0 0 0 0
    ##mem
    MemTotal:        1950000 kB
    MemAvailable:     700000 kB
    ##disk
    /dev/root 59850000 11900000 47900000 20% /
    ##ps
    shop-web-abcdef1234567890abcdef|me/shop:abc|Up 7 minutes|running
    shop-db|postgres:17|Up 4 days|running
    shop-web-0123456789abcdef0123|me/shop:old|Exited (1) 3 hours ago|exited
    ##stats
    shop-web-abcdef1234567890abcdef|0.37%|109.5MiB / 1.861GiB
    shop-db|0.12%|31.16MiB / 1.861GiB
    ##pg shop-db
    34500000|5
    ##end
    """

    func testParsesSystemAndContainers() {
        let (snap, ticks) = Probe.parse(sample, previous: nil)
        XCTAssertEqual(snap.os, "Ubuntu 24.04.5 LTS")
        XCTAssertEqual(snap.cores, 2)
        XCTAssertEqual(snap.load1, 0.24)
        XCTAssertNil(snap.cpuPercent, "needs two samples")
        XCTAssertEqual(snap.memUsedFraction!, 1 - 700000.0 / 1950000.0, accuracy: 0.0001)
        XCTAssertEqual(snap.diskUsedFraction!, 11900000.0 / 59850000.0, accuracy: 0.0001)
        XCTAssertEqual(snap.containers.count, 3)
        XCTAssertEqual(snap.containers.filter(\.running).count, 2)
        XCTAssertEqual(snap.containers[0].memBytes!, 109.5 * 1_048_576, accuracy: 1)
        XCTAssertTrue(snap.containers[2].exitedWithError)
        XCTAssertEqual(snap.databases.first?.sizeBytes, 34_500_000)
        XCTAssertEqual(snap.databases.first?.connections, 5)

        // CPU comes from the change in /proc/stat counters between two polls
        let next = sample.replacingOccurrences(of: "cpu  2000 0 1000 7000", with: "cpu  2500 0 1500 8000")
        let (snap2, _) = Probe.parse(next, previous: ticks)
        XCTAssertEqual(snap2.cpuPercent!, 50, accuracy: 0.01)
    }

    func testDockerMissing() {
        let (snap, _) = Probe.parse("##ps\nsh: 1: docker: not found\n##stats\n##end\n", previous: nil)
        XCTAssertEqual(snap.dockerError, "Docker isn't installed")
        XCTAssertTrue(snap.containers.isEmpty)
    }

    func testBytes() {
        XCTAssertEqual(Probe.bytes("1.5GiB"), 1.5 * 1_073_741_824)
        XCTAssertEqual(Probe.bytes("12kB"), 12_000)
        XCTAssertNil(Probe.bytes(""))
    }
}

final class ActivityTests: XCTestCase {
    let app = AppDeployment(service: "shop", projectPath: "/x", roles: ["web": ["1.1.1.1"]], proxyHosts: [], accessories: [], unresolved: [], sshUser: nil, sshKeys: [])

    func c(_ name: String, running: Bool, created: Date? = nil) -> ContainerState {
        ContainerState(name: name, image: "i", status: running ? "Up 1 minute" : "Exited (0) 1 minute ago", running: running, created: created)
    }

    func testKamalRoleAndVersion() {
        XCTAssertEqual(ActivityDiff.roleAndVersion("shop-web-a4c227439864fbb14175c7c0615122e663caa040", app: app)?.0, "web")
        XCTAssertEqual(ActivityDiff.roleAndVersion("shop-web-a4c227439864fbb14175c7c0615122e663caa040", app: app)?.1, "a4c2274")
        XCTAssertNil(ActivityDiff.roleAndVersion("shop-db", app: app))
        XCTAssertNil(ActivityDiff.roleAndVersion("shop-web-86fb38fbd428362b2cfbd0427e5639fa0a84eec1_replaced_f46faf2bbc79af1e", app: app))
    }

    func testDeployIsDetectedAndOldVersionStopIsNotNoise() {
        var old = HostSnapshot(at: Date()); old.containers = [c("shop-web-1111111aaaaaaa", running: true), c("shop-db", running: true)]
        var new = HostSnapshot(at: Date()); new.containers = [c("shop-web-1111111aaaaaaa", running: false), c("shop-web-2222222bbbbbbb", running: true), c("shop-db", running: true)]
        let ev = ActivityDiff.changes(old: old, new: new, host: "1.1.1.1", server: "box", apps: [app])
        XCTAssertEqual(ev.map(\.kind), [.deploy])
        XCTAssertEqual(ev.first?.detail, "web 2222222 on box")
    }

    func testReplacedVersionStoppingLaterIsNotACrash() {
        let t0 = Date(timeIntervalSince1970: 100), t1 = Date(timeIntervalSince1970: 200)
        var old = HostSnapshot(at: Date()); old.containers = [c("shop-web-1111111aaaaaaa", running: true, created: t0), c("shop-web-2222222bbbbbbb", running: true, created: t1)]
        var new = HostSnapshot(at: Date()); new.containers = [c("shop-web-1111111aaaaaaa", running: false, created: t0), c("shop-web-2222222bbbbbbb", running: true, created: t1)]
        XCTAssertTrue(ActivityDiff.changes(old: old, new: new, host: "h", server: "box", apps: [app]).isEmpty)
    }

    func testCrashIsReported() {
        var old = HostSnapshot(at: Date()); old.containers = [c("shop-db", running: true)]
        var new = HostSnapshot(at: Date()); new.containers = [c("shop-db", running: false)]
        XCTAssertEqual(ActivityDiff.changes(old: old, new: new, host: "h", server: "box", apps: [app]).map(\.kind), [.stopped])
    }

    func testHistoryFromKeptVersions() {
        var s = HostSnapshot(at: Date())
        s.containers = [c("shop-web-1111111aaaaaaa", running: false, created: Date(timeIntervalSince1970: 1)), c("shop-web-2222222bbbbbbb", running: true, created: Date(timeIntervalSince1970: 2))]
        XCTAssertEqual(ActivityDiff.history(s, host: "h", server: "box", apps: [app]).count, 2)
    }
}

final class LabelDiscoveryTests: XCTestCase {
    func c(_ name: String, _ image: String, _ labels: String, running: Bool = true, status: String? = nil) -> ContainerState {
        ContainerState(name: name, image: image, status: status ?? (running ? "Up 1 minute" : "Exited (1) 1 minute ago"),
                       running: running, labels: LabelDiscovery.parseLabels(labels))
    }

    func testParsesLabelsWithCommasInValues() {
        let l = LabelDiscovery.parseLabels("com.docker.compose.project=blog,traefik.http.routers.blog.rule=Host(`a.com`,`www.a.com`) || Host(`b.io`),x=1")
        XCTAssertEqual(l["com.docker.compose.project"], "blog")
        XCTAssertEqual(l["x"], "1")
        XCTAssertEqual(LabelDiscovery.domains(l), ["a.com", "www.a.com", "b.io"])
        XCTAssertEqual(LabelDiscovery.domains(["caddy_0": "https://shop.example.net", "caddy": "{$DOMAIN}"]), ["shop.example.net"])
    }

    func testProbeKeepsLabelsWithPipes() {
        let out = "##ps\nblog-web-1|nginx|Up 2 hours|running|2026-12-02 13:24:10 +0000 UTC|com.docker.compose.project=blog,traefik.http.routers.r.rule=Host(`a.com`) || Host(`b.com`)\n##stats\n##end\n"
        let (snap, _) = Probe.parse(out, previous: nil)
        XCTAssertEqual(snap.containers.first?.labels["com.docker.compose.project"], "blog")
        XCTAssertEqual(LabelDiscovery.domains(snap.containers[0].labels), ["a.com", "b.com"])
    }

    func testComposeAppWithDatabase() {
        let apps = LabelDiscovery.apps(host: "h", containers: [
            c("blog-web-1", "ghost:5", "com.docker.compose.project=blog,com.docker.compose.service=web"),
            c("blog-db-1", "postgres:17", "com.docker.compose.project=blog,com.docker.compose.service=db"),
            c("blog-migrate-1", "ghost:5", "com.docker.compose.project=blog,com.docker.compose.service=migrate", running: false, status: "Exited (0) 2 hours ago"),
            c("random", "alpine", ""),
        ])
        XCTAssertEqual(apps.count, 1)
        let a = apps[0]
        XCTAssertEqual(a.source, .compose)
        XCTAssertEqual(Set(a.roles.keys), ["web", "migrate"])
        XCTAssertEqual(a.accessories.map(\.name), ["db"])
        XCTAssertEqual(a.containerName(for: a.accessories[0]), "blog-db-1")
        XCTAssertTrue(a.owns(container: "blog-web-1"))
        XCTAssertFalse(a.owns(container: "random"))
        XCTAssertEqual(a.role(of: c("blog-web-1", "ghost:5", "com.docker.compose.project=blog,com.docker.compose.service=web")), "web")
    }

    func testCoolifyWinsOverItsComposeLabels() {
        let m = LabelDiscovery.classify(c("x8k2-123", "app:latest", "coolify.resourceName=my-shop,coolify.projectName=shop,com.docker.compose.project=x8k2"))
        XCTAssertEqual(m?.source, .coolify)
        XCTAssertEqual(m?.app, "my-shop")
    }

    func testSwarmStackAndService() {
        XCTAssertEqual(LabelDiscovery.classify(c("s.1.abc", "api", "com.docker.stack.namespace=shop,com.docker.swarm.service.name=shop_api"))?.part, "api")
        let m = LabelDiscovery.classify(c("myapp-x7k2.1.abc", "myapp", "com.docker.swarm.service.name=myapp-x7k2"))
        XCTAssertEqual(m?.app, "myapp-x7k2")
        XCTAssertEqual(m?.part, "web")
    }

    func testKamalFromLabelsJoinsConfigAndAccessoryFindsItsApp() {
        let config = AppDeployment(service: "shop", projectPath: "/x", roles: [:], proxyHosts: [], accessories: [.init(name: "db", image: "postgres:17", host: nil)],
                                   unresolved: ["ENV[\"SHOP_IP\"]"], sshUser: nil, sshKeys: [])
        let found = LabelDiscovery.apps(host: "1.2.3.4", containers: [
            c("shop-web-a4c227439864", "me/shop", "service=shop,role=web,destination="),
            c("shop-db", "postgres:17", "service=shop-db"),
        ])
        let merged = LabelDiscovery.merge(config: [config], found: found)
        XCTAssertEqual(merged.count, 1)
        XCTAssertEqual(merged[0].roles["web"], ["1.2.3.4"], "a missing server address is filled in from the server")
        XCTAssertEqual(merged[0].accessories.count, 1)
        XCTAssertEqual(merged[0].accessories[0].host, "1.2.3.4")
    }

    func testSameAppOnTwoServersIsOneApp() {
        let a = LabelDiscovery.apps(host: "h1", containers: [c("api-web-1", "api", "com.docker.compose.project=api,com.docker.compose.service=web")])
        let b = LabelDiscovery.apps(host: "h2", containers: [c("api-web-1", "api", "com.docker.compose.project=api,com.docker.compose.service=web")])
        let merged = LabelDiscovery.merge(config: [], found: a + b)
        XCTAssertEqual(merged.count, 1)
        XCTAssertEqual(merged[0].roles["web"], ["h1", "h2"])
    }
}

final class SetupTests: XCTestCase {
    func testIncludeAndPort() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("conf.d"), withIntermediateDirectories: true)
        try "Host box\n  HostName 9.9.9.9\n  Port 2222\n".write(to: dir.appendingPathComponent("conf.d/a.conf"), atomically: true, encoding: .utf8)
        try "Include \(dir.path)/conf.d/*.conf\nHost prod\n  HostName 1.2.3.4\nHost github.com\n  User git\n".write(to: dir.appendingPathComponent("config"), atomically: true, encoding: .utf8)
        let e = SSHConfig.load(path: dir.appendingPathComponent("config").path)
        XCTAssertEqual(e.map(\.alias), ["box", "prod", "github.com"])
        XCTAssertEqual(e[0].port, 2222)
        XCTAssertTrue(SSHConfig.isGitHost(e[2].target, user: e[2].user))
        XCTAssertFalse(SSHConfig.isGitHost(e[1].target, user: e[1].user))
    }

    func testKnownHosts() {
        let k = KnownHosts.parse("""
        github.com ssh-ed25519 AAAA
        51.1.2.3,shop.example.org ecdsa-sha2-nistp256 AAAA
        [9.9.9.9]:2222 ssh-ed25519 AAAA
        |1|hashed= ssh-ed25519 AAAA
        51.1.2.3 ssh-rsa AAAA
        """)
        XCTAssertEqual(k.map(\.host), ["51.1.2.3", "shop.example.org", "9.9.9.9"])
        XCTAssertEqual(k[2].port, 2222)
    }

    func testKamalProxyRoutes() {
        let json = Probe.kamalRoutes(["{", "  \"shop-web\": {\"hosts\": [\"shop.com\", \"www.shop.com\"], \"targets\": [\"shop-web-abc:80\"]},", "  \"x-web\": {\"hosts\": []}", "}"])
        XCTAssertEqual(json, ["shop-web": ["shop.com", "www.shop.com"]])
        let table = Probe.kamalRoutes([
            "Service     Host                    Path  Target              State    TLS",
            "shop-web    shop.com,www.shop.com   /     shop-web-abc:80     running  yes",
            "blog-web                            /     blog-web-def:80     running  no",
        ])
        XCTAssertEqual(table, ["shop-web": ["shop.com", "www.shop.com"]])
    }

    func testRoutesAttachToApps() {
        var s = HostSnapshot(at: Date())
        s.containers = [
            ContainerState(name: "shop-web-abc", image: "me/shop", status: "Up", running: true, labels: ["service": "shop", "role": "web"]),
            ContainerState(name: "myapp-x7k2.1.abc", image: "myapp", status: "Up", running: true, labels: ["com.docker.swarm.service.name": "myapp-x7k2"]),
        ]
        s.kamalRoutes = ["shop-web": ["shop.com"]]
        s.fileRoutes = ["myapp-x7k2": ["my.app"]]
        let apps = LabelDiscovery.apps(host: "h", snapshot: s)
        XCTAssertEqual(apps.first { $0.service == "shop" }?.proxyHosts, ["shop.com"])
        XCTAssertEqual(apps.first { $0.service == "myapp-x7k2" }?.proxyHosts, ["my.app"])
    }

    func testDokployRouteFileInProbe() {
        let (snap, _) = Probe.parse("##ps\n##stats\n##route myapp-x7k2\nHost(`my.app`)\nHost(`www.my.app`)\n##end\n", previous: nil)
        XCTAssertEqual(snap.fileRoutes["myapp-x7k2"], ["my.app", "www.my.app"])
    }

    func testDNSState() {
        XCTAssertEqual(DNS.state(domainIPs: ["51.1.2.3"], serverIPs: ["51.1.2.3"]), .server)
        XCTAssertEqual(DNS.state(domainIPs: ["104.21.5.5"], serverIPs: ["51.1.2.3"]), .cdn("Cloudflare"))
        XCTAssertEqual(DNS.state(domainIPs: ["8.8.8.8"], serverIPs: ["51.1.2.3"]), .elsewhere(["8.8.8.8"]))
        XCTAssertEqual(DNS.state(domainIPs: [], serverIPs: ["51.1.2.3"]), .noRecord)
        XCTAssertNil(DNS.state(domainIPs: ["8.8.8.8"], serverIPs: ["10.0.0.5"]), "private server addresses can't be compared")
        XCTAssertTrue(DNS.inRange("172.70.1.1", "172.64.0.0/13"))
        XCTAssertFalse(DNS.inRange("172.80.1.1", "172.64.0.0/13"))
    }
}

final class ProbeSafetyTests: XCTestCase {
    /// The automatic scripts only read. This fails if a write command ever sneaks in.
    func testAutomaticScriptsOnlyRead() {
        for script in [Probe.script(sudo: true, databases: true), Probe.diskScript(sudo: true)] {
            for bad in ["docker rm", "docker stop", "docker kill", "docker restart", "prune", "docker run", "docker pull",
                        " rm ", "kill ", "systemctl", "reboot", "shutdown", "truncate", "dd ", "mkfs", "tee ", "chmod", "chown"] {
                XCTAssertFalse(script.contains(bad), "probe contains \(bad)")
            }
            // output redirects only go to /dev/null or stdout
            let redirects = script.components(separatedBy: ">").dropFirst().map { $0.trimmingCharacters(in: .whitespaces) }
            for r in redirects where !r.hasPrefix("/dev/null") && !r.hasPrefix("&1") && !r.hasPrefix("&2") && !r.hasPrefix("=") {
                XCTFail("unexpected redirect: >\(r.prefix(30))")
            }
        }
    }

    func testSQLIsReadOnly() {
        let s = Probe.script(sudo: false, databases: true).lowercased()
        for w in ["insert", "update ", "delete", "drop", "alter ", "truncate", "create table", "create index", "create database", "vacuum", "flushall", "flushdb", "config set"] {
            XCTAssertFalse(s.contains(w), "probe contains \(w)")
        }
        XCTAssertTrue(s.contains("statement_timeout"))
        XCTAssertTrue(Probe.script(sudo: false, databases: false).hasPrefix("SUDO=no\nDBS=0\n"))
    }

    func testStrictHostKeys() {
        let a = SSH.baseArgs(for: Server(host: "1.2.3.4", name: "x"))
        XCTAssertTrue(a.contains("StrictHostKeyChecking=yes"), "unknown server keys are never trusted automatically")
        XCTAssertFalse(a.joined(separator: " ").contains("accept-new"))
    }

    func testSafeDefaults() {
        // a fresh install changes nothing, never uses sudo and never queries databases
        let p = Prefs(defaults: UserDefaults(suiteName: "amsaber-test-\(UUID().uuidString)")!)
        XCTAssertTrue(p.readOnly)
        XCTAssertFalse(p.useSudo)
        XCTAssertFalse(p.databaseStats)
        XCTAssertTrue(p.manualServers.isEmpty)
    }

    func testNoDockerPermission() {
        let (snap, _) = Probe.parse("##access\nnone\n##ps\npermission denied\n##stats\n##end\n", previous: nil)
        XCTAssertEqual(snap.dockerError, "No permission to read Docker")
        XCTAssertTrue(snap.containers.isEmpty)
    }

    func testScriptParsesInSh() async {
        for script in [Probe.script(sudo: true, databases: true), Probe.diskScript(sudo: true)] {
            let r = await Shell.run("/bin/sh", ["-n"], stdin: script)
            XCTAssertEqual(r.status, 0, "sh -n failed: \(r.err)")
        }
    }
}

final class ToolContainerTests: XCTestCase {
    @MainActor func testBuilderAndProxyAreKnown() {
        XCTAssertEqual(Fleet.tool("buildx_buildkit_kamal-remote-ssh---root-203-0-113-70")?.name, "Kamal builder")
        XCTAssertEqual(Fleet.tool("buildx_buildkit_mybuilder0")?.name, "Docker builder")
        XCTAssertEqual(Fleet.tool("kamal-proxy")?.label, "proxy")
        XCTAssertNil(Fleet.tool("shop-web-abc"))
    }
}
