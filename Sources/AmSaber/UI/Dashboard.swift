import AppKit
import SwiftUI

/// The one-glance view: status line, what needs attention, apps, servers, money.
struct Dashboard: View {
    @ObservedObject var fleet = Fleet.shared
    @ObservedObject var settings = Prefs.shared
    var snapshot = false      // rendering to an image: no live terminals, no buttons that need a window

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            scroller { main.padding(16) }
            scroller {
                VStack(alignment: .leading, spacing: 18) {
                    ActivityPanel()
                    if settings.awsEnabled { BillingPanel() }
                }
                .padding(.vertical, 16).padding(.trailing, 16)
            }
            .frame(width: 320)
        }
        .background(Theme.bg)
        .foregroundStyle(Theme.ink)
    }

    var main: some View {
        VStack(alignment: .leading, spacing: 18) {
            StatusLine()
            let findings = fleet.allFindings
            if !findings.isEmpty { Attention(findings: findings) }
            if fleet.servers.isEmpty && !fleet.discovering && settings.onboarded && !snapshot { EmptyFleet() }
            SectionTitle(text: "Apps", trailing: "\(fleet.apps.count)")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 12)], spacing: 12) {
                ForEach(fleet.apps) { AppCard(app: $0) }
            }
            SectionTitle(text: "Servers", trailing: "\(fleet.servers.count)")
            VStack(spacing: 12) {
                ForEach(fleet.servers) { ServerRow(server: $0) }
            }
        }
    }

    // Offscreen rendering can't draw scroll views, so snapshots lay out flat
    @ViewBuilder func scroller<C: View>(@ViewBuilder _ c: () -> C) -> some View {
        if snapshot { VStack(spacing: 0) { c(); Spacer(minLength: 0) } } else { ScrollView { c() } }
    }
}

struct StatusLine: View {
    @ObservedObject var fleet = Fleet.shared
    var body: some View {
        let overall = fleet.overall
        let n = fleet.allFindings.filter { $0.health >= .warn }.count
        let containers = fleet.status.values.compactMap(\.snapshot).flatMap(\.containers)
        HStack(spacing: 18) {
            HStack(spacing: 14) {
                LiveSaber(mood: overall) { Task { await fleet.refreshNow() } }
                Bubble { SaberSays(overall: overall, issues: n) }
            }
            stat("\(fleet.apps.count)", "apps")
            stat("\(fleet.servers.count)", "servers")
            stat("\(containers.filter(\.running).count)/\(containers.count)", "containers up")
            if Prefs.shared.awsEnabled { stat(money(fleet.billing.monthToDate, fleet.billing.currency), "AWS, this month") }
            Spacer()
            Text(fleet.refreshing ? "Refreshing" : "Updated \(ago(fleet.lastRefresh))").font(Theme.small).foregroundStyle(Theme.ink3)
        }
    }
    func stat(_ v: String, _ l: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Text(v).font(.system(size: 15, weight: .semibold).monospacedDigit())
            Text(l).font(Theme.small).foregroundStyle(Theme.ink3)
        }
    }
}

/// What Am Saber says: one line, the most important thing.
struct SaberSays: View {
    var overall: Health
    var issues: Int
    @ObservedObject var fleet = Fleet.shared
    var body: some View {
        let top = fleet.allFindings.first
        VStack(alignment: .leading, spacing: 2) {
            if fleet.discovering && fleet.lastRefresh == nil {
                Text("Looking for servers").font(.system(size: 13, weight: .semibold))
            } else if !Prefs.shared.onboarded {
                Text("Setting up").font(.system(size: 13, weight: .semibold))
            } else if fleet.servers.isEmpty {
                Text("No servers yet").font(.system(size: 13, weight: .semibold))
            } else if fleet.lastRefresh == nil {
                Text("Checking the servers").font(.system(size: 13, weight: .semibold))
            } else if overall == .ok || top == nil {
                Text("All good").font(.system(size: 13, weight: .semibold))
                Text("كله تمام").font(.system(size: 12)).foregroundStyle(Theme.ink3)
            } else if let top {
                Text(top.subject.count > 34 ? String(top.subject.prefix(32)) + "…" : top.subject).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Text(top.message + (issues > 1 ? ", and \(issues - 1) more" : "")).font(.system(size: 12)).foregroundStyle(Theme.color(top.health)).lineLimit(1)
            }
        }
        .frame(maxWidth: 360, alignment: .leading)
    }
}

