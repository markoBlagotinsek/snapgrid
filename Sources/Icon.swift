import AppKit

/// Lucide "layout-grid" (ISC license, https://lucide.dev/icons/layout-grid), drawn natively:
///   four <rect width="7" height="7" rx="1"/> at (3,3) (14,3) (14,14) (3,14)
/// on a 24×24 grid, stroke-width 2.
enum AppIcon {

    /// Strokes the glyph into `rect` (treated as the 24×24 viewBox). Uses the current stroke color.
    static func drawGlyph(in rect: NSRect, strokeWidth: CGFloat = 2) {
        let s = rect.width / 24
        // SVG y grows downward; AppKit's grows upward, so flip y.
        for (x, y) in [(3.0, 3.0), (14.0, 3.0), (14.0, 14.0), (3.0, 14.0)] {
            let r = NSRect(x: rect.minX + x * s, y: rect.maxY - (y + 7) * s, width: 7 * s, height: 7 * s)
            let cell = NSBezierPath(roundedRect: r, xRadius: s, yRadius: s)
            cell.lineWidth = strokeWidth * s
            cell.lineJoinStyle = .round
            cell.stroke()
        }
    }

    /// Template image for the menu bar (adapts to light/dark automatically).
    static func menuBarImage() -> NSImage {
        let img = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { r in
            NSColor.black.setStroke()
            drawGlyph(in: r)
            return true
        }
        img.isTemplate = true
        return img
    }

    /// Full-colour app icon at `px`×`px` pixels (used to build AppIcon.icns).
    static func renderAppIcon(px: Int) -> Data? {
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        let size = CGFloat(px)

        // macOS Big Sur+ icon grid: 824/1024 body, ~185/1024 corner radius.
        let inset = size * 100 / 1024
        let body = NSRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
        let shape = NSBezierPath(roundedRect: body, xRadius: size * 185 / 1024, yRadius: size * 185 / 1024)

        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.3)
        shadow.shadowBlurRadius = size * 0.02
        shadow.shadowOffset = NSSize(width: 0, height: -size * 0.01)
        shadow.set()
        NSColor.black.setFill()
        shape.fill()
        NSGraphicsContext.restoreGraphicsState()

        NSColor.black.setFill()
        shape.fill()

        NSColor.white.setStroke()
        let glyph = size * 0.56
        drawGlyph(in: NSRect(x: (size - glyph) / 2, y: (size - glyph) / 2, width: glyph, height: glyph))

        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])
    }
}
