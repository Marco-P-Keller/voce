// Renders the Voce app icon (1024×1024) with Core Graphics.
// Usage: swift scripts/make_icon.swift <output.png>
import AppKit
import CoreGraphics

let size: CGFloat = 1024
let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.png"
let cs = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: nil, width: Int(size), height: Int(size), bitsPerComponent: 8, bytesPerRow: 0, space: cs, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
// Flip to top-left origin
ctx.translateBy(x: 0, y: size); ctx.scaleBy(x: 1, y: -1)

func c(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor { CGColor(colorSpace: cs, components: [r, g, b, a])! }
let grad = CGGradient(colorsSpace: cs, colors: [c(0.30, 0.86, 0.69), c(0.0, 0.54, 0.48)] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 0, y: size), options: [])
// soft highlight
let hl = CGGradient(colorsSpace: cs, colors: [c(1, 1, 1, 0.22), c(1, 1, 1, 0)] as CFArray, locations: [0, 1])!
ctx.drawRadialGradient(hl, startCenter: CGPoint(x: size * 0.3, y: size * 0.12), startRadius: 0, endCenter: CGPoint(x: size * 0.3, y: size * 0.12), endRadius: size * 0.8, options: [])

// Bubble geometry (same proportions as MeshBubble in the app)
let w = size * 0.60, h = size * 0.56
let rect = CGRect(x: (size - w) / 2, y: (size - h) / 2 - size * 0.01, width: w, height: h)
let bodyRect = CGRect(x: rect.minX, y: rect.minY, width: w, height: h * 0.84)
let bubble = CGMutablePath()
bubble.addRoundedRect(in: bodyRect, cornerWidth: w * 0.3, cornerHeight: w * 0.3)
let tail = CGMutablePath()
tail.move(to: CGPoint(x: rect.minX + w * 0.22, y: bodyRect.maxY - h * 0.08))
tail.addQuadCurve(to: CGPoint(x: rect.minX + w * 0.08, y: rect.maxY), control: CGPoint(x: rect.minX + w * 0.2, y: rect.maxY - h * 0.04))
tail.addQuadCurve(to: CGPoint(x: rect.minX + w * 0.44, y: bodyRect.maxY - h * 0.02), control: CGPoint(x: rect.minX + w * 0.3, y: rect.maxY - h * 0.02))
tail.closeSubpath()
let shape = bubble.union(tail)
let nodes = [CGPoint(x: rect.minX + w * 0.3, y: rect.minY + h * 0.52), CGPoint(x: rect.minX + w * 0.5, y: rect.minY + h * 0.25), CGPoint(x: rect.minX + w * 0.7, y: rect.minY + h * 0.52)]
let r = w * 0.085
let holes = CGMutablePath()
for n in nodes { holes.addEllipse(in: CGRect(x: n.x - r, y: n.y - r, width: 2 * r, height: 2 * r)) }
let lines = CGMutablePath()
lines.move(to: nodes[0]); lines.addLine(to: nodes[1]); lines.addLine(to: nodes[2]); lines.closeSubpath()
let stroked = lines.copy(strokingWithWidth: w * 0.045, lineCap: .round, lineJoin: .round, miterLimit: 10)
let final = shape.subtracting(holes.union(stroked))

// shadow
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: size * 0.018), blur: size * 0.045, color: c(0, 0.25, 0.2, 0.35))
ctx.addPath(final)
ctx.setFillColor(c(1, 1, 1))
ctx.fillPath()
ctx.restoreGState()

let img = ctx.makeImage()!
let rep = NSBitmapImageRep(cgImage: img)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
print("wrote", out)