struct Attention: View {
    var findings: [Finding]
    @ObservedObject var fleet = Fleet.shared

    func action(for fix: Finding.Fix) -> (String, String, Fleet.ServerAction)? {
        switch fix {
        case .freeSpace(let host):
            guard let s = fleet.servers.first(where: { $0.host == host }) else { return nil }
            return ("Free space", "sparkles", ActionCenter.freeSpace(on: s))
        }
    }
    var body: some View {
        Panel(padding: 12) {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(findings.prefix(8)) { f in
                    HStack(spacing: 10) {
                        Lamp(health: f.health)
                        Text(f.subject).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
                        Text(f.message).font(.system(size: 12.5)).foregroundStyle(Theme.ink2).lineLimit(2)
                        Spacer(minLength: 0)
                        if let fix = f.fix, !Prefs.shared.readOnly, let a = action(for: fix) {
                            SmallButton(title: a.0, systemImage: a.1) { ActionCenter.shared.ask(a.2) }
                        }
                    }
                }
                if findings.count > 8 { Text("and \(findings.count - 8) more").font(Theme.small).foregroundStyle(Theme.ink3) }
            }
        }
    }
}

// MARK: Apps

struct AppCard: View {
    var app: AppDeployment
    @ObservedObject var fleet = Fleet.shared

