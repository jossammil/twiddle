// Renders the 1024×1024 app icon. Run: swift scripts/make-icon.swift <output.png>
import AppKit

let size = 1024.0
let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.png"

let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size),
                           bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                           colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let ctx = NSGraphicsContext.current!.cgContext

// Background
let bg = NSGradient(colors: [NSColor(red: 0.13, green: 0.14, blue: 0.17, alpha: 1),
                             NSColor(red: 0.05, green: 0.055, blue: 0.07, alpha: 1)])!
bg.draw(in: NSRect(x: 0, y: 0, width: size, height: size), angle: -90)

let mint = NSColor(red: 0.27, green: 0.85, blue: 0.66, alpha: 1)

// Trackpad slab
let pad = NSRect(x: 212, y: 250, width: 600, height: 520)
let padPath = NSBezierPath(roundedRect: pad, xRadius: 70, yRadius: 70)
NSColor(red: 0.2, green: 0.215, blue: 0.25, alpha: 1).setFill()
padPath.fill()
NSColor.white.withAlphaComponent(0.08).setStroke()
padPath.lineWidth = 6
padPath.stroke()

// Click buttons under the pad
for x in [212.0, 532.0] {
    let b = NSBezierPath(roundedRect: NSRect(x: x, y: 150, width: 280, height: 72), xRadius: 30, yRadius: 30)
    NSColor(red: 0.2, green: 0.215, blue: 0.25, alpha: 1).setFill()
    b.fill()
}

// The "twiddle": a looping finger trail
ctx.saveGState()
let trail = NSBezierPath()
trail.move(to: NSPoint(x: 300, y: 380))
trail.curve(to: NSPoint(x: 520, y: 600), controlPoint1: NSPoint(x: 330, y: 560), controlPoint2: NSPoint(x: 430, y: 660))
trail.curve(to: NSPoint(x: 560, y: 430), controlPoint1: NSPoint(x: 610, y: 540), controlPoint2: NSPoint(x: 640, y: 440))
trail.curve(to: NSPoint(x: 700, y: 640), controlPoint1: NSPoint(x: 480, y: 420), controlPoint2: NSPoint(x: 560, y: 660))
trail.lineWidth = 34
trail.lineCapStyle = .round
trail.lineJoinStyle = .round
ctx.setShadow(offset: .zero, blur: 40, color: mint.withAlphaComponent(0.7).cgColor)
mint.setStroke()
trail.stroke()
ctx.restoreGState()

// Fingertip
let tip = NSBezierPath(ovalIn: NSRect(x: 668, y: 608, width: 64, height: 64))
NSColor.white.setFill()
tip.fill()

NSGraphicsContext.current = nil
let png = rep.representation(using: .png, properties: [:])!
try! png.write(to: URL(fileURLWithPath: out))
print("wrote \(out)")
