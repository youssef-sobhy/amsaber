// Draws Am Saber: an Egyptian building doorman (white emma turban, grey mustache,
// striped galabeya) in front of a green building door, with an "all good" badge.
// Run: swift Scripts/make-icon.swift
import AppKit

func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: a)
}

func draw(_ size: CGFloat) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size), bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = size / 1024
    func P(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: x * s, y: y * s) }
    func R(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> NSRect { NSRect(x: x * s, y: y * s, width: w * s, height: h * s) }
    func oval(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> NSBezierPath { NSBezierPath(ovalIn: R(x - w / 2, y - h / 2, w, h)) }

    // Tile: a green-painted building door with panel lines
    let tile = NSBezierPath(roundedRect: R(100, 100, 824, 824), xRadius: 185 * s, yRadius: 185 * s)
    NSGradient(colors: [rgb(0x2E8A6E), rgb(0x175443)])!.draw(in: tile, angle: -90)
    NSGraphicsContext.saveGraphicsState()
    tile.addClip()
    rgb(0x000000, 0.10).setStroke()
    for x in [300.0, 724.0] as [CGFloat] {
        let p = NSBezierPath(roundedRect: R(x - 150, 560, 300, 330), xRadius: 18 * s, yRadius: 18 * s); p.lineWidth = 10 * s; p.stroke()
    }

    // Shoulders: striped galabeya
    let body = oval(512, 120, 700, 460)
    rgb(0x5B6B8C).setFill(); body.fill()
    NSGraphicsContext.saveGraphicsState(); body.addClip()
    rgb(0x4A587A).setFill()
    for i in stride(from: -400.0, through: 400.0, by: 56.0) { NSBezierPath(rect: R(512 + CGFloat(i), 0, 22, 400)).fill() }
    NSGraphicsContext.restoreGraphicsState()
    // Neck and collar opening
    rgb(0xA8724D).setFill(); NSBezierPath(roundedRect: R(452, 300, 120, 120), xRadius: 30 * s, yRadius: 30 * s).fill()
    let collar = NSBezierPath()
    collar.move(to: P(430, 345)); collar.line(to: P(512, 250)); collar.line(to: P(594, 345)); collar.close()
    rgb(0xA8724D).setFill(); collar.fill()
    rgb(0xEDE6D6).setStroke(); collar.lineWidth = 12 * s; collar.lineJoinStyle = .round; collar.stroke()

    // Ears
    rgb(0xB57D55).setFill(); oval(330, 545, 70, 95).fill(); oval(694, 545, 70, 95).fill()
    // Face
    let face = oval(512, 540, 360, 400)
    rgb(0xC18A60).setFill(); face.fill()
    // Cheeks
    rgb(0xD9765F, 0.35).setFill(); oval(420, 500, 70, 44).fill(); oval(604, 500, 70, 44).fill()

    // Emma (wrapped white turban) on top
    let emma = NSBezierPath()
    emma.move(to: P(320, 640))
    emma.curve(to: P(704, 640), controlPoint1: P(330, 860), controlPoint2: P(694, 860))
    emma.curve(to: P(320, 640), controlPoint1: P(620, 690), controlPoint2: P(404, 690))
    rgb(0xF4F1EA).setFill(); emma.fill()
    rgb(0xD7D0C0).setStroke()
    for (a, b, c) in [(330.0, 700.0, 690.0), (350.0, 750.0, 735.0), (390.0, 795.0, 770.0)] as [(CGFloat, CGFloat, CGFloat)] {
        let w = NSBezierPath(); w.move(to: P(a, b - 10)); w.curve(to: P(1024 - a, b - 10), controlPoint1: P(a + 120, c + 40), controlPoint2: P(1024 - a - 120, c - 20))
        w.lineWidth = 9 * s; w.lineCapStyle = .round; w.stroke()
    }

    // Eyebrows (bushy grey)
    rgb(0xD8D8D8).setStroke()
    for (x0, x1, flip) in [(400.0, 480.0, false), (544.0, 624.0, true)] as [(CGFloat, CGFloat, Bool)] {
        let b = NSBezierPath(); b.move(to: P(x0, flip ? 612 : 620)); b.curve(to: P(x1, flip ? 620 : 612), controlPoint1: P(x0 + 25, 645), controlPoint2: P(x1 - 25, 645))
        b.lineWidth = 22 * s; b.lineCapStyle = .round; b.stroke()
    }
    // Eyes: content, half-closed arcs
    rgb(0x2B1D14).setStroke()
    for cx in [445.0, 579.0] as [CGFloat] {
        let e = NSBezierPath(); e.move(to: P(cx - 28, 572)); e.curve(to: P(cx + 28, 572), controlPoint1: P(cx - 14, 598), controlPoint2: P(cx + 14, 598))
        e.lineWidth = 13 * s; e.lineCapStyle = .round; e.stroke()
    }
    // Nose
    rgb(0xA8724D).setFill(); oval(512, 520, 78, 96).fill()
    rgb(0xC9946B, 0.6).setFill(); oval(498, 535, 22, 30).fill()

    // Big grey mustache
    let m = NSBezierPath()
    m.move(to: P(512, 478))
    m.curve(to: P(372, 452), controlPoint1: P(470, 500), controlPoint2: P(400, 500))
    m.curve(to: P(400, 420), controlPoint1: P(350, 430), controlPoint2: P(372, 410))
    m.curve(to: P(512, 448), controlPoint1: P(440, 432), controlPoint2: P(480, 430))
    m.curve(to: P(624, 420), controlPoint1: P(544, 430), controlPoint2: P(584, 432))
    m.curve(to: P(652, 452), controlPoint1: P(652, 410), controlPoint2: P(674, 430))
    m.curve(to: P(512, 478), controlPoint1: P(624, 500), controlPoint2: P(554, 500))
    rgb(0xE9E9E6).setFill(); m.fill()
    rgb(0xBDBDB8).setStroke(); m.lineWidth = 5 * s; m.stroke()
    // Smile
    rgb(0x6B3B2A).setStroke()
    let smile = NSBezierPath(); smile.move(to: P(480, 410)); smile.curve(to: P(544, 410), controlPoint1: P(496, 390), controlPoint2: P(528, 390))
    smile.lineWidth = 10 * s; smile.lineCapStyle = .round; smile.stroke()
    NSGraphicsContext.restoreGraphicsState()

    // "All good" badge
    let badge = oval(780, 268, 200, 200)
    let glow = NSShadow(); glow.shadowColor = rgb(0x000000, 0.35); glow.shadowBlurRadius = 18 * s; glow.shadowOffset = NSSize(width: 0, height: -6 * s); glow.set()
    rgb(0x3DDC97).setFill(); badge.fill()
    NSShadow().set()
    rgb(0xFFFFFF).setStroke(); badge.lineWidth = 16 * s; badge.stroke()
    let tick = NSBezierPath(); tick.move(to: P(728, 270)); tick.line(to: P(768, 230)); tick.line(to: P(836, 308))
    tick.lineWidth = 26 * s; tick.lineCapStyle = .round; tick.lineJoinStyle = .round; tick.stroke()

    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let set = "build/AppIcon.iconset"
try? FileManager.default.createDirectory(atPath: set, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let px = CGFloat(base * scale)
        let name = scale == 1 ? "icon_\(base)x\(base).png" : "icon_\(base)x\(base)@2x.png"
        try! draw(px).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(set)/\(name)"))
    }
}
print("ok")
