import AppKit
import KurodeckCore

// Red edges on locked slots. Arming lights every one; a snap-back double-blinks
// the one it restored.
@MainActor
enum IcePulse {
    private static var panels: [NSPanel] = []
    private static var generation = 0

    static func flash(_ rects: [CGRect], armed: Bool) {
        generation += 1
        let mine = generation
        panels.forEach { $0.orderOut(nil) }
        panels = rects.filter { $0.width > 0 }.map { rect in
            let panel = clickThroughPanel(level: NSWindow.Level(rawValue: diveLevel.rawValue + 1))
            panel.contentView = edges(size: rect.size, label: armed ? "ICE // ARMED" : "ICE // RESTORED")
            panel.setFrame(cocoa(rect), display: true)
            panel.alphaValue = 1
            panel.orderFrontRegardless()
            return panel
        }
        let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let steps: [(Double, CGFloat)] = still || armed ? [(0.5, 1)] : [(0.12, 0.2), (0.24, 1), (0.5, 1)]
        for (at, alpha) in steps {
            DispatchQueue.main.asyncAfter(deadline: .now() + at) {
                MainActor.assumeIsolated {
                    guard generation == mine else { return }
                    panels.forEach { $0.alphaValue = alpha }
                }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + (armed ? 0.9 : 0.6)) {
            MainActor.assumeIsolated {
                guard generation == mine else { return }
                let fading = panels
                NSAnimationContext.runAnimationGroup({ ctx in
                    ctx.duration = 0.3
                    fading.forEach { $0.animator().alphaValue = 0 }
                }) {
                    MainActor.assumeIsolated { if generation == mine { fading.forEach { $0.orderOut(nil) } } }
                }
            }
        }
    }

    static func edges(size: CGSize, label: String) -> NSView {
        let view = NSView(frame: NSRect(origin: .zero, size: size))
        view.wantsLayer = true
        let layer = view.layer!
        layer.backgroundColor = Theme.danger.withAlphaComponent(0.07).cgColor
        layer.borderColor = Theme.danger.cgColor
        layer.borderWidth = 2
        layer.shadowColor = Theme.danger.cgColor
        layer.shadowRadius = 8
        layer.shadowOpacity = 0.8
        layer.shadowOffset = .zero
        let tag = NSTextField(labelWithString: " " + label + " ")
        tag.font = Theme.mono(11, .bold)
        tag.textColor = Theme.onAccent
        tag.drawsBackground = true
        tag.backgroundColor = Theme.danger
        tag.sizeToFit()
        tag.setFrameOrigin(NSPoint(x: 14, y: size.height - tag.frame.height - 14))
        view.addSubview(tag)
        return view
    }
}

// The HUD panel: label and value columns in a corner, under deep dive so it
// dims with everything else.
@MainActor
enum HudWindow {
    private static var panel: NSPanel?
    // One per screen it's on, kept for reuse when the count drops.
    private static var bars: [NSPanel] = []
    // The bar the click or scroll being handled came from, which a popup it
    // opens hangs from; nil outside one, as for a key.
    private(set) static weak var activeBar: NSWindow?
    static let margin: CGFloat = 12
    static let barHeight: CGFloat = 28

    static func showPanel(_ rows: [HudRow], corner: HudCorner, in area: CGRect) {
        MenuBar.stop()
        bars.forEach { $0.orderOut(nil) }
        let panel = self.panel ?? clickThroughPanel(level: .floating)
        self.panel = panel
        let view = content(rows)
        // Read first: becoming the content view resizes it to the panel.
        let size = view.frame.size
        panel.contentView = view
        let x = [.topLeft, .bottomLeft].contains(corner) ? area.minX + margin : area.maxX - size.width - margin
        let y = [.topLeft, .topRight].contains(corner) ? area.minY + margin : area.maxY - size.height - margin
        panel.setFrame(cocoa(CGRect(x: x, y: y, width: size.width, height: size.height)), display: true)
        panel.orderFrontRegardless()
    }

    // With `passThrough` (a bar windows can go under), only the items take the
    // mouse; anywhere else a click reaches the window beneath.
    static func showBars(_ rows: HudRows, in rects: [CGRect], placement: HudPlacement, top: Bool,
                         passThrough: Bool) {
        lastShown = (rows, rects, placement, top, passThrough)
        // A bar clicked stays lit until the focused window's screen changes.
        if let c = clicked, c.focus != rows.focus { clicked = nil }
        let lit = clicked?.bar ?? rows.focus
        panel?.orderOut(nil)
        while bars.count < rects.count {
            let p = clickThroughPanel(level: .floating)
            // Stays off full-screen apps, as the menu bar does.
            p.collectionBehavior.remove(.fullScreenAuxiliary)
            // Items with a click, scroll or popup take the mouse.
            p.ignoresMouseEvents = false
            p.acceptsMouseMovedEvents = true
            bars.append(p)
        }
        bars.dropFirst(rects.count).forEach { $0.orderOut(nil) }
        barTop = top
        for (i, (bar, rect)) in zip(bars, rects).enumerated() {
            let clockOn = lit.flatMap { $0 < rects.count ? $0 : nil } ?? rows.clockScreen(of: rects.count)
            let content = placement.bar(i, of: rects.count, left: rows.left, middle: rows.middle, right: rows.right,
                                        clock: rows.clock, clockOn: clockOn, clockAt: rows.clockAt)
            let dimmed = rows.dim && rects.count > 1 && lit.map { $0 != i } ?? false
            // One view kept across redraws, so a scroll gesture's leftover and the
            // hover survive the clock's tick.
            let view = (bar.contentView as? BarView) ?? BarView(frame: NSRect(origin: .zero, size: rect.size))
            bar.setFrame(MenuBar.placed(bar, cocoa(rect)), display: false)
            _ = barContent(left: content.left, right: content.right, size: rect.size, top: top,
                           mark: content.mark, speakAll: view.speaking, dimmed: dimmed, into: view)
            if bar.contentView !== view { bar.contentView = view }
            view.scan(scanning, top: top)
            bar.orderFrontRegardless()
            view.passThrough = passThrough
            bar.ignoresMouseEvents = passThrough
            view.hover(at: view.convert(bar.mouseLocationOutsideOfEventStream, from: nil))
        }
        if passThrough {
            // Other apps' moves; over the bar's own items they come to the view.
            if moveMonitor == nil {
                moveMonitor = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved) { _ in
                    MainActor.assumeIsolated { HudWindow.pointerMoved() }
                }
            }
        } else {
            if let moveMonitor { NSEvent.removeMonitor(moveMonitor) }
            moveMonitor = nil
        }
        MenuBar.layout(zip(bars, rects).map { ($0, cocoa($1)) }, top: top)
    }

    private static var moveMonitor: Any?
    private static var lastShown: (rows: HudRows, rects: [CGRect], placement: HudPlacement, top: Bool, passThrough: Bool)?
    // The bar last clicked, and the focused screen then.
    private static var clicked: (bar: Int, focus: Int?)?

    // A click on a dimmed bar lights it, clock and all.
    static func barClicked(_ bar: NSWindow?) {
        guard let i = bars.firstIndex(where: { $0 === bar }), let last = lastShown, last.rows.dim,
              (clicked?.bar ?? last.rows.focus) != i else { return }
        clicked = (i, last.rows.focus)
        showBars(last.rows, in: last.rects, placement: last.placement, top: last.top, passThrough: last.passThrough)
    }

    // Each bar as if the pointer just moved, as after a popup closes.
    static func rehover() {
        for bar in bars where bar.isVisible {
            guard let view = bar.contentView as? BarView else { continue }
            view.hover(at: view.convert(bar.mouseLocationOutsideOfEventStream, from: nil))
        }
    }

    // Takes the mouse only while the pointer is over an item.
    static func pointerMoved() {
        for bar in bars where bar.isVisible {
            guard let view = bar.contentView as? BarView, view.passThrough else { continue }
            let p = view.convert(bar.mouseLocationOutsideOfEventStream, from: nil)
            let over = view.regions.contains { $0.rect.contains(p) }
            if bar.ignoresMouseEvents == over { bar.ignoresMouseEvents = !over }
            view.hover(at: p)
        }
    }

    static func send(_ event: PlatformEvent, from bar: NSWindow?) {
        activeBar = bar
        onEvent?(event)
        activeBar = nil
    }

    // The bar on the screen with the pointer, for a popup opened by a key.
    static var barUnderPointer: NSWindow? {
        bars.first { $0.isVisible && $0.screen.map { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } == true }
    }

    // Sent clicks and scroll steps; set by MacPlatform.
    static var onEvent: ((PlatformEvent) -> Void)?
    private(set) static var barTop = true

    // Where an item sits on `bar` (or the first bar shown), in screen (top-left)
    // coordinates, for its popup.
    static func frame(ofItem item: Int, on bar: NSWindow?) -> CGRect? { anchor(ofItem: item, on: bar)?.frame }

    // As `frame(ofItem:on:)`, with the bar the item turned up on.
    static func anchor(ofItem item: Int, on bar: NSWindow?) -> (frame: CGRect, bar: NSWindow)? {
        // A split bar has each item on one screen only.
        let shown = bars.filter { $0.isVisible && $0 === bar } + bars.filter { $0.isVisible && $0 !== bar }
        guard let (bar, view, local) = shown.lazy.compactMap({ b -> (NSWindow, BarView, NSRect)? in
            guard let v = b.contentView as? BarView,
                  let r = v.regions.first(where: { $0.item == item && $0.tab == nil })?.rect else { return nil }
            return (b, v, r)
        }).first else { return nil }
        let screen = bar.convertToScreen(view.convert(local, to: nil))
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        return (CGRect(x: screen.minX, y: primaryHeight - screen.maxY, width: screen.width, height: screen.height), bar)
    }

    // Kept here, as bars come and go while an agent runs.
    private static var scanning = false

    static func agentScan(_ on: Bool) {
        scanning = on
        for bar in bars { (bar.contentView as? BarView)?.scan(on, top: barTop) }
    }

    static func agentPulse() {
        for bar in bars where bar.isVisible { (bar.contentView as? BarView)?.pulse(top: barTop) }
    }

    static func hide() {
        MenuBar.stop()
        panel?.orderOut(nil)
        bars.forEach { $0.orderOut(nil) }
    }

    private static func color(_ tone: HudRow.Tone) -> NSColor {
        switch tone {
        case .plain: Theme.soft
        case .bright: Theme.bright
        case .accent: Theme.accent
        case .alert: Theme.danger
        case .muted: Theme.muted
        }
    }

    // A piece of the bar: how wide it is, and how to put it down at an x.
    private typealias Piece = (width: CGFloat, place: (CGFloat) -> Void)