    var body: some View {
        let containers = app.hosts.flatMap { h in (fleet.status[h]?.snapshot?.containers ?? []).filter { app.owns(container: $0.name) }.map { (h, $0) } }
        let running = containers.filter { $0.1.running }
        let mem = running.compactMap { $0.1.memBytes }.reduce(0, +)
        let cpu = running.compactMap { $0.1.cpuPercent }.reduce(0, +)
        let dbs = app.hosts.flatMap { h in (fleet.status[h]?.snapshot?.databases ?? []).filter { app.owns(container: $0.container) } }
        Panel(padding: 12) {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 8) {
                    Lamp(health: fleet.health(app: app), size: 10)
                    Text(app.service).font(Theme.title).lineLimit(1)
                    Spacer()
                    Text(app.projectPath.isEmpty ? app.source.rawValue : URL(fileURLWithPath: app.projectPath).lastPathComponent).font(Theme.mono).foregroundStyle(Theme.ink3).lineLimit(1)
                }
                ForEach(app.proxyHosts, id: \.self) { d in
                    HStack(spacing: 6) {
                        let s = fleet.sites[d]
                        Lamp(health: s == nil ? .unknown : (s!.ok ? .ok : .critical), size: 6)
                        Button { NSWorkspace.shared.open(URL(string: "https://\(d)")!) } label: { Text(d).font(Theme.small).foregroundStyle(Theme.accent) }.buttonStyle(.plain).help("Open https://\(d)")
                        Spacer()
                        if case .cdn(let name)? = s?.dns { Text(name).font(Theme.small).foregroundStyle(Theme.ink3) }
                        if case .elsewhere? = s?.dns { Text("DNS elsewhere").font(Theme.small).foregroundStyle(Theme.warn) }
                        if let s { Text(s.ok ? "\(s.code ?? 0), \(s.ms ?? 0) ms" : (s.dns == .noRecord ? "no DNS" : s.code.map { "\($0)" } ?? "down")).font(Theme.mono).foregroundStyle(s.ok ? Theme.ink3 : Theme.critical) }
                    }
                }
                if app.hosts.isEmpty {
                    Text("No server address. Add it in Settings.").font(Theme.small).foregroundStyle(Theme.warn)
                }
                HStack(spacing: 14) {
                    metric("\(running.count)", "running")
                    metric(String(format: "%.1f%%", cpu), "CPU")
                    metric(mem > 0 ? bytes(mem) : "–", "memory")
                }
                if !app.roles.isEmpty || !app.accessories.isEmpty {
                    FlowRow {
                        ForEach(app.roles.keys.sorted(), id: \.self) { role in
                            let up = running.contains { app.role(of: $0.1) == role }
                            Pill(text: role, health: fleet.status[app.roles[role]?.first ?? ""]?.snapshot == nil ? .unknown : (up ? .ok : .critical))
                        }
                        ForEach(app.accessories, id: \.name) { a in
                            let c = containers.first { $0.1.name == app.containerName(for: a) && (a.host == nil || $0.0 == a.host) }
                            let db = dbs.first { $0.container == app.containerName(for: a) }
                            Pill(text: a.name + (db?.sizeBytes.map { " " + bytes($0) } ?? ""),
                                 health: c == nil ? (fleet.status[a.host ?? ""]?.snapshot == nil ? .unknown : .critical) : (c!.1.running ? .ok : .critical),
                                 icon: a.kind == .postgres || a.kind == .mysql || a.kind == .sqlite ? "cylinder" : a.kind == .redis ? "bolt" : nil)
                        }
                    }
                }
                HStack(spacing: 6) {
                    Image(systemName: "server.rack").font(.system(size: 10)).foregroundStyle(Theme.ink3)
                    Text(app.hosts.map { fleet.status[$0]?.server.name ?? $0 }.joined(separator: ", ").ifEmpty("no server")).font(Theme.small).foregroundStyle(Theme.ink3).lineLimit(1)
                }
            }
        }
    }

    func metric(_ v: String, _ l: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(v).font(.system(size: 13, weight: .semibold).monospacedDigit())
            Text(l).font(.system(size: 10.5)).foregroundStyle(Theme.ink3)
        }
    }
}

struct Pill: View {
    var text: String
    var health: Health
    var icon: String? = nil
    var body: some View {
        HStack(spacing: 5) {
            Lamp(health: health, size: 6)
            if let icon { Image(systemName: icon).font(.system(size: 9)).foregroundStyle(Theme.ink3) }
            Text(text).font(.system(size: 11)).lineLimit(1)
        }
        .padding(.horizontal, 7).padding(.vertical, 3)
        .background(Capsule().fill(Theme.panel2))
    }
}

/// Wrapping row of small views.
struct FlowRow: Layout {
    var spacing: CGFloat = 6
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let w = proposal.width ?? 300
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x + sz.width > w, x > 0 { x = 0; y += rowH + spacing; rowH = 0 }
            x += sz.width + spacing; rowH = max(rowH, sz.height)
        }
        return CGSize(width: w, height: y + rowH)
    }
    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = b.minX, y = b.minY, rowH: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x + sz.width > b.maxX, x > b.minX { x = b.minX; y += rowH + spacing; rowH = 0 }
            s.place(at: CGPoint(x: x, y: y), proposal: .unspecified)
            x += sz.width + spacing; rowH = max(rowH, sz.height)
        }
    }
}

// MARK: Servers

struct ServerRow: View {
    var server: Server
    @ObservedObject var fleet = Fleet.shared
    @ObservedObject var terms = Terminals.shared
    @State private var showStopped = false
    @State private var trustKey = false
    @State private var detail = false
    @State private var editingUser = false
    @State private var userText = ""
    @ObservedObject var prefs = Prefs.shared
    /// Hosts whose card is open, kept across launches
    @AppStorage("expandedServers") private var expandedRaw = ""

