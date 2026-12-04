import Charts
import SwiftUI

/// Click a server: history charts with hover values, a live mode, and what's using the disk.
struct ServerDetail: View {
    var server: Server
    @Binding var shown: Bool
    @ObservedObject var fleet = Fleet.shared
    @ObservedObject var prefs = Prefs.shared
    @State private var range = 1.0          // hours
    @State private var live = false
    @State private var hover: Date?
    @State var disk: [Probe.DiskUse]? = nil
    @State private var checkingDisk = false
    @State private var liveSamples: [HostStatus.Sample] = []

    var body: some View {
        let st = fleet.status[server.host]
        let snap = st?.snapshot
        let since = Date().addingTimeInterval(-range * 3600)
        let samples = live ? liveSamples : (st?.history ?? []).filter { $0.at >= since }
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                Lamp(health: fleet.health(host: server.host), size: 11)
                Text(server.name).font(.system(size: 18, weight: .semibold))
                Text(server.host).font(Theme.mono).foregroundStyle(Theme.ink3).textSelection(.enabled)
                Spacer()
                Toggle("Live", isOn: $live).toggleStyle(.switch).controlSize(.small).help("Check this server every 3 seconds while this is open")
                if !live {
                    Picker("", selection: $range) { Text("1h").tag(1.0); Text("24h").tag(24.0); Text("7d").tag(168.0) }
                        .pickerStyle(.segmented).frame(width: 150)
                }
                SmallButton(title: "SSH", systemImage: "terminal") { Terminals.shared.ssh(server); shown = false }
                Button("Done") { shown = false }.keyboardShortcut(.defaultAction)
            }

            HStack(spacing: 16) {
                chart("CPU", samples.compactMap { s in s.cpu.map { (s.at, $0) } }, unit: "%", color: Theme.accent)
                chart("Memory", samples.compactMap { s in s.mem.map { (s.at, $0 * 100) } }, unit: "%", color: Theme.ok)
            }
            .frame(height: 170)

