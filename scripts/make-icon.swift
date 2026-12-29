// Regenerates the app icon and the README's copy of it. Run from the repo's top folder:
//   swift scripts/make-icon.swift
import AppKit

// MenuMote icon: a silver remote, tilted, on a warm gradient. Drawn on a 1024pt canvas.

let iconSet = "App/Assets.xcassets/AppIcon.appiconset"
let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

func roundedRect(_ rect: CGRect, _ radius: CGFloat) -> CGPath {
    CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
}

func circle(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat) -> CGPath {
    CGPath(ellipseIn: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2), transform: nil)
}

extension CGContext {
    /// Fills `path` with a gradient, top to bottom unless given other points.
    func fill(_ path: CGPath, _ top: CGColor, _ bottom: CGColor, from: CGPoint? = nil, to: CGPoint? = nil) {
        let box = path.boundingBox
        let gradient = CGGradient(colorsSpace: sRGB, colors: [top, bottom] as CFArray, locations: [0, 1])!
        saveGState()
        addPath(path)
        clip()
        drawLinearGradient(gradient, start: from ?? CGPoint(x: box.midX, y: box.maxY),
                           end: to ?? CGPoint(x: box.midX, y: box.minY),
                           options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        restoreGState()
    }

    /// Shadows ignore the context's scale, so it's passed in.
    func dropShadow(_ path: CGPath, y: CGFloat, blur: CGFloat, alpha: CGFloat, scale: CGFloat) {
        saveGState()
        setShadow(offset: CGSize(width: 0, height: y * scale), blur: blur * scale, color: color(0x000000, alpha))
        addPath(path)
        setFillColor(color(0x222222))
        fillPath()
        restoreGState()
    }

    func stroke(_ path: CGPath, _ stroke: CGColor, width: CGFloat) {
        addPath(path)
        setStrokeColor(stroke)
        setLineWidth(width)
        strokePath()
    }

    func button(_ path: CGPath) { fill(path, color(0x34353A), color(0x111114)) }

    func clickpad(x: CGFloat, y: CGFloat, radius: CGFloat) {
        fill(circle(x, y, radius), color(0x34353A), color(0x0C0C0F))
        let center = circle(x, y, radius * 0.56)
        fill(center, color(0x0D0D10), color(0x303136))
        stroke(center, color(0x000000, 0.8), width: radius * 0.015)
        setFillColor(color(0xFFFFFF))
        let offset = radius * 0.79
        for (dx, dy) in [(0, offset), (0, -offset), (offset, 0), (-offset, 0)] {
            addPath(circle(x + dx, y + dy, radius * 0.06))
        }
        fillPath()
    }
}

func draw(_ ctx: CGContext, scale: CGFloat) {
    ctx.scaleBy(x: scale, y: scale)

    // Apple's macOS grid: an 824pt rounded square, inset 100.
    let body = roundedRect(CGRect(x: 100, y: 100, width: 824, height: 824), 185)
    ctx.dropShadow(body, y: -12, blur: 28, alpha: 0.35, scale: scale)
    ctx.fill(body, color(0xFFB03A), color(0xF0382E), from: CGPoint(x: 250, y: 924), to: CGPoint(x: 780, y: 100))

    // The remote, centered on the origin
    ctx.saveGState()
    ctx.addPath(body)
    ctx.clip()
    ctx.translateBy(x: 512, y: 512)
    ctx.rotate(by: -0.42)
    let remote = roundedRect(CGRect(x: -142, y: -350, width: 284, height: 700), 76)
    ctx.dropShadow(remote, y: -16, blur: 46, alpha: 0.42, scale: scale)
    ctx.fill(remote, color(0xFFFFFF), color(0xBFC2C9))
    ctx.clickpad(x: 0, y: 200, radius: 112)
    for (x, y) in [(-62, 18), (62, 18), (-62, -106), (-62, -230)] as [(CGFloat, CGFloat)] {
        ctx.button(circle(x, y, 48))
    }
    ctx.button(roundedRect(CGRect(x: 14, y: -278, width: 96, height: 220), 48))  // volume
    ctx.restoreGState()

    ctx.stroke(body, color(0xFFFFFF, 0.12), width: 3)
}

func writePNG(_ pixels: Int, to path: String) throws {
    let ctx = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                        space: sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.interpolationQuality = .high
    draw(ctx, scale: CGFloat(pixels) / 1024)
    let png = NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using: .png, properties: [:])!
    try png.write(to: URL(fileURLWithPath: path))
}

// The set's Contents.json already lists these names.
for size in [16, 32, 128, 256, 512] {
    try writePNG(size, to: "\(iconSet)/icon_\(size)x\(size).png")
    try writePNG(size * 2, to: "\(iconSet)/icon_\(size)x\(size)@2x.png")
}
try writePNG(256, to: "docs/icon.png")
