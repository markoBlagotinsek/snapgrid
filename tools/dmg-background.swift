// Draws the background of the installer disk image window: an arrow from the app to the
// Applications folder and a one-line hint.
// Usage: swift tools/dmg-background.swift <AppName> <out.png> <scale>
// The window is 640×400 points; the app icon sits at (170, 190) and Applications at (470, 190).
import AppKit

let args = CommandLine.arguments
let name = args[1], out = args[2], scale = CGFloat(Double(args[3]) ?? 1)
let size = NSSize(width: 640, height: 400)

let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale),
                           bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                           colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
rep.size = size
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

// Soft light background.
NSGradient(starting: NSColor(white: 0.98, alpha: 1), ending: NSColor(white: 0.92, alpha: 1))!
    .draw(in: NSRect(origin: .zero, size: size), angle: -90)

// Arrow between the two icons (y is measured from the bottom here; icons are 190 pt from the top).
let y = size.height - 190
let arrow = NSBezierPath()
arrow.move(to: NSPoint(x: 262, y: y))
arrow.line(to: NSPoint(x: 372, y: y))
arrow.move(to: NSPoint(x: 356, y: y + 14))
arrow.line(to: NSPoint(x: 374, y: y))
arrow.line(to: NSPoint(x: 356, y: y - 14))
arrow.lineWidth = 4
arrow.lineCapStyle = .round
arrow.lineJoinStyle = .round
NSColor(white: 0.55, alpha: 1).setStroke()
arrow.stroke()

// Hint under the icons.
let hint = "Drag \(name) to Applications to install" as NSString
let para = NSMutableParagraphStyle()
para.alignment = .center
hint.draw(in: NSRect(x: 0, y: 70, width: size.width, height: 24), withAttributes: [
    .font: NSFont.systemFont(ofSize: 15, weight: .medium),
    .foregroundColor: NSColor(white: 0.35, alpha: 1),
    .paragraphStyle: para,
])

NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