    // The wordmark, then the left items; the right items pack in from the far
    // end. Spacing does the grouping, with one rule after the wordmark.
    // With `speakAll` (the pointer over this bar), resting items show their words.
    static func barContent(left: [HudRow], right: [HudRow], size: CGSize, top: Bool, mark showMark: Bool = true,
                           speakAll: Bool = false, dimmed: Bool = false, into view: BarView? = nil) -> BarView {
        let root = view ?? BarView(frame: NSRect(origin: .zero, size: size))
        root.reset()
        root.drawn = (left, right, size, top, showMark, dimmed)
        root.layer?.backgroundColor = Theme.panel.cgColor
        let h = size.height
        // A faint raster, lighter than deep dive's.
        let lines = CALayer()
        lines.frame = root.bounds
        lines.backgroundColor = scanlines
        root.layer?.addSublayer(lines)
        // The edge facing the windows: gold under the mark, fading across the bar.
        let rule = CAGradientLayer()
        rule.frame = CGRect(x: 0, y: top ? 0 : h - 1, width: size.width, height: 1)
        rule.startPoint = CGPoint(x: 0, y: 0.5)
        rule.endPoint = CGPoint(x: 1, y: 0.5)
        rule.colors = [0.7, 0.18, 0.12].map { Theme.accent.withAlphaComponent($0).cgColor }
        rule.locations = [0, 0.35, 1]
        root.layer?.addSublayer(rule)

        func field(_ string: String, _ font: NSFont, _ color: NSColor, kern: CGFloat = 0) -> NSTextField {
            let f = NSTextField(labelWithString: "")
            f.attributedStringValue = NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: color, .kern: kern])
            f.sizeToFit()
            return f
        }
        // Mixed type sizes share one baseline, set by centring a value.
        let probe = field("0", Theme.mono(12), .clear)
        let baseline = ((h - probe.frame.height) / 2).rounded() + probe.lastBaselineOffsetFromBottom
        func put(_ f: NSTextField, _ x: CGFloat) {
            f.setFrameOrigin(NSPoint(x: x, y: (baseline - f.lastBaselineOffsetFromBottom).rounded()))
            root.addSubview(f)
        }
        func symbol(_ name: String?, _ color: NSColor) -> NSImageView? {
            if let drawn = name.flatMap(StatusIcon.drawn) {
                let v = NSImageView(image: drawn)
                v.contentTintColor = color
                v.setFrameSize(drawn.size)
                return v
            }
            guard let name, let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 11, weight: .medium)) else { return nil }
            let v = NSImageView(image: image)
            v.contentTintColor = color
            v.setFrameSize(image.size)
            return v
        }
        func putIcon(_ v: NSView, _ x: CGFloat) {
            v.setFrameOrigin(NSPoint(x: x, y: ((h - v.frame.height) / 2).rounded()))
            root.addSubview(v)
        }
        // Top-left and bottom-right corners cut, as the mark's tiles are.
        func box(_ x: CGFloat, _ width: CGFloat, fill: NSColor, stroke: NSColor?, height: CGFloat = 18) {
            let r = CGRect(x: x, y: ((h - height) / 2).rounded(), width: width, height: height).insetBy(dx: 0.5, dy: 0.5)
            let cut: CGFloat = 5
            let path = CGMutablePath()
            path.addLines(between: [
                CGPoint(x: r.minX + cut, y: r.minY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY - cut),
                CGPoint(x: r.maxX - cut, y: r.maxY), CGPoint(x: r.minX, y: r.maxY), CGPoint(x: r.minX, y: r.minY + cut),
            ])
            path.closeSubpath()
            let shape = CAShapeLayer()
            shape.path = path
            shape.fillColor = fill.cgColor
            shape.strokeColor = stroke?.cgColor
            shape.lineWidth = 1
            let v = NSView(frame: root.bounds)
            v.wantsLayer = true
            v.layer?.addSublayer(shape)
            root.addSubview(v)
        }
        func glow(_ v: NSView) {
            v.layer?.shadowColor = Theme.accent.cgColor
            v.layer?.shadowRadius = 4
            v.layer?.shadowOpacity = 0.8
            v.layer?.shadowOffset = .zero
            v.layer?.masksToBounds = false
        }

        // At rest: the icon (or a small label) and the shape, no words.
        func resting(_ row: HudRow, _ rest: HudRow.Rest) -> Piece {
            let icon = symbol(row.icon, Theme.muted)
            let l = icon == nil && !row.label.isEmpty
                ? field(row.label.uppercased(), Theme.mono(Theme.labelSize, .medium), Theme.muted, kern: 0.5) : nil
            let lead = (icon?.frame.width ?? l?.frame.width ?? -6) + 6
            func head(_ x: CGFloat) {
                if let icon { putIcon(icon, x) }
                if let l { l.setFrameOrigin(NSPoint(x: x, y: ((h - l.frame.height) / 2).rounded())); root.addSubview(l) }
            }
            switch rest {
            case .ticks:
                let n = HudRow.ticks, tickW: CGFloat = 3, tickGap: CGFloat = 2, tickH: CGFloat = 4
                let level: Double = if case let .gauge(v, _) = row.style { v } else { 0 }
                let lit = Int((level * Double(n)).rounded())
                return (lead + CGFloat(n) * tickW + CGFloat(n - 1) * tickGap, { x in
                    head(x)
                    let y = ((h - tickH) / 2).rounded()
                    for i in 0..<n {
                        _ = fill(root, NSRect(x: x + lead + CGFloat(i) * (tickW + tickGap), y: y, width: tickW, height: tickH),
                                 i < lit ? Theme.accent.withAlphaComponent(0.8) : NSColor(white: 1, alpha: 0.1))
                    }
                })
            case let .square(lit):
                let side: CGFloat = 6
                return (lead + side, { x in
                    head(x)
                    _ = fill(root, NSRect(x: x + lead, y: ((h - side) / 2).rounded(), width: side, height: side),
                             lit ? Theme.accent.withAlphaComponent(0.8) : NSColor(white: 1, alpha: 0.15))
                })
            }
        }

        func piece(_ row: HudRow) -> Piece {
            if !speakAll, let rest = row.rest { return resting(row, rest) }
            let tint = color(row.tone)
            switch row.style {
            case .pill:
                let t = field(row.value, Theme.mono(11, .bold), Theme.onAccent, kern: 0.5)
                let w = t.frame.width + 16
                return (w, { x in box(x, w, fill: tint, stroke: nil); put(t, x + 8) })
            case .chip:
                let t = field(row.value, Theme.mono(11, .semibold), tint, kern: 0.5)
                let icon = symbol(row.icon, tint)
                let iconW = icon.map { $0.frame.width + 5 } ?? 0
                let w = iconW + t.frame.width + 16
                return (w, { x in
                    box(x, w, fill: tint.withAlphaComponent(0.12), stroke: tint.withAlphaComponent(0.7))
                    if let icon { putIcon(icon, x + 8) }
                    put(t, x + 8 + iconW)
                })
            case let .tabs(names, current, tags):
                var parts: [(NSTextField, NSTextField, NSTextField?, NSColor)] = []
                for (i, name) in names.enumerated() {
                    let on = i == current
                    let tag = tags.indices.contains(i) ? tags[i] : nil
                    let tagColor = tag?.color.map { NSColor(srgbRed: $0.r, green: $0.g, blue: $0.b, alpha: 1) } ?? Theme.accent
                    let chip = tag?.text.map { field($0, Theme.mono(9, .bold), on ? tagColor : tagColor.withAlphaComponent(0.6), kern: 0.5) }
                    parts.append((field("\(i + 1)", Theme.mono(10, .medium), on ? Theme.accent : Theme.muted.withAlphaComponent(0.7)),
                                  field(name, Theme.mono(12, on ? .semibold : .regular), on ? Theme.bright : Theme.muted), chip, tagColor))
                }
                let gap: CGFloat = 14
                let chipW = { (c: NSTextField?) in c.map { $0.frame.width + 14 } ?? 0 }
                let w = parts.map { $0.0.frame.width + 5 + $0.1.frame.width + chipW($0.2) }.reduce(0, +)
                    + gap * CGFloat(max(parts.count - 1, 0))
                return (w, { x in
                    var x = x
                    for (i, (n, name, chip, tagColor)) in parts.enumerated() {
                        put(n, x)
                        put(name, x + n.frame.width + 5)
                        if let chip {
                            let cx = x + n.frame.width + 5 + name.frame.width + 6
                            let cw = chip.frame.width + 8
                            let r = NSRect(x: cx, y: ((h - 14) / 2).rounded(), width: cw, height: 14)
                            let b = fill(root, r, tagColor.withAlphaComponent(i == current ? 0.16 : 0.08))
                            b.layer?.borderColor = tagColor.withAlphaComponent(i == current ? 0.8 : 0.4).cgColor
                            b.layer?.borderWidth = 1
                            b.layer?.cornerRadius = 2
                            put(chip, cx + 4)
                        }
                        let tabW = n.frame.width + 5 + name.frame.width + chipW(chip)
                        // Ahead of the whole item's region, so a click finds the tab first.
                        if let item = row.actionItem {
                            root.regions.append((NSRect(x: x - 5, y: 0, width: tabW + 10, height: h), item, i))
                        }
                        // The current tab's underline sits on the edge facing the windows.
                        if i == current { glow(fill(root, NSRect(x: x, y: top ? 0 : h - 2, width: tabW, height: 2), Theme.accent)) }
                        x += tabW + gap
                    }
                })
            case let .meter(level):
                let segs = 10, segW: CGFloat = 3, segGap: CGFloat = 2, segH: CGFloat = 10
                let meterW = CGFloat(segs) * segW + CGFloat(segs - 1) * segGap
                let on = Int((level * Double(segs)).rounded())
                let lit = row.tone == .alert ? Theme.danger : Theme.accent
                let v = field(row.value, Theme.mono(11), row.tone == .alert ? tint : Theme.muted)
                let icon = symbol(row.icon, row.tone == .alert ? tint : Theme.muted)
                let l = icon == nil && !row.label.isEmpty ? field(row.label.uppercased(), Theme.mono(10, .medium), Theme.muted, kern: 0.5) : nil
                let lead = (icon?.frame.width ?? l?.frame.width ?? -6) + 6
                return (lead + meterW + 6 + v.frame.width, { x in
                    if let icon { putIcon(icon, x) }
                    if let l { put(l, x) }
                    let y = ((h - segH) / 2).rounded()
                    for i in 0..<segs {
                        let r = NSRect(x: x + lead + CGFloat(i) * (segW + segGap), y: y, width: segW, height: segH)
                        let seg = fill(root, r, i < on ? lit : NSColor(white: 1, alpha: 0.1))
                        // The top lit segment glows, as the needle would.
                        if i == on - 1 { glow(seg) }
                    }
                    put(v, x + lead + meterW + 6)
                })
            case let .gauge(level, warn):
                // The value over twelve ticks, as one block centred on the bar.
                let n = HudRow.ticks, tickW: CGFloat = 3, tickGap: CGFloat = 2, tickH: CGFloat = 4
                let ticksW = CGFloat(n) * tickW + CGFloat(n - 1) * tickGap
                let alert = row.tone == .alert
                let v = row.value.isEmpty ? nil : field(row.value, Theme.mono(11, alert ? .semibold : .regular), alert ? tint : Theme.soft)
                let icon = symbol(row.icon, alert ? tint : Theme.muted)
                let l = icon == nil && !row.label.isEmpty
                    ? field(row.label.uppercased(), Theme.mono(Theme.labelSize, .medium), Theme.muted, kern: 0.5) : nil
                let lead = (icon?.frame.width ?? l?.frame.width ?? -6) + 6
                let lit = Int((level * Double(n)).rounded())
                let red = warn.map { Int(($0 * Double(n)).rounded()) } ?? n
                return (lead + max(ticksW, v?.frame.width ?? 0), { x in
                    let valueH = (v?.frame.height ?? 0) - 3
                    let gap: CGFloat = v == nil ? 0 : 1
                    let bottom = ((h - valueH - gap - tickH) / 2).rounded()
                    if let icon { putIcon(icon, x) }
                    for i in 0..<n {
                        let r = NSRect(x: x + lead + CGFloat(i) * (tickW + tickGap), y: bottom, width: tickW, height: tickH)
                        let on = i < lit
                        let seg = fill(root, r, on ? (alert || i >= red ? Theme.danger : Theme.accent) : NSColor(white: 1, alpha: 0.1))
                        if on, i == lit - 1 { glow(seg) }
                    }
                    if let v {
                        v.setFrameOrigin(NSPoint(x: x + lead, y: bottom + tickH + gap - 1))
                        root.addSubview(v)
                        if let l {
                            l.setFrameOrigin(NSPoint(x: x, y: (v.frame.midY - l.frame.height / 2).rounded()))
                            root.addSubview(l)
                        }
                    } else if let l {
                        l.setFrameOrigin(NSPoint(x: x, y: ((h - l.frame.height) / 2).rounded()))
                        root.addSubview(l)
                    }
                })
            case let .clock(date):
                // One line: the date in grey, then the time bright, on one baseline.
                let d = field(date, Theme.mono(11), Theme.muted, kern: 0.5)
                let t = field(row.value, Theme.mono(13, .semibold), Theme.bright)
                return (d.frame.width + 8 + t.frame.width, { x in
                    put(d, x)
                    put(t, x + d.frame.width + 8)
                })
            case .text:
                let valueColor = row.tone == .plain ? Theme.soft : tint
                let weight: NSFont.Weight = row.tone == .plain || row.tone == .muted ? .regular : .semibold
                let v = field(row.value, Theme.mono(12, weight), valueColor)
                if !row.parts.isEmpty {
                    let text = NSMutableAttributedString()
                    for (i, part) in row.parts.enumerated() {
                        if i > 0 { text.append(NSAttributedString(string: " · ", attributes: [.font: Theme.mono(12), .foregroundColor: Theme.muted])) }
                        let bold = part.tone != .plain && part.tone != .muted
                        text.append(NSAttributedString(string: part.text, attributes: [
                            .font: Theme.mono(12, bold ? .semibold : .regular), .foregroundColor: part.tone == .plain ? Theme.soft : color(part.tone),
                        ]))
                    }
                    v.attributedStringValue = text
                    v.sizeToFit()
                }
                if row.flicker, let key = row.actionItem { root.changed(v, key: key, to: row.value) }
                // An alert tints its icon too, so a red MUTED reads from across the room.
                let iconColor = row.tone == .alert ? tint : Theme.muted
                if let icon = symbol(row.icon, iconColor) {
                    let levels = row.levels ? LevelsView() : nil
                    let lead = icon.frame.width + (row.value.isEmpty ? 0 : 6) + (levels.map { $0.frame.width + 6 } ?? 0)
                    return (lead + v.frame.width, { x in
                        putIcon(icon, x)
                        if let levels { putIcon(levels, x + icon.frame.width + 6) }
                        put(v, x + lead)
                    })
                }
                guard !row.label.isEmpty else { return (v.frame.width, { x in put(v, x) }) }
                let l = field(row.label.uppercased(), Theme.mono(10, .medium), Theme.muted, kern: 0.5)
                return (l.frame.width + 6 + v.frame.width, { x in put(l, x); put(v, x + l.frame.width + 6) })
            }
        }

        let pad: CGFloat = 14, gapLeft: CGFloat = 18, gapRight: CGFloat = 20
        var x = pad
        // On a screen without the focused window everything fades but red,
        // so a muted mic still shows from across the desk.
        func placed(_ row: HudRow?, _ draw: () -> Void) {
            let before = root.subviews.count
            draw()
            guard dimmed, row?.tone != .alert else { return }
            root.subviews[before...].forEach { $0.alphaValue = 0.4 }
        }
        if showMark {
            let mark = NSImageView(image: StatusIcon.mark(Theme.accent))
            mark.setFrameSize(NSSize(width: 16, height: 16))
            mark.imageScaling = .scaleProportionallyUpOrDown
            mark.wantsLayer = true
            glow(mark)
            mark.layer?.shadowRadius = 3
            mark.layer?.shadowOpacity = 0.6
            placed(nil) { putIcon(mark, pad) }
            root.regions.append((NSRect(x: pad - 6, y: 0, width: mark.frame.width + 12, height: h), HudRows.markItem, nil))
            x += mark.frame.width + 14
            placed(nil) { fill(root, NSRect(x: x, y: ((h - 12) / 2).rounded(), width: 1, height: 12), NSColor(white: 1, alpha: 0.1)) }
            x += 1 + 14
        }
        // A little wider than the item, so it's an easy target.
        func region(_ row: HudRow, _ x: CGFloat, _ width: CGFloat) {
            guard let item = row.actionItem else { return }
            root.regions.append((NSRect(x: x - 6, y: 0, width: width + 12, height: h), item, nil))
        }
        // A module's run of rows is one unit: its frame, its name stood on
        // end, and its items inside, each still its own click.
        func units(_ rows: [HudRow]) -> [[HudRow]] {
            var out: [[HudRow]] = []
            for row in rows {
                if let id = row.module?.id, out.last?.last?.module?.id == id { out[out.count - 1].append(row) } else { out.append([row]) }
            }
            return out
        }
        func unit(_ rows: [HudRow]) -> (width: CGFloat, tone: HudRow?, place: (CGFloat) -> Void) {
            guard let m = rows.first?.module else {
                let row = rows[0], p = piece(row)
                return (p.width, row, { x in p.place(x); region(row, x, p.width) })
            }
            let folded = m.fold && !speakAll && rows.allSatisfy { $0.rest != nil }
            let inner = folded ? [] : rows.map { ($0, piece($0)) }
            let ink: NSColor = m.state == .alert ? Theme.danger : m.state == .news ? Theme.accent : Theme.muted
            let gap: CGFloat = 12, frameH: CGFloat = 24
            // Stood on end, the name has the frame's height; smaller type if it needs it.
            var size = Theme.labelSize
            var tag = field(m.name, Theme.mono(size, .semibold), ink, kern: 0.6)
            while tag.frame.width > frameH - 4, size > 6 {
                size -= 0.5
                tag = field(m.name, Theme.mono(size, .semibold), ink, kern: 0.6)
            }
            let tagW = tag.frame.height
            let innerW = inner.map(\.1.width).reduce(0, +) + gap * CGFloat(max(inner.count - 1, 0))
            let w = tagW + 6 + (inner.isEmpty ? 2 : innerW + 9)
            let alert = rows.first { $0.tone == .alert } ?? (m.state == .alert ? HudRow("", "", .alert) : rows[0])
            return (w, alert, { x in
                box(x, w, fill: m.state == .quiet ? .clear : ink.withAlphaComponent(0.08),
                    stroke: m.state == .quiet ? NSColor(white: 1, alpha: 0.12) : ink.withAlphaComponent(0.8), height: frameH)
                tag.setFrameOrigin(NSPoint(x: (x + 3 + tagW / 2 - tag.frame.width / 2).rounded(),
                                           y: ((h - tag.frame.height) / 2).rounded()))
                root.addSubview(tag)
                tag.frameCenterRotation = 90
                var ix = x + tagW + 6
                for (row, p) in inner {
                    p.place(ix)
                    region(row, ix, p.width)
                    ix += p.width + gap
                }
            })
        }
        for rows in units(left) {
            let u = unit(rows)
            placed(u.tone) { u.place(x) }
            x += u.width + gapLeft
        }
        // Right items that would run into the left ones are left off, from the
        // innermost, rather than drawn over them.
        let leftEnd = x
        x = size.width - pad
        for rows in units(right).reversed() {
            let u = unit(rows)
            guard x - u.width >= leftEnd else { break }
            x -= u.width
            placed(u.tone) { u.place(x) }
            x -= gapRight
        }
        root.raiseWash()
        return root
    }

    @discardableResult
    private static func fill(_ parent: NSView, _ rect: NSRect, _ color: NSColor) -> NSView {
        let v = NSView(frame: rect)
        v.wantsLayer = true
        v.layer?.backgroundColor = color.cgColor
        parent.addSubview(v)
        return v
    }

    // One line in three, at a quarter of deep dive's strength.
    private static let scanlines: CGColor = {
        let image = NSImage(size: NSSize(width: 1, height: 3), flipped: false) { _ in
            NSColor(white: 1, alpha: 0.018).setFill()
            NSRect(x: 0, y: 0, width: 1, height: 1).fill()
            return true
        }
        return NSColor(patternImage: image).cgColor
    }()

    static func content(_ rows: [HudRow]) -> NSView {
        let pad: CGFloat = 14, rowH: CGFloat = 20, headerH: CGFloat = 26, gapX: CGFloat = 16
        let labels = rows.map { row -> NSTextField in
            let f = NSTextField(labelWithString: row.label.uppercased())
            f.font = Theme.mono(10, .medium)
            f.textColor = Theme.muted
            f.sizeToFit()
            return f
        }
        let values = rows.map { row -> NSTextField in
            let f = NSTextField(labelWithString: row.value)
            f.font = Theme.mono(13, row.tone == .plain ? .regular : .semibold)
            f.textColor = color(row.tone)
            f.lineBreakMode = .byTruncatingTail
            f.sizeToFit()
            return f
        }
        let header = NSTextField(labelWithString: Theme.header("HUD"))
        header.font = Theme.mono(10, .medium)
        header.textColor = Theme.accent.withAlphaComponent(0.8)
        header.sizeToFit()

        let labelW = labels.map(\.frame.width).max() ?? 0
        let valueW = min(values.map(\.frame.width).max() ?? 0, 420)
        let width = max(pad * 2 + labelW + (labelW > 0 ? gapX : 0) + valueW, header.frame.width + pad * 2)
        let height = headerH + CGFloat(rows.count) * rowH + pad - 4

        let root = NSView(frame: NSRect(x: 0, y: 0, width: ceil(width), height: ceil(height)))
        root.wantsLayer = true
        root.layer?.backgroundColor = Theme.card.cgColor
        root.layer?.cornerRadius = 8
        root.layer?.borderColor = Theme.border.withAlphaComponent(0.5).cgColor
        root.layer?.borderWidth = 1

        header.setFrameOrigin(NSPoint(x: pad, y: height - headerH + 4))
        root.addSubview(header)
        let rule = NSView(frame: NSRect(x: pad, y: height - headerH, width: width - pad * 2, height: 1))
        rule.wantsLayer = true
        rule.layer?.backgroundColor = Theme.accent.withAlphaComponent(0.25).cgColor
        root.addSubview(rule)

        for (i, (label, value)) in zip(labels, values).enumerated() {
            let y = height - headerH - 6 - CGFloat(i + 1) * rowH + 2
            value.frame = NSRect(x: pad + labelW + (labelW > 0 ? gapX : 0), y: y, width: valueW, height: value.frame.height)
            // On the value's baseline: the label's type is smaller.
            let baseline = y + value.lastBaselineOffsetFromBottom
            label.setFrameOrigin(NSPoint(x: pad, y: (baseline - label.lastBaselineOffsetFromBottom).rounded()))
            root.addSubview(label)
            root.addSubview(value)
        }
        return root
    }
}

