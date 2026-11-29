// Composes App Store screenshots (1320×2868): headline + subline above a real app screenshot.
// Usage: swift scripts/frame_screens.swift <raw.png> <out.png> "<headline>" "<subline>"
import AppKit

let args = CommandLine.arguments
let raw = NSImage(contentsOfFile: args[1])!
let out = args[2], title = args[3], sub = args[4]
let W: CGFloat = 1320, H: CGFloat = 2868
let cs = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: nil, width: Int(W), height: Int(H), bitsPerComponent: 8, bytesPerRow: 0, space: cs, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
func c(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor { CGColor(colorSpace: cs, components: [r, g, b, a])! }
let grad = CGGradient(colorsSpace: cs, colors: [c(0.30, 0.86, 0.69), c(0.0, 0.50, 0.44)] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: H), end: CGPoint(x: W, y: 0), options: [])

let g = NSGraphicsContext(cgContext: ctx, flipped: false)
NSGraphicsContext.current = g
let para = NSMutableParagraphStyle(); para.alignment = .center; para.lineBreakMode = .byWordWrapping
func draw(_ s: String, size: CGFloat, weight: NSFont.Weight, alpha: CGFloat, top: CGFloat, height: CGFloat) {
    let font = NSFont.systemFont(ofSize: size, weight: weight)
    let attr: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor(white: 1, alpha: alpha), .paragraphStyle: para, .kern: -size * 0.01]
    NSAttributedString(string: s, attributes: attr).draw(with: NSRect(x: 90, y: H - top - height, width: W - 180, height: height), options: [.usesLineFragmentOrigin])
}
var titleSize: CGFloat = 104
while titleSize > 60 {
    let w = NSAttributedString(string: title, attributes: [.font: NSFont.systemFont(ofSize: titleSize, weight: .bold)]).size().width
    if w <= W - 200 { break }
    titleSize -= 2
}
draw(title, size: titleSize, weight: .bold, alpha: 1, top: 170, height: 140)
draw(sub, size: 48, weight: .medium, alpha: 0.9, top: 315, height: 140)

// Device screenshot with rounded corners and shadow
let shotW: CGFloat = 1040, shotH = shotW * raw.size.height / raw.size.width
let rect = CGRect(x: (W - shotW) / 2, y: H - 540 - shotH, width: shotW, height: shotH)
let radius: CGFloat = 92
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -24), blur: 70, color: c(0, 0.2, 0.15, 0.45))
ctx.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
ctx.setFillColor(c(1, 1, 1)); ctx.fillPath()
ctx.restoreGState()
ctx.saveGState()
ctx.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)); ctx.clip()
var r = NSRect(origin: .zero, size: raw.size)
ctx.draw(raw.cgImage(forProposedRect: &r, context: nil, hints: nil)!, in: rect)
ctx.restoreGState()
// thin bezel
ctx.addPath(CGPath(roundedRect: rect.insetBy(dx: -6, dy: -6), cornerWidth: radius + 6, cornerHeight: radius + 6, transform: nil))
ctx.setStrokeColor(c(0.06, 0.12, 0.11, 0.9)); ctx.setLineWidth(12); ctx.strokePath()

let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
