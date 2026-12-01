// Renders the Lock-on app icon into an .iconset folder for iconutil:
//   swift Resources/make-icon.swift build/AppIcon.iconset
// A dim layout with one pane lifted out, glowing, and locked in HUD brackets.
// Geometry is on a 1024 grid, y down, matching the design canvas.
import AppKit

func rgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

let gold = rgb(0xE3A83B)

// Top-left and bottom-right corners cut, as the HUD's chips are.
func chip(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ c: CGFloat) -> CGPath {
    let path = CGMutablePath()
    path.addLines(between: [CGPoint(x: x + c, y: y), CGPoint(x: x + w, y: y), CGPoint(x: x + w, y: y + h - c),
                            CGPoint(x: x + w - c, y: y + h), CGPoint(x: x, y: y + h), CGPoint(x: x, y: y + c)])
    path.closeSubpath()
    return path
}

func rounded(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) -> CGPath {
    CGPath(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerWidth: r, cornerHeight: r, transform: nil)
}

// Top to bottom, filling the path's bounds.
func fill(_ ctx: CGContext, _ path: CGPath, _ top: CGColor, _ bottom: CGColor) {
    let box = path.boundingBox
    ctx.saveGState()
    ctx.addPath(path)
    ctx.clip()
    let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [top, bottom] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(gradient, start: CGPoint(x: box.midX, y: box.minY), end: CGPoint(x: box.midX, y: box.maxY), options: [])
    ctx.restoreGState()
}

func render(_ pixels: Int) -> Data {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0
    )!
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!.cgContext
    let scale = CGFloat(pixels) / 1024
    ctx.translateBy(x: 0, y: CGFloat(pixels))
    ctx.scaleBy(x: scale, y: -scale)
    // Shadow blur and offset are in pixels, not the 1024 grid, and y runs up.
    func shadow(_ dy: CGFloat, _ blur: CGFloat, _ color: CGColor) {
        ctx.setShadow(offset: CGSize(width: 0, height: -dy * scale), blur: blur * scale, color: color)
    }
    // Fine lines turn to noise below 128 px, so they thicken there.
    let detailed = pixels >= 128

    fill(ctx, rounded(100, 100, 824, 824, 185), rgb(0x2B2C31), rgb(0x101114))

    ctx.setLineJoin(.miter)
    ctx.addPath(chip(236, 276, 250, 500, 40))
    ctx.addPath(chip(530, 536, 258, 240, 36))
    ctx.setStrokeColor(gold.copy(alpha: detailed ? 0.45 : 0.6)!)
    ctx.setLineWidth(detailed ? 6 : 20)
    ctx.strokePath()

    // The lifted pane's empty slot, then the pane itself, glowing.
    ctx.addPath(chip(530, 276, 258, 216, 36))
    ctx.setFillColor(rgb(0x2A1A03))
    ctx.fillPath()
    let tile = chip(552, 236, 236, 200, 40)
    ctx.saveGState()
    shadow(0, 40, rgb(0xF0A42A, 0.9))
    ctx.addPath(tile)
    ctx.setFillColor(rgb(0xF0A42A))
    ctx.fillPath()
    ctx.restoreGState()
    fill(ctx, tile, rgb(0xFFE08F), rgb(0xF0A42A))

    // Brackets round the pane, open by `gap`.
    let (gap, arm): (CGFloat, CGFloat) = (32, 60)
    let (l, t, r, b) = (552 - gap, 236 - gap, 788 + gap, 436 + gap)
    for (x, y, dx, dy) in [(l, t, 1.0, 1.0), (r, t, -1, 1), (l, b, 1, -1), (r, b, -1, -1)] as [(CGFloat, CGFloat, CGFloat, CGFloat)] {
        ctx.move(to: CGPoint(x: x, y: y + dy * arm))
        ctx.addLine(to: CGPoint(x: x, y: y))
        ctx.addLine(to: CGPoint(x: x + dx * arm, y: y))
    }
    ctx.saveGState()
    shadow(0, 10, gold.copy(alpha: 0.8)!)
    ctx.setStrokeColor(gold)
    ctx.setLineCap(.square)
    ctx.setLineWidth(detailed ? 11 : 24)
    ctx.strokePath()
    ctx.restoreGState()
    return rep.representation(using: .png, properties: [:])!
}

let out = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "AppIcon.iconset")
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
for points in [16, 32, 128, 256, 512] {
    try render(points).write(to: out.appending(path: "icon_\(points)x\(points).png"))
    try render(points * 2).write(to: out.appending(path: "icon_\(points)x\(points)@2x.png"))
}