// The bar's view: hit areas for the items that act, a hover wash over the one
// under the pointer, and clicks and scroll steps sent on.
final class BarView: NSView {
    // A tab of the `apps` item has its own, ahead of the item's.
    var regions: [(rect: NSRect, item: Int, tab: Int?)] = []
    var passThrough = false
    // What it last drew, to draw again when the pointer comes or goes.
    var drawn: (left: [HudRow], right: [HudRow], size: CGSize, top: Bool, mark: Bool, dimmed: Bool)?
    // The pointer is over it, so resting items show their words.
    private(set) var speaking = false
    private let wash = CALayer()
    // A trackpad scrolls in points; this many make one step.
    private var pending: CGFloat = 0
    private static let pointsPerStep: CGFloat = 6

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        wash.backgroundColor = Theme.accent.withAlphaComponent(0.1).cgColor
        wash.isHidden = true
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self))
    }

    required init?(coder: NSCoder) { nil }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // Each flickering item's last value, kept across redraws to see a change.
    private var lastValues: [Int: String] = [:]

    // Scrambles `field` in when `key`'s value differs from the last drawn; not
    // on the first, so a launch doesn't scramble everything.
    func changed(_ field: NSTextField, key: Int, to value: String) {
        defer { lastValues[key] = value }
        guard let last = lastValues[key], last != value, Motion.allowed else { return }
        Scramble.run(field)
    }

    // The boot's spark, which a redraw mid-boot keeps.
    private var spark: CALayer?

    // Shows the bar from the left as an edge sweeps across it, a spark of the
    // accent riding the edge on the windows' side. `begin` is in media time.
    func sweep(from begin: CFTimeInterval, for dur: CFTimeInterval, top: Bool) {
        guard let layer else { return }
        endSweep()
        let w = bounds.width, edge: CGFloat = 80, total = w + edge
        let mask = CAGradientLayer()
        mask.startPoint = CGPoint(x: 0, y: 0.5)
        mask.endPoint = CGPoint(x: 1, y: 0.5)
        mask.colors = [NSColor.black.cgColor, NSColor.black.cgColor, NSColor.clear.cgColor]
        mask.locations = [0, NSNumber(value: Double(w / total)), 1]
        mask.frame = CGRect(x: 0, y: 0, width: total, height: bounds.height)
        let slide = CABasicAnimation(keyPath: "position.x")
        slide.fromValue = -total / 2
        slide.toValue = total / 2
        slide.beginTime = begin
        slide.duration = dur
        slide.fillMode = .backwards
        mask.add(slide, forKey: "sweep")
        layer.mask = mask
        // Above later redraws, and set back half its width so the mask's fade
        // ahead of the solid edge doesn't dim it.
        let spark = CALayer(), back: CGFloat = 30
        spark.zPosition = 1
        spark.frame = CGRect(x: -edge - back, y: top ? 0 : bounds.height - 2, width: back * 2, height: 2)
        spark.backgroundColor = Theme.accent.cgColor
        spark.shadowColor = Theme.accent.cgColor
        spark.shadowRadius = 4
        spark.shadowOpacity = 1
        spark.shadowOffset = .zero
        spark.opacity = 0
        let ride = CABasicAnimation(keyPath: "position.x")
        ride.fromValue = -edge - back
        ride.toValue = w - back
        let show = CAKeyframeAnimation(keyPath: "opacity")
        show.values = [1, 1, 0]
        show.keyTimes = [0, 0.85, 1]
        let group = CAAnimationGroup()
        group.animations = [ride, show]
        group.beginTime = begin
        group.duration = dur
        spark.add(group, forKey: "ride")
        layer.addSublayer(spark)
        self.spark = spark
        let left = begin - CACurrentMediaTime() + dur + 0.05
        DispatchQueue.main.asyncAfter(deadline: .now() + left) { [weak self, weak mask] in
            MainActor.assumeIsolated {
                guard let self, let mask, self.layer?.mask === mask else { return }
                self.endSweep()
            }
        }
    }

    // The reverse: the bar goes from the right as the edge sweeps left, and
    // stays gone until `endSweep`.
    func sweepOut(from begin: CFTimeInterval, for dur: CFTimeInterval) {
        guard let layer else { return }
        endSweep()
        let w = bounds.width, edge: CGFloat = 80, total = w + edge
        let mask = CAGradientLayer()
        mask.startPoint = CGPoint(x: 0, y: 0.5)
        mask.endPoint = CGPoint(x: 1, y: 0.5)
        mask.colors = [NSColor.black.cgColor, NSColor.black.cgColor, NSColor.clear.cgColor]
        mask.locations = [0, NSNumber(value: Double(w / total)), 1]
        mask.frame = CGRect(x: 0, y: 0, width: total, height: bounds.height)
        let slide = CABasicAnimation(keyPath: "position.x")
        slide.fromValue = total / 2
        slide.toValue = -total / 2
        slide.beginTime = begin
        slide.duration = dur
        slide.fillMode = .both
        slide.isRemovedOnCompletion = false
        mask.add(slide, forKey: "sweepOut")
        layer.mask = mask
    }

    // Straight to the finished bar.
    func endSweep() {
        layer?.mask = nil
        spark?.removeFromSuperlayer()
        spark = nil
    }

    // A bright stretch travelling the edge, one layer whose animation Core
    // Animation runs on its own: nothing wakes the app while it moves.
    private var scanLine: CAGradientLayer?
    private let pulseLine = CALayer()
    static let scanWidth: CGFloat = 140
    // Points a second, so a wide bar doesn't scan faster than a narrow one.
    static let scanSpeed: CGFloat = 220

    func scan(_ on: Bool, top: Bool) {
        guard on, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, let layer else {
            scanLine?.removeFromSuperlayer()
            scanLine = nil
            return
        }
        let w = Self.scanWidth
        let frame = CGRect(x: -w, y: top ? 0 : bounds.height - 1, width: w, height: 1)
        // Still running at this size: leave it, or the line jumps back to the start.
        if let scanLine, scanLine.superlayer === layer, scanLine.bounds.size == frame.size,
           scanLine.position.y == frame.midY, scanLine.animation(forKey: "scan") != nil,
           (scanLine.value(forKey: "barWidth") as? CGFloat) == bounds.width { return }
        scanLine?.removeFromSuperlayer()
        let line = CAGradientLayer()
        line.startPoint = CGPoint(x: 0, y: 0.5)
        line.endPoint = CGPoint(x: 1, y: 0.5)
        line.colors = [Theme.accent.withAlphaComponent(0), Theme.accent, Theme.accent.withAlphaComponent(0)].map(\.cgColor)
        line.frame = frame
        line.zPosition = 10
        line.shadowColor = Theme.accent.cgColor
        line.shadowRadius = 3
        line.shadowOpacity = 0.9
        line.shadowOffset = .zero
        line.setValue(bounds.width, forKey: "barWidth")
        let move = CABasicAnimation(keyPath: "position.x")
        move.fromValue = -w / 2
        move.toValue = bounds.width + w / 2
        move.duration = CFTimeInterval((bounds.width + w) / Self.scanSpeed)
        move.repeatCount = .infinity
        line.add(move, forKey: "scan")
        layer.addSublayer(line)
        scanLine = line
    }

    func pulse(top: Bool) {
        guard let layer, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        pulseLine.frame = CGRect(x: 0, y: top ? 0 : bounds.height - 2, width: bounds.width, height: 2)
        pulseLine.backgroundColor = Theme.danger.cgColor
        pulseLine.shadowColor = Theme.danger.cgColor
        pulseLine.shadowRadius = 5
        pulseLine.shadowOpacity = 1
        pulseLine.shadowOffset = .zero
        pulseLine.zPosition = 11
        pulseLine.opacity = 0
        if pulseLine.superlayer !== layer { layer.addSublayer(pulseLine) }
        let flash = CAKeyframeAnimation(keyPath: "opacity")
        flash.values = [0, 1, 0.6, 1, 0]
        flash.keyTimes = [0, 0.1, 0.3, 0.45, 1]
        flash.duration = 0.9
        pulseLine.add(flash, forKey: "pulse")
    }

    // Clears the last drawing; the wash, the scroll leftover and the agent
    // lines stay.
    func reset() {
        subviews.forEach { $0.removeFromSuperview() }
        layer?.sublayers?.filter { $0 !== wash && $0 !== spark && $0 !== scanLine && $0 !== pulseLine }.forEach { $0.removeFromSuperlayer() }
        regions = []
    }

    // Over everything drawn since.
    func raiseWash() {
        wash.removeFromSuperlayer()
        // In the theme's accent now, which a theme change may have changed.
        wash.backgroundColor = Theme.accent.withAlphaComponent(0.1).cgColor
        layer?.addSublayer(wash)
    }

    func hover(at point: NSPoint) {
        let inside = bounds.contains(point) || HudPopup.isOpen(on: window)
        if inside != speaking, let d = drawn, d.left.contains(where: { $0.rest != nil }) || d.right.contains(where: { $0.rest != nil }) {
            speaking = inside
            _ = HudWindow.barContent(left: d.left, right: d.right, size: d.size, top: d.top, mark: d.mark, speakAll: inside,
                                     dimmed: d.dimmed, into: self)
        } else {
            speaking = inside
        }
        let hit = regions.first { $0.rect.contains(point) }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if wash.superlayer == nil { layer?.addSublayer(wash) }
        wash.isHidden = hit == nil
        if let hit { wash.frame = hit.rect }
        CATransaction.commit()
    }

    private func region(_ event: NSEvent) -> (item: Int, tab: Int?)? {
        let p = convert(event.locationInWindow, from: nil)
        return regions.first { $0.rect.contains(p) }.map { ($0.item, $0.tab) }
    }

    override func mouseMoved(with event: NSEvent) {
        if passThrough { return HudWindow.pointerMoved() }
        hover(at: convert(event.locationInWindow, from: nil))
    }
    override func mouseExited(with event: NSEvent) {
        if passThrough { return HudWindow.pointerMoved() }
        hover(at: NSPoint(x: -1, y: -1))
    }

    override func mouseUp(with event: NSEvent) {
        HudWindow.barClicked(window)
        // A click on the bar but not an item closes a popup, as one elsewhere does.
        guard let hit = region(event) else { return HudPopup.close() }
        HudWindow.send(hit.tab.map { .hudTabClicked(hit.item, tab: $0) } ?? .hudClicked(hit.item), from: window)
    }

    override func rightMouseDown(with event: NSEvent) {}
    override func rightMouseUp(with event: NSEvent) {
        guard let i = region(event)?.item else { return }
        HudWindow.send(.hudRightClicked(i), from: window)
    }

    override func scrollWheel(with event: NSEvent) {
        guard let i = region(event)?.item else { return }
        // Physical direction: up is up, whatever natural scrolling says.
        let dy = event.isDirectionInvertedFromDevice ? -event.scrollingDeltaY : event.scrollingDeltaY
        guard event.hasPreciseScrollingDeltas else {
            if dy != 0 { HudWindow.send(.hudScrolled(i, delta: dy > 0 ? 1 : -1), from: window) }
            return
        }
        pending += dy
        while abs(pending) >= Self.pointsPerStep {
            let step = pending > 0 ? 1 : -1
            pending -= CGFloat(step) * Self.pointsPerStep
            HudWindow.send(.hudScrolled(i, delta: step), from: window)
        }
        if event.phase == .ended || event.momentumPhase == .ended { pending = 0 }
    }
}

