import AppKit
import SwiftUI

extension Notification.Name {
    static let showSetup = Notification.Name("amsaber.showSetup")
    static let showAddServer = Notification.Name("amsaber.showAddServer")
}

/// First run: look around, pick servers, connect. Nothing is contacted before the last step.
struct Onboarding: View {
    @ObservedObject var fleet = Fleet.shared
    @ObservedObject var prefs = Prefs.shared
    @Binding var shown: Bool

    enum Step { case looking, choose, review, connect }
    @State private var step = Step.looking
    @State private var watch = Set<String>()
    @State private var added: [Server] = []
    @State private var addingServer = false
    @State private var tests: [String: Fleet.ConnectionTest] = [:]
    @State private var testing = Set<String>()
    @State private var picked = false
    @State private var trusting: Server?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                SaberFace(mood: step == .connect && !failures.isEmpty ? .warn : .ok)
                    .frame(width: 56, height: 56).background(Circle().fill(Theme.panel2)).clipShape(Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 18, weight: .semibold))
                    Text(subtitle).font(Theme.small).foregroundStyle(Theme.ink3)
                }
            }
            .padding(20)
            Divider()
            Group {
                switch step {
                case .looking: looking
                case .choose: choose
                case .review: ScrollView { WhatItRuns(server: selected.first).padding(20) }
                case .connect: connect
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            Divider()
            footer.padding(16)
        }
        .frame(width: 640, height: 560)
        .background(Theme.bg)
        .sheet(item: $trusting) { s in
            TrustKeyView(server: s, shown: Binding(get: { trusting != nil }, set: { if !$0 { trusting = nil } })) {
                Task { testing.insert(s.host); tests[s.host] = await fleet.test(s); testing.remove(s.host) }
            }
        }
        .sheet(isPresented: $addingServer) {
            AddServerView(shown: $addingServer) { s in
                added.removeAll { $0.host == s.host }
                added.append(s)
                watch.insert(s.host)
            }
        }
        .task { if !fleet.discovering { await fleet.discover() } }
        .onChange(of: fleet.report.finished) { _, done in if done { pickDefaults() } }
        .onAppear { if fleet.report.finished { pickDefaults() } }
        .onChange(of: fleet.discovering) { _, busy in
            if !busy, ProcessInfo.processInfo.environment["AMSABER_SETUP"] == "choose" { step = .choose }
        }
    }

    var title: String {
        switch step {
        case .looking: return fleet.report.finished ? "Found" : "Looking around"
        case .choose: return "Servers to watch"
        case .review: return "Before connecting"
        case .connect: return testing.isEmpty ? (failures.isEmpty ? "All connected" : "Some need a fix") : "Connecting"
        }
    }
    var subtitle: String {
        switch step {
        case .looking: return "Nothing is contacted yet"
        case .choose: return "\(watch.count) selected"
        case .review: return "Read-only. Nothing is installed or saved on your servers."
        case .connect: return "Read-only checks over SSH"
        }
    }

    // MARK: Step 1

    var looking: some View {
        let r = fleet.report
        let done = r.finished && !fleet.discovering
        return VStack(alignment: .leading, spacing: 14) {
            row(done, "SSH config", done ? count(r.sshConfig, "server") : nil, detail: "~/.ssh/config")
            HStack {
                row(done, "Kamal projects", done ? count(r.kamalApps, "app") : nil, detail: prefs.scanRoots.joined(separator: ", "))
                Button("Change…") { pickFolder() }.controlSize(.small)
            }
            HStack {
                if prefs.awsEnabled {
                    row(done, "AWS", done ? (r.aws.map { count($0, "machine") } ?? "Not set up") : nil, detail: "aws CLI, profile \(prefs.awsProfile)")
                } else {
                    row(true, "AWS", "Off", detail: "")
                }
                Toggle("", isOn: Binding(get: { prefs.awsEnabled }, set: { prefs.awsEnabled = $0; Task { await fleet.discover() } }))
                    .toggleStyle(.switch).controlSize(.small).labelsHidden()
            }
            row(done, "Connected before", done ? count(r.suggestions.count, "server") : nil, detail: "~/.ssh/known_hosts")
            Spacer()
            Text("Servers come from these places, or add one by hand next.").font(Theme.small).foregroundStyle(Theme.ink3)
        }
        .padding(20)
    }

    func row(_ done: Bool, _ title: String, _ value: String?, detail: String) -> some View {
        HStack(spacing: 10) {
            Group {
                if done { Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.ok) } else { ProgressView().controlSize(.small) }
            }.frame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 13, weight: .medium))
                if !detail.isEmpty { Text(detail).font(Theme.mono).foregroundStyle(Theme.ink3).lineLimit(1) }
            }
            Spacer()
            if let value { Text(value).font(Theme.small).foregroundStyle(Theme.ink2) }
        }
    }

    // MARK: Step 2

    var all: [Server] {
        var seen = Set<String>()
        return (fleet.candidates + added + fleet.report.suggestions).filter { seen.insert($0.host).inserted }
    }

    var choose: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                if all.isEmpty {
                    Text("No servers found").font(Theme.body).foregroundStyle(Theme.ink2).padding(.vertical, 20)
                }
                ForEach(all) { s in
                    Toggle(isOn: Binding(get: { watch.contains(s.host) }, set: { if $0 { watch.insert(s.host) } else { watch.remove(s.host) } })) {
                        HStack(spacing: 8) {
                            Text(s.name).font(.system(size: 13, weight: .medium)).lineLimit(1)
                            if s.name != s.host { Text(s.host).font(Theme.mono).foregroundStyle(Theme.ink3).lineLimit(1) }
                            Spacer()
                            Text(sourceLabel(s)).font(Theme.small).foregroundStyle(Theme.ink3).lineLimit(1)
                            TextField("User", text: userBinding(s), prompt: Text(NSUserName()))
                                .textFieldStyle(.roundedBorder).font(Theme.mono).frame(width: 96)
                                .help("SSH user. Leave empty to use your SSH config.")
                        }
                    }
                    .toggleStyle(.checkbox)
                    .padding(.vertical, 4)
                    Divider()
                }
                Button { addingServer = true } label: { Label("Add a server", systemImage: "plus") }
                    .buttonStyle(.link).padding(.top, 6)
            }
            .padding(20)
        }
    }

    func userBinding(_ s: Server) -> Binding<String> {
        Binding(get: { prefs.sshUsers[s.host] ?? s.user ?? "" },
                set: { prefs.sshUsers[s.host] = $0.trimmingCharacters(in: .whitespaces) })
    }

    func sourceLabel(_ s: Server) -> String {
        if added.contains(where: { $0.host == s.host }) { return "Added" }
        return s.sources.sorted().map { src in
            if src == "ssh config" { return "SSH config" }
            if src == "known_hosts" { return "Connected before" }
            if src == "aws" { return "AWS" }
            if src == "added" { return "Added" }
            if src.hasPrefix("kamal:") { return "Kamal: " + src.dropFirst(6) }
            return src
        }.joined(separator: ", ")
    }

    func pickDefaults() {
        guard !picked else { return }
        picked = true
        // everything found is watched unless hidden before; known_hosts entries only if picked
        watch = Set(fleet.candidates.map(\.host)).subtracting(prefs.hiddenHosts)
    }

    // MARK: Step 3

    var selected: [Server] {
        all.filter { watch.contains($0.host) }.map { s in
            fleet.withUser(added.first { $0.host == s.host } ?? s)
        }
    }
    var failures: [String] { tests.filter { !$0.value.ok }.map(\.key) }

    var connect: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(selected) { s in
                    HStack(alignment: .top, spacing: 10) {
                        Group {
                            if testing.contains(s.host) { ProgressView().controlSize(.small) }
                            else if let t = tests[s.host] {
                                Image(systemName: t.ok ? (t.docker == Optional.none ? "exclamationmark.circle.fill" : "checkmark.circle.fill") : "xmark.circle.fill")
                                    .foregroundStyle(t.ok ? (t.docker == Optional.none ? Theme.warn : Theme.ok) : Theme.critical)
                            }
                        }.frame(width: 18)
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(s.name).font(.system(size: 13, weight: .medium))
                                Text("\(s.user.map { "\($0)@" } ?? "")\(s.host)\(s.port.map { ":\($0)" } ?? "")").font(Theme.mono).foregroundStyle(Theme.ink3)
                            }
                            if let t = tests[s.host] {
                                Text(t.message).font(Theme.small).foregroundStyle(t.ok ? Theme.ink2 : Theme.critical)
                                if t.unknownHostKey { Button("Check key…") { trusting = s }.controlSize(.small) }
                                if t.keyRejected { Text("Wrong user or key. Go back to change the user, or add your key:").font(Theme.small).foregroundStyle(Theme.ink3) }
                                if t.keyRejected { copyRow("ssh-copy-id \(s.port.map { "-p \($0) " } ?? "")\(s.user.map { "\($0)@" } ?? "")\(s.host)") }
                                if t.ok && t.docker == Optional.none { Text("Server stats only. For containers, add this user to the docker group.").font(Theme.small).foregroundStyle(Theme.ink3).fixedSize(horizontal: false, vertical: true) }
                            }
                        }
                        Spacer()
                    }
                    Divider()
                }
            }
            .padding(20)
        }
        .task { await runTests() }
    }

    func copyRow(_ cmd: String) -> some View {
        HStack(spacing: 6) {
            Text(cmd).font(Theme.mono).textSelection(.enabled)
            Button("Copy") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(cmd, forType: .string) }.controlSize(.small)
        }
    }

    func runTests() async {
        let list = selected
        testing = Set(list.map(\.host))
        await withTaskGroup(of: (String, Fleet.ConnectionTest).self) { g in
            for s in list { g.addTask { (s.host, await Fleet.shared.test(s)) } }
            for await (h, t) in g { tests[h] = t; testing.remove(h) }
        }
    }

    // MARK: Footer

    var footer: some View {
        HStack {
            if step == .looking {
                Button("Skip") { Task { await fleet.finishSetup(watch: Set(fleet.candidates.map(\.host)).subtracting(prefs.hiddenHosts), add: []) }; shown = false }
            } else {
                Button("Back") { step = step == .connect ? .review : step == .review ? .choose : .looking }
            }
            Spacer()
            switch step {
            case .looking:
                Button("Next") { step = .choose }.keyboardShortcut(.defaultAction).disabled(!fleet.report.finished || fleet.discovering)
            case .choose:
                Button("Next") { step = .review }.keyboardShortcut(.defaultAction).disabled(watch.isEmpty)
            case .review:
                Button("Connect") { tests = [:]; step = .connect }.keyboardShortcut(.defaultAction)
            case .connect:
                if !failures.isEmpty && testing.isEmpty { Button("Try again") { Task { await runTests() } } }
                Button("Done") { finish() }.keyboardShortcut(.defaultAction).disabled(!testing.isEmpty)
            }
        }
    }

    func finish() {
        // picked known_hosts entries and hand-added servers are remembered as added servers
        let keep = added + fleet.report.suggestions.filter { watch.contains($0.host) && !added.map(\.host).contains($0.host) }
            .map { var s = $0; s.sources = ["added"]; return s }
        Task { await fleet.finishSetup(watch: watch, add: keep) }
        shown = false
    }

    func pickFolder() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false; p.allowsMultipleSelection = true
        p.prompt = "Use"
        if p.runModal() == .OK {
            prefs.scanRoots = p.urls.map { $0.path.replacingOccurrences(of: NSHomeDirectory(), with: "~") }
            picked = false
            Task { await fleet.discover() }
        }
    }

    func count(_ n: Int, _ noun: String) -> String { n == 0 ? "None" : "\(n) \(noun)\(n == 1 ? "" : "s")" }
}

