import SwiftUI

/// The start screen: Am Saber does his rounds. Each server's lamp lights as it answers,
/// apps and domains fill in, then the dashboard fades in.
struct BootView: View {
    @ObservedObject var fleet = Fleet.shared
    @State private var lampTest = true
    @State private var skippable = false
    @State private var shownApps = 0
    @State private var ready = false   // first check is in: show the verdict for a moment

    var body: some View {
        VStack(spacing: 26) {
            Spacer(minLength: 0)
            ZStack {
                if ready {
                    Circle().stroke(Theme.color(verdictMood).opacity(0.7), lineWidth: 3).frame(width: 132, height: 132)
                        .transition(.scale(scale: 0.8).combined(with: .opacity))
                    SaberFace(mood: verdictMood).frame(width: 96, height: 96)
                        .background(Circle().fill(Theme.panel2)).clipShape(Circle())
                        .transition(.scale(scale: 1.12).combined(with: .opacity))
                } else {
                    ScanRing(size: 132)
                    LookingSaber(lampTest: lampTest, size: 96)
                }
            }
            .frame(width: 160, height: 160)
            VStack(spacing: 5) {
                if ready { verdict.transition(.opacity) } else {
                    Text("Am Saber").font(.system(size: 22, weight: .semibold))
                    Text(step).font(Theme.body).foregroundStyle(Theme.ink3)
                        .contentTransition(.opacity)
                        .animation(.easeInOut(duration: 0.25), value: step)
                }
            }
            .frame(height: 52)
            board.frame(width: 440)
            Button("Show dashboard") { fleet.finishBoot() }
                .buttonStyle(.link).font(Theme.small)
                .opacity(skippable ? 1 : 0)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.bg)
        .foregroundStyle(Theme.ink)
        .task {
            // Lamp test, like a cockpit at power-on
            try? await Task.sleep(nanoseconds: 600_000_000)
            withAnimation(.easeOut(duration: 0.3)) { lampTest = false }
            try? await Task.sleep(nanoseconds: 5_400_000_000)
            withAnimation { skippable = true }
        }
        .task(id: fleet.firstCheckDone) {
            guard fleet.firstCheckDone else { return }
            try? await Task.sleep(nanoseconds: 250_000_000)
            withAnimation(.spring(response: 0.4, dampingFraction: 0.65)) { ready = true }
            // a problem stays up a little longer, so it can be read
            try? await Task.sleep(nanoseconds: verdictMood <= .ok ? 1_000_000_000 : 1_700_000_000)
            fleet.finishBoot()
        }
        .task(id: fleet.apps.count) {
            // apps pop in one at a time
            while shownApps < fleet.apps.count {
                try? await Task.sleep(nanoseconds: 90_000_000)
                withAnimation(.spring(response: 0.35, dampingFraction: 0.7)) { shownApps += 1 }
            }
            if shownApps > fleet.apps.count { shownApps = fleet.apps.count }
        }
    }

    var verdictMood: Health { fleet.servers.isEmpty ? .unknown : fleet.overall }

    @ViewBuilder var verdict: some View {
        let top = fleet.allFindings.first { $0.health >= .warn }
        if fleet.servers.isEmpty {
            Text("No servers yet").font(.system(size: 22, weight: .semibold))
            Text("Add one from the dashboard").font(Theme.body).foregroundStyle(Theme.ink3)
        } else if let top {
            Text(top.subject).font(.system(size: 22, weight: .semibold)).lineLimit(1)
            Text(top.message).font(Theme.body).foregroundStyle(Theme.color(top.health)).lineLimit(1)
        } else {
            Text("All good").font(.system(size: 22, weight: .semibold))
            Text("كله تمام").font(Theme.body).foregroundStyle(Theme.ok)
        }
    }

    var step: String {
        if !found && fleet.servers.isEmpty { return "Looking for servers" }
        if fleet.servers.isEmpty { return "No servers yet" }
        if !allAnswered { return "Connecting to \(fleet.servers.count) server\(fleet.servers.count == 1 ? "" : "s")" }
        if fleet.checkingSites { return "Checking domains" }
        return "Ready"
    }

    var found: Bool { fleet.report.finished && !fleet.discovering }
    var allAnswered: Bool { found && fleet.servers.allSatisfy { fleet.status[$0.host]?.lastAttempt != nil } }
    var domains: [String] { Array(Set(fleet.apps.flatMap(\.proxyHosts))) }