// The dropdown under a bar item: a command's output, `key: value` lines in
// two columns, or a list to pick from. Click the item again, or anywhere else,
// to close it.
@MainActor
enum HudPopup {
    // The bar it hangs from moved, as for the menu bar; it goes along.
    static func barMoved(_ bar: NSWindow, by dy: CGFloat) {
        guard openOn === bar, dy != 0 else { return }
        for p in [panel, keyPanel as NSPanel?].compactMap({ $0 }) where p.isVisible {
            p.setFrameOrigin(NSPoint(x: p.frame.minX, y: p.frame.minY + dy))
        }
    }

    private static var panel: NSPanel?
    // A track's cover, from the platform's cache.
    static var cover: ((URL) -> NSImage?)?
    // A picker's panel, which takes typing for its filter.
    private static var keyPanel: KeyPanel?
    private static var picker: Picker?
    private static var open: Int?
    // A picker's title, so the launcher's key doesn't close music's list.
    private static var openTitle: String?

    static func showing(title: String) -> Bool { open != nil && openTitle == title }
    // A popup hangs from this bar, so its items stay where the popup points.
    static func isOpen(on bar: NSWindow?) -> Bool { open != nil && bar != nil && openOn === bar }
    // The bar it hangs from: the same item clicked on another screen's bar moves it there.
    private static weak var openOn: NSWindow?
    private static var monitor: Any?
    private static var generation = 0

    static func toggle(item: Int, title: String, command: String, timeout: Double, run: (String, Double, @escaping @MainActor (String) -> Void) -> Void) {
        if open == item, openOn === HudWindow.activeBar { return close() }
        guard let anchor = HudWindow.frame(ofItem: item, on: HudWindow.activeBar) else { return }
        open = item
        openTitle = nil
        openOn = HudWindow.activeBar
        generation += 1
        shown = nil
        let mine = generation
        show(title: title, lines: ["…"], anchor: anchor)
        run(command, timeout) { output in
            guard generation == mine, open == item, let anchor = HudWindow.frame(ofItem: item, on: openOn) else { return }
            show(title: title, lines: output.isEmpty ? ["(nothing)"] : output.components(separatedBy: "\n"), anchor: anchor)
        }
        closeOnClicks()
    }

    static func toggle(item: Int, title: String, lines: [String]) {
        if open == item, openOn === HudWindow.activeBar { return close() }
        guard let anchor = HudWindow.frame(ofItem: item, on: HudWindow.activeBar) else { return }
        open = item
        openTitle = nil
        openOn = HudWindow.activeBar
        generation += 1
        shown = (title, lines)
        show(title: title, lines: lines, anchor: anchor)
        closeOnClicks()
    }

    // What `open` holds for a picker that hangs from no bar item.
    private static let floating = -1

    // Under `item` on the bar clicked, or for a key the bar under the pointer;
    // without one, near the top of the screen with the pointer.
    static func toggle(item: Int?, menu: Menu) {
        ArcMenu.close()
        let title = menu.title
        // The bar the item is on, which on a split bar can be another screen's.
        // A menu opened from another, by its key, takes that one's bar.
        let found = item.flatMap { HudWindow.anchor(ofItem: $0, on: HudWindow.activeBar ?? openOn ?? HudWindow.barUnderPointer) }
        let anchor = found?.frame
        let key = anchor == nil ? floating : item!
        if open == key, openTitle == title, anchor == nil || openOn === found?.bar { return close() }
        open = key
        openTitle = title
        openOn = found?.bar
        openAnchor = anchor
        generation += 1
        shown = nil
        present(menu, anchor: anchor, keeping: nil)
        closeOnClicks()
    }

    // Where the open menu hangs, so an update that resizes it stays put.
    private static var openAnchor: CGRect?

    private static func present(_ menu: Menu, anchor: CGRect?, keeping: Picker.Kept?) {
        guard !menu.items.isEmpty else {
            picker = nil
            return place(content(title: menu.title, lines: ["(nothing)"]), anchor: anchor, key: false)
        }
        let picker = Picker(menu: menu, keeping: keeping) { choice in
            close()
            HudWindow.onEvent?(.picked(choice))
        }
        self.picker = picker
        place(picker.view, anchor: anchor, key: true)
        picker.focus()
    }

    // In place when it's the same size; a new list where it's not, keeping
    // what's typed and picked.
    static func update(menu: Menu) {
        guard openTitle == menu.title else { return }
        if let picker, picker.fits(menu) { return picker.replace(menu) }
        present(menu, anchor: openAnchor, keeping: picker?.kept)
    }

    // What a `lines` popup is showing, so an update that changes nothing redraws nothing.
    private static var shown: (title: String, lines: [String])?

    static func update(item: Int, lines: [String]) {
        guard open == item, let shown, shown.lines != lines, let anchor = HudWindow.frame(ofItem: item, on: openOn) else { return }
        self.shown = (shown.title, lines)
        show(title: shown.title, lines: lines, anchor: anchor)
    }

    // Other apps' clicks; the bar's own come in as item clicks.
    private static func closeOnClicks() {
        guard monitor == nil else { return }
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { _ in
            MainActor.assumeIsolated { close() }
        }
    }

    static func close() {
        open = nil
        openTitle = nil
        picker = nil
        for p in [panel, keyPanel as NSPanel?].compactMap({ $0 }) where p.isVisible { collapse(p) }
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        HudWindow.rehover()
    }

    // Folds to a line, then goes; a popup opened meanwhile keeps its panel.
    private static var collapsing: Set<ObjectIdentifier> = []
    private static func collapse(_ p: NSPanel) {
        guard Motion.allowed, let layer = p.contentView?.layer else { return p.orderOut(nil) }
        let id = ObjectIdentifier(p)
        collapsing.insert(id)
        let fold = CABasicAnimation(keyPath: "transform")
        fold.fromValue = CATransform3DIdentity
        let mid = layer.bounds.height / 2
        // About the middle: a layer-backed view's anchor is its corner.
        fold.toValue = CATransform3DConcat(CATransform3DConcat(CATransform3DMakeTranslation(0, -mid, 0), CATransform3DMakeScale(1, 0.02, 1)),
                                           CATransform3DMakeTranslation(0, mid, 0))
        fold.duration = 0.09
        fold.timingFunction = CAMediaTimingFunction(name: .easeIn)
        fold.fillMode = .forwards
        fold.isRemovedOnCompletion = false
        CATransaction.begin()
        CATransaction.setCompletionBlock {
            MainActor.assumeIsolated {
                guard collapsing.remove(id) != nil else { return }
                p.orderOut(nil)
                layer.removeAnimation(forKey: "fold")
            }
        }
        layer.add(fold, forKey: "fold")
        CATransaction.commit()
    }

    private static func show(title: String, lines: [String], anchor: CGRect) {
        place(content(title: title, lines: lines), anchor: anchor, key: false)
    }

