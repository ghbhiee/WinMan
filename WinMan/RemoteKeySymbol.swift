import AppKit

// Shared vector artwork. Coordinates are in points, with the origin at bottom left.
enum RemoteKeySymbol {
    static func draw(active: Bool, ink: NSColor) {
        let base = NSBezierPath(
            roundedRect: NSRect(x: 0.95, y: 2.1, width: 17.7, height: 11.6), xRadius: 2.25, yRadius: 2.25)
        ink.set()
        if active {
            base.fill()
        } else {
            base.lineWidth = 1.55
            base.stroke()
        }
        let context = NSGraphicsContext.current!.cgContext
        context.saveGState()
        context.setBlendMode(.clear)
        NSBezierPath(rect: NSRect(x: 11.3, y: 8.0, width: 10, height: 10)).fill()
        context.restoreGState()
        context.saveGState()
        if active { context.setBlendMode(.clear) }
        for x in [3.0, 6.1, 9.2] {
            NSBezierPath(roundedRect: NSRect(x: x, y: 9.4, width: 1.8, height: 1.8), xRadius: 0.4, yRadius: 0.4)
                .fill()
        }
        for x in [3.0, 6.1, 9.2, 12.3, 15.4] {
            NSBezierPath(roundedRect: NSRect(x: x, y: 6.5, width: 1.7, height: 1.55), xRadius: 0.35, yRadius: 0.35)
                .fill()
        }
        NSBezierPath(roundedRect: NSRect(x: 5.6, y: 3.85, width: 8.4, height: 1.45), xRadius: 0.55, yRadius: 0.55)
            .fill()
        context.restoreGState()
        let arrow = NSBezierPath()
        arrow.move(to: NSPoint(x: 13.55, y: 10.05))
        arrow.line(to: NSPoint(x: 19.65, y: 16.15))
        arrow.move(to: NSPoint(x: 14.65, y: 16.15))
        arrow.line(to: NSPoint(x: 19.65, y: 16.15))
        arrow.line(to: NSPoint(x: 19.65, y: 11.15))
        arrow.lineWidth = 1.85
        arrow.lineCapStyle = .round
        arrow.lineJoinStyle = .round
        arrow.stroke()
    }
    static func menuIcon(active: Bool) -> NSImage {
        let image = NSImage(size: NSSize(width: 21, height: 18), flipped: false) { _ in
            draw(active: active, ink: .black)
            return true
        }
        image.isTemplate = true
        return image
    }
}
