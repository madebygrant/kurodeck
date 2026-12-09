import AppKit
import KurodeckCore

// Every key on one card, in the middle of the screen under the pointer. Any
// key or click puts it away.
@MainActor
enum KeySheet {
    private static var panel: NSPanel?
    private static var monitor: Any?
    // The hotkey that opened it can also reach the monitor; that mustn't
    // close it again straight away.
    private static var shownAt = Date.distantPast

    static func toggle(_ groups: [KeyGroup]) {
        if panel?.isVisible == true { return close() }
        let panel = self.panel ?? clickThroughPanel(level: .modalPanel)
        self.panel = panel
        let view = content(groups)
        let size = view.frame.size
        panel.contentView = view
        let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
        let area = screen?.visibleFrame ?? .zero
        panel.setFrame(NSRect(x: (area.midX - size.width / 2).rounded(), y: (area.midY - size.height / 2).rounded(),
                              width: size.width, height: size.height), display: true)
        panel.orderFrontRegardless()
        shownAt = Date()
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown]) { _ in
            MainActor.assumeIsolated {
                if Date().timeIntervalSince(shownAt) > 0.2 { close() }
            }
        }
    }

    static func close() {
        panel?.orderOut(nil)
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    static func content(_ groups: [KeyGroup]) -> NSView {
        let pad: CGFloat = 28, rowH: CGFloat = 24, titleH: CGFloat = 30, groupGap: CGFloat = 18, colGap: CGFloat = 44
        func field(_ s: String, _ font: NSFont, _ color: NSColor, kern: CGFloat = 0) -> NSTextField {
            let f = NSTextField(labelWithString: s)
            f.attributedStringValue = NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: color, .kern: kern])
            f.sizeToFit()
            return f
        }
        typealias Built = (title: NSTextField, rows: [(NSTextField, NSTextField)])
        let built: [Built] = groups.map { g in
            (field(g.title.uppercased(), Theme.mono(10, .medium), Theme.accent.withAlphaComponent(0.85), kern: 1.5),
             g.rows.map { (field($0.chord, Theme.mono(13, .semibold), Theme.bright), field($0.what, Theme.mono(13), Theme.soft)) })
        }
        func height(_ g: Built) -> CGFloat { titleH + CGFloat(g.rows.count) * rowH }

        // Each group stays whole, in whichever column is shorter.
        let columnCount = built.count > 2 ? 2 : 1
        var columns = Array(repeating: [Built](), count: columnCount)
        var heights = Array(repeating: CGFloat(0), count: columnCount)
        for g in built {
            let i = heights.firstIndex(of: heights.min()!)!
            heights[i] += (columns[i].isEmpty ? 0 : groupGap) + height(g)
            columns[i].append(g)
        }
        let chordW = columns.map { $0.flatMap(\.rows).map(\.0.frame.width).max() ?? 0 }
        let whatW = columns.map { col in max(col.flatMap(\.rows).map(\.1.frame.width).max() ?? 0, col.map(\.title.frame.width).max() ?? 0) }
        let colW = zip(chordW, whatW).map { $0 + 18 + $1 }

        let header = field("KEYS", Theme.mono(11, .medium), Theme.accent, kern: 0.5)
        let footer = field("any key or click closes", Theme.mono(10), Theme.muted)
        let headerH: CGFloat = 52, footerH: CGFloat = 40
        let width = ceil(max(pad * 2 + colW.reduce(0, +) + colGap * CGFloat(columnCount - 1), header.frame.width + 24 + pad * 2))
        let height = ceil(headerH + (heights.max() ?? 0) + footerH)

        let root = NSView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        root.wantsLayer = true
        let cut: CGFloat = 14
        let r = root.bounds.insetBy(dx: 0.5, dy: 0.5)
        let path = CGMutablePath()
        path.addLines(between: [
            CGPoint(x: r.minX + cut, y: r.minY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY - cut),
            CGPoint(x: r.maxX - cut, y: r.maxY), CGPoint(x: r.minX, y: r.maxY), CGPoint(x: r.minX, y: r.minY + cut),
        ])
        path.closeSubpath()
        let shape = CAShapeLayer()
        shape.path = path
        shape.fillColor = Theme.panel.cgColor
        shape.strokeColor = Theme.accent.withAlphaComponent(0.55).cgColor
        shape.lineWidth = 1
        shape.shadowColor = Theme.accent.cgColor
        shape.shadowRadius = 14
        shape.shadowOpacity = 0.25
        shape.shadowOffset = .zero
        root.layer?.addSublayer(shape)

        header.setFrameOrigin(NSPoint(x: pad + 24, y: height - 30))
        root.addSubview(header)
        let mark = Theme.mark(15)
        mark.setFrameOrigin(NSPoint(x: pad, y: (header.frame.midY - 7.5).rounded()))
        root.addSubview(mark)
        let rule = NSView(frame: NSRect(x: pad, y: height - headerH + 10, width: width - pad * 2, height: 1))
        rule.wantsLayer = true
        rule.layer?.backgroundColor = Theme.accent.withAlphaComponent(0.25).cgColor
        root.addSubview(rule)

        var x = pad
        for (c, column) in columns.enumerated() {
            var top = headerH
            for g in column {
                g.title.setFrameOrigin(NSPoint(x: x, y: height - top - 20))
                root.addSubview(g.title)
                top += titleH
                for (chord, what) in g.rows {
                    let y = height - top - rowH + 4
                    // Chords right-aligned, so the modifiers line up down the column.
                    chord.setFrameOrigin(NSPoint(x: x + chordW[c] - chord.frame.width, y: y))
                    what.setFrameOrigin(NSPoint(x: x + chordW[c] + 18, y: y))
                    root.addSubview(chord)
                    root.addSubview(what)
                    top += rowH
                }
                top += groupGap
            }
            x += colW[c] + colGap
        }
        footer.setFrameOrigin(NSPoint(x: pad, y: 16))
        root.addSubview(footer)
        return root
    }
}
