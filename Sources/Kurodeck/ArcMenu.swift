import AppKit
import KurodeckCore

// The mark's actions as rings fanning out from the bar's edge under it.
@MainActor
enum ArcMenu {
    private static var panel: ArcPanel?
    private static var monitor: Any?

    static var showing: Bool { panel?.isVisible == true }

    static func toggle(_ arc: Arc) {
        if showing { return close() }
        HudPopup.close()
        guard let (mark, bar) = HudWindow.anchor(ofItem: HudRows.markItem, on: HudWindow.activeBar ?? HudWindow.barUnderPointer),
              let screen = bar.screen else { return }
        let ph = NSScreen.screens.first?.frame.height ?? 0
        // In top-left coordinates, as the anchor is.
        let barRect = CGRect(x: bar.frame.minX, y: ph - bar.frame.maxY, width: bar.frame.width, height: bar.frame.height)
        let room = CGRect(x: screen.frame.minX, y: ph - screen.frame.maxY, width: screen.frame.width, height: screen.frame.height)
        let down = HudWindow.barTop
        let view = ArcView(arc, rightward: mark.midX + ArcView.reach < room.maxX, downward: down)
        let size = view.frame.size
        // From the screen's corner nearest the mark, flush to its edge; the
        // shadow's room on that side falls off the screen.
        let x = view.rightward ? room.minX - ArcView.inset : room.maxX - size.width + ArcView.inset
        let y = down ? barRect.maxY : barRect.minY - size.height
        let panel = self.panel ?? ArcPanel()
        self.panel = panel
        panel.contentView = view
        panel.setFrame(cocoa(CGRect(x: x, y: y, width: size.width, height: size.height)), display: true)
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(view)
        if Motion.allowed { view.bloom() }
        // Clicks in other apps; the bar's own come in as item clicks.
        monitor = monitor ?? NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { _ in
            MainActor.assumeIsolated { close() }
        }
    }

    static func close() {
        (panel?.contentView as? ArcView)?.stop()
        panel?.orderOut(nil)
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    fileprivate static func pick(_ i: Int) {
        close()
        HudWindow.onEvent?(.arcPicked(i))
    }
}

private final class ArcPanel: NSPanel {
    override var canBecomeKey: Bool { true }

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        isReleasedWhenClosed = false
        animationBehavior = .none
    }
}

private final class ArcView: NSView {
    // Each ring's inner and outer radius; a third would go on outward.
    private static let rings: [(CGFloat, CGFloat)] = [(108, 198), (208, 298)]
    static let holdFor = 1.5
    // From the mark's centre to the panel's edge, and the card's room past the rings.
    // Room past the rings for the backing's shadow, off screen on the side
    // flush with its edge.
    static let inset: CGFloat = 20
    // Degrees from along the bar to square to it, shared by the backing and the rings.
    private static let span: CGFloat = 90
    private static let card = CGSize(width: 200, height: 96)
    static var reach: CGFloat { (rings.last?.1 ?? 0) + 12 + card.width + 8 }

    private struct Segment {
        let flat: Int, ring: Int, number: Int
        let r0: CGFloat, r1: CGFloat, from: CGFloat, to: CGFloat
        let item: ArcSegment
        let shape = CAShapeLayer()
        let label: NSTextField
        let digit: NSTextField
    }

