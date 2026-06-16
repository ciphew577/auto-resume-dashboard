import AppKit

let size: CGFloat = 1024
let img = NSImage(size: NSSize(width: size, height: size))
img.lockFocus()
let ctx = NSGraphicsContext.current!.cgContext

// Background: rounded-square teal-green gradient
let rect = CGRect(x: 0, y: 0, width: size, height: size)
let path = CGPath(roundedRect: rect, cornerWidth: 180, cornerHeight: 180, transform: nil)
ctx.saveGState()
ctx.addPath(path)
ctx.clip()
let colors = [
    NSColor(red: 0.08, green: 0.34, blue: 0.30, alpha: 1).cgColor,
    NSColor(red: 0.18, green: 0.62, blue: 0.45, alpha: 1).cgColor
] as CFArray
let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1])!
ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: size), end: CGPoint(x: size, y: 0), options: [])

// Big white refresh-arrow ring (open at top-right)
ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.95).cgColor)
ctx.setLineWidth(80)
ctx.setLineCap(.round)
let cx = size/2, cy = size/2, r: CGFloat = 320
// Arc from 150° to 60° (gap on top-right where the arrowhead lives)
ctx.addArc(center: CGPoint(x: cx, y: cy), radius: r,
           startAngle: CGFloat.pi * 5/6, endAngle: CGFloat.pi/3, clockwise: false)
ctx.strokePath()

// Arrowhead: triangle at the end of the open arc, pointing into the gap
ctx.setFillColor(NSColor.white.withAlphaComponent(0.95).cgColor)
let endAngle = CGFloat.pi / 3
let tipR: CGFloat = r + 80
let baseR: CGFloat = r - 80
let tipX = cx + cos(endAngle) * tipR
let tipY = cy + sin(endAngle) * tipR
let baseInner = CGPoint(x: cx + cos(endAngle) * baseR, y: cy + sin(endAngle) * baseR)
let perp = endAngle + .pi/2
let baseW: CGFloat = 100
let baseLeft = CGPoint(x: baseInner.x + cos(perp) * baseW, y: baseInner.y + sin(perp) * baseW)
let baseRight = CGPoint(x: baseInner.x - cos(perp) * baseW, y: baseInner.y - sin(perp) * baseW)
ctx.move(to: CGPoint(x: tipX, y: tipY))
ctx.addLine(to: baseLeft)
ctx.addLine(to: baseRight)
ctx.closePath()
ctx.fillPath()

ctx.restoreGState()
img.unlockFocus()

// Save as PNG
let url = URL(fileURLWithPath: "/tmp/ARD-1024.png")
let tiff = img.tiffRepresentation!
let bitmap = NSBitmapImageRep(data: tiff)!
let png = bitmap.representation(using: .png, properties: [:])!
try! png.write(to: url)
print("wrote /tmp/ARD-1024.png")