    private static func place(_ view: NSView, anchor: CGRect?, key: Bool) {
        let level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
        let panel: NSPanel
        if key {
            panel = keyPanel ?? KeyPanel(level: level)
            keyPanel = panel as? KeyPanel
            self.panel?.orderOut(nil)
        } else {
            panel = self.panel ?? clickThroughPanel(level: level)
            self.panel = panel
            keyPanel?.orderOut(nil)
        }
        let size = view.frame.size
        // Opening, not refreshing what's up, nor taking over one mid-fold.
        let opening = !panel.isVisible || collapsing.remove(ObjectIdentifier(panel)) != nil
        panel.contentView = view
        let ph = NSScreen.screens.first?.frame.height ?? 0
        let x: CGFloat, y: CGFloat
        if let anchor {
            let screen = NSScreen.screens.map { s -> CGRect in
                CGRect(x: s.frame.minX, y: ph - s.frame.maxY, width: s.frame.width, height: s.frame.height)
            }.first { $0.intersects(anchor) } ?? anchor
            x = min(max(anchor.minX, screen.minX + 8), screen.maxX - size.width - 8)
            y = HudWindow.barTop ? anchor.maxY + 6 : anchor.minY - size.height - 6
        } else {
            // A fifth of the way down the screen with the pointer, as Spotlight sits.
            let s = (NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main)?.visibleFrame ?? .zero
            x = (s.midX - size.width / 2).rounded()
            y = (ph - s.maxY + s.height / 5).rounded()
        }
        panel.setFrame(cocoa(CGRect(x: x, y: y, width: size.width, height: size.height)), display: true)
        if key { panel.makeKeyAndOrderFront(nil) } else { panel.orderFrontRegardless() }
        if opening, Motion.allowed { drawIn(view) }
    }

    // The frame traces itself, then the rows appear top down.
    private static func drawIn(_ view: NSView) {
        let now = CACurrentMediaTime()
        if let frame = view.layer?.sublayers?.first(where: { $0 is CAShapeLayer }) as? CAShapeLayer {
            let trace = CABasicAnimation(keyPath: "strokeEnd")
            trace.fromValue = 0
            trace.toValue = 1
            trace.duration = 0.14
            frame.add(trace, forKey: "trace")
            let fill = CABasicAnimation(keyPath: "fillColor")
            fill.fromValue = NSColor.clear.cgColor
            fill.toValue = frame.fillColor
            fill.duration = 0.1
            fill.beginTime = now + 0.08
            fill.fillMode = .backwards
            frame.add(fill, forKey: "fill")
        }
        // A list's rows are inside its scroll view; each is a step of its own.
        var parts: [NSView] = []
        for v in view.subviews {
            if let scroll = v as? NSScrollView, let doc = scroll.documentView { parts += doc.subviews.prefix(maxLines) } else { parts.append(v) }
        }
        let top = parts.sorted { $0.convert($0.bounds, to: view).maxY > $1.convert($1.bounds, to: view).maxY }
        for (i, v) in top.enumerated() {
            v.wantsLayer = true
            let show = CABasicAnimation(keyPath: "opacity")
            show.fromValue = 0
            show.toValue = 1
            show.duration = 0.08
            show.beginTime = now + 0.1 + min(Double(i) * 0.02, 0.3)
            show.fillMode = .backwards
            v.layer?.add(show, forKey: "show")
        }
    }

    static let maxLines = 24
    static let pad: CGFloat = 14
    static let headerH: CGFloat = 28

    fileprivate static func field(_ s: String, _ font: NSFont, _ color: NSColor) -> NSTextField {
        let f = NSTextField(labelWithString: s)
        f.font = font
        f.textColor = color
        f.lineBreakMode = .byTruncatingTail
        f.sizeToFit()
        return f
    }

    static func content(title: String, lines: [String]) -> NSView {
        let rowH: CGFloat = 20
        let shown = lines.count > maxLines ? Array(lines.prefix(maxLines - 1)) + ["… \(lines.count - maxLines + 1) more lines"] : lines
        let rows: [(NSTextField?, NSTextField)] = shown.map { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("# ") {
                return (nil, field(String(trimmed.dropFirst(2)), Theme.mono(10, .medium), Theme.accent.withAlphaComponent(0.85)))
            }
            if let r = trimmed.range(of: ": "), trimmed.distance(from: trimmed.startIndex, to: r.lowerBound) <= 24 {
                return (field(String(trimmed[..<r.lowerBound]).uppercased(), Theme.mono(10, .medium), Theme.muted),
                        field(String(trimmed[r.upperBound...]), Theme.mono(12), Theme.soft))
            }
            return (nil, field(trimmed, Theme.mono(12), Theme.soft))
        }
        let header = field(title, Theme.mono(10, .medium), Theme.accent.withAlphaComponent(0.85))
        let labelW = rows.compactMap { $0.0?.frame.width }.max() ?? 0
        let col = labelW > 0 ? labelW + 16 : 0
        let valueW = min(rows.map { $0.0 == nil ? $0.1.frame.width - col : $0.1.frame.width }.max() ?? 0, 460)
        let width = ceil(max(pad * 2 + col + valueW, header.frame.width + 20 + pad * 2, 220))
        let height = ceil(headerH + CGFloat(rows.count) * rowH + pad - 2)
        let root = chrome(width: width, height: height, header: header)
        for (i, (label, value)) in rows.enumerated() {
            let y = height - headerH - 6 - CGFloat(i + 1) * rowH + 2
            value.frame = NSRect(x: pad + (label == nil ? 0 : col), y: y, width: label == nil ? width - pad * 2 : valueW,
                                 height: value.frame.height)
            root.addSubview(value)
            if let label {
                let baseline = y + value.lastBaselineOffsetFromBottom
                label.setFrameOrigin(NSPoint(x: pad, y: (baseline - label.lastBaselineOffsetFromBottom).rounded()))
                root.addSubview(label)
            }
        }
        return root
    }

    // The panel's cut-corner frame, mark and title, with its rule under them.
    // With a header, the mark and the title over a rule; a menu draws its own.
    fileprivate static func chrome(width: CGFloat, height: CGFloat, header: NSTextField?) -> NSView {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        root.wantsLayer = true
        // Corners cut like the bar's pills.
        let cut: CGFloat = 8
        let r = root.bounds.insetBy(dx: 0.5, dy: 0.5)
        let path = CGMutablePath()
        path.addLines(between: [
            CGPoint(x: r.minX + cut, y: r.minY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY - cut),
            CGPoint(x: r.maxX - cut, y: r.maxY), CGPoint(x: r.minX, y: r.maxY), CGPoint(x: r.minX, y: r.minY + cut),
        ])
        path.closeSubpath()
        let shape = CAShapeLayer()
        shape.path = path
        // Opaque: even a little see-through lets a white page's text show.
        shape.fillColor = Theme.panel.withAlphaComponent(1).cgColor
        shape.strokeColor = Theme.accent.withAlphaComponent(0.45).cgColor
        shape.lineWidth = 1
        root.layer?.addSublayer(shape)

        guard let header else { return root }
        header.setFrameOrigin(NSPoint(x: pad + 20, y: height - headerH + 6))
        root.addSubview(header)
        let mark = Theme.mark(12)
        mark.setFrameOrigin(NSPoint(x: pad, y: (header.frame.midY - 6).rounded()))
        root.addSubview(mark)
        let rule = NSView(frame: NSRect(x: pad, y: height - headerH, width: width - pad * 2, height: 1))
        rule.wantsLayer = true
        rule.layer?.backgroundColor = Theme.accent.withAlphaComponent(0.2).cgColor
        root.addSubview(rule)
        return root
    }
}

private final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

// Takes typing without activating Kurodeck, as the prompt does, so the app
// you were in stays frontmost.
private final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }

    init(level: NSWindow.Level) {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        self.level = level
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        isReleasedWhenClosed = false
        animationBehavior = .none
    }
}

// A menu: its path and, where it filters, a prompt over its rows, then the
// keys that act on it. Typing narrows it, the arrows move the selection,
// Return picks it and Esc closes; a click picks a row too.
@MainActor
private final class Picker: NSObject, NSTextFieldDelegate {
    let view: NSView
    private let field = NSTextField()
    private let caret = NSView()
    private let count = NSTextField(labelWithString: "")
    private let list = FlippedView()
    private let scroll: NSScrollView
    private var items: [MenuItem] = []
    private var keys: [MenuKey] = []
    private let footer = NSView()
    private var instrument: InstrumentView?
    // The rows' names, for the filter.
    private var names: [String] = []
    // Name and second line together, which say which row is which across an
    // update: two songs called Rain differ by their folders.
    private var ids: [String] = []
    private var preselect: Int?
    private let pick: (Int) -> Void
    private var shown: [Int] = []
    // Where each shown row starts, and how tall it is.
    private var tops: [CGFloat] = []
    private var heights: [CGFloat] = []
    // Only the rows on screen have views, so a list of thousands opens at once.
    private var rows: [Int: PickerRow] = [:]
    private var selected = 0
    private let filters: Bool
    // Columns kept for markers and glyphs when any row has one, so names line up.
    private var markerW: CGFloat = 0
    private var glyphW: CGFloat = 0
    static let width: CGFloat = 360
    private static let headerH: CGFloat = 44, padY: CGFloat = 6, keyLineH: CGFloat = 32, capH: CGFloat = 22
    private static let capGap: CGFloat = 3
    private static var wordFont: NSFont { NSFont.systemFont(ofSize: 11, weight: .medium) }

    // Keys known by their shape get Apple's drawing of it; the rest, their name.
    private static func symbol(_ cap: MenuKey.Cap) -> String? {
        switch cap {
        case .shift: "shift"
        case .return: "return"
        case .left: "arrow.left"
        case .right: "arrow.right"
        case .tab, .char: nil
        }
    }

    private static func word(_ cap: MenuKey.Cap) -> String {
        switch cap {
        case .tab: "tab"
        case let .char(c): c.uppercased()
        default: ""
        }
    }

    private static func capWidth(_ cap: MenuKey.Cap) -> CGFloat {
        symbol(cap) != nil ? capH : max(ceil((word(cap) as NSString).size(withAttributes: [.font: wordFont]).width) + 12, capH)
    }

    private static func capsWidth(_ key: MenuKey) -> CGFloat {
        key.caps.reduce(0) { $0 + capWidth($1) } + capGap * CGFloat(max(0, key.caps.count - 1))
    }

    // Each named key's line and left edge, wrapping onto another line when the next won't fit.
    private static func keyLayout(_ keys: [MenuKey]) -> (spots: [(key: MenuKey, x: CGFloat, line: Int)], lines: Int) {
        let pad = HudPopup.pad
        var spots: [(MenuKey, CGFloat, Int)] = [], x = pad, line = 0
        for key in keys {
            guard let name = key.name else { continue }
            let w = capsWidth(key) + 5 + (name as NSString).size(withAttributes: [.font: Theme.mono(11)]).width
            if x > pad, x + w > width - pad {
                line += 1
                x = pad
            }
            spots.append((key, x, line))
            x += w + 12
        }
        return (spots, spots.isEmpty ? 0 : line + 1)
    }


    private static func footerHeight(_ keys: [MenuKey]) -> CGFloat {
        let lines = keyLayout(keys).lines
        return lines == 0 ? 0 : CGFloat(lines) * keyLineH + 8
    }

    // What's typed, and which row is picked.
    typealias Kept = (query: String, name: String?)

    private static func height(_ item: MenuItem) -> CGFloat {
        switch item {
        case .rule: 9
        case .heading: 26
        case let .row(r): r.sub == nil ? 27 : 42
        }
    }

    private static func size(_ menu: Menu) -> (height: CGFloat, listH: CGFloat) {
        // Sized for the whole list, so it doesn't jump as the filter narrows.
        let fixed = headerH + instrumentHeight(menu.instrument) + padY * 2 + footerHeight(menu.keys)
        // What's left of a short screen under the bar; the list scrolls for the rest.
        let room = (NSScreen.main?.visibleFrame.height ?? .infinity) - 48 - fixed
        let listH = min(menu.items.prefix(HudPopup.maxLines).reduce(0) { $0 + height($1) }, max(room, 27 * 4))
        return (fixed + listH, listH)
    }

    private static func instrumentHeight(_ i: MenuInstrument?) -> CGFloat {
        switch i {
        case .player: 100
        case .level: 70
        case nil: 0
        }
    }

