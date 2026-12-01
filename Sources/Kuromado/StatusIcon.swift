import AppKit

// The Lock-on mark for the menu bar: HUD corner brackets locked onto one tile
// with cut corners. Normally a template image, so macOS tints it for light and
// dark bars. With `attention` it carries an amber dot, which a template can't,
// so it draws in the bar's label colour itself.
enum StatusIcon {
    static func make(attention: Bool = false) -> NSImage {
        let image = draw(attention ? .labelColor : .black, attention: attention)
        image.isTemplate = !attention
        image.accessibilityDescription = "Kuromado"
        return image
    }

    // In one colour, for the HUD bar, the prompt and the key sheet.
    static func mark(_ ink: NSColor) -> NSImage { draw(ink, attention: false) }

    private static func draw(_ ink: NSColor, attention: Bool) -> NSImage {
        NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
            func path(_ points: [(CGFloat, CGFloat)], closed: Bool) -> NSBezierPath {
                let p = NSBezierPath()
                p.move(to: NSPoint(x: points[0].0, y: points[0].1))
                for q in points.dropFirst() { p.line(to: NSPoint(x: q.0, y: q.1)) }
                if closed { p.close() }
                p.lineJoinStyle = .miter
                return p
            }
            ink.set()
            // Half-point inset, so 1.5 pt strokes land on whole pixels at 2x.
            let (lo, hi, arm): (CGFloat, CGFloat, CGFloat) = (1.75, 16.25, 4.25)
            var corners = [(lo, lo, 1.0, 1.0), (hi, lo, -1, 1), (lo, hi, 1, -1)]
            // The dot takes the last bracket's corner.
            if !attention { corners.append((hi, hi, -1, -1)) }
            for (x, y, dx, dy) in corners {
                let b = path([(x, y + dy * arm), (x, y), (x + dx * arm, y)], closed: false)
                b.lineWidth = 1.5
                b.lineCapStyle = .square
                b.stroke()
            }
            path([(7, 5), (13, 5), (13, 11), (11, 13), (5, 13), (5, 7)], closed: true).fill()
            if attention {
                NSColor.systemOrange.setFill()
                NSBezierPath(ovalIn: NSRect(x: 12.5, y: 12.5, width: 5.5, height: 5.5)).fill()
            }
            return true
        }
    }
}
