// Renders the TopStats app icon.
//
//   swift scripts/make-icon.swift            # writes Resources/AppIcon.icns
//
// The motif is the menu bar strip itself: four live meters in the app's
// colours (efficiency teal, performance purple, GPU pink, memory green)
// sitting on a dark graphite tile, with a thin activity line across them.
import AppKit

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
             blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

func render(_ px: Int) -> Data {
    let s = CGFloat(px)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext

    // macOS icon grid: 824/1024 tile, centred, with a soft drop shadow.
    let inset = s * 100 / 1024
    let tile = NSRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
    let radius = tile.width * 0.225
    let tilePath = NSBezierPath(roundedRect: tile, xRadius: radius, yRadius: radius)

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.012), blur: s * 0.03, color: NSColor.black.withAlphaComponent(0.45).cgColor)
    color(0x1C1E26).setFill()
    tilePath.fill()
    ctx.restoreGState()

    NSGradient(colors: [color(0x343846), color(0x16171E)])!.draw(in: tilePath, angle: -90)

    // Subtle top highlight.
    ctx.saveGState()
    tilePath.addClip()
    NSGradient(colors: [NSColor.white.withAlphaComponent(0.10), NSColor.white.withAlphaComponent(0)])!
        .draw(in: NSRect(x: tile.minX, y: tile.midY, width: tile.width, height: tile.height / 2), angle: -90)
    ctx.restoreGState()

    // Meters.
    let meters: [(UInt32, UInt32, CGFloat)] = [
        (0x5AC8FA, 0x2FA7D8, 0.46), // efficiency cores
        (0xBF5AF2, 0x8E3BC4, 0.78), // performance cores
        (0xFF4F8B, 0xD12E66, 0.58), // GPU
        (0x34C759, 0x239A43, 0.66), // memory
    ]
    let area = tile.insetBy(dx: tile.width * 0.17, dy: tile.height * 0.2)
    let gap = area.width * 0.075
    let barW = (area.width - gap * CGFloat(meters.count - 1)) / CGFloat(meters.count)
    let barR = barW * 0.28
    var tops: [CGPoint] = []
    for (i, m) in meters.enumerated() {
        let x = area.minX + CGFloat(i) * (barW + gap)
        let track = NSRect(x: x, y: area.minY, width: barW, height: area.height)
        color(0xFFFFFF, 0.07).setFill()
        NSBezierPath(roundedRect: track, xRadius: barR, yRadius: barR).fill()

        let h = area.height * m.2
        let fill = NSRect(x: x, y: area.minY, width: barW, height: h)
        let p = NSBezierPath(roundedRect: fill, xRadius: barR, yRadius: barR)
        ctx.saveGState()
        ctx.setShadow(offset: .zero, blur: s * 0.035, color: color(m.0, 0.55).cgColor)
        color(m.1).setFill()
        p.fill()
        ctx.restoreGState()
        NSGradient(colors: [color(m.0), color(m.1)])!.draw(in: p, angle: -90)
        tops.append(CGPoint(x: fill.midX, y: fill.maxY))
    }

    // Activity line connecting the meter tops.
    let line = NSBezierPath()
    line.move(to: CGPoint(x: area.minX - barW * 0.25, y: tops[0].y - area.height * 0.08))
    for (i, t) in tops.enumerated() {
        let prev = i == 0 ? CGPoint(x: area.minX - barW * 0.25, y: tops[0].y - area.height * 0.08) : tops[i - 1]
        let mid = (prev.x + t.x) / 2
        line.curve(to: t, controlPoint1: CGPoint(x: mid, y: prev.y), controlPoint2: CGPoint(x: mid, y: t.y))
    }
    let end = CGPoint(x: area.maxX + barW * 0.25, y: tops.last!.y + area.height * 0.1)
    let mid = (tops.last!.x + end.x) / 2
    line.curve(to: end, controlPoint1: CGPoint(x: mid, y: tops.last!.y), controlPoint2: CGPoint(x: mid, y: end.y))
    line.lineWidth = s * 0.016
    line.lineCapStyle = .round
    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: s * 0.02, color: NSColor.white.withAlphaComponent(0.5).cgColor)
    NSColor.white.withAlphaComponent(0.92).setStroke()
    line.stroke()
    ctx.restoreGState()
    for t in tops {
        let d = s * 0.034
        NSColor.white.setFill()
        NSBezierPath(ovalIn: NSRect(x: t.x - d / 2, y: t.y - d / 2, width: d, height: d)).fill()
    }

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let root = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ".")
let iconset = root.appendingPathComponent("build/AppIcon.iconset")
try? FileManager.default.removeItem(at: iconset)
try! FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    try! render(base).write(to: iconset.appendingPathComponent("icon_\(base)x\(base).png"))
    try! render(base * 2).write(to: iconset.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
try! render(1024).write(to: root.appendingPathComponent("docs/icon.png"))

let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", iconset.path, "-o", root.appendingPathComponent("Resources/AppIcon.icns").path]
try! p.run()
p.waitUntilExit()
print("Wrote Resources/AppIcon.icns and docs/icon.png")
