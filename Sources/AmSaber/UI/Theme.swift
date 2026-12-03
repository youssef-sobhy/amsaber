import AppKit
import SwiftUI

/// AmSaber's look: an aircraft annunciator panel. Quiet graphite surfaces, and colour
/// only where something is lit: a lamp per app and server, gauges that warm up as they fill.
enum Theme {
    /// A colour that follows the window's light or dark appearance.
    static func dyn(_ light: UInt32, _ dark: UInt32, alpha: CGFloat = 1) -> Color {
        Color(nsColor: NSColor(name: nil) { app in
            let hex = app.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                           blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
        })
    }

    static let bg = dyn(0xF3F4F6, 0x111317)
    static let panel = dyn(0xFFFFFF, 0x191C22)
    static let panel2 = dyn(0xECEEF2, 0x22262E)
    static let line = Color(nsColor: NSColor(name: nil) { app in
        app.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor.white.withAlphaComponent(0.07) : NSColor.black.withAlphaComponent(0.08)
    })
    static let ink = dyn(0x16181D, 0xECEFF4)
    static let ink2 = dyn(0x4C5360, 0xA2AAB8)
    static let ink3 = dyn(0x7A818D, 0x717988)
    static let ok = dyn(0x12A26A, 0x3DDC97)
    static let warn = dyn(0xC27500, 0xFFB020)
    static let critical = dyn(0xD9364A, 0xFF4D5E)
    static let unknown = dyn(0xA0A6B0, 0x5C6373)
    static let accent = dyn(0x2F6FEB, 0x71ADFF)

    static func color(_ h: Health) -> Color {
        switch h { case .ok: ok; case .warn: warn; case .critical: critical; case .unknown: unknown }
    }

    /// Gauge colour by how full: calm until 75%, amber to 90%, red beyond.
    static func fill(_ f: Double) -> Color { f >= 0.9 ? critical : f >= 0.75 ? warn : ok.opacity(0.85) }

    static let mono = Font.system(size: 11.5, weight: .regular, design: .monospaced)
    static let label = Font.system(size: 11, weight: .medium)
    static let small = Font.system(size: 12)
    static let body = Font.system(size: 13)
    static let title = Font.system(size: 15, weight: .semibold)
}

/// A lit status lamp. Critical lamps glow.
struct Lamp: View {
    var health: Health
    var size: CGFloat = 9
    var body: some View {
        Circle()
            .fill(Theme.color(health))
            .frame(width: size, height: size)
            .shadow(color: health >= .warn ? Theme.color(health).opacity(0.8) : .clear, radius: health >= .warn ? 4 : 0)
            .overlay(Circle().stroke(Color.black.opacity(0.35), lineWidth: 0.5))
            .accessibilityLabel(Text(label))
    }
    var label: String { ["Unknown", "OK", "Needs a look", "Down"][health.rawValue] }
}

/// Annunciator tile: a labelled lamp like a cockpit warning panel.
struct Annunciator: View {
    var text: String
    var health: Health
    var body: some View {
        Text(text)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(health == .unknown ? Theme.ink3 : (health == .ok ? Theme.ok : Theme.color(health)))
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 5)
                    .fill(Theme.color(health).opacity(health == .ok ? 0.10 : health == .unknown ? 0.08 : 0.16))
            )
            .overlay(RoundedRectangle(cornerRadius: 5).stroke(Theme.color(health).opacity(0.35), lineWidth: 1))
    }
}

/// Thin horizontal gauge with a label and value.
struct BarGauge: View {
    var label: String
    var fraction: Double?
    var detail: String
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(label).font(Theme.label).foregroundStyle(Theme.ink3)
                Spacer(minLength: 4)
                Text(detail).font(Theme.mono).foregroundStyle(Theme.ink2).lineLimit(1)
            }
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.panel2)
                    if let f = fraction {
                        Capsule().fill(Theme.fill(f)).frame(width: max(3, g.size.width * min(1, f)))
                    }
                }
            }
            .frame(height: 5)
        }
    }
}

/// Sparkline of recent values (0...100 or 0...1).
struct Sparkline: View {
    var values: [Double]
    var maxValue: Double = 100
    var color: Color = Theme.ok
    var body: some View {
        GeometryReader { g in
            if values.count > 1 {
                let pts = values.enumerated().map { i, v in
                    CGPoint(x: g.size.width * CGFloat(i) / CGFloat(values.count - 1),
                            y: g.size.height * (1 - CGFloat(min(v, maxValue) / maxValue)))
                }
                ZStack {
                    Path { p in
                        p.move(to: CGPoint(x: 0, y: g.size.height))
                        pts.forEach { p.addLine(to: $0) }
                        p.addLine(to: CGPoint(x: g.size.width, y: g.size.height))
                        p.closeSubpath()
                    }.fill(color.opacity(0.14))
                    Path { p in p.addLines(pts) }.stroke(color, style: StrokeStyle(lineWidth: 1.4, lineJoin: .round))
                }
            } else {
                Rectangle().fill(Theme.panel2).frame(height: 1).frame(maxHeight: .infinity, alignment: .bottom)
            }
        }
    }
}

struct Panel<Content: View>: View {
    var padding: CGFloat = 14
    @ViewBuilder var content: Content
    var body: some View {
        content
            .padding(padding)
            .background(RoundedRectangle(cornerRadius: 12).fill(Theme.panel))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.line, lineWidth: 1))
    }
}

struct SectionTitle: View {
    var text: String
    var trailing: String? = nil
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(text).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.ink2)
            if let trailing { Text(trailing).font(Theme.small).foregroundStyle(Theme.ink3) }
            Spacer()
        }
    }
}

struct SmallButton: View {
    var title: String
    var systemImage: String
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.system(size: 11.5, weight: .medium))
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 6).fill(Theme.panel2))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.line, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .foregroundStyle(Theme.ink)
    }
}

func money(_ v: Double?, _ currency: String = "USD") -> String {
    guard var v else { return "–" }
    if abs(v) < 0.005 { v = 0 }
    let f = NumberFormatter(); f.numberStyle = .currency; f.locale = Locale(identifier: "en_US"); f.currencyCode = currency
    f.maximumFractionDigits = abs(v) < 100 ? 2 : 0
    return f.string(from: NSNumber(value: v)) ?? String(format: "%.2f", v)
}

func duration(_ s: Double?) -> String {
    guard let s else { return "–" }
    let d = Int(s) / 86400, h = (Int(s) % 86400) / 3600, m = (Int(s) % 3600) / 60
    return d > 0 ? "\(d)d \(h)h" : h > 0 ? "\(h)h \(m)m" : "\(m)m"
}

func ago(_ d: Date?) -> String {
    guard let d else { return "never" }
    let s = Int(Date().timeIntervalSince(d))
    return s < 10 ? "just now" : s < 60 ? "\(s)s ago" : s < 3600 ? "\(s / 60) min ago" : "\(s / 3600) h ago"
}