    init(menu: Menu, keeping: Kept?, pick: @escaping (Int) -> Void) {
        preselect = menu.preselect
        filters = menu.filters
        self.pick = pick
        let width = Self.width, pad = HudPopup.pad
        let (height, listH) = Self.size(menu)
        view = HudPopup.chrome(width: width, height: height, header: nil)
        let footerSpace = Self.footerHeight(menu.keys)
        scroll = NSScrollView(frame: NSRect(x: 1, y: footerSpace + Self.padY, width: width - 2, height: listH))
        super.init()

        // The header: where you are, and the prompt when the list filters.
        let headerY = height - Self.headerH
        let path = HudPopup.field(menu.title, Theme.mono(12, .medium), Theme.accent)
        path.frame = NSRect(x: pad, y: headerY + ((Self.headerH - path.frame.height) / 2).rounded(),
                            width: min(path.frame.width, filters ? width * 0.45 : width - pad * 2), height: path.frame.height)
        view.addSubview(path)
        var promptX = path.frame.maxX + 8
        if filters {
            let chevron = HudPopup.field("›", Theme.mono(12), Theme.muted)
            chevron.setFrameOrigin(NSPoint(x: promptX, y: path.frame.minY))
            view.addSubview(chevron)
            promptX = chevron.frame.maxX + 6
            count.font = Theme.mono(10)
            count.textColor = Theme.muted
            count.alignment = .right
            count.frame = NSRect(x: width - pad - 70, y: path.frame.minY + 1, width: 70, height: 14)
            view.addSubview(count)
        }
        field.frame = NSRect(x: promptX, y: headerY + ((Self.headerH - 20) / 2).rounded(), width: width - pad - 76 - promptX, height: 20)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = Theme.mono(13)
        field.textColor = Theme.bright
        field.delegate = self
        // Unseen without a filter, but still the one taking the arrows and Return.
        field.alphaValue = filters ? 1 : 0
        view.addSubview(field)
        if filters {
            caret.wantsLayer = true
            caret.layer?.backgroundColor = Theme.accent.cgColor
            view.addSubview(caret)
            if Motion.allowed {
                let blink = CAKeyframeAnimation(keyPath: "opacity")
                blink.values = [1, 0]
                blink.keyTimes = [0, 0.5]
                blink.calculationMode = .discrete
                blink.duration = 1.1
                blink.repeatCount = .infinity
                caret.layer?.add(blink, forKey: "blink")
            }
        }
        let rule = NSView(frame: NSRect(x: pad, y: headerY, width: width - pad * 2, height: 1))
        rule.wantsLayer = true
        rule.layer?.backgroundColor = Theme.accent.withAlphaComponent(0.25).cgColor
        view.addSubview(rule)
        let instH = Self.instrumentHeight(menu.instrument)
        if instH > 0 {
            let frame = NSRect(x: 0, y: headerY - instH, width: width, height: instH)
            let v: InstrumentView = if case .player = menu.instrument { PlayerCardView(frame: frame) } else { LevelMeterView(frame: frame) }
            view.addSubview(v)
            instrument = v
            let under = NSView(frame: NSRect(x: pad, y: headerY - instH, width: width - pad * 2, height: 1))
            under.wantsLayer = true
            under.layer?.backgroundColor = Theme.accent.withAlphaComponent(0.15).cgColor
            view.addSubview(under)
        }
        footer.frame = NSRect(x: 0, y: 0, width: width, height: footerSpace)
        view.addSubview(footer)

        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.documentView = list
        view.addSubview(scroll)
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification,
                                               object: scroll.contentView)
        take(menu)
        if filters, let keeping { field.stringValue = keeping.query }
        refilter(keep: keeping?.name)
    }

    private func take(_ menu: Menu) {
        if let i = menu.instrument { instrument?.show(i) }
        if menu.keys != keys { drawFooter(menu.keys) }
        keys = menu.keys
        items = menu.items
        names = menu.names
        ids = menu.items.map { if case let .row(r) = $0 { r.name + "\u{0}" + (r.sub ?? "") } else { "" } }
        preselect = menu.preselect
        let rows = items.compactMap { if case let .row(r) = $0 { r } else { nil } }
        markerW = rows.contains { $0.marker != .none } ? 20 : 0
        glyphW = rows.contains { $0.glyph != nil } ? 22 : 0
    }

    // The keys with names, as caps; redrawn when an update changes one.
    private func drawFooter(_ keys: [MenuKey]) {
        footer.subviews.forEach { $0.removeFromSuperview() }
        let height = Self.footerHeight(keys)
        footer.frame.size.height = height
        guard height > 0 else { return }
        let pad = HudPopup.pad
        let rule = NSView(frame: NSRect(x: pad, y: height - 1, width: Self.width - pad * 2, height: 1))
        rule.wantsLayer = true
        rule.layer?.backgroundColor = Theme.accent.withAlphaComponent(0.12).cgColor
        footer.addSubview(rule)
        for (key, x, line) in Self.keyLayout(keys).spots {
            let mid = (height - 4 - (CGFloat(line) + 0.5) * Self.keyLineH).rounded()
            var right = x
            for cap in key.caps {
                let box = capView(cap, at: NSPoint(x: right, y: mid - Self.capH / 2))
                footer.addSubview(box)
                right = box.frame.maxX + Self.capGap
            }
            let name = HudPopup.field(key.name ?? "", Theme.mono(11), Theme.soft)
            name.setFrameOrigin(NSPoint(x: right - Self.capGap + 5, y: (mid - name.frame.height / 2).rounded()))
            footer.addSubview(name)
        }
    }

    private func capView(_ cap: MenuKey.Cap, at origin: NSPoint) -> NSView {
        let box = NSView(frame: NSRect(x: origin.x, y: origin.y, width: Self.capWidth(cap), height: Self.capH))
        box.wantsLayer = true
        box.layer?.borderColor = Theme.muted.withAlphaComponent(0.6).cgColor
        box.layer?.borderWidth = 1
        box.layer?.cornerRadius = 3
        if let name = Self.symbol(cap), let image = NSImage(systemSymbolName: name, accessibilityDescription: Self.word(cap)) {
            let v = NSImageView(image: image)
            v.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 11, weight: .medium)
            v.contentTintColor = Theme.bright
            v.frame = box.bounds.insetBy(dx: 4, dy: 4)
            box.addSubview(v)
        } else {
            let text = HudPopup.field(Self.word(cap), Self.wordFont, Theme.bright)
            text.setFrameOrigin(NSPoint(x: ((box.frame.width - text.frame.width) / 2).rounded(), y: ((Self.capH - text.frame.height) / 2).rounded()))
            box.addSubview(text)
        }
        return box
    }

    @objc private func scrolled(_ note: Notification) { placeRows() }

    func focus() {
        field.window?.makeFirstResponder(field)
        guard let editor = field.currentEditor() as? NSTextView else { return }
        // The block after the text stands in for the caret, which stays at the end.
        editor.insertionPointColor = filters ? .clear : Theme.accent
        pinToEnd(editor)
        if filters {
            NotificationCenter.default.addObserver(self, selector: #selector(selectionMoved), name: NSTextView.didChangeSelectionNotification,
                                                   object: editor)
        }
        placeCaret()
    }

    // However it moved, by key or click, back to the end where the block is.
    @objc private func selectionMoved(_ note: Notification) {
        if let editor = note.object as? NSTextView { pinToEnd(editor) }
    }

    private func pinToEnd(_ editor: NSTextView) {
        let end = NSRange(location: (editor.string as NSString).length, length: 0)
        if editor.selectedRange() != end { editor.setSelectedRange(end) }
    }

    private func placeCaret() {
        guard filters else { return }
        let typed = (field.stringValue as NSString).size(withAttributes: [.font: field.font ?? Theme.mono(13)]).width
        caret.frame = NSRect(x: field.frame.minX + 2 + min(typed, field.frame.width - 10), y: field.frame.minY + 2, width: 7, height: 16)
    }

    var kept: Kept { (field.stringValue, shown.indices.contains(selected) ? ids[shown[selected]] : nil) }

    func fits(_ menu: Menu) -> Bool {
        menu.filters == filters && Self.size(menu).height == view.frame.height && (menu.instrument == nil) == (instrument == nil)
    }

    // New contents in the same window; the filter, the row picked and the scroll stay.
    func replace(_ menu: Menu) {
        // A tick of the card's progress: the rows stay as they are, hover and all.
        if menu.items == items, menu.keys == keys, menu.preselect == preselect {
            if let i = menu.instrument { instrument?.show(i) }
            return
        }
        let name = kept.name, y = scroll.contentView.bounds.minY
        take(menu)
        refilter(keep: name, scrolledTo: y)
    }

    // `keep` picks that row again if it's still shown; else the preselect, as on opening.
    private func refilter(keep: String? = nil, scrolledTo y: CGFloat? = nil) {
        // Rules and headings drop out of a filtered list, which has no groups left to part.
        let query = field.stringValue
        shown = pickerMatches(names, query)
        heights = shown.map { Self.height(items[$0]) }
        tops = heights.reduce(into: [0]) { $0.append($0.last! + $1) }.dropLast()
        rows.values.forEach { $0.removeFromSuperview() }
        rows = [:]
        // At least the scroll's height: a shorter list would sit at its bottom.
        list.frame = NSRect(x: 0, y: 0, width: scroll.frame.width, height: max(heights.reduce(0, +), scroll.frame.height))
        // Typing to filter is a choice, so it picks the first match.
        if let keep, let n = shown.indices.first(where: { pickable($0) && ids[shown[$0]] == keep }) { selected = n }
        else if !query.isEmpty { selected = step(from: -1, by: 1) }
        else if let p = preselect { selected = if let n = shown.firstIndex(of: p), pickable(n) { n } else { step(from: -1, by: 1) } }
        else { selected = -1 }
        // A row picked deep in the list sits a few rows down, not at the bottom edge.
        let top = y ?? (query.isEmpty && shown.indices.contains(selected) ? max(0, tops[selected] - 27 * 3) : 0)
        list.scroll(NSPoint(x: 0, y: max(0, min(top, list.frame.height - scroll.contentSize.height))))
        let total = items.indices.filter { Self.isRow(items[$0]) }.count
        let matching = shown.filter { Self.isRow(items[$0]) }.count
        count.stringValue = query.isEmpty ? "\(total)" : "\(matching) / \(total)"
        placeCaret()
        placeRows()
        highlight()
    }

    private static func isRow(_ item: MenuItem) -> Bool { if case .row = item { true } else { false } }
    private func pickable(_ n: Int) -> Bool { Self.isRow(items[shown[n]]) }
    private func frame(_ n: Int) -> NSRect { NSRect(x: 0, y: tops[n], width: list.frame.width, height: heights[n]) }

    // Views for the rows in sight and a screen either side; the rest go.
    private func placeRows() {
        let seen = scroll.contentView.bounds.insetBy(dx: 0, dy: -scroll.frame.height)
        let near = shown.indices.filter { tops[$0] + heights[$0] > seen.minY && tops[$0] < seen.maxY }
        for (n, row) in rows where !near.contains(n) {
            row.removeFromSuperview()
            rows[n] = nil
        }
        for n in near where rows[n] == nil {
            let row = makeRow(n)
            row.selected = n == selected
            list.addSubview(row)
            rows[n] = row
        }
    }

    private func makeRow(_ n: Int) -> PickerRow {
        let width = list.frame.width, pad = HudPopup.pad, choice = shown[n], h = heights[n]
        switch items[choice] {
        case .rule:
            let row = PickerRow(frame: frame(n), pick: nil)
            let rule = NSView(frame: NSRect(x: pad, y: (h / 2).rounded(), width: width - pad * 2, height: 1))
            rule.wantsLayer = true
            rule.layer?.backgroundColor = Theme.accent.withAlphaComponent(0.12).cgColor
            row.addSubview(rule)
            return row
        case let .heading(text):
            let row = PickerRow(frame: frame(n), pick: nil)
            let label = NSTextField(labelWithAttributedString: NSAttributedString(string: text.uppercased(), attributes: [
                .font: Theme.mono(10, .medium), .foregroundColor: Theme.muted, .kern: 1.0,
            ]))
            label.sizeToFit()
            label.setFrameOrigin(NSPoint(x: pad - 1, y: h - label.frame.height - 4))
            row.addSubview(label)
            return row
        case let .row(r):
            let row = PickerRow(frame: frame(n)) { [weak self] in self?.pick(choice) }
            fill(row, r, query: field.stringValue, width: width, height: h)
            return row
        }
    }

    // Marker, glyph, name over its second line, and readings on the right.
    private func fill(_ row: NSView, _ r: MenuRow, query: String, width: CGFloat, height: CGFloat) {
        let pad = HudPopup.pad
        let nameColor = r.tone == .danger ? Theme.danger : r.tone == .current || r.marker == .on ? Theme.bright : Theme.soft
        // A label's own truncation doesn't reach text it was given with attributes.
        let line = NSMutableParagraphStyle()
        line.lineBreakMode = .byTruncatingTail
        let name = NSMutableAttributedString(string: r.name, attributes: [.font: Theme.mono(12), .foregroundColor: nameColor,
                                                                           .paragraphStyle: line])
        for range in pickerHighlights(r.name, query) {
            name.addAttributes([.foregroundColor: Theme.accent, .underlineStyle: NSUnderlineStyle.single.rawValue], range: range)
        }
        let label = NSTextField(labelWithAttributedString: name)
        label.maximumNumberOfLines = 1
        label.sizeToFit()
        let sub = r.sub.map { HudPopup.field($0, Theme.mono(10), Theme.muted) }
        let lines = label.frame.height + (sub.map { $0.frame.height + 2 } ?? 0)
        let top = ((height - lines) / 2).rounded()
        var x = pad - 1
        if markerW > 0 {
            if let marker = markerView(r.marker) {
                marker.setFrameOrigin(NSPoint(x: x + ((markerW - 4 - marker.frame.width) / 2).rounded(),
                                              y: (top + (label.frame.height - marker.frame.height) / 2).rounded()))
                row.addSubview(marker)
            }
            x += markerW
        }
        if glyphW > 0 {
            if let glyph = r.glyph, let image = StatusIcon.drawn(glyph) ?? NSImage(systemSymbolName: glyph, accessibilityDescription: nil) {
                let v = NSImageView(image: image)
                v.contentTintColor = nameColor
                v.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 11, weight: .regular)
                v.frame = NSRect(x: x, y: (top + (label.frame.height - 14) / 2).rounded(), width: 14, height: 14)
                row.addSubview(v)
            }
            x += glyphW
        }
        var right = width - pad
        if let meta = r.meta {
            let m = HudPopup.field(meta, Theme.mono(10), r.tone == .danger ? Theme.danger : Theme.muted)
            m.setFrameOrigin(NSPoint(x: right - m.frame.width, y: (top + label.frame.height - m.frame.height - 1).rounded()))
            row.addSubview(m)
            right = m.frame.minX - 10
        }
        label.frame = NSRect(x: x, y: top, width: max(0, right - x), height: label.frame.height)
        row.addSubview(label)
        if let sub {
            sub.lineBreakMode = .byTruncatingTail
            sub.frame = NSRect(x: x, y: label.frame.maxY + 2, width: max(0, right - x), height: sub.frame.height)
            row.addSubview(sub)
        }
    }

    // Lit: a glowing dot. Off: a ring. A number: dim text.
    private func markerView(_ marker: MenuRow.Marker) -> NSView? {
        switch marker {
        case .none: return nil
        case let .number(text): return HudPopup.field(text, Theme.mono(10), Theme.muted)
        case .on, .off:
            let lit = marker == .on, d: CGFloat = lit ? 7 : 6
            let dot = NSView(frame: NSRect(x: 0, y: 0, width: d, height: d))
            dot.wantsLayer = true
            dot.layer?.cornerRadius = d / 2
            if lit {
                dot.layer?.backgroundColor = Theme.accent.cgColor
                dot.layer?.shadowColor = Theme.accent.cgColor
                dot.layer?.shadowRadius = 4
                dot.layer?.shadowOpacity = 0.8
                dot.layer?.shadowOffset = .zero
                dot.layer?.masksToBounds = false
            } else {
                dot.layer?.borderColor = Theme.muted.cgColor
                dot.layer?.borderWidth = 1
            }
            return dot
        }
    }

    // The next row that can be picked, past any rules; stays put at either end.
    private func step(from n: Int, by dir: Int) -> Int {
        var i = n + dir
        while shown.indices.contains(i), !pickable(i) { i += dir }
        return shown.indices.contains(i) ? i : (shown.indices.contains(n) ? n : -1)
    }

    private func highlight() {
        for (n, row) in rows { row.selected = n == selected }
        if shown.indices.contains(selected) { list.scrollToVisible(frame(selected)) }
    }

    func controlTextDidChange(_ obj: Notification) {
        guard filters else {
            // Nothing to filter, so a letter is one of the menu's keys or nothing.
            // Cleared first, as the key may redraw the list, which reads the field.
            let c = field.stringValue.last
            field.stringValue = ""
            if let c { press(.char(Character(c.lowercased()))) }
            return
        }
        refilter()
    }

    // The menu's key for that, sent with the item selected; false if it has none.
    @discardableResult
    private func press(_ trigger: MenuKey.Trigger) -> Bool {
        guard trigger != .return, let key = keys.first(where: { $0.on == trigger }) else { return false }
        HudWindow.onEvent?(.menuKey(key.id, row: shown.indices.contains(selected) ? shown[selected] : nil))
        return true
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.moveDown(_:)):
            selected = step(from: selected, by: 1)
        case #selector(NSResponder.moveUp(_:)):
            selected = selected < 0 ? step(from: -1, by: 1) : step(from: selected, by: -1)
        case #selector(NSResponder.insertNewline(_:)):
            if NSApp.currentEvent?.modifierFlags.contains(.shift) == true, press(.shiftReturn) { return true }
            if shown.indices.contains(selected) { pick(shown[selected]) }
            return true
        // Tab would move focus out of the field; with no key for it, nothing.
        case #selector(NSResponder.insertTab(_:)):
            press(.tab)
            return true
        case #selector(NSResponder.insertBacktab(_:)):
            press(.shiftTab)
            return true
        case #selector(NSResponder.moveLeft(_:)):
            return press(.left)
        case #selector(NSResponder.moveRight(_:)):
            return press(.right)
        case #selector(NSResponder.cancelOperation(_:)):
            HudPopup.close()
            return true
        default:
            return false
        }
        highlight()
        return true
    }
}

