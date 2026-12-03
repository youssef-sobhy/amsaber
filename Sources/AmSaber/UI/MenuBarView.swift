import AppKit
import SwiftUI

/// The menu bar lamp: worst state across everything, and a compact list.
struct MenuBarLabel: View {
    @ObservedObject var fleet = Fleet.shared
    @Environment(\.openWindow) private var openWindow
    @State private var dim = false
    var body: some View {
        let h = fleet.overall
        let loading = !fleet.firstCheckDone
        // blinks until the first check is in
        Image(nsImage: SaberFace.image(mood: h, size: 19, dim: loading && dim))
            .accessibilityLabel(loading ? "Am Saber: checking" : "Am Saber: \(Lamp(health: h).label)")
            .task(id: loading) {
                while loading && !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 550_000_000)
                    dim.toggle()
                }
                dim = false
            }
            .onReceive(NotificationCenter.default.publisher(for: .openMainWindow)) { _ in openWindow(id: "main") }
    }
}

struct MenuBarPanel: View {
    @ObservedObject var fleet = Fleet.shared
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                LiveSaber(mood: fleet.overall, size: 40) { Task { await fleet.refreshNow() } }
                Bubble { SaberSays(overall: fleet.overall, issues: fleet.allFindings.filter { $0.health >= .warn }.count) }
                Spacer()
                Text(money(fleet.billing.monthToDate, fleet.billing.currency)).font(.system(size: 12, weight: .semibold).monospacedDigit())
                    .help("AWS this month")
            }
            VStack(alignment: .leading, spacing: 6) {
                ForEach(fleet.apps) { a in
                    HStack(spacing: 8) {
                        Lamp(health: fleet.health(app: a), size: 8)
                        Text(a.service).font(.system(size: 12.5, weight: .medium))
                        Spacer()
                        Text(a.proxyHosts.first ?? "").font(.system(size: 11)).foregroundStyle(Theme.ink3).lineLimit(1)
                    }
                }
            }
            Divider().overlay(Theme.line)
            VStack(alignment: .leading, spacing: 6) {
                ForEach(fleet.servers) { s in
                    let snap = fleet.status[s.host]?.snapshot
                    HStack(spacing: 8) {
                        Lamp(health: fleet.health(host: s.host), size: 8)
                        Text(s.name).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
                        Spacer()
                        if let snap {
                            Text([snap.cpuPercent.map { String(format: "CPU %.0f%%", $0) }, snap.memUsedFraction.map { "mem \(pct($0))" }, snap.diskUsedFraction.map { "disk \(pct($0))" }].compactMap { $0 }.joined(separator: "  "))
                                .font(.system(size: 11).monospacedDigit()).foregroundStyle(Theme.ink2)
                        }
                        Button { Terminals.shared.ssh(s); open() } label: { Image(systemName: "terminal") }
                            .buttonStyle(.plain).foregroundStyle(Theme.ink2).help("SSH to \(s.name)")
                    }
                }
            }
            let f = fleet.allFindings.filter { $0.health >= .warn }
            if !f.isEmpty {
                Divider().overlay(Theme.line)
                ForEach(f.prefix(4)) { x in
                    HStack(alignment: .top, spacing: 8) {
                        Lamp(health: x.health, size: 7).padding(.top, 4)
                        Text("\(x.subject): \(x.message)").font(.system(size: 11.5)).foregroundStyle(Theme.ink2).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            Divider().overlay(Theme.line)
            HStack {
                Button("Open Am Saber") { open() }.keyboardShortcut("o")
                Button("Refresh") { Task { await fleet.refreshNow() } }
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }.keyboardShortcut("q")
            }
            .font(.system(size: 12))
        }
        .padding(14)
        .frame(width: 380)
        .background(Theme.bg)
        .foregroundStyle(Theme.ink)
    }

    func open() {
        openWindow(id: "main")
        NSApp.activate(ignoringOtherApps: true)
    }
}
