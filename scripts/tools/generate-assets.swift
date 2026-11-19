// Generates the application icon (AppIcon.iconset) and the DMG background artwork.
//
// Usage: generate-assets <output-dir> <version>
// Produces:
//   <out>/AppIcon.iconset/icon_*.png   (convert with `iconutil -c icns`)
//   <out>/dmg-background.png           (660x420 @1x)
//   <out>/dmg-background@2x.png        (1320x840 @2x)
//
// All artwork is original and drawn procedurally with CoreGraphics.
import AppKit
import CoreGraphics
import Foundation

let args = CommandLine.arguments
guard args.count >= 3 else {
    FileHandle.standardError.write(Data("usage: generate-assets <output-dir> <version>\n".utf8))
    exit(2)
}
let outDir = URL(fileURLWithPath: args[1], isDirectory: true)
let version = args[2]
try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

func makeContext(_ w: Int, _ h: Int) -> CGContext? {
    CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
              space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
}

func writePNG(_ image: CGImage, to url: URL) throws {
    let rep = NSBitmapImageRep(cgImage: image)
    guard let data = rep.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "assets", code: 1, userInfo: [NSLocalizedDescriptionKey: "PNG encode failed"])
    }
    try data.write(to: url)
}

func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: r / 255, green: g / 255, blue: b / 255, alpha: a)
}

/// Continuous-corner "squircle" path approximating the macOS icon shape.
func squirclePath(in rect: CGRect) -> CGPath {
    let r = rect.width * 0.225
    return CGPath(roundedRect: rect, cornerWidth: r, cornerHeight: r, transform: nil)
}

/// Draws the Nexus icon: a deep indigo tile, a glowing orbit ring and a downward arrow made
/// of parallel "segment" bars (symbolising multi-connection downloads).
func drawIcon(size: Int) -> CGImage? {
    guard let ctx = makeContext(size, size) else { return nil }
    let s = CGFloat(size)
    let inset = s * 0.098 // Apple grid: 824/1024 body
    let body = CGRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)

    // Drop shadow
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.012), blur: s * 0.03, color: color(0, 0, 0, 0.35))
    ctx.addPath(squirclePath(in: body))
    ctx.setFillColor(color(30, 27, 75))
    ctx.fillPath()
    ctx.restoreGState()

    // Background gradient
    ctx.saveGState()
    ctx.addPath(squirclePath(in: body))
    ctx.clip()
    let bg = CGGradient(colorsSpace: nil, colors: [color(76, 29, 149), color(37, 99, 235), color(14, 165, 233)] as CFArray,
                        locations: [0, 0.6, 1])
    if let bg {
        ctx.drawLinearGradient(bg, start: CGPoint(x: body.minX, y: body.maxY), end: CGPoint(x: body.maxX, y: body.minY), options: [])
    }
    // Soft highlight
    let hl = CGGradient(colorsSpace: nil, colors: [color(255, 255, 255, 0.28), color(255, 255, 255, 0)] as CFArray, locations: [0, 1])
    if let hl {
        ctx.drawRadialGradient(hl, startCenter: CGPoint(x: body.midX - s * 0.15, y: body.maxY - s * 0.12), startRadius: 0,
                               endCenter: CGPoint(x: body.midX - s * 0.15, y: body.maxY - s * 0.12), endRadius: s * 0.6, options: [])
    }

    // Orbit ring
    let center = CGPoint(x: body.midX, y: body.midY + s * 0.01)
    let ringR = s * 0.30
    ctx.setLineWidth(s * 0.028)
    ctx.setStrokeColor(color(255, 255, 255, 0.22))
    ctx.addArc(center: center, radius: ringR, startAngle: 0, endAngle: .pi * 2, clockwise: false)
    ctx.strokePath()
    ctx.setStrokeColor(color(125, 211, 252, 0.95))
    ctx.setLineCap(.round)
    ctx.addArc(center: center, radius: ringR, startAngle: .pi * 0.15, endAngle: .pi * 0.85, clockwise: false)
    ctx.strokePath()

    // Segment bars forming the arrow shaft (3 parallel streams, centre tallest)
    let barW = s * 0.042
    let gap = s * 0.026
    let shaftTop = center.y + s * 0.2
    let shaftBottom = center.y - s * 0.04
    let totalW = 3 * barW + 2 * gap
    for i in 0..<3 {
        let x = center.x - totalW / 2 + CGFloat(i) * (barW + gap)
        let stagger = CGFloat([0.07, 0.0, 0.07][i]) * s
        let rect = CGRect(x: x, y: shaftBottom, width: barW, height: shaftTop - shaftBottom - stagger)
        ctx.addPath(CGPath(roundedRect: rect, cornerWidth: barW / 2, cornerHeight: barW / 2, transform: nil))
    }
    ctx.setFillColor(color(255, 255, 255))
    ctx.fillPath()

    // Arrow head
    let headW = s * 0.30
    let headH = s * 0.15
    let tip = CGPoint(x: center.x, y: shaftBottom - headH)
    ctx.move(to: CGPoint(x: center.x - headW / 2, y: shaftBottom + s * 0.01))
    ctx.addLine(to: CGPoint(x: center.x + headW / 2, y: shaftBottom + s * 0.01))
    ctx.addLine(to: tip)
    ctx.closePath()
    ctx.setFillColor(color(255, 255, 255))
    ctx.fillPath()

    // Landing tray
    let trayW = s * 0.36
    let tray = CGRect(x: center.x - trayW / 2, y: tip.y - s * 0.075, width: trayW, height: s * 0.036)
    ctx.addPath(CGPath(roundedRect: tray, cornerWidth: s * 0.018, cornerHeight: s * 0.018, transform: nil))
    ctx.setFillColor(color(125, 211, 252))
    ctx.fillPath()
    ctx.restoreGState()

    // Hairline border
    ctx.addPath(squirclePath(in: body.insetBy(dx: s * 0.002, dy: s * 0.002)))
    ctx.setStrokeColor(color(255, 255, 255, 0.18))
    ctx.setLineWidth(max(1, s * 0.004))
    ctx.strokePath()
    return ctx.makeImage()
}