    var expanded: Bool { expandedRaw.split(separator: ",").contains { $0 == server.host } }

    func toggle() {
        var open = Set(expandedRaw.split(separator: ",").map(String.init))
        if open.contains(server.host) { open.remove(server.host) } else { open.insert(server.host) }
        withAnimation(.snappy(duration: 0.25)) { expandedRaw = open.sorted().joined(separator: ",") }
    }

    var body: some View {
        let st = fleet.status[server.host]
        let snap = st?.snapshot
        Panel(padding: 12) {
            VStack(alignment: .leading, spacing: 10) {
                header(snap)
                if st?.reachable == false {
                    HStack(spacing: 8) {
                        Text(st?.error ?? "Unreachable").font(Theme.small).foregroundStyle(Theme.critical)
                        if st?.error?.hasPrefix("Unknown host key") == true { SmallButton(title: "Check key", systemImage: "key") { trustKey = true } }
                    }
                    .sheet(isPresented: $trustKey) { TrustKeyView(server: server, shown: $trustKey) { Task { await Fleet.shared.poll(server) } } }
                } else if let snap {
                    HStack(spacing: 14) {
                        BarGauge(label: "CPU", fraction: snap.cpuPercent.map { $0 / 100 }, detail: pct(snap.cpuPercent.map { $0 / 100 }))
                        BarGauge(label: "Memory", fraction: snap.memUsedFraction, detail: pct(snap.memUsedFraction))
                        BarGauge(label: "Disk", fraction: snap.diskUsedFraction, detail: pct(snap.diskUsedFraction))
                    }
                    if expanded {
                        more(st, snap).transition(.opacity.combined(with: .move(edge: .top)))
                    }
                } else {
                    Text("Connecting").font(Theme.small).foregroundStyle(Theme.ink3)
                }
            }
        }
        .sheet(isPresented: $detail) { ServerDetail(server: server, shown: $detail) }
        .alert("SSH user for \(server.name)", isPresented: $editingUser) {
            TextField("User", text: $userText, prompt: Text(NSUserName()))
            Button("Save") { let u = userText; Task { await Fleet.shared.setUser(u, for: server.host) } }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Leave empty to use your SSH config.") }
    }

    func header(_ snap: HostSnapshot?) -> some View {
        HStack(spacing: 8) {
            Lamp(health: fleet.health(host: server.host), size: 9)
            Text(server.name).font(.system(size: 14, weight: .semibold)).lineLimit(1)
            Text(server.host).font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.ink3).lineLimit(1)
            Spacer(minLength: 8)
            if let up = snap?.uptimeSeconds { Text("up \(duration(up))").font(.system(size: 11.5)).foregroundStyle(Theme.ink3).lineLimit(1) }
            SmallButton(title: "SSH", systemImage: "terminal") { terms.ssh(server) }
            Menu {
                Button("Details") { detail = true }
                Button("Copy address") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(server.host, forType: .string) }
                Button("SSH user…") { userText = server.user ?? ""; editingUser = true }
                Button("Copy ssh command") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString("ssh \(server.port.map { "-p \($0) " } ?? "")\(server.user.map { "\($0)@" } ?? "")\(server.host)", forType: .string) }
                Divider()
                Button("Stop watching") { Task { await Fleet.shared.removeServer(server.host) } }
                if !prefs.readOnly {
                    Divider()
                    Button("Free space…") { ActionCenter.shared.ask(ActionCenter.freeSpace(on: server)) }
                }
            } label: { Image(systemName: "ellipsis") }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 22)
            Button(action: toggle) {
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
                    .rotationEffect(.degrees(expanded ? 90 : 0))
                    .frame(width: 20, height: 20).contentShape(Rectangle())
            }
            .buttonStyle(.plain).foregroundStyle(Theme.ink3)
            .help(expanded ? "Show less" : "Show containers and more")
            .accessibilityLabel(expanded ? "Show less" : "Show more")
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: toggle)
    }

    @ViewBuilder func more(_ st: HostStatus?, _ snap: HostSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            let about = [snap.os,
                         server.provider == .unknown ? nil : (server.provider == .lightsail ? "Lightsail" : "EC2"),
                         server.region, server.plan,
                         snap.cores.map { "\($0) core\($0 == 1 ? "" : "s")" },
                         snap.load1.map { String(format: "load %.2f", $0) }].compactMap { $0 }
            HStack(alignment: .bottom, spacing: 14) {
                Sparkline(values: (st?.history.suffix(120) ?? []).compactMap(\.cpu), color: Theme.fill((snap.cpuPercent ?? 0) / 100))
                    .frame(height: 26).frame(maxWidth: .infinity)
                Text(snap.memTotal.map { "\(bytes($0 - (snap.memAvailable ?? 0))) / \(bytes($0))" } ?? "–")
                    .font(Theme.mono).foregroundStyle(Theme.ink2).frame(maxWidth: .infinity, alignment: .leading)
                Text(snap.diskTotal.map { "\(bytes(snap.diskUsed ?? 0)) / \(bytes($0))" } ?? "–")
                    .font(Theme.mono).foregroundStyle(Theme.ink2).frame(maxWidth: .infinity, alignment: .leading)
            }
            if !about.isEmpty { Text(about.joined(separator: ", ")).font(Theme.small).foregroundStyle(Theme.ink3).lineLimit(1) }
            ContainerTable(server: server, containers: snap.containers, databases: snap.databases, showStopped: $showStopped)
            if let e = snap.dockerError { Text(e).font(Theme.small).foregroundStyle(Theme.ink3) }
            Button { detail = true } label: { Text("Charts and disk use").font(Theme.small) }
                .buttonStyle(.plain).foregroundStyle(Theme.accent)
        }
    }

    func pct(_ f: Double?) -> String { f.map { String(format: "%.0f%%", $0 * 100) } ?? "–" }
}

