import AppKit
import SwiftUI

/// Exactly what Am Saber runs on a server: the ssh command, what the script reads,
/// what stays off, and the full script as sent. Shown in setup and in Settings.
struct WhatItRuns: View {
    @ObservedObject var prefs = Prefs.shared
    var server: Server?
    var initiallyOpen = false
    @State private var showScript = false
    @State private var copied = false

    var sample: Server { server ?? Server(host: "203.0.113.10", name: "box-1", user: "deploy") }
    var command: String {
        (["ssh"] + SSH.baseArgs(for: sample) + [sample.host, "sh", "-s"]).map { $0.contains(" ") ? "'\($0)'" : $0 }.joined(separator: " ")
    }
    var script: String { Probe.script(sudo: prefs.useSudo, databases: prefs.databaseStats) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                label("How it connects")
                Text(command).font(Theme.mono).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 10).padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Theme.panel))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.line))
                note("Your own SSH keys. One connection per server, reused for 10 minutes. Unknown host keys are never trusted.")
            }
            VStack(alignment: .leading, spacing: 0) {
                label("Every \(Int(prefs.pollSeconds)) seconds it reads").padding(.bottom, 6)
                readRow("System", "/etc/os-release   nproc   /proc/uptime\n/proc/loadavg   /proc/stat   /proc/meminfo")
                readRow("Disk", "df -kP /")
                readRow("Docker", "docker ps -a   docker stats --no-stream")
                readRow("Routes", "kamal-proxy list   /etc/dokploy/traefik/dynamic/*.yml", extra: "if present")
                readRow("When asked", "docker system df", extra: "on Charts and disk use", last: true)
            }
            VStack(alignment: .leading, spacing: 4) {
                label("Off until you turn it on in Settings").padding(.bottom, 2)
                offRow("sudo for Docker", on: prefs.useSudo)
                offRow("Database size and connections", on: prefs.databaseStats)
                offRow("Restart, stop and free space", on: !prefs.readOnly)
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Button { withAnimation(.snappy(duration: 0.2)) { showScript.toggle() } } label: {
                        Label(showScript ? "Hide the script" : "Show the full script", systemImage: "chevron.right")
                            .labelStyle(DisclosureLabel(open: showScript))
                    }
                    .buttonStyle(.plain).foregroundStyle(Theme.accent).font(.system(size: 12.5))
                    Spacer()
                    if showScript {
                        Button(copied ? "Copied" : "Copy") {
                            NSPasteboard.general.clearContents(); NSPasteboard.general.setString(script, forType: .string); copied = true
                        }.controlSize(.small)
                    }
                }
                if showScript {
                    ScrollView {
                        Text(script).font(Theme.mono).foregroundStyle(Theme.ink2).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(10)
                    }
                    .frame(height: 220)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Theme.panel))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.line))
                    note("Sent on stdin each time, nothing is saved on the server. This is the script with your current settings.")
                }
            }
        }
        .onAppear { if initiallyOpen { showScript = true } }
    }

    func label(_ t: String) -> some View { Text(t).font(Theme.label).foregroundStyle(Theme.ink3) }
    func note(_ t: String) -> some View { Text(t).font(Theme.small).foregroundStyle(Theme.ink2).fixedSize(horizontal: false, vertical: true) }

    func readRow(_ title: String, _ cmds: String, extra: String? = nil, last: Bool = false) -> some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                Text(title).font(.system(size: 13, weight: .medium)).frame(width: 96, alignment: .leading)
                (Text(cmds).font(Theme.mono).foregroundColor(Theme.ink2)
                 + Text(extra.map { "   \($0)" } ?? "").font(Theme.small).foregroundColor(Theme.ink3))
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(.vertical, 5)
            if !last { Divider().overlay(Theme.line) }
        }
    }

    func offRow(_ t: String, on: Bool) -> some View {
        HStack(spacing: 8) {
            Circle().fill(on ? Theme.warn : Theme.unknown).frame(width: 7, height: 7)
            Text(t).font(Theme.small).foregroundStyle(Theme.ink2)
            if on { Text("On").font(Theme.small).foregroundStyle(Theme.warn) }
        }
    }
}

struct DisclosureLabel: LabelStyle {
    var open: Bool
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) {
            configuration.icon.font(.system(size: 9, weight: .semibold)).rotationEffect(.degrees(open ? 90 : 0))
            configuration.title
        }
    }
}

/// The same, as a sheet from Settings.
struct WhatItRunsSheet: View {
    @Binding var shown: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("What Am Saber runs").font(.system(size: 16, weight: .semibold))
            ScrollView { WhatItRuns(server: Fleet.shared.servers.first) }
            HStack { Spacer(); Button("Done") { shown = false }.keyboardShortcut(.defaultAction) }
        }
        .padding(20)
        .frame(width: 600, height: 560)
        .background(Theme.bg)
    }
}
