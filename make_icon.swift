import AppKit

// Usage: swift make_icon.swift <output.iconset>
guard CommandLine.arguments.count > 1 else { fatalError("Missing iconset path") }
let outDir = CommandLine.arguments[1]

func render(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px,
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                               isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    let s = CGFloat(px)
    let inset = s * 0.098
    let r = NSRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
    let radius = r.width * 0.225
    let bg = NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius)
    NSGradient(starting: NSColor(white: 0.16, alpha: 1), ending: NSColor(white: 0.0, alpha: 1))!
        .draw(in: bg, angle: -90)
    NSColor(white: 1, alpha: 0.10).setStroke()
    bg.lineWidth = max(1, s * 0.004)
    bg.stroke()

    func p(_ x: CGFloat, _ y: CGFloat) -> NSPoint {
        NSPoint(x: r.minX + x * r.width, y: r.minY + y * r.height)
    }
    func line(_ pts: [NSPoint], alpha: CGFloat) {
        let path = NSBezierPath()
        path.move(to: pts[0])
        pts.dropFirst().forEach { path.line(to: $0) }
        path.lineWidth = r.width * 0.055
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        NSColor(white: 1, alpha: alpha).setStroke()
        path.stroke()
    }
    line([p(0.34, 0.62), p(0.22, 0.50), p(0.34, 0.38)], alpha: 0.35) // ‹
    line([p(0.66, 0.62), p(0.78, 0.50), p(0.66, 0.38)], alpha: 0.35) // ›
    line([p(0.50, 0.27), p(0.50, 0.73)], alpha: 1.0)                 // lock bar

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

try FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    try render(base).write(to: URL(fileURLWithPath: "\(outDir)/icon_\(base)x\(base).png"))
    try render(base * 2).write(to: URL(fileURLWithPath: "\(outDir)/icon_\(base)x\(base)@2x.png"))
}
