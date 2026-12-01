import AppKit

// Draws Twixt's app icon into an .iconset folder (given as the only argument), for iconutil to pack:
// a capture frame around 文 and A, on a graphite square.
func hex(_ v: UInt32, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((v >> 16) & 255) / 255, green: CGFloat((v >> 8) & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: a)
}
let top = hex(0x34373D), bottom = hex(0x16171A), mark = hex(0xFFFFFF, 0.92), accent = hex(0x5B9BFF)

func rounded(_ size: CGFloat, _ weight: NSFont.Weight) -> NSFont {
    let base = NSFont.systemFont(ofSize: size, weight: weight)
    return base.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: size) } ?? base
}
func glyph(_ s: String, font: NSFont, color: NSColor, at center: CGPoint, outline: NSColor? = nil, width: CGFloat = 0) {
    var attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
    let size = (s as NSString).size(withAttributes: attrs)
    let origin = CGPoint(x: center.x - size.width / 2, y: center.y - size.height / 2)
    if let outline {
        attrs[.strokeColor] = outline
        attrs[.strokeWidth] = width
        (s as NSString).draw(at: origin, withAttributes: attrs)
        attrs[.strokeWidth] = 0
    }
    (s as NSString).draw(at: origin, withAttributes: attrs)
}
/// The icon on a 1024-point canvas, following the macOS grid: an 824-point body with a soft shadow.
func draw() {
    let body = CGRect(x: 100, y: 100, width: 824, height: 824)
    let shape = NSBezierPath(roundedRect: body, xRadius: body.width * 0.225, yRadius: body.width * 0.225)
    let ctx = NSGraphicsContext.current!.cgContext
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: NSColor.black.withAlphaComponent(0.28).cgColor)
    bottom.setFill(); shape.fill()
    ctx.restoreGState()
    NSGradient(starting: top, ending: bottom)!.draw(in: shape, angle: -90)
    // Light along the upper half, as on glass, and a thin rim.
    NSGraphicsContext.saveGraphicsState()
    shape.addClip()
    NSGradient(colors: [NSColor.white.withAlphaComponent(0.16), NSColor.white.withAlphaComponent(0)])!
        .draw(in: CGRect(x: body.minX, y: body.midY, width: body.width, height: body.height / 2), angle: -90)
    NSGraphicsContext.restoreGraphicsState()
    let rim = NSBezierPath(roundedRect: body.insetBy(dx: 2, dy: 2), xRadius: body.width * 0.222, yRadius: body.width * 0.222)
    rim.lineWidth = 4
    NSColor.white.withAlphaComponent(0.18).setStroke(); rim.stroke()
    // The capture frame's four corners.
    let f = body.insetBy(dx: 158, dy: 158), len: CGFloat = 118
    let marks = NSBezierPath()
    for (x, y, dx, dy) in [(f.minX, f.maxY, 1.0, -1.0), (f.maxX, f.maxY, -1.0, -1.0), (f.minX, f.minY, 1.0, 1.0), (f.maxX, f.minY, -1.0, 1.0)] {
        marks.move(to: CGPoint(x: x, y: y + dy * len)); marks.line(to: CGPoint(x: x, y: y)); marks.line(to: CGPoint(x: x + dx * len, y: y))
    }
    marks.lineWidth = 40; marks.lineCapStyle = .round; marks.lineJoinStyle = .round
    mark.setStroke(); marks.stroke()
    // 文 and A inside it, the one passing into the other.
    let han = NSFont(name: "PingFangSC-Semibold", size: 236) ?? NSFont.systemFont(ofSize: 236, weight: .semibold)
    glyph("文", font: han, color: .white, at: CGPoint(x: 452, y: 566))
    glyph("A", font: rounded(250, .bold), color: accent, at: CGPoint(x: 590, y: 438), outline: bottom, width: -10)
}

let folder = URL(fileURLWithPath: CommandLine.arguments[1])
try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = points * scale
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSGraphicsContext.current!.imageInterpolation = .high
        NSGraphicsContext.current!.cgContext.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
        draw()
        NSGraphicsContext.restoreGraphicsState()
        let name = "icon_\(points)x\(points)" + (scale == 2 ? "@2x" : "") + ".png"
        try! rep.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent(name))
    }
}
