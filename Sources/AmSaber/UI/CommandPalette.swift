import AppKit
import SwiftUI

/// ⌘K: type a few letters of a server, app or container and press Return.
struct CommandPalette: View {
    @Binding var shown: Bool
    @ObservedObject var fleet = Fleet.shared
    @State private var query = ""
    @State private var index = 0
    @FocusState private var focused: Bool

    struct Action: Identifiable { let id = UUID(); var title: String; var detail: String; var icon: String; var run: () -> Void }

    var actions: [Action] {
        var a: [Action] = []
        let t = Terminals.shared
        for s in fleet.servers {
            a.append(.init(title: "SSH to \(s.name)", detail: s.host, icon: "terminal") { t.ssh(s) })
        }
        for (host, st) in fleet.status {
            guard let server = fleet.servers.first(where: { $0.host == host }) else { continue }
            for c in st.snapshot?.containers ?? [] where c.running {
                a.append(.init(title: "Logs: \(c.name)", detail: server.name, icon: "text.alignleft") { t.logs(c.name, on: server) })
                a.append(.init(title: "Shell in \(c.name)", detail: server.name, icon: "chevron.left.forwardslash.chevron.right") { t.shell(c.name, on: server) })
                if !Prefs.shared.readOnly {
                    a.append(.init(title: "Restart \(c.name)", detail: server.name, icon: "arrow.clockwise.circle") { ActionCenter.shared.ask(ActionCenter.restart(c.name, on: server)) })
                }
            }
        }
        for app in fleet.apps {
            for d in app.proxyHosts {
                a.append(.init(title: "Open \(d)", detail: app.service, icon: "safari") { NSWorkspace.shared.open(URL(string: "https://\(d)")!) })
            }
            if !app.projectPath.isEmpty {
                a.append(.init(title: "Reveal \(app.service) in Finder", detail: app.projectPath, icon: "folder") {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: app.projectPath)])
                })
            }
        }
        a.append(.init(title: "Refresh", detail: "", icon: "arrow.clockwise") { Task { await Fleet.shared.refreshNow() } })
        if !Prefs.shared.readOnly {
            for s in fleet.servers { a.append(.init(title: "Free space on \(s.name)", detail: s.host, icon: "sparkles") { ActionCenter.shared.ask(ActionCenter.freeSpace(on: s)) }) }
        }
        a.append(.init(title: "Refresh AWS costs", detail: "", icon: "dollarsign.circle") { Task { await Fleet.shared.refreshBilling() } })
        return a
    }

    var filtered: [Action] {
        let q = query.lowercased().split(separator: " ").map(String.init)
        guard !q.isEmpty else { return Array(actions.prefix(12)) }
        return actions.filter { a in
            let hay = (a.title + " " + a.detail).lowercased()
            return q.allSatisfy { hay.contains($0) }
        }.prefix(12).map { $0 }
    }

    var body: some View {
        let list = filtered
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(Theme.ink3)
                TextField("Search servers, apps, containers", text: $query)
                    .textFieldStyle(.plain).font(.system(size: 16)).focused($focused)
                    .onSubmit { run(list) }
                    .onChange(of: query) { _, _ in index = 0 }
            }
            .padding(14)
            Divider().overlay(Theme.line)
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(Array(list.enumerated()), id: \.element.id) { i, a in
                        HStack(spacing: 10) {
                            Image(systemName: a.icon).frame(width: 18).foregroundStyle(Theme.ink2)
                            Text(a.title).font(.system(size: 13)).lineLimit(1)
                            Spacer()
                            Text(a.detail).font(Theme.small).foregroundStyle(Theme.ink3).lineLimit(1)
                        }
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .background(RoundedRectangle(cornerRadius: 7).fill(i == index ? Theme.panel2 : .clear))
                        .contentShape(Rectangle())
                        .onTapGesture { index = i; run(list) }
                    }
                    if list.isEmpty { Text("No matches").font(Theme.small).foregroundStyle(Theme.ink3).padding(16) }
                }
                .padding(6)
            }
            .frame(maxHeight: 360)
        }
        .frame(width: 620)
        .background(Theme.panel)
        .foregroundStyle(Theme.ink)
        .onAppear { focused = true; query = "" }
        .onKeyPress(.downArrow) { index = min(index + 1, max(0, list.count - 1)); return .handled }
        .onKeyPress(.upArrow) { index = max(0, index - 1); return .handled }
        .onKeyPress(.escape) { shown = false; return .handled }
    }

    func run(_ list: [Action]) {
        guard list.indices.contains(index) else { return }
        list[index].run()
        shown = false
    }
}
