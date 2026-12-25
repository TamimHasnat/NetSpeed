// Draws the app icon: a speed dial with a download and an upload arrow.
import AppKit

let side: CGFloat = 1024
let space = CGColorSpace(name: CGColorSpace.sRGB)!
let c = CGContext(data: nil, width: Int(side), height: Int(side), bitsPerComponent: 8, bytesPerRow: 0, space: space,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
func color(_ v: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: space, components: [CGFloat(v >> 16 & 255) / 255, CGFloat(v >> 8 & 255) / 255, CGFloat(v & 255) / 255, a])!
}

let box = CGRect(x: 100, y: 100, width: 824, height: 824)
let shape = CGPath(roundedRect: box, cornerWidth: 186, cornerHeight: 186, transform: nil)
c.saveGState(); c.setShadow(offset: CGSize(width: 0, height: -14), blur: 34, color: color(0, 0.35))
c.addPath(shape); c.setFillColor(color(0x0F1B2E)); c.fillPath(); c.restoreGState()
c.saveGState(); c.addPath(shape); c.clip()
let background = CGGradient(colorsSpace: space, colors: [color(0x1D3557), color(0x0B1220)] as CFArray, locations: [0, 1])!
c.drawLinearGradient(background, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])
c.restoreGState()

// The dial: a 260-degree track, filled two thirds of the way.
let centre = CGPoint(x: 512, y: 496), radius: CGFloat = 270
let start = CGFloat.pi * 220 / 180, sweep = CGFloat.pi * 260 / 180
func arc(_ upTo: CGFloat, _ colour: CGColor) {
    c.addArc(center: centre, radius: radius, startAngle: start, endAngle: start - sweep * upTo, clockwise: true)
    c.setStrokeColor(colour); c.setLineWidth(58); c.setLineCap(.round); c.strokePath()
}
arc(1, color(0xFFFFFF, 0.14))
arc(0.68, color(0x3BA7F0))

// Download (white) and upload (orange) arrows.
func arrow(x: CGFloat, from: CGFloat, to: CGFloat, _ colour: CGColor) {
    let head: CGFloat = to > from ? -66 : 66
    c.setStrokeColor(colour); c.setLineWidth(50); c.setLineCap(.round); c.setLineJoin(.round)
    c.move(to: CGPoint(x: x, y: from)); c.addLine(to: CGPoint(x: x, y: to)); c.strokePath()
    c.move(to: CGPoint(x: x - 66, y: to + head)); c.addLine(to: CGPoint(x: x, y: to)); c.addLine(to: CGPoint(x: x + 66, y: to + head)); c.strokePath()
}
arrow(x: 432, from: 620, to: 384, color(0xFFFFFF))
arrow(x: 592, from: 384, to: 620, color(0xF2A33A))

let png = NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!
try! png.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