// What a menu controls, drawn between its header and rows; redrawn in place
// as the menu updates.
@MainActor
private class InstrumentView: NSView {
    func show(_ i: MenuInstrument) {}

    // Buttons post the menu's keys, so a click does what the key would.
    fileprivate static func send(_ id: String) { HudWindow.onEvent?(.menuKey(id, row: nil)) }
}

// Cover, title over artist and album, progress, and the transport.
private final class PlayerCardView: InstrumentView {
    private let art = NSView()
    private var cover: NSImage?
    private let rings = CAShapeLayer()
    private let title = NSTextField(labelWithString: "")
    private let sub = NSTextField(labelWithString: "")
    private let time = NSTextField(labelWithString: "")
    private var ticks: [CALayer] = []
    private var buttons: [String: CardButton] = [:]
    private var shown: PlayerCard?
    private static let steps = 32

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        let pad = HudPopup.pad, side: CGFloat = 72
        art.frame = NSRect(x: pad, y: frame.height - pad - side, width: side, height: side)
        art.wantsLayer = true
        art.layer?.contentsGravity = .resizeAspectFill
        art.layer?.borderColor = Theme.accent.withAlphaComponent(0.25).cgColor
        art.layer?.borderWidth = 1
        // Rings for a track without a cover.
        let path = CGMutablePath()
        for r in stride(from: CGFloat(6), through: side * 0.7, by: 7) {
            path.addEllipse(in: CGRect(x: side / 2 - r, y: side / 2 - r, width: r * 2, height: r * 2))
        }
        rings.path = path
        rings.fillColor = nil
        rings.strokeColor = Theme.accent.withAlphaComponent(0.45).cgColor
        rings.lineWidth = 1
        art.layer?.addSublayer(rings)
        art.layer?.masksToBounds = true
        addSubview(art)

        let x = art.frame.maxX + 12, w = frame.width - x - pad
        for (field, font, color) in [(title, Theme.mono(14, .medium), Theme.bright), (sub, Theme.mono(11), Theme.muted),
                                     (time, Theme.mono(10), Theme.muted)] {
            field.font = font
            field.textColor = color
            field.lineBreakMode = .byTruncatingTail
            field.maximumNumberOfLines = 1
            addSubview(field)
        }
        title.frame = NSRect(x: x, y: art.frame.maxY - 18, width: w, height: 18)
        sub.frame = NSRect(x: x, y: title.frame.minY - 17, width: w, height: 15)
        let barY = sub.frame.minY - 14, gap: CGFloat = 2
        let tw = (w - gap * CGFloat(Self.steps - 1)) / CGFloat(Self.steps)
        for i in 0..<Self.steps {
            let t = CALayer()
            t.frame = CGRect(x: x + CGFloat(i) * (tw + gap), y: barY, width: tw, height: 6)
            layer?.addSublayer(t)
            ticks.append(t)
        }
        var bx = x
        for (id, symbol, bw) in [(PlayerCard.back, "backward.fill", 32.0), (PlayerCard.playPause, "pause.fill", 40.0),
                                 (PlayerCard.skip, "forward.fill", 32.0)] {
            let b = CardButton(frame: NSRect(x: bx, y: art.frame.minY, width: bw, height: 24), symbol: symbol,
                               filled: id == PlayerCard.playPause) { Self.send(id) }
            addSubview(b)
            buttons[id] = b
            bx = b.frame.maxX + 6
        }
        time.alignment = .right
        time.frame = NSRect(x: bx, y: art.frame.minY + 4, width: frame.width - pad - bx, height: 14)
    }

    required init?(coder: NSCoder) { nil }

    override func show(_ i: MenuInstrument) {
        guard case let .player(card) = i, card != shown else { return }
        let found = card.track.flatMap { HudPopup.cover?($0) }
        if card.track != shown?.track || found != cover {
            cover = found
            art.layer?.contents = found?.layerContents(forContentsScale: art.layer?.contentsScale ?? 2)
            rings.isHidden = found != nil
        }
        shown = card
        title.stringValue = card.title
        sub.stringValue = card.sub ?? ""
        let done = card.duration.map { d in d > 0 ? min(1, (card.elapsed ?? 0) / d) : 0 } ?? 0
        let lit = Int((done * Double(Self.steps)).rounded())
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (n, t) in ticks.enumerated() { t.backgroundColor = (n < lit ? Theme.accent : Theme.muted.withAlphaComponent(0.2)).cgColor }
        CATransaction.commit()
        time.stringValue = card.duration.map { "\(Self.clock(card.elapsed ?? 0)) / \(Self.clock($0))" } ?? ""
        buttons[PlayerCard.playPause]?.symbol = card.playing ? "pause.fill" : "play.fill"
    }

    private static func clock(_ s: Double) -> String { String(format: "%d:%02d", Int(s) / 60, Int(s) % 60) }
}

// A small button with an SF Symbol, clicked without taking the keys.
private final class CardButton: NSView {
    private let image = NSImageView()
    private let filled: Bool
    private let act: () -> Void
    var symbol: String { didSet { if symbol != oldValue { draw(symbol) } } }

    init(frame: NSRect, symbol: String, filled: Bool, act: @escaping () -> Void) {
        self.symbol = symbol
        self.filled = filled
        self.act = act
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = filled ? Theme.accent.cgColor : nil
        layer?.borderColor = Theme.muted.withAlphaComponent(0.45).cgColor
        layer?.borderWidth = filled ? 0 : 1
        image.frame = bounds.insetBy(dx: 8, dy: 5)
        image.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 10, weight: .semibold)
        image.contentTintColor = filled ? Theme.onAccent : Theme.soft
        addSubview(image)
        draw(symbol)
    }

    required init?(coder: NSCoder) { nil }

    private func draw(_ name: String) { image.image = NSImage(systemSymbolName: name, accessibilityDescription: nil) }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) { act() }
    }
}

// Bars rising left to right, lit up to the level, and the level in figures.
private final class LevelMeterView: InstrumentView {
    private var bars: [CALayer] = []
    private let figure = NSTextField(labelWithString: "")
    private var shown: LevelMeter?
    private static let count = 24

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        let pad = HudPopup.pad, figureW: CGFloat = 84, gap: CGFloat = 3
        let w = frame.width - pad * 2 - figureW - 12
        let bw = (w - gap * CGFloat(Self.count - 1)) / CGFloat(Self.count)
        for i in 0..<Self.count {
            let b = CALayer()
            let h = 6 + CGFloat(i) * 0.5
            b.frame = CGRect(x: pad + CGFloat(i) * (bw + gap), y: 18, width: bw, height: h)
            layer?.addSublayer(b)
            bars.append(b)
        }
        figure.alignment = .right
        figure.frame = NSRect(x: frame.width - pad - figureW, y: 14, width: figureW, height: 28)
        addSubview(figure)
    }

    required init?(coder: NSCoder) { nil }

    override func show(_ i: MenuInstrument) {
        guard case let .level(m) = i, m != shown else { return }
        shown = m
        let lit = Int(((m.level ?? 0) * Double(Self.count)).rounded())
        let on = m.muted ? Theme.danger.withAlphaComponent(0.5) : Theme.accent
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (n, b) in bars.enumerated() { b.backgroundColor = (m.level != nil && n < lit ? on : Theme.muted.withAlphaComponent(0.2)).cgColor }
        CATransaction.commit()
        let text: NSAttributedString
        if m.muted {
            text = NSAttributedString(string: "MUTED", attributes: [.font: Theme.mono(13, .medium), .foregroundColor: Theme.danger])
        } else if let level = m.level {
            let t = NSMutableAttributedString(string: "\(Int((level * 100).rounded()))",
                                              attributes: [.font: Theme.mono(22, .medium), .foregroundColor: Theme.bright])
            t.append(NSAttributedString(string: "%", attributes: [.font: Theme.mono(11), .foregroundColor: Theme.muted]))
            text = t
        } else {
            text = NSAttributedString(string: "FIXED", attributes: [.font: Theme.mono(13, .medium), .foregroundColor: Theme.muted])
        }
        figure.attributedStringValue = text
    }
}

// One row of a menu: washes under the pointer, stronger while selected, and
// picks on click.
private final class PickerRow: NSView {
    // Nil for a rule or heading, which takes no hover or click.
    private let pick: (() -> Void)?
    private var hovered = false { didSet { paint() } }
    var selected = false { didSet { paint() } }