            HStack(alignment: .top, spacing: 16) {
                Panel {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Memory by container").font(Theme.label).foregroundStyle(Theme.ink3)
                        let top = (snap?.containers ?? []).filter(\.running).sorted { ($0.memBytes ?? 0) > ($1.memBytes ?? 0) }.prefix(8)
                        Chart(Array(top)) { c in
                            BarMark(x: .value("Memory", (c.memBytes ?? 0) / 1_048_576), y: .value("Container", label(c.name)))
                                .foregroundStyle(fleet.owned(c.name) ? Theme.accent : Theme.warn)
                                .annotation(position: .trailing) { Text(bytes(c.memBytes ?? 0)).font(.system(size: 10).monospacedDigit()).foregroundStyle(Theme.ink3) }
                        }
                        .chartXAxis(.hidden)
                        .chartYAxis { AxisMarks { AxisValueLabel().foregroundStyle(Theme.ink2) } }
                        .frame(height: CGFloat(max(1, top.count)) * 34)
                    }
                }
                Panel {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Disk").font(Theme.label).foregroundStyle(Theme.ink3)
                            Spacer()
                            if !prefs.readOnly { SmallButton(title: "Free space", systemImage: "sparkles") { shown = false; ActionCenter.shared.ask(ActionCenter.freeSpace(on: server)) } }
                        }
                        if let s = snap { BarGauge(label: "Used", fraction: s.diskUsedFraction, detail: s.diskTotal.map { "\(bytes(s.diskUsed ?? 0)) of \(bytes($0))" } ?? "–") }
                        if let disk {
                            ForEach(disk) { d in
                                HStack {
                                    Text(d.type).font(Theme.small)
                                    Spacer()
                                    Text(bytes(d.size)).font(.system(size: 12).monospacedDigit())
                                    Text(d.reclaimable > 0 ? "\(bytes(d.reclaimable)) free-able" : "").font(.system(size: 11).monospacedDigit()).foregroundStyle(Theme.ok)
                                        .frame(width: 110, alignment: .trailing)
                                }
                            }
                        } else if checkingDisk {
                            ProgressView().controlSize(.small)
                        } else {
                            SmallButton(title: "What's using it", systemImage: "magnifyingglass") {
                                checkingDisk = true
                                Task { disk = await fleet.diskUse(server); checkingDisk = false }
                            }
                            .help("Runs docker system df. Docker measures every volume, which can take a while on big ones.")
                        }
                    }
                }
                .frame(width: 360)
            }

            let deploys = fleet.activity.filter { $0.host == server.host && $0.kind == .deploy }.prefix(6)
            if !deploys.isEmpty {
                Panel(padding: 12) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Recent deploys").font(Theme.label).foregroundStyle(Theme.ink3)
                        ForEach(Array(deploys)) { ActivityRow(e: $0) }
                    }
                }
            }
        }
        .padding(20)
        .frame(width: 900)
        .background(Theme.bg)
        .foregroundStyle(Theme.ink)
        .task(id: live) {
            guard live else { return }
            liveSamples = Array((st?.history ?? []).suffix(20))
            while live && !Task.isCancelled {
                await fleet.poll(server)
                if let s = fleet.status[server.host]?.history.last { liveSamples.append(s); if liveSamples.count > 120 { liveSamples.removeFirst() } }
                try? await Task.sleep(nanoseconds: 3_000_000_000)
            }
        }
    }

    @ViewBuilder
    func chart(_ title: String, _ points: [(Date, Double)], unit: String, color: Color) -> some View {
        let shown = hover.flatMap { h in points.min { abs($0.0.timeIntervalSince(h)) < abs($1.0.timeIntervalSince(h)) } }
        Panel(padding: 12) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(title).font(Theme.label).foregroundStyle(Theme.ink3)
                    Spacer()
                    if let s = shown ?? points.last {
                        Text(String(format: "%.0f%@", s.1, unit)).font(.system(size: 13, weight: .semibold).monospacedDigit())
                        Text(s.0.formatted(date: .omitted, time: .shortened)).font(.system(size: 11).monospacedDigit()).foregroundStyle(Theme.ink3)
                    }
                }
                Chart {
                    ForEach(points, id: \.0) { p in
                        AreaMark(x: .value("Time", p.0), y: .value(title, p.1)).foregroundStyle(color.opacity(0.15))
                        LineMark(x: .value("Time", p.0), y: .value(title, p.1)).foregroundStyle(color).lineStyle(StrokeStyle(lineWidth: 1.6))
                    }
                    if let s = shown {
                        RuleMark(x: .value("Time", s.0)).foregroundStyle(Theme.ink3.opacity(0.6))
                        PointMark(x: .value("Time", s.0), y: .value(title, s.1)).foregroundStyle(color)
                    }
                }
                .chartYScale(domain: 0...100)
                .chartYAxis { AxisMarks(values: [0, 50, 100]) { AxisGridLine().foregroundStyle(Theme.line); AxisValueLabel().foregroundStyle(Theme.ink3) } }
                .chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) { AxisValueLabel().foregroundStyle(Theme.ink3) } }
                .chartOverlay { proxy in
                    GeometryReader { _ in
                        Rectangle().fill(.clear).contentShape(Rectangle())
                            .onContinuousHover { phase in
                                if case .active(let pt) = phase { hover = proxy.value(atX: pt.x, as: Date.self) } else { hover = nil }
                            }
                    }
                }
                if points.count < 2 { Text("Collecting data").font(Theme.small).foregroundStyle(Theme.ink3) }
            }
        }
    }

    func label(_ name: String) -> String {
        guard let app = fleet.app(owning: name) else { return Fleet.tool(name)?.name ?? (name.count > 24 ? String(name.prefix(22)) + "…" : name) }
        guard name.hasPrefix(app.service + "-") else {
            let c = fleet.status.values.lazy.compactMap { $0.snapshot?.containers.first { $0.name == name } }.first
            return "\(app.service) \(c.flatMap { app.role(of: $0) } ?? app.accessories.first { app.containerName(for: $0) == name }?.name ?? "")"
        }
        let rest = String(name.dropFirst(app.service.count + 1))
        let role = rest.split(separator: "-").first.map(String.init) ?? rest
        return "\(app.service) \(role)"
    }
}