// MARK: Icon set
let iconset = outDir.appendingPathComponent("AppIcon.iconset", isDirectory: true)
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
let specs: [(String, Int)] = [
    ("icon_16x16.png", 16), ("icon_16x16@2x.png", 32), ("icon_32x32.png", 32), ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128), ("icon_128x128@2x.png", 256), ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512), ("icon_512x512.png", 512), ("icon_512x512@2x.png", 1024),
]
for (name, px) in specs {
    guard let img = drawIcon(size: px) else { exit(1) }
    try writePNG(img, to: iconset.appendingPathComponent(name))
}

// MARK: DMG background
func drawBackground(scale: CGFloat) -> CGImage? {
    let w = Int(660 * scale), h = Int(420 * scale)
    guard let ctx = makeContext(w, h) else { return nil }
    let W = CGFloat(w), H = CGFloat(h)
    let g = CGGradient(colorsSpace: nil, colors: [color(248, 250, 252), color(226, 232, 240)] as CFArray, locations: [0, 1])
    if let g { ctx.drawLinearGradient(g, start: CGPoint(x: 0, y: H), end: CGPoint(x: 0, y: 0), options: []) }

    // Accent band at the top
    let band = CGGradient(colorsSpace: nil, colors: [color(76, 29, 149), color(37, 99, 235)] as CFArray, locations: [0, 1])
    ctx.saveGState()
    ctx.clip(to: CGRect(x: 0, y: H - 86 * scale, width: W, height: 86 * scale))
    if let band { ctx.drawLinearGradient(band, start: CGPoint(x: 0, y: H), end: CGPoint(x: W, y: H), options: []) }
    ctx.restoreGState()

    let nsctx = NSGraphicsContext(cgContext: ctx, flipped: false)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = nsctx
    let title: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 24 * scale, weight: .semibold), .foregroundColor: NSColor.white,
    ]
    NSAttributedString(string: "Nexus Download Manager", attributes: title)
        .draw(at: CGPoint(x: 32 * scale, y: H - 50 * scale))
    let sub: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 12 * scale, weight: .regular), .foregroundColor: NSColor(white: 1, alpha: 0.85),
    ]
    NSAttributedString(string: "Version \(version) · Native for Apple silicon", attributes: sub)
        .draw(at: CGPoint(x: 33 * scale, y: H - 72 * scale))

    let hint: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 14 * scale, weight: .medium),
        .foregroundColor: NSColor(srgbRed: 51 / 255, green: 65 / 255, blue: 85 / 255, alpha: 1),
    ]
    let hintText = NSAttributedString(string: "Drag Nexus to the Applications folder to install", attributes: hint)
    let hs = hintText.size()
    hintText.draw(at: CGPoint(x: (W - hs.width) / 2, y: 46 * scale))
    NSGraphicsContext.restoreGraphicsState()

    // Arrow between the icon positions (icons centred at x=170 and x=490, y=200 from top)
    let y = H - 200 * scale
    ctx.setStrokeColor(color(100, 116, 139, 0.9))
    ctx.setLineWidth(4 * scale)
    ctx.setLineCap(.round)
    ctx.setLineDash(phase: 0, lengths: [10 * scale, 9 * scale])
    ctx.move(to: CGPoint(x: 262 * scale, y: y))
    ctx.addLine(to: CGPoint(x: 384 * scale, y: y))
    ctx.strokePath()
    ctx.setLineDash(phase: 0, lengths: [])
    ctx.move(to: CGPoint(x: 400 * scale, y: y))
    ctx.addLine(to: CGPoint(x: 380 * scale, y: y + 14 * scale))
    ctx.addLine(to: CGPoint(x: 380 * scale, y: y - 14 * scale))
    ctx.closePath()
    ctx.setFillColor(color(100, 116, 139, 0.9))
    ctx.fillPath()
    return ctx.makeImage()
}

for (scale, name) in [(CGFloat(1), "dmg-background.png"), (CGFloat(2), "dmg-background@2x.png")] {
    guard let img = drawBackground(scale: scale) else { exit(1) }
    try writePNG(img, to: outDir.appendingPathComponent(name))
}
print("assets written to \(outDir.path)")