    let rightward: Bool
    private let downward: Bool
    private let centre: CGPoint
    private var segments: [Segment] = []
    private var selected: Int?
    private var held: (segment: Int, since: Date)?
    private var tick: Timer?
    private let fuse = CAShapeLayer()
    private let card = NSView()
    private let cardTitle = NSTextField(labelWithString: "")
    private let cardTime = NSTextField(labelWithString: "")
    private let cardNote = NSTextField(labelWithString: "")

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    init(_ arc: Arc, rightward: Bool, downward: Bool) {
        self.rightward = rightward
        self.downward = downward
        let outer = Self.rings[min(arc.rings.count, Self.rings.count) - 1].1
        let size = NSSize(width: Self.inset + Self.reach, height: max(outer + 10 + Self.inset, outer * 0.72 + Self.card.height + 8))
        centre = CGPoint(x: rightward ? Self.inset : size.width - Self.inset, y: downward ? 0 : size.height)
        super.init(frame: NSRect(origin: .zero, size: size))
        wantsLayer = true
        // One solid piece behind the rings, so the gaps read as seams and
        // nothing behind shows through. Its edge leaves out the side on the bar.
        let backing = CAShapeLayer()
        backing.path = sector(Self.rings[0].0 - 6, outer + 10, 0, Self.span)
        backing.fillColor = Self.solid.cgColor
        let edge = CAShapeLayer()
        edge.path = sector(Self.rings[0].0 - 6, outer + 10, 0, Self.span, closed: false)
        edge.fillColor = nil
        edge.strokeColor = Theme.accent.withAlphaComponent(0.3).cgColor
        edge.lineWidth = 1
        backing.addSublayer(edge)
        backing.shadowColor = NSColor.black.cgColor
        backing.shadowOpacity = 0.6
        backing.shadowRadius = 18
        backing.shadowOffset = .zero
        backing.shadowPath = backing.path
        layer?.addSublayer(backing)
        var flat = 0
        for (r, ring) in arc.rings.prefix(Self.rings.count).enumerated() {
            let (r0, r1) = Self.rings[r]
            let widths = ring.map { Double(Self.text($0.label, Self.font(r), .white).size().width) }
            for (seg, span) in zip(ring, arcLayout(widths: widths, radius: Double((r0 + r1) / 2), span: Double(Self.span))) {
                let label = NSTextField(labelWithAttributedString: Self.text(seg.label, Self.font(r), Theme.soft))
                let digit = NSTextField(labelWithAttributedString: Self.text("\(flat + 1)", Theme.mono(9), Theme.muted))
                let s = Segment(flat: flat, ring: r, number: flat + 1, r0: r0, r1: r1, from: CGFloat(span.from), to: CGFloat(span.to),
                                item: seg, label: label, digit: digit)
                s.shape.path = sector(r0, r1, s.from, s.to)
                s.shape.lineWidth = 1
                layer?.addSublayer(s.shape)
                // The number sits over the label, the pair centred mid-segment.
                let mid = point(r: (r0 + r1) / 2, a: (s.from + s.to) / 2)
                label.sizeToFit()
                digit.sizeToFit()
                let h = label.frame.height + digit.frame.height
                digit.setFrameOrigin(NSPoint(x: (mid.x - digit.frame.width / 2).rounded(), y: (mid.y - h / 2).rounded()))
                label.setFrameOrigin(NSPoint(x: (mid.x - label.frame.width / 2).rounded(), y: (mid.y - h / 2 + digit.frame.height).rounded()))
                addSubview(digit)
                addSubview(label)
                segments.append(s)
                flat += 1
            }
        }
        fuse.fillColor = Theme.danger.cgColor
        layer?.addSublayer(fuse)
        buildCard(outer)
        paint()
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self))
    }

    required init?(coder: NSCoder) { nil }

    private static var solid: NSColor { Theme.panel.withAlphaComponent(1) }

    private static func font(_ ring: Int) -> NSFont { Theme.mono(ring == 0 ? 10 : 11, .medium) }

    private static func text(_ s: String, _ font: NSFont, _ color: NSColor) -> NSAttributedString {
        NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: color, .kern: font.pointSize * 0.1])
    }

    // Degrees run from along the bar (0) to square to it (90), mirrored to fit the screen.
    private func point(r: CGFloat, a: CGFloat) -> CGPoint {
        let rad = a * .pi / 180
        return CGPoint(x: centre.x + (rightward ? 1 : -1) * r * cos(rad), y: centre.y + (downward ? 1 : -1) * r * sin(rad))
    }

    // Open, it has no straight side at `from`.
    private func sector(_ r0: CGFloat, _ r1: CGFloat, _ from: CGFloat, _ to: CGFloat, closed: Bool = true) -> CGPath {
        let path = CGMutablePath()
        let steps = max(2, Int((to - from).rounded(.up)))
        let outer = (0...steps).map { point(r: r1, a: from + (to - from) * CGFloat($0) / CGFloat(steps)) }
        let inner = (0...steps).reversed().map { point(r: r0, a: from + (to - from) * CGFloat($0) / CGFloat(steps)) }
        path.addLines(between: outer + inner)
        if closed { path.closeSubpath() }
        return path
    }

    private func segment(at p: CGPoint) -> Int? {
        let dx = (p.x - centre.x) * (rightward ? 1 : -1), dy = (p.y - centre.y) * (downward ? 1 : -1)
        let r = hypot(dx, dy), a = atan2(dy, dx) * 180 / .pi
        return segments.firstIndex { r >= $0.r0 && r <= $0.r1 && a >= $0.from && a <= $0.to }
    }

    private func buildCard(_ outer: CGFloat) {
        let size = Self.card
        let x = rightward ? centre.x + outer + 12 : centre.x - outer - 12 - size.width
        let y = downward ? outer * 0.72 : bounds.height - outer * 0.72 - size.height
        card.frame = NSRect(x: x, y: y, width: size.width, height: size.height)
        card.wantsLayer = true
        card.layer?.backgroundColor = Self.solid.cgColor
        card.layer?.borderColor = Theme.danger.withAlphaComponent(0.5).cgColor
        card.layer?.borderWidth = 1
        card.isHidden = true
        for (field, top, height) in [(cardTitle, 10.0, 16.0), (cardTime, 28.0, 24.0), (cardNote, 56.0, 30.0)] {
            field.frame = NSRect(x: 14, y: top, width: size.width - 28, height: height)
            card.addSubview(field)
        }
        cardNote.maximumNumberOfLines = 2
        cardNote.lineBreakMode = .byWordWrapping
        addSubview(card)
    }

    // Fill, edge and words for each segment: brighter where selected, red where held.
    private func paint() {
        for (i, s) in segments.enumerated() {
            let on = i == selected
            let tint = s.item.hold ? Theme.danger : Theme.accent
            let mix: CGFloat = on ? (s.item.hold ? 0.26 : 0.22) : (s.item.hold ? 0.09 : 0.1)
            s.shape.fillColor = (Self.solid.blended(withFraction: mix, of: tint) ?? Self.solid).cgColor
            s.shape.strokeColor = (on ? tint : tint.withAlphaComponent(0.6)).cgColor
            s.label.attributedStringValue = Self.text(s.item.label, Self.font(s.ring), on ? (s.item.hold ? Theme.danger : Theme.bright) : Theme.soft)
            s.digit.attributedStringValue = Self.text("\(s.number)", Theme.mono(9), on ? tint : Theme.muted)
        }
    }

    func bloom() {
        for (i, s) in segments.enumerated() {
            let show = CABasicAnimation(keyPath: "opacity")
            show.fromValue = 0
            show.toValue = 1
            show.duration = 0.12
            show.beginTime = CACurrentMediaTime() + Double(i) * 0.03
            show.fillMode = .backwards
            for l in [s.shape, s.label.layer, s.digit.layer].compactMap({ $0 }) { l.add(show, forKey: "show") }
        }
    }

    private func select(_ i: Int?) {
        guard i != selected else { return }
        cancelHold()
        selected = i
        paint()
    }

    private func act(_ i: Int) {
        select(i)
        if segments[i].item.hold { startHold(i) } else { ArcMenu.pick(i) }
    }

    private func startHold(_ i: Int) {
        guard held == nil else { return }
        held = (i, Date())
        let s = segments[i]
        card.isHidden = false
        cardTitle.attributedStringValue = Self.text("HOLD TO " + s.item.label, Theme.mono(10, .medium), Theme.danger)
        cardNote.attributedStringValue = NSAttributedString(string: (s.item.note.map { $0 + " " } ?? "") + "Let go to cancel.",
                                                            attributes: [.font: Theme.mono(10), .foregroundColor: Theme.muted])
        tick = Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.holding() }
        }
        holding()
    }

    private func holding() {
        guard let held else { return }
        let s = segments[held.segment]
        let done = min(1, Date().timeIntervalSince(held.since) / Self.holdFor)
        fuse.path = sector(s.r1 + 2, s.r1 + 8, s.from, s.from + (s.to - s.from) * CGFloat(done))
        let time = NSMutableAttributedString(string: String(format: "%.1f", done * Self.holdFor),
                                             attributes: [.font: Theme.mono(18, .medium), .foregroundColor: Theme.bright])
        time.append(NSAttributedString(string: String(format: " / %.1f s", Self.holdFor),
                                       attributes: [.font: Theme.mono(10), .foregroundColor: Theme.muted]))
        cardTime.attributedStringValue = time
        if done >= 1 {
            let i = held.segment
            cancelHold()
            ArcMenu.pick(i)
        }
    }

    private func cancelHold() {
        tick?.invalidate()
        tick = nil
        held = nil
        fuse.path = nil
        card.isHidden = true
    }

    func stop() { cancelHold() }

    // Along the bar, and away from it, as the arc lies on screen.
    override func keyDown(with event: NSEvent) {
        let out = downward ? 125 : 126, back = downward ? 126 : 125
        let along = rightward ? 123 : 124, toward = rightward ? 124 : 123
        switch Int(event.keyCode) {
        case 53: ArcMenu.close()
        case 36, 76: if let selected, !event.isARepeat { act(selected) }
        case out: changeRing(by: 1)
        case back: changeRing(by: -1)
        case along: step(by: 1)
        case toward: step(by: -1)
        default:
            if let n = event.charactersIgnoringModifiers.flatMap(Int.init), segments.indices.contains(n - 1) { select(n - 1) }
        }
    }

    override func keyUp(with event: NSEvent) {
        if [36, 76].contains(Int(event.keyCode)) { cancelHold() }
    }

    private func step(by d: Int) {
        guard let selected else { return select(segments.indices.first) }
        let ring = segments.filter { $0.ring == segments[selected].ring }.map(\.flat)
        guard let at = ring.firstIndex(of: selected) else { return }
        select(ring[min(max(at + d, 0), ring.count - 1)])
    }

    // To the segment in the next ring nearest in angle.
    private func changeRing(by d: Int) {
        guard let selected else { return select(segments.indices.first) }
        let s = segments[selected], mid = (s.from + s.to) / 2
        let next = segments.filter { $0.ring == s.ring + d }
        guard let near = next.min(by: { abs(($0.from + $0.to) / 2 - mid) < abs(($1.from + $1.to) / 2 - mid) }) else { return }
        select(near.flat)
    }

    override func mouseMoved(with event: NSEvent) {
        guard held == nil else { return }
        select(segment(at: convert(event.locationInWindow, from: nil)))
    }

    override func mouseExited(with event: NSEvent) { if held == nil { select(nil) } }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // Off the rings closes it, as a click anywhere else does.
    override func mouseDown(with event: NSEvent) {
        guard let i = segment(at: convert(event.locationInWindow, from: nil)) else { return ArcMenu.close() }
        select(i)
        if segments[i].item.hold { startHold(i) }
    }

    override func mouseUp(with event: NSEvent) {
        if held != nil { return cancelHold() }
        guard let i = segment(at: convert(event.locationInWindow, from: nil)), i == selected, !segments[i].item.hold else { return }
        ArcMenu.pick(i)
    }
}