    var board: some View {
        Panel(padding: 14) {
            VStack(alignment: .leading, spacing: 11) {
                row(lamp: found ? .ok : nil, title: "Servers",
                    detail: found ? "\(fleet.servers.count) found" : "looking")
                ForEach(Array(fleet.servers.enumerated()), id: \.element.id) { i, s in
                    serverRow(s)
                        .padding(.leading, 18)
                        .transition(.asymmetric(insertion: .move(edge: .top).combined(with: .opacity), removal: .opacity))
                        .animation(.spring(response: 0.4, dampingFraction: 0.8).delay(Double(i) * 0.06), value: fleet.servers.count)
                }
                Divider().overlay(Theme.line)
                row(lamp: allAnswered ? .ok : nil, title: "Apps",
                    detail: fleet.apps.isEmpty ? (allAnswered ? "none" : "") : "\(fleet.apps.count)")
                if shownApps > 0 {
                    FlowRow(spacing: 6) {
                        ForEach(fleet.apps.prefix(shownApps)) { a in
                            Text(a.service).font(.system(size: 11.5, weight: .medium))
                                .padding(.horizontal, 8).padding(.vertical, 3)
                                .background(Capsule().fill(Theme.ok.opacity(0.12)))
                                .overlay(Capsule().stroke(Theme.ok.opacity(0.3), lineWidth: 1))
                                .foregroundStyle(Theme.ink2)
                                .transition(.scale(scale: 0.6).combined(with: .opacity))
                        }
                    }
                    .padding(.leading, 18)
                }
                row(lamp: allAnswered && !fleet.checkingSites ? .ok : nil, title: "Domains",
                    detail: domains.isEmpty ? (allAnswered ? "none" : "") : "\(fleet.sites.keys.filter(domains.contains).count)/\(domains.count)")
            }
        }
    }

    func serverRow(_ s: Server) -> some View {
        let st = fleet.status[s.host]
        let done = st?.lastAttempt != nil
        let health: Health? = lampTest ? .ok : !done ? nil : st?.reachable == true ? fleet.health(host: s.host) : .critical
        let detail: String = {
            guard done else { return "connecting" }
            if st?.reachable != true { return st?.error ?? "unreachable" }
            let c = st?.snapshot?.containers ?? []
            return "\(c.filter(\.running).count) containers"
        }()
        return HStack(spacing: 9) {
            BlinkLamp(health: health)
            Text(s.name).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
            Text(s.host).font(Theme.mono).foregroundStyle(Theme.ink3).lineLimit(1)
            Spacer(minLength: 8)
            Text(detail).font(Theme.small).lineLimit(1)
                .foregroundStyle(done && st?.reachable != true ? Theme.critical : Theme.ink3)
        }
    }

    func row(lamp: Health?, title: String, detail: String) -> some View {
        HStack(spacing: 9) {
            BlinkLamp(health: lampTest ? .ok : lamp)
            Text(title).font(.system(size: 12.5, weight: .semibold))
            Spacer()
            Text(detail).font(Theme.small.monospacedDigit()).foregroundStyle(Theme.ink3)
                .contentTransition(.numericText())
                .animation(.default, value: detail)
        }
    }
}

/// A lamp that pulses while waiting (nil), and settles on a colour when there's an answer.
struct BlinkLamp: View {
    var health: Health?
    @State private var on = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if let health {
                Lamp(health: health).transition(.scale(scale: 1.6).combined(with: .opacity))
            } else {
                Circle().fill(Theme.accent)
                    .frame(width: 9, height: 9)
                    .opacity(on ? 0.9 : 0.2)
                    .shadow(color: Theme.accent.opacity(on ? 0.7 : 0), radius: 4)
                    .onAppear {
                        guard !reduceMotion else { on = true; return }
                        withAnimation(.easeInOut(duration: 0.55).repeatForever(autoreverses: true)) { on = true }
                    }
            }
        }
        .frame(width: 10, height: 10)
        .animation(.spring(response: 0.3, dampingFraction: 0.55), value: health)
    }
}

/// A radar-like sweep around Am Saber while he works.
struct ScanRing: View {
    var size: CGFloat
    @State private var turn = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Circle().stroke(Theme.line, lineWidth: 1)
            Circle().stroke(Theme.line, lineWidth: 1).padding(-14).opacity(0.6)
            Circle()
                .trim(from: 0, to: 0.3)
                .stroke(AngularGradient(colors: [Theme.accent.opacity(0), Theme.accent], center: .center,
                                        startAngle: .degrees(0), endAngle: .degrees(108)),
                        style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .rotationEffect(.degrees(turn ? 360 : 0))
        }
        .frame(width: size, height: size)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.linear(duration: 1.6).repeatForever(autoreverses: false)) { turn = true }
        }
    }
}

/// Am Saber with his eyes open, glancing left and right while he looks around.
struct LookingSaber: View {
    var lampTest: Bool
    var size: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(paused: reduceMotion)) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate
            // sine pushed past ±1 and clamped: a quick glance, then a pause at each side
            let look = reduceMotion ? 0 : CGFloat(max(-1, min(1, sin(t * 1.7) * 1.8)))
            let blink = !reduceMotion && t.truncatingRemainder(dividingBy: 3.9) < 0.13
            SaberFace(mood: lampTest ? .ok : .unknown, blinking: blink, look: lampTest ? nil : look)
                .frame(width: size, height: size)
                .background(Circle().fill(Theme.panel2))
                .clipShape(Circle())
        }
    }
}
