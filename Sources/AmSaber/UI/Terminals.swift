import AppKit
import SwiftTerm
import SwiftUI

/// Terminal tabs. Each tab is an ssh process in a SwiftTerm view; views are kept
/// alive while their tab exists so switching tabs never drops a session.
@MainActor
final class Terminals: ObservableObject {
    static let shared = Terminals()

    struct Session: Identifiable, Hashable {
        let id = UUID()
        var title: String
        var subtitle: String
        var args: [String]
    }

    @Published var sessions: [Session] = []
    @Published var selected: UUID?
    @Published var drawerOpen = false
    private var views: [UUID: LocalProcessTerminalView] = [:]
    private var delegates: [UUID: Delegate] = [:]

    func ssh(_ server: Server) {
        open(Session(title: server.name, subtitle: "ssh \(server.user.map { "\($0)@" } ?? "")\(server.host)", args: SSH.interactiveArgs(server)))
    }

    func logs(_ container: String, on server: Server) {
        open(Session(title: "logs " + short(container), subtitle: server.name,
                     args: SSH.interactiveArgs(server, command: "docker logs -f --tail 300 \(container) 2>&1 || sudo docker logs -f --tail 300 \(container)")))
    }

    func shell(_ container: String, on server: Server) {
        open(Session(title: "sh " + short(container), subtitle: server.name,
                     args: SSH.interactiveArgs(server, command: "docker exec -it \(container) sh -c 'command -v bash >/dev/null && exec bash || exec sh'")))
    }

    func open(_ s: Session) {
        sessions.append(s)
        selected = s.id
        drawerOpen = true
    }

    func typeInSelected(_ text: String) {
        guard let id = selected, let v = views[id] else { return }
        v.send(txt: text)
    }

    func close(_ id: UUID) {
        if let v = views[id], v.process?.running == true { v.terminate() }
        views[id] = nil
        delegates[id] = nil
        sessions.removeAll { $0.id == id }
        if selected == id { selected = sessions.last?.id }
        if sessions.isEmpty { drawerOpen = false }
    }

    func view(for s: Session) -> LocalProcessTerminalView {
        if let v = views[s.id] { return v }
        let v = LocalProcessTerminalView(frame: NSRect(x: 0, y: 0, width: 800, height: 300))
        v.font = NSFont.monospacedSystemFont(ofSize: 12.5, weight: .regular)
        style(v)
        let d = Delegate { [weak self] code in self?.ended(s.id, code: code) }
        delegates[s.id] = d
        v.processDelegate = d
        var env = Terminal.getEnvironmentVariables(termName: "xterm-256color")
        env.append("LANG=en_US.UTF-8")
        v.startProcess(executable: "/usr/bin/ssh", args: s.args, environment: env, execName: "ssh")
        views[s.id] = v
        return v
    }

    static var isDark: Bool {
        (NSApp?.effectiveAppearance ?? NSAppearance(named: .aqua)!).bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }
    static var background: NSColor { isDark ? NSColor(srgbRed: 0.067, green: 0.075, blue: 0.09, alpha: 1) : NSColor(srgbRed: 0.985, green: 0.985, blue: 0.99, alpha: 1) }

    private func style(_ v: LocalProcessTerminalView) {
        let dark = Terminals.isDark
        v.nativeBackgroundColor = Terminals.background
        v.nativeForegroundColor = dark ? NSColor(srgbRed: 0.9, green: 0.92, blue: 0.95, alpha: 1) : NSColor(srgbRed: 0.09, green: 0.1, blue: 0.12, alpha: 1)
        v.caretColor = dark ? NSColor(srgbRed: 1, green: 0.69, blue: 0.125, alpha: 1) : NSColor(srgbRed: 0.18, green: 0.44, blue: 0.92, alpha: 1)
        v.needsDisplay = true
    }

    func applyColors() { views.values.forEach(style); objectWillChange.send() }

    /// `exit` or Ctrl-D closes the tab. ssh's own failures (exit 255: can't connect,
    /// key rejected) keep it open so the error stays readable.
    private func ended(_ id: UUID, code: Int32?) {
        if code == 255 {
            if let i = sessions.firstIndex(where: { $0.id == id }), !sessions[i].title.hasSuffix(" (failed)") { sessions[i].title += " (failed)" }
        } else {
            close(id)
        }
    }

    private func short(_ name: String) -> String {
        // "shop-web-a4c2274…" -> "shop-web"
        let parts = name.split(separator: "-")
        if let last = parts.last, last.count >= 20 { return parts.dropLast().joined(separator: "-") }
        return name
    }

    final class Delegate: NSObject, LocalProcessTerminalViewDelegate {
        let ended: (Int32?) -> Void
        init(ended: @escaping (Int32?) -> Void) { self.ended = ended }
        func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) {}
        func setTerminalTitle(source: LocalProcessTerminalView, title: String) {}
        func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
        func processTerminated(source: TerminalView, exitCode: Int32?) { DispatchQueue.main.async { self.ended(exitCode) } }
    }
}

struct TerminalHost: NSViewRepresentable {
    let view: LocalProcessTerminalView
    func makeNSView(context: Context) -> NSView {
        let c = NSView()
        attach(c)
        return c
    }
    func updateNSView(_ c: NSView, context: Context) {
        if view.superview !== c { c.subviews.forEach { $0.removeFromSuperview() }; attach(c) }
        DispatchQueue.main.async { view.window?.makeFirstResponder(view) }
    }
    private func attach(_ c: NSView) {
        view.removeFromSuperview()
        view.translatesAutoresizingMaskIntoConstraints = false
        c.addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: c.leadingAnchor, constant: 8),
            view.trailingAnchor.constraint(equalTo: c.trailingAnchor, constant: -8),
            view.topAnchor.constraint(equalTo: c.topAnchor, constant: 6),
            view.bottomAnchor.constraint(equalTo: c.bottomAnchor, constant: -6),
        ])
    }
}

struct TerminalDrawer: View {
    @ObservedObject var terms = Terminals.shared
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 2) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 2) {
                        ForEach(terms.sessions) { s in
                            let on = terms.selected == s.id
                            HStack(spacing: 6) {
                                Image(systemName: "terminal").font(.system(size: 10))
                                VStack(alignment: .leading, spacing: 0) {
                                    Text(s.title).font(.system(size: 11.5, weight: .semibold)).lineLimit(1)
                                    Text(s.subtitle).font(.system(size: 10)).foregroundStyle(Theme.ink3).lineLimit(1)
                                }
                                Button { terms.close(s.id) } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)) }
                                    .buttonStyle(.plain).foregroundStyle(Theme.ink3).help("Close")
                            }
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background(RoundedRectangle(cornerRadius: 7).fill(on ? Theme.panel2 : .clear))
                            .foregroundStyle(on ? Theme.ink : Theme.ink2)
                            .contentShape(Rectangle())
                            .onTapGesture { terms.selected = s.id }
                        }
                    }
                }
                Spacer()
                Button { terms.drawerOpen = false } label: { Image(systemName: "chevron.down") }
                    .buttonStyle(.plain).foregroundStyle(Theme.ink2).help("Hide terminals")
                    .padding(.trailing, 6)
            }
            .padding(6)
            .background(Theme.panel)
            Divider().overlay(Theme.line)
            ZStack {
                Color(nsColor: Terminals.background)
                ForEach(terms.sessions) { s in
                    if terms.selected == s.id { TerminalHost(view: terms.view(for: s)) }
                }
            }
        }
    }
}
