import AppKit
import KurodeckCore

// The Lock-on mark for the menu bar: HUD corner brackets locked onto one tile
// with cut corners. Normally a template image, so macOS tints it for light and
// dark bars. With `attention` it carries an amber dot, which a template can't,
// so it draws in the bar's label colour itself.
enum StatusIcon {
    static func make(attention: Bool = false) -> NSImage {
        let image = draw(attention ? .labelColor : .black, attention: attention)
        image.isTemplate = !attention
        image.accessibilityDescription = "Kurodeck"
        return image
    }

    // The Bluetooth rune at the bar's 11 pt symbol size, as a template so the
    // bar tints it like the SF Symbols beside it.
    static func bluetooth() -> NSImage {
        let image = NSImage(size: NSSize(width: 8, height: 12), flipped: true) { _ in
            let p = NSBezierPath()
            for (i, (x, y)) in [(1.2, 3.6), (6.6, 8.4), (4, 11), (4, 1), (6.6, 3.6), (1.2, 8.4)].enumerated() {
                i == 0 ? p.move(to: NSPoint(x: x, y: y)) : p.line(to: NSPoint(x: x, y: y))
            }
            p.lineWidth = 1.3
            p.lineJoinStyle = .miter
            p.lineCapStyle = .round
            NSColor.black.setStroke()
            p.stroke()
            return true
        }
        image.isTemplate = true
        return image
    }

    // Icons SF Symbols lacks, which bar items name like any symbol.
    static func drawn(_ name: String) -> NSImage? {
        switch name {
        case HudRow.bluetoothIcon: bluetooth()
        case HudRow.airDropIcon: airDrop()
        case HudRow.slackIcon: slack()
        default: nil
        }
    }

    // Slack's four bars, each with its dot, turned a quarter about the middle.
    static func slack() -> NSImage {
        let image = NSImage(size: NSSize(width: 12, height: 12), flipped: false) { _ in
            guard let cg = NSGraphicsContext.current?.cgContext else { return false }
            for q in 0..<4 {
                var t = CGAffineTransform(translationX: 6, y: 6).rotated(by: CGFloat(q) * .pi / 2).translatedBy(x: -6, y: -6)
                cg.addPath(CGPath(roundedRect: CGRect(x: 3.6, y: 6.6, width: 2, height: 5), cornerWidth: 1, cornerHeight: 1, transform: &t))
                cg.addPath(CGPath(roundedRect: CGRect(x: 1, y: 6.6, width: 2, height: 2), cornerWidth: 1, cornerHeight: 1, transform: &t))
            }
            cg.setFillColor(.black)
            cg.fillPath()
            return true
        }
        image.isTemplate = true
        return image
    }

    // AirDrop's rings, open at the bottom, around a dot.
    static func airDrop() -> NSImage {
        let image = NSImage(size: NSSize(width: 12, height: 12), flipped: false) { _ in
            let c = NSPoint(x: 6, y: 6)
            NSColor.black.set()
            for r in [2.6, 5.0] {
                let p = NSBezierPath()
                p.appendArc(withCenter: c, radius: r, startAngle: -60, endAngle: 240)
                p.lineWidth = 1.2
                p.lineCapStyle = .round
                p.stroke()
            }
            NSBezierPath(ovalIn: NSRect(x: c.x - 1, y: c.y - 1, width: 2, height: 2)).fill()
            return true
        }
        image.isTemplate = true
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
