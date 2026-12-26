// Draws AppIcon.icns. Run: swift icon.swift
import Cocoa

func color(_ hex: Int, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: alpha)
}
func rounded(_ rect: NSRect, _ radius: CGFloat) -> NSBezierPath {
    NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
}
func shadow(_ alpha: CGFloat, _ blur: CGFloat, _ y: CGFloat) {
    let shadow = NSShadow()
    shadow.shadowColor = .black.withAlphaComponent(alpha)
    shadow.shadowBlurRadius = blur
    shadow.shadowOffset = NSSize(width: 0, height: y)
    shadow.set()
}
func saved(_ body: () -> Void) {
    NSGraphicsContext.saveGraphicsState(); body(); NSGraphicsContext.restoreGraphicsState()
}

/// Everything is drawn on a 1024-point canvas and scaled.
func draw() {
    let base = rounded(NSRect(x: 100, y: 100, width: 824, height: 824), 185)
    saved { shadow(0.35, 24, -12); color(0x1677F0).setFill(); base.fill() }
    NSGradient(starting: color(0x45C4FF), ending: color(0x0A5BE0))!.draw(in: base, angle: -90)

    // Two older tabs peeking out behind the current one.
    for (rect, alpha) in [(NSRect(x: 304, y: 420, width: 416, height: 340), 0.35),
                          (NSRect(x: 260, y: 350, width: 504, height: 350), 0.6)] {
        saved { shadow(0.15, 16, -6); color(0xFFFFFF, alpha).setFill(); rounded(rect, 48).fill() }
    }
    let card = NSRect(x: 212, y: 250, width: 600, height: 384)
    saved { shadow(0.3, 32, -14); NSColor.white.setFill(); rounded(card, 56).fill() }

    // Tab key arrow: ⇥
    let arrow = NSBezierPath()
    arrow.lineWidth = 50
    arrow.lineCapStyle = .round
    arrow.lineJoinStyle = .round
    let y = card.midY
    arrow.move(to: NSPoint(x: 346, y: y)); arrow.line(to: NSPoint(x: 590, y: y))
    arrow.move(to: NSPoint(x: 500, y: y + 92)); arrow.line(to: NSPoint(x: 592, y: y))
    arrow.line(to: NSPoint(x: 500, y: y - 92))
    arrow.move(to: NSPoint(x: 678, y: y + 100)); arrow.line(to: NSPoint(x: 678, y: y - 100))
    color(0x0F6BEB).setStroke()
    arrow.stroke()
}

let set = FileManager.default.temporaryDirectory.appendingPathComponent("AppIcon-\(getpid()).iconset")
try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let px = points * scale
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let context = NSGraphicsContext(bitmapImageRep: rep)!
        NSGraphicsContext.current = context
        context.cgContext.scaleBy(x: CGFloat(px) / 1024, y: CGFloat(px) / 1024)
        draw()
        let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
        try rep.representation(using: .png, properties: [:])!.write(to: set.appendingPathComponent(name))
    }
}
let tool = Process()
tool.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
tool.arguments = ["-c", "icns", set.path, "-o", "AppIcon.icns"]
try tool.run()
tool.waitUntilExit()
try? FileManager.default.removeItem(at: set)
exit(tool.terminationStatus)
