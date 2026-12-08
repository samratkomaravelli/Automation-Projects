// Draws PhotoTidy's app icon and writes Resources/AppIcon.icns.
// Run from the project folder: swift Tools/make-icon.swift
import AppKit

func draw(_ px: Int) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext
    let s = CGFloat(px) / 1024
    ctx.scaleBy(x: s, y: s)

    // macOS icon grid: 824pt rounded square centred on a 1024 canvas, with a soft shadow.
    let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
    let tilePath = CGPath(roundedRect: tile, cornerWidth: 185, cornerHeight: 185, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: NSColor.black.withAlphaComponent(0.30).cgColor)
    ctx.addPath(tilePath); ctx.setFillColor(NSColor.black.cgColor); ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(tilePath); ctx.clip()
    let bg = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [
        NSColor(srgbRed: 0.16, green: 0.78, blue: 0.74, alpha: 1).cgColor,
        NSColor(srgbRed: 0.18, green: 0.42, blue: 0.93, alpha: 1).cgColor] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(bg, start: CGPoint(x: 150, y: 924), end: CGPoint(x: 874, y: 100), options: [])
    ctx.restoreGState()

    // A photo card, rotated about the tile centre.
    func card(angle: CGFloat, offset: CGPoint, alpha: CGFloat, picture: Bool) {
        ctx.saveGState()
        ctx.translateBy(x: 512 + offset.x, y: 500 + offset.y)
        ctx.rotate(by: angle * .pi / 180)
        let r = CGRect(x: -230, y: -175, width: 460, height: 350)
        ctx.setShadow(offset: CGSize(width: 0, height: -8), blur: 22, color: NSColor.black.withAlphaComponent(0.28).cgColor)
        ctx.addPath(CGPath(roundedRect: r, cornerWidth: 40, cornerHeight: 40, transform: nil))
        ctx.setFillColor(NSColor.white.withAlphaComponent(alpha).cgColor)
        ctx.fillPath()
        ctx.setShadow(offset: .zero, blur: 0, color: nil)
        if picture {
            let inner = r.insetBy(dx: 26, dy: 26)
            let innerPath = CGPath(roundedRect: inner, cornerWidth: 22, cornerHeight: 22, transform: nil)
            ctx.addPath(innerPath); ctx.clip()
            let sky = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [
                NSColor(srgbRed: 0.55, green: 0.82, blue: 1.0, alpha: 1).cgColor,
                NSColor(srgbRed: 0.85, green: 0.94, blue: 1.0, alpha: 1).cgColor] as CFArray, locations: [0, 1])!
            ctx.drawLinearGradient(sky, start: CGPoint(x: 0, y: inner.maxY), end: CGPoint(x: 0, y: inner.minY), options: [])
            // Sun
            ctx.setFillColor(NSColor(srgbRed: 1.0, green: 0.80, blue: 0.25, alpha: 1).cgColor)
            ctx.fillEllipse(in: CGRect(x: 70, y: 40, width: 80, height: 80))
            // Mountains
            ctx.setFillColor(NSColor(srgbRed: 0.20, green: 0.62, blue: 0.45, alpha: 1).cgColor)
            ctx.move(to: CGPoint(x: inner.minX, y: inner.minY))
            ctx.addLine(to: CGPoint(x: -95, y: 45))
            ctx.addLine(to: CGPoint(x: 10, y: -55))
            ctx.addLine(to: CGPoint(x: 90, y: 5))
            ctx.addLine(to: CGPoint(x: inner.maxX, y: -95))
            ctx.addLine(to: CGPoint(x: inner.maxX, y: inner.minY))
            ctx.closePath(); ctx.fillPath()
        }
        ctx.restoreGState()
    }
    card(angle: 10, offset: CGPoint(x: 55, y: 50), alpha: 0.75, picture: false)
    card(angle: -4, offset: CGPoint(x: -30, y: -40), alpha: 1, picture: true)

    // Sparkle: "tidied up".
    func sparkle(at c: CGPoint, r: CGFloat) {
        let p = CGMutablePath()
        let k = r * 0.22
        p.move(to: CGPoint(x: c.x, y: c.y + r))
        p.addQuadCurve(to: CGPoint(x: c.x + r, y: c.y), control: CGPoint(x: c.x + k, y: c.y + k))
        p.addQuadCurve(to: CGPoint(x: c.x, y: c.y - r), control: CGPoint(x: c.x + k, y: c.y - k))
        p.addQuadCurve(to: CGPoint(x: c.x - r, y: c.y), control: CGPoint(x: c.x - k, y: c.y - k))
        p.addQuadCurve(to: CGPoint(x: c.x, y: c.y + r), control: CGPoint(x: c.x - k, y: c.y + k))
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -4), blur: 12, color: NSColor.black.withAlphaComponent(0.25).cgColor)
        ctx.addPath(p)
        ctx.setFillColor(NSColor(srgbRed: 1.0, green: 0.86, blue: 0.30, alpha: 1).cgColor)
        ctx.fillPath()
        ctx.restoreGState()
    }
    sparkle(at: CGPoint(x: 735, y: 735), r: 95)
    sparkle(at: CGPoint(x: 820, y: 600), r: 42)

    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let fm = FileManager.default
let set = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("AppIcon.iconset")
try? fm.removeItem(at: set)
try! fm.createDirectory(at: set, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = scale == 1 ? "icon_\(base)x\(base).png" : "icon_\(base)x\(base)@2x.png"
        try! draw(base * scale).representation(using: .png, properties: [:])!.write(to: set.appendingPathComponent(name))
    }
}
try! fm.createDirectory(atPath: "Resources", withIntermediateDirectories: true)
try! draw(1024).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "Resources/AppIcon-1024.png"))
let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", set.path, "-o", "Resources/AppIcon.icns"]
try! p.run(); p.waitUntilExit()
print(p.terminationStatus == 0 ? "Wrote Resources/AppIcon.icns" : "iconutil failed")
