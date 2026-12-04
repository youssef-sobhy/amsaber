import AppKit
import SwiftUI

/// Every write action goes through here: shown with its exact command, confirmed, then run.
@MainActor
final class ActionCenter: ObservableObject {
    static let shared = ActionCenter()
    @Published var pending: Fleet.ServerAction?
    @Published var running = false
    @Published var result: Shell.Result?
    @Published var estimate: String?

    func ask(_ a: Fleet.ServerAction) {
        guard !Prefs.shared.readOnly else { return }
        result = nil; running = false; estimate = nil
        pending = a
        if a.command.contains("prune") {
            Task {
                let use = await Fleet.shared.diskUse(a.server)
                let r = use.filter { $0.type.lowercased().contains("build") || $0.type.lowercased().contains("image") }.map(\.reclaimable).reduce(0, +)
                estimate = r > 0 ? "Up to \(bytes(r)) can be freed" : nil
            }
        }
    }

    func confirm() {
        guard let a = pending else { return }
        running = true
        Task {
            result = await Fleet.shared.run(a)
            running = false
        }
    }

    // Common actions
    static func restart(_ c: String, on s: Server) -> Fleet.ServerAction {
        .init(title: "Restart \(c)", command: "docker restart \(c)", server: s, destructive: false)
    }
    static func stop(_ c: String, on s: Server) -> Fleet.ServerAction {
        .init(title: "Stop \(c)", command: "docker stop \(c)", server: s, destructive: true)
    }
    static func start(_ c: String, on s: Server) -> Fleet.ServerAction {
        .init(title: "Start \(c)", command: "docker start \(c)", server: s, destructive: false)
    }
    static func remove(_ c: String, on s: Server) -> Fleet.ServerAction {
        .init(title: "Remove \(c)", command: "docker rm \(c)", server: s, destructive: true,
              note: "Removes this stopped container. If it's an old app version, you can no longer roll back to it.")
    }
    static func freeSpace(on s: Server) -> Fleet.ServerAction {
        .init(title: "Free space on \(s.name)", command: "docker builder prune -af && docker image prune -f", server: s, destructive: true,
              note: "Removes the build cache and untagged images. Running containers and rollback versions are kept.")
    }
}

struct ActionSheet: View {
    @ObservedObject var center = ActionCenter.shared
    var body: some View {
        if let a = center.pending {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    SaberFace(mood: center.result.map { $0.status == 0 ? .ok : .critical } ?? (a.destructive ? .warn : .ok))
                        .frame(width: 44, height: 44).background(Circle().fill(Theme.panel2)).clipShape(Circle())
                    VStack(alignment: .leading, spacing: 2) {
                        Text(a.title).font(.system(size: 15, weight: .semibold)).lineLimit(2)
                        Text("on \(a.server.name) (\(a.server.host))").font(Theme.small).foregroundStyle(Theme.ink3)
                    }
                }
                Text(a.command).font(.system(size: 12, design: .monospaced)).textSelection(.enabled)
                    .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Theme.panel2))
                if let n = a.note { Text(n).font(Theme.small).foregroundStyle(Theme.ink2).fixedSize(horizontal: false, vertical: true) }
                if let e = center.estimate { Text(e).font(.system(size: 12.5, weight: .medium)).foregroundStyle(Theme.ok) }
                if let r = center.result {
                    let text = (r.out + r.err).trimmingCharacters(in: .whitespacesAndNewlines)
                    HStack(spacing: 6) {
                        Lamp(health: r.status == 0 ? .ok : .critical)
                        Text(r.status == 0 ? "Done" : "Failed").font(.system(size: 13, weight: .semibold))
                    }
                    if !text.isEmpty {
                        ScrollView { Text(text).font(.system(size: 11, design: .monospaced)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                            .frame(maxHeight: 160).padding(8).background(RoundedRectangle(cornerRadius: 8).fill(Theme.panel2))
                    }
                }
                HStack {
                    Spacer()
                    if center.result == nil {
                        Button("Cancel") { center.pending = nil }.keyboardShortcut(.cancelAction)
                        Button { center.confirm() } label: {
                            if center.running { ProgressView().controlSize(.small).frame(width: 60) } else { Text("Run") .frame(width: 60) }
                        }
                        .keyboardShortcut(.defaultAction)
                        .tint(a.destructive ? Theme.critical : Theme.accent)
                        .disabled(center.running)
                    } else {
                        Button("Close") { center.pending = nil }.keyboardShortcut(.defaultAction)
                    }
                }
            }
            .padding(20)
            .frame(width: 480)
            .background(Theme.bg)
            .foregroundStyle(Theme.ink)
        }
    }
}