/// Add a server by address, with a connection test.
struct AddServerView: View {
    @Binding var shown: Bool
    var onAdd: (Server) -> Void
    @State private var host = ""
    @State private var name = ""
    @State private var user = ""
    @State private var port = ""
    @State private var key = ""
    @State private var result: Fleet.ConnectionTest?
    @State private var testing = false
    @State private var trusting = false

    var server: Server {
        let h = host.trimmingCharacters(in: .whitespaces)
        let n = name.trimmingCharacters(in: .whitespaces)
        return Server(host: h, name: n.isEmpty ? h : n, user: user.isEmpty ? nil : user,
                      identityFile: key.isEmpty ? nil : key, port: Int(port), sources: ["added"])
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Add a server").font(.system(size: 16, weight: .semibold))
            Form {
                TextField("Address", text: $host, prompt: Text("1.2.3.4 or host name"))
                TextField("Name", text: $name, prompt: Text("Optional"))
                TextField("User", text: $user, prompt: Text(NSUserName()))
                TextField("Port", text: $port, prompt: Text("22"))
                Picker("Key", selection: $key) {
                    Text("Default").tag("")
                    ForEach(AddServerView.keys(), id: \.self) { Text(($0 as NSString).lastPathComponent).tag($0) }
                }
            }
            .formStyle(.grouped)
            if let r = result {
                HStack {
                    Label(r.message, systemImage: r.ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                        .font(Theme.small).foregroundStyle(r.ok ? Theme.ok : Theme.critical)
                    if r.unknownHostKey { Button("Check key…") { trusting = true }.controlSize(.small) }
                }
            }
            HStack {
                Button("Cancel") { shown = false }.keyboardShortcut(.cancelAction)
                Spacer()
                Button(testing ? "Testing…" : "Test") {
                    testing = true
                    Task { result = await Fleet.shared.test(server); testing = false }
                }
                .disabled(host.isEmpty || testing)
                Button("Add") { onAdd(server); shown = false }.keyboardShortcut(.defaultAction).disabled(host.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 420)
        .sheet(isPresented: $trusting) {
            TrustKeyView(server: server, shown: $trusting) { Task { testing = true; result = await Fleet.shared.test(server); testing = false } }
        }
    }

    /// Private keys in ~/.ssh: files that have a matching .pub next to them.
    static func keys() -> [String] {
        let dir = SSHConfig.sshDir
        let files = (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []
        return files.filter { files.contains($0 + ".pub") }.sorted().map { "~/.ssh/\($0)" }
    }
}

/// Shows a new server's key fingerprint; adds it to known_hosts only when confirmed.
struct TrustKeyView: View {
    var server: Server
    @Binding var shown: Bool
    var onTrusted: () -> Void
    @State private var scan: HostKeys.Scan?
    @State private var loading = true
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Trust \(server.name)?").font(.system(size: 16, weight: .semibold))
            Text("\(server.host)\(server.port.map { ":\($0)" } ?? "")").font(Theme.mono).foregroundStyle(Theme.ink3)
            if loading {
                ProgressView().controlSize(.small)
            } else if let scan {
                Text("Key fingerprints").font(Theme.label).foregroundStyle(Theme.ink3)
                ForEach(scan.fingerprints, id: \.self) { Text($0).font(Theme.mono).textSelection(.enabled) }
                Text("Check they match the server's own (ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub).")
                    .font(Theme.small).foregroundStyle(Theme.ink3).fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Couldn't read the server's key").font(Theme.small).foregroundStyle(Theme.critical)
            }
            if let error { Text(error).font(Theme.small).foregroundStyle(Theme.critical) }
            HStack {
                Button("Cancel") { shown = false }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Trust") {
                    guard let scan else { return }
                    do { try HostKeys.trust(scan); shown = false; onTrusted() } catch { self.error = error.localizedDescription }
                }
                .keyboardShortcut(.defaultAction).disabled(scan == nil)
            }
        }
        .padding(20)
        .frame(width: 520)
        .task { scan = await HostKeys.scan(server); loading = false }
    }
}
