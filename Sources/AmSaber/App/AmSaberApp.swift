import AppKit
import SwiftUI

@main
struct AmSaberApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @ObservedObject var fleet = Fleet.shared
    @ObservedObject var prefs = Prefs.shared

    var body: some Scene {
        Window("Am Saber", id: "main") {
            MainWindow()
                .frame(minWidth: 980, minHeight: 620)
                .preferredColorScheme(prefs.appearance.scheme)
        }
        .defaultSize(width: 1380, height: 880)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") { Updates.shared.check() }
                    .disabled(Updates.shared.controller == nil)
            }
            CommandGroup(after: .newItem) {
                Button("Command Palette…") { NotificationCenter.default.post(name: .showPalette, object: nil) }
                    .keyboardShortcut("k", modifiers: .command)
                Button("Refresh") { Task { await Fleet.shared.refreshNow() } }
                    .keyboardShortcut("r", modifiers: .command)
                Button("Show Terminals") { Terminals.shared.drawerOpen.toggle() }
                    .keyboardShortcut("`", modifiers: .command)
            }
        }

        MenuBarExtra {
            MenuBarPanel().preferredColorScheme(prefs.appearance.scheme)
        } label: {
            MenuBarLabel()
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView().preferredColorScheme(prefs.appearance.scheme)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ n: Notification) {
        if CommandLine.arguments.contains("--light") { NSApp.appearance = NSAppearance(named: .aqua) }
        else if CommandLine.arguments.contains("--dark") { NSApp.appearance = NSAppearance(named: .darkAqua) }
        else { Prefs.shared.appearance.apply() }
        if let i = CommandLine.arguments.firstIndex(of: "--snapshot"), CommandLine.arguments.count > i + 1 {
            Snapshot.run(to: CommandLine.arguments[i + 1])
            return
        }
        Hotkey.shared.update()
        _ = Updates.shared
        Task { @MainActor in
            Fleet.shared.start()
            // Development hook: open a terminal tab to the first server once inventory loads
            if ProcessInfo.processInfo.environment["AMSABER_OPEN_SSH"] != nil {
                try? await Task.sleep(nanoseconds: 6_000_000_000)
                if let s = Fleet.shared.servers.first { Terminals.shared.ssh(s) }
                // AMSABER_OPEN_SSH=exit types `exit` a few seconds later (checks that the tab closes)
                if ProcessInfo.processInfo.environment["AMSABER_OPEN_SSH"] == "exit" {
                    try? await Task.sleep(nanoseconds: 5_000_000_000)
                    Terminals.shared.typeInSelected("exit\n")
                }
            }
            // Development hook: open setup (AMSABER_SETUP=1, or =choose to go to the second step)
            if ProcessInfo.processInfo.environment["AMSABER_SETUP"] != nil {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                NotificationCenter.default.post(name: .showSetup, object: nil)
            }
            // Development hook: save an image of the main window, or its sheet (no screen-recording permission needed)
            if let path = ProcessInfo.processInfo.environment["AMSABER_CAPTURE"] {
                let after = Double(ProcessInfo.processInfo.environment["AMSABER_CAPTURE_AFTER"] ?? "") ?? 9
                try? await Task.sleep(nanoseconds: UInt64(after * 1_000_000_000))
                if let main = NSApp.windows.first(where: { $0.title == "Am Saber" }), let w = Optional(main.attachedSheet ?? main), let v = w.contentView?.superview ?? w.contentView,
                   let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
                    v.cacheDisplay(in: v.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
                }
            }
        }
    }
    // Closing the window keeps AmSaber watching from the menu bar
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

extension Notification.Name { static let showPalette = Notification.Name("amsaber.showPalette") }

struct MainWindow: View {
    @ObservedObject var fleet = Fleet.shared
    @ObservedObject var terms = Terminals.shared
    @ObservedObject var actions = ActionCenter.shared
    @ObservedObject var prefs = Prefs.shared
    @State private var palette = false
    @State private var setup = false
    @State private var addServer = false

