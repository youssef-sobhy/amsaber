import AppKit
import SwiftUI

/// Am Saber's face, drawn live. His expression follows the state of your servers:
/// content when all is well, an eyebrow up for a warning, alarmed when something is down.
struct SaberFace: View {
    var mood: Health
    var blinking = false
    var look: CGFloat? = nil   // -1...1: open eyes glancing left/right (while he's looking for servers)

    var body: some View {
        Canvas { ctx, size in
            let k = size.width / 520
            func P(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: (x - 252) * k, y: (1024 - y - 152) * k) }
            func oval(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> Path {
                Path(ellipseIn: CGRect(x: (x - w / 2 - 252) * k, y: (1024 - y - h / 2 - 152) * k, width: w * k, height: h * k))
            }
            func stroke(_ p: Path, _ c: Color, _ w: CGFloat) { ctx.stroke(p, with: .color(c), style: StrokeStyle(lineWidth: w * k, lineCap: .round, lineJoin: .round)) }
            let skin = Color(red: 0.757, green: 0.541, blue: 0.376)
            let skinDark = Color(red: 0.659, green: 0.447, blue: 0.302)
            let ink = Color(red: 0.169, green: 0.114, blue: 0.078)
            let hair = Color(red: 0.85, green: 0.85, blue: 0.84)

            // ears, face, cheeks
            ctx.fill(oval(330, 545, 70, 95), with: .color(skinDark))
            ctx.fill(oval(694, 545, 70, 95), with: .color(skinDark))
            ctx.fill(oval(512, 540, 360, 400), with: .color(skin))
            ctx.fill(oval(420, 500, 70, 44), with: .color(Color(red: 0.85, green: 0.46, blue: 0.37).opacity(mood == .critical ? 0.15 : 0.35)))
            ctx.fill(oval(604, 500, 70, 44), with: .color(Color(red: 0.85, green: 0.46, blue: 0.37).opacity(mood == .critical ? 0.15 : 0.35)))

            // emma
            var emma = Path()
            emma.move(to: P(320, 640))
            emma.addCurve(to: P(704, 640), control1: P(330, 860), control2: P(694, 860))
            emma.addCurve(to: P(320, 640), control1: P(620, 690), control2: P(404, 690))
            ctx.fill(emma, with: .color(Color(red: 0.957, green: 0.945, blue: 0.918)))
            for (a, b, c) in [(330.0, 700.0, 690.0), (350.0, 750.0, 735.0), (390.0, 795.0, 770.0)] as [(CGFloat, CGFloat, CGFloat)] {
                var w = Path(); w.move(to: P(a, b - 10)); w.addCurve(to: P(1024 - a, b - 10), control1: P(a + 120, c + 40), control2: P(1024 - a - 120, c - 20))
                stroke(w, Color(red: 0.843, green: 0.816, blue: 0.753), 9)
            }

            // eyebrows: relaxed, one raised (warn), both up in the middle (critical)
            for left in [true, false] {
                var b = Path()
                let x0: CGFloat = left ? 400 : 544, x1: CGFloat = left ? 480 : 624
                var yOuter: CGFloat = 615, yInner: CGFloat = 615, lift: CGFloat = 30
                switch mood {
                case .warn where !left: yOuter += 22; yInner += 14; lift = 34
                case .critical: yInner += 26; yOuter += 6
                case .unknown: lift = 18
                default: break
                }
                let start = left ? P(x0, yOuter) : P(x0, yInner), end = left ? P(x1, yInner) : P(x1, yOuter)
                b.move(to: start)
                b.addCurve(to: end, control1: P(x0 + 25, max(yOuter, yInner) + lift), control2: P(x1 - 25, max(yOuter, yInner) + lift))
                stroke(b, hair, 22)
            }

            // eyes
            for cx in [445.0, 579.0] as [CGFloat] {
                if let look, !blinking {
                    ctx.fill(oval(cx, 580, 34, 38), with: .color(.white))
                    ctx.fill(oval(cx + look * 9, 578, 19, 23), with: .color(ink))
                } else if blinking || mood == .unknown {
                    var e = Path(); e.move(to: P(cx - 26, 578)); e.addLine(to: P(cx + 26, 578)); stroke(e, ink, 12)
                } else if mood == .ok {
                    var e = Path(); e.move(to: P(cx - 28, 572)); e.addCurve(to: P(cx + 28, 572), control1: P(cx - 14, 598), control2: P(cx + 14, 598))
                    stroke(e, ink, 13)
                } else {
                    let r: CGFloat = mood == .critical ? 30 : 22
                    ctx.fill(oval(cx, 580, r * 1.5, r * 1.7), with: .color(.white))
                    ctx.fill(oval(cx, 578, r * 0.85, r), with: .color(ink))
                }
            }

            // nose
            ctx.fill(oval(512, 520, 78, 96), with: .color(skinDark))

            // mustache
            var m = Path()
            m.move(to: P(512, 478))
            m.addCurve(to: P(372, 452), control1: P(470, 500), control2: P(400, 500))
            m.addCurve(to: P(400, 420), control1: P(350, 430), control2: P(372, 410))
            m.addCurve(to: P(512, 448), control1: P(440, 432), control2: P(480, 430))
            m.addCurve(to: P(624, 420), control1: P(544, 430), control2: P(584, 432))
            m.addCurve(to: P(652, 452), control1: P(652, 410), control2: P(674, 430))
            m.addCurve(to: P(512, 478), control1: P(624, 500), control2: P(554, 500))
            ctx.fill(m, with: .color(Color(red: 0.914, green: 0.914, blue: 0.902)))
            ctx.stroke(m, with: .color(Color(red: 0.74, green: 0.74, blue: 0.72)), lineWidth: 5 * k)

            // mouth
            switch mood {
            case .ok:
                var s = Path(); s.move(to: P(478, 410)); s.addCurve(to: P(546, 410), control1: P(496, 388), control2: P(528, 388)); stroke(s, Color(red: 0.42, green: 0.23, blue: 0.16), 11)
            case .critical:
                ctx.fill(oval(512, 398, 40, 46), with: .color(Color(red: 0.36, green: 0.16, blue: 0.12)))
            default:
                var s = Path(); s.move(to: P(486, 404)); s.addLine(to: P(538, 404)); stroke(s, Color(red: 0.42, green: 0.23, blue: 0.16), 10)
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityLabel(Text("Am Saber, \(Lamp(health: mood).label)"))
    }

    /// Small rendered image for the menu bar.
    @MainActor static func image(mood: Health, size: CGFloat = 20, dim: Bool = false) -> NSImage {
        let r = ImageRenderer(content: SaberFace(mood: mood).frame(width: size, height: size).opacity(dim ? 0.35 : 1))
        r.scale = 2
        let img = r.nsImage ?? NSImage()
        img.isTemplate = false
        return img
    }
}

/// The face plus his little life: blinks now and then, nods when he finishes a check or is tapped.
struct LiveSaber: View {
    var mood: Health
    var size: CGFloat = 56
    var onTap: () -> Void = {}
    @ObservedObject var fleet = Fleet.shared
    @State private var blink = false
    @State private var nod = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        SaberFace(mood: mood, blinking: blink)
            .frame(width: size, height: size)
            .background(Circle().fill(Theme.panel2))
            .clipShape(Circle())
            .overlay(Circle().stroke(Theme.color(mood).opacity(mood == .unknown ? 0.2 : 0.6), lineWidth: 2))
            .rotationEffect(.degrees(nod ? 7 : 0), anchor: .bottom)
            .offset(y: nod ? 2 : 0)
            .contentShape(Circle())
            .onTapGesture { nodOnce(); onTap() }
            .help("Tap to check again")
            .task {
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: UInt64.random(in: 2_500_000_000...6_000_000_000))
                    if reduceMotion { continue }
                    blink = true
                    try? await Task.sleep(nanoseconds: 140_000_000)
                    blink = false
                }
            }
            .onChange(of: fleet.refreshCount) { _, _ in nodOnce() }
    }

    func nodOnce() {
        guard !reduceMotion else { return }
        withAnimation(.spring(response: 0.18, dampingFraction: 0.5)) { nod = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.6)) { nod = false }
        }
    }
}

/// Speech bubble pointing left at Am Saber.
struct Bubble<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        content
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(BubbleShape().fill(Theme.panel))
            .overlay(BubbleShape().stroke(Theme.line, lineWidth: 1))
    }
}

struct BubbleShape: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path(roundedRect: r, cornerRadius: 12)
        p.move(to: CGPoint(x: r.minX + 1, y: r.midY - 7))
        p.addLine(to: CGPoint(x: r.minX - 8, y: r.midY))
        p.addLine(to: CGPoint(x: r.minX + 1, y: r.midY + 7))
        return p
    }
}
