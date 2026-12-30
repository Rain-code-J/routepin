import AppKit

enum Logo {
    static func make(size: CGFloat, inset: CGFloat = 0) -> NSImage {
        NSImage(size: NSSize(width: size, height: size), flipped: true) { _ in
            guard let cg = NSGraphicsContext.current?.cgContext else { return false }
            cg.translateBy(x: inset, y: inset)
            let scale = (size - 2 * inset) / 100
            cg.scaleBy(x: scale, y: scale)
            let tile = NSBezierPath(roundedRect: CGRect(x: 0, y: 0, width: 100, height: 100),
                                    xRadius: 23, yRadius: 23)
            NSGradient(starting: NSColor(srgbRed: 0.12, green: 0.51, blue: 0.98, alpha: 1),
                       ending: NSColor(srgbRed: 0.12, green: 0.25, blue: 0.77, alpha: 1))?
                .draw(in: tile, angle: 78)
            let trail = NSBezierPath()
            trail.lineWidth = 8.5
            trail.lineCapStyle = .round
            trail.move(to: NSPoint(x: 25, y: 75))
            trail.line(to: NSPoint(x: 25, y: 40))
            trail.curve(to: NSPoint(x: 40, y: 25), controlPoint1: NSPoint(x: 25, y: 30),
                        controlPoint2: NSPoint(x: 30, y: 25))
            trail.line(to: NSPoint(x: 65, y: 25))
            trail.move(to: NSPoint(x: 25, y: 75))
            trail.curve(to: NSPoint(x: 44, y: 55), controlPoint1: NSPoint(x: 25, y: 61),
                        controlPoint2: NSPoint(x: 32, y: 55))
            trail.line(to: NSPoint(x: 54, y: 55))
            trail.curve(to: NSPoint(x: 73, y: 74), controlPoint1: NSPoint(x: 66, y: 55),
                        controlPoint2: NSPoint(x: 73, y: 63))
            NSColor.white.setStroke()
            trail.stroke()
            NSColor(srgbRed: 0.50, green: 1, blue: 0.86, alpha: 1).setFill()
            NSBezierPath(ovalIn: NSRect(x: 63, y: 14, width: 22, height: 22)).fill()
            return true
        }
    }
}
