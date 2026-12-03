// Draws the app icon and the login screen's logo. Run from the repository root:
//   swift tools/DrawAppIcon.swift
import AppKit
import CoreGraphics

let S: CGFloat = 1024
let ink = CGColor(red: 0.17, green: 0.15, blue: 0.13, alpha: 1)
let plum = CGColor(red: 0.56, green: 0.21, blue: 0.34, alpha: 1)

struct RNG { var s: UInt64; mutating func next() -> CGFloat { s = s &* 6364136223846793005 &+ 1442695040888963407; return CGFloat((s >> 33) % 100000) / 100000 } }

func canvas(_ draw: (CGContext) -> Void) -> CGImage {
    let ctx = CGContext(data: nil, width: Int(S), height: Int(S), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    ctx.translateBy(x: 0, y: S); ctx.scaleBy(x: 1, y: -1)  // top-left origin
    draw(ctx)
    return ctx.makeImage()!
}

func specks(_ ctx: CGContext, count: Int, light: Bool, seed: UInt64) {
    var r = RNG(s: seed)
    for _ in 0..<count {
        let d = 1.5 + r.next() * 3
        let a = 0.05 + r.next() * 0.08
        ctx.setFillColor(light ? CGColor(gray: 1, alpha: a) : CGColor(gray: 0, alpha: a))
        ctx.fillEllipse(in: CGRect(x: r.next() * S, y: r.next() * S, width: d, height: d))
    }
}


func note(_ ctx: CGContext, at c: CGPoint, scale k: CGFloat, color: CGColor) {
    ctx.setFillColor(color)
    // head
    ctx.saveGState()
    ctx.translateBy(x: c.x - 40 * k, y: c.y + 70 * k)
    ctx.rotate(by: -0.35)
    ctx.fillEllipse(in: CGRect(x: -48 * k, y: -34 * k, width: 96 * k, height: 68 * k))
    ctx.restoreGState()
    // stem
    ctx.fill(CGRect(x: c.x + 2 * k, y: c.y - 110 * k, width: 22 * k, height: 180 * k))
    // flag
    let f = CGMutablePath()
    f.move(to: CGPoint(x: c.x + 2 * k, y: c.y - 110 * k))
    f.addLine(to: CGPoint(x: c.x + 100 * k, y: c.y - 130 * k))
    f.addLine(to: CGPoint(x: c.x + 100 * k, y: c.y - 85 * k))
    f.addLine(to: CGPoint(x: c.x + 2 * k, y: c.y - 65 * k))
    f.closeSubpath()
    ctx.addPath(f); ctx.fillPath()
}

func ticketPath(_ rect: CGRect, notchX: CGFloat, notchR: CGFloat, corner: CGFloat) -> CGPath {
    let base = CGPath(roundedRect: rect, cornerWidth: corner, cornerHeight: corner, transform: nil)
    let notches = CGMutablePath()
    notches.addEllipse(in: CGRect(x: notchX - notchR, y: rect.minY - notchR, width: notchR * 2, height: notchR * 2))
    notches.addEllipse(in: CGRect(x: notchX - notchR, y: rect.maxY - notchR, width: notchR * 2, height: notchR * 2))
    return base.subtracting(notches)
}

func text(_ ctx: CGContext, _ s: String, font: String, size: CGFloat, color: NSColor, at p: CGPoint, kern: CGFloat = 0) {
    let attr = NSAttributedString(string: s, attributes: [.font: NSFont(name: font, size: size) ?? NSFont.boldSystemFont(ofSize: size), .foregroundColor: color, .kern: kern])
    let line = CTLineCreateWithAttributedString(attr)
    let w = CTLineGetTypographicBounds(line, nil, nil, nil)
    ctx.saveGState()
    ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
    ctx.textPosition = CGPoint(x: p.x - CGFloat(w) / 2, y: p.y)
    CTLineDraw(line, ctx)
    ctx.restoreGState()
}

func save(_ img: CGImage, _ name: String) {
    let rep = NSBitmapImageRep(cgImage: img)
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: name))
}

// The icon: a plum ticket with a cream note on ink, matching the app's tickets.
let icon = canvas { ctx in
    ctx.setFillColor(ink); ctx.fill(CGRect(x: 0, y: 0, width: S, height: S))
    specks(ctx, count: 2000, light: true, seed: 2)
    ctx.saveGState()
    ctx.translateBy(x: 512, y: 512); ctx.rotate(by: -0.18); ctx.translateBy(x: -512, y: -512)
    let rect = CGRect(x: 150, y: 300, width: 724, height: 424)
    let notchX = rect.maxX - 190
    ctx.setFillColor(plum); ctx.addPath(ticketPath(rect, notchX: notchX, notchR: 34, corner: 44)); ctx.fillPath()
    ctx.setStrokeColor(CGColor(red: 0.98, green: 0.96, blue: 0.91, alpha: 0.6)); ctx.setLineWidth(8); ctx.setLineDash(phase: 0, lengths: [22, 18])
    ctx.move(to: CGPoint(x: notchX, y: rect.minY + 50)); ctx.addLine(to: CGPoint(x: notchX, y: rect.maxY - 50)); ctx.strokePath()
    ctx.setLineDash(phase: 0, lengths: [])
    note(ctx, at: CGPoint(x: 400, y: 505), scale: 1.05, color: CGColor(red: 0.98, green: 0.96, blue: 0.91, alpha: 1))
    text(ctx, "★", font: "Helvetica-Bold", size: 110, color: NSColor(red: 0.98, green: 0.96, blue: 0.91, alpha: 1), at: CGPoint(x: notchX + 95, y: 550))
    ctx.restoreGState()
}
save(icon, "ConcertTracker/Assets.xcassets/AppIcon.appiconset/AppIcon.png")
save(icon, "ConcertTracker/Assets.xcassets/AppLogo.imageset/AppLogo.png")

