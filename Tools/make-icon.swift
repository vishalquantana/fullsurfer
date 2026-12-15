import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let size = 1024
let space = CGColorSpaceCreateDeviceRGB()
let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                    space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!

func rgb(_ hex: Int, _ a: CGFloat = 1) -> CGColor {
    CGColor(red: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255,
            blue: CGFloat(hex & 0xff) / 255, alpha: a)
}

// Background: navy, a little lighter at the top.
let bg = CGGradient(colorsSpace: space, colors: [rgb(0x1B2A4A), rgb(0x0A1122)] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(bg, start: CGPoint(x: 0, y: 1024), end: CGPoint(x: 0, y: 0), options: [])

// A soft glow behind the centre card.
let glow = CGGradient(colorsSpace: space, colors: [rgb(0xC25C33, 0.35), rgb(0xC25C33, 0)] as CFArray, locations: [0, 1])!
ctx.drawRadialGradient(glow, startCenter: CGPoint(x: 512, y: 520), startRadius: 0,
                       endCenter: CGPoint(x: 512, y: 520), endRadius: 520, options: [])

// Side cards: trapezoids, taller at the outer edge, as if angled toward the viewer.
func side(mirror: Bool, inner: CGFloat, outer: CGFloat, innerH: CGFloat, outerH: CGFloat, color: CGColor) {
    let cy: CGFloat = 520
    func x(_ v: CGFloat) -> CGFloat { mirror ? 1024 - v : v }
    let p = CGMutablePath()
    p.move(to: CGPoint(x: x(inner), y: cy - innerH / 2))
    p.addLine(to: CGPoint(x: x(inner), y: cy + innerH / 2))
    p.addLine(to: CGPoint(x: x(outer), y: cy + outerH / 2))
    p.addLine(to: CGPoint(x: x(outer), y: cy - outerH / 2))
    p.closeSubpath()
    ctx.setFillColor(color)
    ctx.setStrokeColor(color)
    ctx.setLineWidth(44)
    ctx.setLineJoin(.round)
    ctx.addPath(p)
    ctx.drawPath(using: .fillStroke)
}
for mirror in [false, true] {
    side(mirror: mirror, inner: 300, outer: 120, innerH: 330, outerH: 520, color: rgb(0xC25C33))
}

// Centre card, facing the viewer.
let card = CGRect(x: 362, y: 290, width: 300, height: 460)
ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 40, color: rgb(0x000000, 0.45))
ctx.setFillColor(rgb(0xF4EFE6))
ctx.addPath(CGPath(roundedRect: card, cornerWidth: 46, cornerHeight: 46, transform: nil))
ctx.fillPath()
ctx.setShadow(offset: .zero, blur: 0, color: nil)

// A wave across the centre card.
let wave = CGMutablePath()
wave.move(to: CGPoint(x: 400, y: 500))
wave.addCurve(to: CGPoint(x: 512, y: 520), control1: CGPoint(x: 440, y: 560), control2: CGPoint(x: 475, y: 560))
wave.addCurve(to: CGPoint(x: 624, y: 540), control1: CGPoint(x: 549, y: 480), control2: CGPoint(x: 584, y: 480))
ctx.setStrokeColor(rgb(0x1B2A4A))
ctx.setLineWidth(30)
ctx.setLineCap(.round)
ctx.addPath(wave)
ctx.strokePath()

let out = URL(fileURLWithPath: CommandLine.arguments[1])
let dest = CGImageDestinationCreateWithURL(out as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
CGImageDestinationFinalize(dest)
