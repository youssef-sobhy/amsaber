import AppKit
import SwiftUI

struct SettingsView: View {
    @ObservedObject var s = Prefs.shared
    @ObservedObject var fleet = Fleet.shared
    @State private var rootsText = ""
    @State private var showRuns = false
    @ObservedObject private var updates = Updates.shared
    @State private var regionsText = ""
    @State private var credits = ""
    @State private var copied = false
    @State private var confirmChanges = false
    @State private var confirmSudo = false

    var body: some View {
        TabView {
            Form {
                Section("Projects") {
                    TextField("Folders", text: $rootsText, prompt: Text("~/code, ~/work"))
                        .onSubmit { s.scanRoots = split(rootsText) }
                    Text("Scanned for Kamal config/deploy.yml files.").font(.caption).foregroundStyle(.secondary)
                }
                let needHosts = fleet.apps.filter { $0.hosts.isEmpty || !$0.unresolved.isEmpty && s.hostOverrides[$0.service] != nil }
                if !needHosts.isEmpty {
                    Section("Missing server addresses") {
                        ForEach(needHosts) { app in
                            TextField(app.service, text: Binding(
                                get: { s.hostOverrides[app.service] ?? "" },
                                set: { s.hostOverrides[app.service] = $0.trimmingCharacters(in: .whitespaces) }),
                                prompt: Text(app.unresolved.first ?? "IP or host name"))
                        }
                        Text("These configs read the server from an environment variable.").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Section("Appearance") {
                    Picker("Theme", selection: $s.appearance) {
                        ForEach(Prefs.Appearance.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
                Section("Updates") {
                    Toggle("Check for updates automatically", isOn: Binding(get: { updates.automatic }, set: { updates.automatic = $0 }))
                        .disabled(updates.controller == nil)
                    HStack {
                        Text("Version \(updates.version)").foregroundStyle(.secondary)
                        Spacer()
                        Button("Check now") { updates.check() }.disabled(!updates.canCheck)
                    }
                }
                Section("Checks") {
                    Picker("Refresh every", selection: $s.pollSeconds) {
                        Text("15 seconds").tag(15.0); Text("30 seconds").tag(30.0); Text("1 minute").tag(60.0); Text("5 minutes").tag(300.0)
                    }
                    Toggle("Notifications", isOn: $s.notify)
                    Toggle(isOn: Binding(get: { !s.readOnly }, set: { allow in if allow { confirmChanges = true } else { s.readOnly = true } })) {
                        Text("Allow changes")
                        Text("Restart, stop, remove, free space").font(.caption).foregroundStyle(.secondary)
                    }
                    .alert("Allow changes?", isPresented: $confirmChanges) {
                        Button("Allow", role: .destructive) { s.readOnly = false }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text("Restart, stop, remove and free space become available on every server. Each one still asks before it runs.")
                    }
                    Toggle("⌥Space opens search from anywhere", isOn: $s.hotkey)
                }
                Section("On servers") {
                    Toggle(isOn: Binding(get: { s.useSudo }, set: { on in if on { confirmSudo = true } else { s.useSudo = false } })) {
                        Text("Use sudo for Docker")
                        Text("Only if your user isn't in the docker group").font(.caption).foregroundStyle(.secondary)
                    }
                    .alert("Use sudo?", isPresented: $confirmSudo) {
                        Button("Use sudo") { s.useSudo = true }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text("Docker reads run as root through sudo -n. Each one is logged in the server's auth log.")
                    }
                    Toggle(isOn: $s.databaseStats) {
                        Text("Database stats")
                        Text("Size and connections from Postgres and Redis containers, every 10 minutes").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .formStyle(.grouped)
            .tabItem { Label("General", systemImage: "gearshape") }

            Form {
                Section("Added") {
                    if s.manualServers.isEmpty { Text("None").foregroundStyle(.secondary) }
                    ForEach(s.manualServers) { m in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(m.name)
                                Text("\(m.user.map { "\($0)@" } ?? "")\(m.host)\(m.port.map { ":\($0)" } ?? "")").font(.caption.monospaced()).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Remove") { Task { await fleet.removeServer(m.host) } }
                        }
                    }
                    Button("Add server…") { NotificationCenter.default.post(name: .showAddServer, object: nil) }
                }
                Section("Not watched") {
                    if s.hiddenHosts.isEmpty { Text("None").foregroundStyle(.secondary) }
                    ForEach(s.hiddenHosts, id: \.self) { h in
                        HStack {
                            Text(fleet.candidates.first { $0.host == h }?.name ?? h)
                            Text(h).font(.caption.monospaced()).foregroundStyle(.secondary)
                            Spacer()
                            Button("Watch") { Task { await fleet.unhide(h) } }
                        }
                    }
                }
                Section {
                    Button("What Am Saber runs…") { showRuns = true }
                    Button("Run setup again") { NotificationCenter.default.post(name: .showSetup, object: nil) }
                }
            }
            .formStyle(.grouped)
            .tabItem { Label("Servers", systemImage: "server.rack") }

            Form {
                Section("AWS") {
                    Toggle("Enabled", isOn: $s.awsEnabled)
                    TextField("Profile", text: $s.awsProfile, prompt: Text("amsaber"))
                    TextField("Regions", text: $regionsText, prompt: Text("eu-central-1, us-east-1"))
                        .onSubmit { s.awsRegions = split(regionsText) }
                }
                Section("Credits") {
                    TextField("Total credits (USD)", text: $credits, prompt: Text("1000"))
                        .onSubmit { s.creditsGranted = Double(credits.filter { "0123456789.".contains($0) }) }
                    DatePicker("Since", selection: Binding(get: { s.creditsSince ?? Date() }, set: { s.creditsSince = $0 }), displayedComponents: .date)
                    Text("AWS has no API for the balance, so it's calculated from credits applied since this date.").font(.caption).foregroundStyle(.secondary)
                }
                Section("Read-only IAM policy") {
                    Text("Attach this to a dedicated user or role and set its profile above.")
                        .font(.caption).foregroundStyle(.secondary)
                    Text(AWS.readOnlyPolicy).font(.system(size: 11, design: .monospaced)).textSelection(.enabled)
                    Button(copied ? "Copied" : "Copy policy") {
                        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(AWS.readOnlyPolicy, forType: .string); copied = true
                    }
                }
            }
            .formStyle(.grouped)
            .tabItem { Label("AWS", systemImage: "cloud") }
        }
        .frame(width: 560, height: 520)
        .sheet(isPresented: $showRuns) { WhatItRunsSheet(shown: $showRuns) }
        .onAppear {
            rootsText = s.scanRoots.joined(separator: ", ")
            regionsText = s.awsRegions.joined(separator: ", ")
            credits = s.creditsGranted.map { String(format: "%g", $0) } ?? ""
        }
        .onDisappear {
            s.scanRoots = split(rootsText); s.awsRegions = split(regionsText)
            s.creditsGranted = Double(credits.filter { "0123456789.".contains($0) })
            Task { await fleet.refreshNow() }
        }
    }

    func split(_ t: String) -> [String] { t.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }
}