    var body: some View {
        VSplitView {
            ZStack {
                if prefs.onboarded && !fleet.booted {
                    BootView().transition(.opacity.combined(with: .scale(scale: 1.03)))
                } else {
                    Dashboard().transition(.opacity.combined(with: .scale(scale: 0.98)))
                }
            }
            .frame(minHeight: 260)
            if terms.drawerOpen && !terms.sessions.isEmpty {
                TerminalDrawer().frame(minHeight: 180, idealHeight: 320)
            }
        }
        .background(Theme.bg)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if !terms.sessions.isEmpty {
                    Button { terms.drawerOpen.toggle() } label: { Label("\(terms.sessions.count) terminal\(terms.sessions.count == 1 ? "" : "s")", systemImage: "terminal") }
                        .help("Show or hide terminals (⌘`)")
                }
                Button { addServer = true } label: { Label("Add server", systemImage: "plus") }.help("Add a server")
                Button { palette = true } label: { Label("Command palette", systemImage: "command") }.help("Command palette (⌘K)")
                Button { Task { await Fleet.shared.refreshNow() } } label: { Label("Refresh", systemImage: "arrow.clockwise") }.help("Refresh (⌘R)")
                SettingsLink { Label("Settings", systemImage: "gearshape") }
            }
        }
        .sheet(isPresented: $palette) { CommandPalette(shown: $palette) }
        .sheet(item: $actions.pending) { _ in ActionSheet() }
        .sheet(isPresented: $setup) { Onboarding(shown: $setup).interactiveDismissDisabled() }
        .sheet(isPresented: $addServer) { AddServerView(shown: $addServer) { s in Task { await Fleet.shared.addServer(s) } } }
        .onReceive(NotificationCenter.default.publisher(for: .showPalette)) { _ in palette = true }
        .onReceive(NotificationCenter.default.publisher(for: .showSetup)) { _ in setup = true }
        .onReceive(NotificationCenter.default.publisher(for: .showAddServer)) { _ in addServer = true }
        .onAppear { if !prefs.onboarded { setup = true } }
    }
}

/// `AmSaber --snapshot out.png`: gathers live data once and renders the dashboard to an image.
@MainActor
enum Snapshot {
    static func run(to path: String) {
        Task { @MainActor in
            let fleet = Fleet.shared
            await fleet.discover()
            await fleet.pollAll()
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            await fleet.pollAll()   // second pass gives CPU deltas
            let dark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            NSAppearance.current = NSApp.effectiveAppearance
            let content: AnyView
            if CommandLine.arguments.contains("--detail"), let s = fleet.servers.first {
                let disk = await fleet.diskUse(s)
                content = AnyView(ServerDetail(server: s, shown: .constant(true), disk: disk).environment(\.colorScheme, dark ? .dark : .light))
            } else if CommandLine.arguments.contains("--faces") {
                content = AnyView(HStack(spacing: 24) {
                    ForEach([Health.ok, .warn, .critical, .unknown], id: \.self) { m in
                        VStack { SaberFace(mood: m).frame(width: 160, height: 160).background(Circle().fill(Theme.panel2)).clipShape(Circle()); Text(Lamp(health: m).label) }
                    }
                }.padding(24).background(Theme.bg).environment(\.colorScheme, dark ? .dark : .light))
            } else {
                content = AnyView(Dashboard(snapshot: true).frame(width: 1380).fixedSize(horizontal: false, vertical: true).environment(\.colorScheme, dark ? .dark : .light))
            }
            let r = ImageRenderer(content: content)
            r.scale = 2
            if let img = r.nsImage, let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
               let png = rep.representation(using: .png, properties: [:]) {
                try? png.write(to: URL(fileURLWithPath: path))
                print("wrote \(path)")
            } else { print("render failed") }
            NSApp.terminate(nil)
        }
    }
}