struct ContainerTable: View {
    var server: Server
    var containers: [ContainerState]
    var databases: [DatabaseState]
    @Binding var showStopped: Bool
    @ObservedObject var fleet = Fleet.shared
    @ObservedObject var terms = Terminals.shared

    var body: some View {
        let running = containers.filter(\.running).sorted { ($0.memBytes ?? 0) > ($1.memBytes ?? 0) }
        let stopped = containers.filter { !$0.running }
        VStack(spacing: 0) {
            ForEach(running) { row($0) }
            if !stopped.isEmpty {
                Button { showStopped.toggle() } label: {
                    HStack {
                        Image(systemName: showStopped ? "chevron.down" : "chevron.right").font(.system(size: 9))
                        Text("\(stopped.count) stopped").font(Theme.small)
                        Spacer()
                    }.foregroundStyle(Theme.ink3).padding(.top, 6)
                }.buttonStyle(.plain)
                if showStopped { ForEach(stopped) { row($0) } }
            }
        }
    }

    @ViewBuilder func row(_ c: ContainerState) -> some View {
        let app = fleet.app(owning: c.name)
        let db = databases.first { $0.container == c.name }
        HStack(spacing: 10) {
            Lamp(health: c.running ? (c.restarting ? .warn : .ok) : (c.exitedWithError ? .unknown : .unknown), size: 7)
            VStack(alignment: .leading, spacing: 1) {
                Text(display(c.name, app: app)).font(.system(size: 12, weight: .medium)).lineLimit(1)
                Text(c.status + (db.map { d in ", " + [d.sizeBytes.map { bytes($0) }, d.connections.map { "\($0) connection\($0 == 1 ? "" : "s")" }].compactMap { $0 }.joined(separator: ", ") } ?? ""))
                    .font(.system(size: 10.5)).foregroundStyle(Theme.ink3).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            let tool = app == nil ? Fleet.tool(c.name) : nil
            Text(app?.service ?? tool?.label ?? "unassigned").font(.system(size: 10.5)).foregroundStyle(app == nil && tool == nil ? Theme.warn : Theme.ink3)
                .frame(width: 90, alignment: .leading)
            Text(c.cpuPercent.map { String(format: "%.1f%%", $0) } ?? "").font(Theme.mono).foregroundStyle(Theme.ink2).frame(width: 52, alignment: .trailing)
            Text(c.memBytes.map { bytes($0) } ?? "").font(Theme.mono).foregroundStyle(Theme.ink2).frame(width: 70, alignment: .trailing)
            HStack(spacing: 4) {
                if c.running {
                    iconButton("text.alignleft", "Follow logs") { terms.logs(c.name, on: server) }
                    iconButton("chevron.left.forwardslash.chevron.right", "Open a shell in this container") { terms.shell(c.name, on: server) }
                } else {
                    iconButton("text.alignleft", "Last logs") { terms.logs(c.name, on: server) }
                }
            }.frame(width: 52, alignment: .trailing)
        }
        .padding(.vertical, 5)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.line).frame(height: 1) }
        .opacity(c.running ? 1 : 0.55)
        .contentShape(Rectangle())
        .contextMenu {
            Button("Logs") { terms.logs(c.name, on: server) }
            if c.running { Button("Shell") { terms.shell(c.name, on: server) } }
            Button("Copy name") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(c.name, forType: .string) }
            if !Prefs.shared.readOnly {
                Divider()
                if c.running {
                    Button("Restart…") { ActionCenter.shared.ask(ActionCenter.restart(c.name, on: server)) }
                    Button("Stop…") { ActionCenter.shared.ask(ActionCenter.stop(c.name, on: server)) }
                } else {
                    Button("Start…") { ActionCenter.shared.ask(ActionCenter.start(c.name, on: server)) }
                    Button("Remove…") { ActionCenter.shared.ask(ActionCenter.remove(c.name, on: server)) }
                }
            }
        }
    }

    func iconButton(_ name: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: name).font(.system(size: 11)).frame(width: 22, height: 20) }
            .buttonStyle(.plain).foregroundStyle(Theme.ink2).help(help)
            .background(RoundedRectangle(cornerRadius: 5).fill(Theme.panel2))
    }

    /// "shop-web-a4c227439864…" -> "shop web a4c2274"
    func display(_ name: String, app: AppDeployment?) -> String {
        if app == nil, let t = Fleet.tool(name) { return t.name }
        guard let app, name.hasPrefix(app.service + "-") else { return name.count > 40 ? String(name.prefix(38)) + "…" : name }
        var rest = String(name.dropFirst(app.service.count + 1))
        if let dash = rest.lastIndex(of: "-"), rest[rest.index(after: dash)...].count >= 20 {
            let version = rest[rest.index(after: dash)...].prefix(7)
            rest = "\(rest[..<dash]) \(version)"
        }
        return rest.replacingOccurrences(of: "_replaced_", with: " replaced ")
    }
}

/// Shown when nothing is being watched.
struct EmptyFleet: View {
    var body: some View {
        Panel(padding: 20) {
            HStack(spacing: 14) {
                Image(systemName: "server.rack").font(.system(size: 22)).foregroundStyle(Theme.ink3)
                VStack(alignment: .leading, spacing: 3) {
                    Text("No servers").font(Theme.title)
                    Text("Add one by address, or run setup again.").font(Theme.small).foregroundStyle(Theme.ink3)
                }
                Spacer()
                SmallButton(title: "Add server", systemImage: "plus") { NotificationCenter.default.post(name: .showAddServer, object: nil) }
                SmallButton(title: "Setup", systemImage: "wand.and.stars") { NotificationCenter.default.post(name: .showSetup, object: nil) }
            }
        }
    }
}

extension String { func ifEmpty(_ s: String) -> String { isEmpty ? s : self } }