    init(frame: NSRect, pick: (() -> Void)?) {
        self.pick = pick
        super.init(frame: frame)
        wantsLayer = true
        guard pick != nil else { return }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    required init?(coder: NSCoder) { nil }

    private func paint() {
        let alpha: CGFloat = selected ? 0.18 : hovered ? 0.08 : 0
        layer?.backgroundColor = alpha > 0 ? Theme.accent.withAlphaComponent(alpha).cgColor : nil
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseEntered(with event: NSEvent) { hovered = true }
    override func mouseExited(with event: NSEvent) { hovered = false }
    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) { pick?() }
    }
}

// Reduce Motion in Accessibility turns the HUD's animations off.
@MainActor
enum Motion {
    static var allowed: Bool { !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
}

// A value decoding into place: random glyphs settling left to right. The
// font's mono, so the width holds while it runs.
@MainActor
private final class Scramble: NSObject {
    private static let glyphs = Array("ABCDEFGHJKLMNPRSTUVWXYZ0123456789#%&*+/<>=")
    private static let steps = 8
    private weak var field: NSTextField?
    private let final: NSAttributedString
    private var step = 0

    private init(_ field: NSTextField) {
        self.field = field
        final = field.attributedStringValue
    }

    static func run(_ field: NSTextField) {
        let s = Scramble(field)
        // The timer holds it until it's done.
        Timer.scheduledTimer(timeInterval: 0.02, target: s, selector: #selector(tick(_:)), userInfo: nil, repeats: true)
        s.tick(nil)
    }

    @objc private func tick(_ timer: Timer?) {
        step += 1
        guard let field, step < Self.steps else {
            field?.attributedStringValue = final
            timer?.invalidate()
            return
        }
        let chars = Array(final.string)
        let settled = chars.count * step / Self.steps
        let text = String(chars.enumerated().map { i, c in i < settled || c == " " ? c : Self.glyphs.randomElement()! })
        let attrs = final.length > 0 ? final.attributes(at: 0, effectiveRange: nil) : [:]
        field.attributedStringValue = NSAttributedString(string: text, attributes: attrs)
    }
}

// The HUD starting: the bars draw in from the left edge of the leftmost one,
// and a log under it lists the checks. A clean log folds away by itself; one
// with a problem stays until a click. Any key skips to the end.
extension HudWindow {
    private static var bootLog: NSPanel?
    private static var bootMonitors: [Any] = []
    private static var bootKeys: Any?
    private static var bootGen = 0
    private static let sweepFor = 0.5
    private static let rowEvery = 0.1

    static func boot(_ lines: [BootLine]) {
        let shown = bars.filter(\.isVisible).sorted { $0.frame.minX < $1.frame.minX }
        guard let first = shown.first, let last = shown.last else { return }
        bootGen += 1
        let ok = lines.allSatisfy(\.ok)
        if Motion.allowed {
            let minX = first.frame.minX, total = last.frame.maxX - minX, begin = CACurrentMediaTime() + 0.05
            for bar in shown {
                (bar.contentView as? BarView)?.sweep(from: begin + sweepFor * Double((bar.frame.minX - minX) / total),
                                                    for: sweepFor * Double(bar.frame.width / total), top: barTop)
            }
        }
        // Without motion only a problem is worth a log; a clean boot closes an old one.
        guard Motion.allowed || !ok else { return endBoot() }
        logTitle = Self.bootTitle
        showLog(lines, under: first, ok: ok, title: Self.bootTitle)
        watchForSkip(ok: ok)
    }

    private static let bootTitle = "KURODECK · BOOT"
    private static var logTitle = ""

    // A restart or shutdown's log, updated as apps quit; drawn in once, then
    // redrawn in place. Nil folds it away.
    static func powerLog(_ lines: [BootLine]?, title: String) {
        guard let lines else { return endBoot() }
        guard let first = bars.filter(\.isVisible).min(by: { $0.frame.minX < $1.frame.minX }) else { return }
        let fresh = !(bootLog?.isVisible ?? false) || logTitle != title
        if fresh {
            bootGen += 1
            stopWatching()
        }
        logTitle = title
        let ok = lines.allSatisfy(\.ok)
        showLog(lines, under: first, ok: ok, title: title, animate: fresh, autoFold: false)
        // Below the lists, so the mark's cancel stays on top of it.
        bootLog?.level = .floating
        if !ok { watchForSkip(ok: false) }
    }

    // Right to left from the rightmost bar, then `done`. They come back on
    // `unsweep`, when the power-off fails, or if the Mac is somehow still on
    // a minute later.
    static func sweepOut(_ done: @escaping @MainActor () -> Void) {
        let shown = bars.filter(\.isVisible).sorted { $0.frame.minX < $1.frame.minX }
        guard Motion.allowed, let first = shown.first, let last = shown.last else { return done() }
        let total = last.frame.maxX - first.frame.minX, begin = CACurrentMediaTime() + 0.05
        for bar in shown {
            (bar.contentView as? BarView)?.sweepOut(from: begin + sweepFor * Double((last.frame.maxX - bar.frame.maxX) / total),
                                                   for: sweepFor * Double(bar.frame.width / total))
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05 + sweepFor + 0.1) { MainActor.assumeIsolated { done() } }
        sweptGen += 1
        let gen = sweptGen
        DispatchQueue.main.asyncAfter(deadline: .now() + 60) { MainActor.assumeIsolated { if sweptGen == gen { unsweep() } } }
    }

    private static var sweptGen = 0

    static func unsweep() {
        sweptGen += 1
        bars.forEach { ($0.contentView as? BarView)?.endSweep() }
        endBoot()
    }

    // A theme change runs every value on the bars through the scramble.
    static func scrambleAll() {
        guard Motion.allowed else { return }
        for bar in bars where bar.isVisible {
            bar.contentView?.subviews.compactMap { $0 as? NSTextField }.forEach(Scramble.run)
        }
    }

    private static func showLog(_ lines: [BootLine], under bar: NSPanel, ok: Bool, title: String,
                                animate: Bool = true, autoFold: Bool = true) {
        let pad = HudPopup.pad, headerH = HudPopup.headerH, rowH: CGFloat = 20
        let header = HudPopup.field(title, Theme.mono(10, .medium), Theme.accent.withAlphaComponent(0.85))
        let rows = lines.enumerated().map { i, line -> (NSTextField, NSTextField) in
            let final = i == lines.count - 1
            let color = !line.ok ? Theme.danger : final ? Theme.accent : Theme.soft
            return (HudPopup.field(line.label, Theme.mono(10, .medium), Theme.muted),
                    HudPopup.field(line.value, Theme.mono(12, final || !line.ok ? .semibold : .regular), color))
        }
        let labelW = rows.map(\.0.frame.width).max() ?? 0, valueW = rows.map(\.1.frame.width).max() ?? 0
        let width = ceil(max(pad * 2 + labelW + 16 + valueW, header.frame.width + 20 + pad * 2, 240))
        let height = ceil(headerH + CGFloat(rows.count) * rowH + pad - 2)
        let root = HudPopup.chrome(width: width, height: height, header: header)
        for (i, (label, value)) in rows.enumerated() {
            let y = height - headerH - 6 - CGFloat(i + 1) * rowH + 2
            value.setFrameOrigin(NSPoint(x: pad + labelW + 16, y: y))
            let baseline = y + value.lastBaselineOffsetFromBottom
            label.setFrameOrigin(NSPoint(x: pad, y: (baseline - label.lastBaselineOffsetFromBottom).rounded()))
            root.addSubview(label)
            root.addSubview(value)
        }
        let panel = bootLog ?? clickThroughPanel(level: NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1))
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
        bootLog = panel
        panel.contentView = root
        // One with a problem takes the click that closes it.
        panel.ignoresMouseEvents = ok
        let f = bar.frame
        panel.setFrame(NSRect(x: f.minX + 12, y: barTop ? f.minY - 6 - height : f.maxY + 6, width: width, height: height), display: true)
        panel.orderFrontRegardless()
        let now = CACurrentMediaTime()
        if Motion.allowed, animate {
            if let frame = root.layer?.sublayers?.first(where: { $0 is CAShapeLayer }) as? CAShapeLayer {
                let trace = CABasicAnimation(keyPath: "strokeEnd")
                trace.fromValue = 0
                trace.toValue = 1
                trace.duration = 0.14
                frame.add(trace, forKey: "trace")
            }
            // Each check lands as the sweep passes, the summing-up line last.
            for (i, (label, value)) in rows.enumerated() {
                for v in [label, value] {
                    v.wantsLayer = true
                    let show = CABasicAnimation(keyPath: "opacity")
                    show.fromValue = 0
                    show.toValue = 1
                    show.duration = 0.08
                    show.beginTime = now + 0.12 + Double(i) * rowEvery
                    show.fillMode = .backwards
                    v.layer?.add(show, forKey: "show")
                }
            }
        }
        guard ok, autoFold else { return }
        let gen = bootGen
        let shownFor = 0.12 + Double(rows.count) * rowEvery + 0.45
        DispatchQueue.main.asyncAfter(deadline: .now() + shownFor) {
            MainActor.assumeIsolated { if bootGen == gen { endBoot() } }
        }
    }

    // A key skips to the finished bar; a click closes a log left up for a problem.
    private static func watchForSkip(ok: Bool) {
        stopWatching()
        bootKeys = NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: { _ in
            MainActor.assumeIsolated { skip(ok: ok) }
        })
        if !ok, let clicks = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { _ in
            MainActor.assumeIsolated { endBoot() }
        }) { bootMonitors.append(clicks) }
        if !ok, let mine = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown, handler: { event in
            MainActor.assumeIsolated { if event.window === bootLog { endBoot() } }
            return event
        }) { bootMonitors.append(mine) }
    }

    private static func stopWatching() {
        stopKeys()
        bootMonitors.forEach { NSEvent.removeMonitor($0) }
        bootMonitors = []
    }

    private static func stopKeys() {
        if let bootKeys { NSEvent.removeMonitor(bootKeys) }
        bootKeys = nil
    }

    private static func skip(ok: Bool) {
        bars.forEach { ($0.contentView as? BarView)?.endSweep() }
        // The bar's done; a log with a problem waits for its click.
        if ok { endBoot() } else { stopKeys() }
    }

    // Folds the log to a line and lets the bars be.
    private static func endBoot() {
        stopWatching()
        bootGen += 1
        guard let panel = bootLog, panel.isVisible else { return }
        guard Motion.allowed, let layer = panel.contentView?.layer else { return panel.orderOut(nil) }
        let mid = layer.bounds.height / 2
        let fold = CABasicAnimation(keyPath: "transform")
        fold.toValue = CATransform3DConcat(CATransform3DConcat(CATransform3DMakeTranslation(0, -mid, 0), CATransform3DMakeScale(1, 0.02, 1)),
                                           CATransform3DMakeTranslation(0, mid, 0))
        fold.duration = 0.09
        fold.timingFunction = CAMediaTimingFunction(name: .easeIn)
        fold.fillMode = .forwards
        fold.isRemovedOnCompletion = false
        let gen = bootGen
        CATransaction.begin()
        CATransaction.setCompletionBlock {
            MainActor.assumeIsolated {
                guard bootGen == gen else { return }
                panel.orderOut(nil)
                layer.removeAnimation(forKey: "fold")
            }
        }
        layer.add(fold, forKey: "fold")
        CATransaction.commit()
    }
}

// Bars beside the track that move with how loud it is. One level for the
// whole track, so each bar wobbles around it at its own rate.
final class LevelsView: NSView {
    // Set by the platform when a track starts: 0...1, nil when nothing plays.
    static var level: (() -> Float?)?
    private var bars: [CALayer] = []
    private var timer: Timer?
    private static let count = 4, width: CGFloat = 2, gap: CGFloat = 2, tall: CGFloat = 10

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: CGFloat(Self.count) * (Self.width + Self.gap) - Self.gap, height: Self.tall))
        wantsLayer = true
        for _ in 0..<Self.count {
            let bar = CALayer()
            bar.backgroundColor = Theme.accent.cgColor
            layer?.addSublayer(bar)
            bars.append(bar)
        }
        tick()
    }

    required init?(coder: NSCoder) { nil }

    // The bar redraws every second, so each one stops when it's taken down.
    override func viewDidMoveToWindow() {
        timer?.invalidate()
        timer = nil
        guard window != nil, Motion.allowed else { return }
        let t = Timer(timeInterval: 1.0 / 20, target: self, selector: #selector(tick), userInfo: nil, repeats: true)
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    @objc private func tick() {
        guard window?.isVisible == true else { return }
        let level = CGFloat(Self.level?() ?? 0), t = CACurrentMediaTime()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (i, bar) in bars.enumerated() {
            let wobble = Motion.allowed ? 0.45 + 0.55 * abs(sin(t * (5.3 + Double(i) * 2.1) + Double(i))) : 0.6
            let h = max(2, (Self.tall * level * CGFloat(wobble)).rounded())
            bar.frame = CGRect(x: CGFloat(i) * (Self.width + Self.gap), y: 0, width: Self.width, height: h)
        }
        CATransaction.commit()
    }
}
