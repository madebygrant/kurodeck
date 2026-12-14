import AppKit
import KurodeckCore

// With the menu bar set to hide, a top bar sits flush with its screen's top,
// and the menu bar slides in over it when the pointer touches the edge. This
// moves the bar down with it and back up after, in step, by watching the menu
// bar's own window; nothing an app does can stop the menu bar showing.
@MainActor
enum MenuBar {
    static var follows = true
    // The bars that sit flush, with the frame each was laid out at.
    private static var flush: [(bar: NSWindow, frame: NSRect)] = []
    private static var drops: [ObjectIdentifier: CGFloat] = [:]
    private static var monitors: [Any] = []
    private static var timer: Timer?
    private static var ids: [CGWindowID] = []
    private static var lastSearch = Date.distantPast
    private static var warned = false
    // When a menu bar last showed, or the watch began; the watch ends `giveUp`
    // seconds after, so a pointer resting at the top with no menu bar coming costs nothing.
    private static var lastShown = Date.distantPast
    // How near the top the pointer is before the menu bar is worth watching.
    private static let band: CGFloat = 4
    // macOS takes up to about a second to start sliding the menu bar in.
    private static let giveUp = 2.0

    // Where `showBars` puts a bar laid out at `frame`: already down if it is,
    // so a redraw never puts it back under the menu bar for a frame.
    static func placed(_ bar: NSWindow, _ frame: NSRect) -> NSRect {
        frame.offsetBy(dx: 0, dy: -(drops[ObjectIdentifier(bar)] ?? 0))
    }

    // From `showBars`, with each bar and the frame it was laid out at.
    static func layout(_ bars: [(NSWindow, NSRect)], top: Bool) {
        let next: [(bar: NSWindow, frame: NSRect)] = !follows || !top ? [] : bars.compactMap { bar, frame in
            guard bar.isVisible, let screen = bar.screen?.frame, frame.maxY >= screen.maxY - 0.5 else { return nil }
            return (bar, frame)
        }
        // Stopped with the old list, so a bar that's down comes back up.
        guard !next.isEmpty else {
            flush = flush.map { old in (old.bar, bars.first { $0.0 === old.bar }?.1 ?? old.frame) }
            return stop()
        }
        flush = next
        let kept = Set(flush.map { ObjectIdentifier($0.bar) })
        drops = drops.filter { kept.contains($0.key) }
        guard monitors.isEmpty else { return }
        // Over Kurodeck's own bar the moves come to it, not to other apps.
        if let global = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged], handler: { _ in
            MainActor.assumeIsolated { pointerMoved() }
        }) { monitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged], handler: { event in
            MainActor.assumeIsolated { pointerMoved() }
            return event
        }) { monitors.append(local) }
    }

    static func stop() {
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors = []
        timer?.invalidate()
        timer = nil
        for (bar, frame) in flush where (drops[ObjectIdentifier(bar)] ?? 0) != 0 { move(bar, frame, by: 0) }
        flush = []
        drops = [:]
    }

    private static var nearTop: Bool {
        let p = NSEvent.mouseLocation
        return flush.contains { $0.frame.minX <= p.x && p.x < $0.frame.maxX && p.y >= $0.frame.maxY - band }
    }

    // Watched only from the edge until the menu bar's gone again, so the
    // window list isn't read all day.
    private static func pointerMoved() {
        guard timer == nil, nearTop else { return }
        lastShown = Date()
        let t = Timer(timeInterval: 1.0 / 60, repeats: true) { _ in MainActor.assumeIsolated { tick() } }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        tick()
    }

    private static func tick() {
        let bounds = menuBars()
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        for (bar, frame) in flush {
            let drop = MenuBarFollow.drop(menuBars: bounds, screenTop: primaryHeight - frame.maxY, minX: frame.minX, maxX: frame.maxX)
            if drop != (drops[ObjectIdentifier(bar)] ?? 0) { move(bar, frame, by: drop) }
        }
        if drops.values.contains(where: { $0 > 0 }) { lastShown = Date() }
        if Date().timeIntervalSince(lastShown) > Self.giveUp || (!nearTop && drops.values.allSatisfy { $0 == 0 }) {
            timer?.invalidate()
            timer = nil
        }
    }

    private static func move(_ bar: NSWindow, _ frame: NSRect, by drop: CGFloat) {
        let was = drops[ObjectIdentifier(bar)] ?? 0
        drops[ObjectIdentifier(bar)] = drop
        bar.setFrameOrigin(NSPoint(x: frame.minX, y: frame.minY - drop))
        HudPopup.barMoved(bar, by: was - drop)
    }

    // The window server's "Menubar" windows, found by name at most once a
    // second and then read by id, which is cheap enough for every frame.
    private static func menuBars() -> [CGRect] {
        func read() -> [CGRect] {
            ids.compactMap { id in
                let info = (CGWindowListCopyWindowInfo(.optionIncludingWindow, id) as? [[String: Any]])?.first
                return (info?[kCGWindowBounds as String] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0) }
            }
        }
        let found = read()
        if (found.count == ids.count && !found.isEmpty) || Date().timeIntervalSince(lastSearch) < 1 { return found }
        lastSearch = Date()
        let all = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] ?? []
        ids = all.filter { ($0[kCGWindowName as String] as? String) == "Menubar" && ($0[kCGWindowOwnerName as String] as? String) == "Window Server" }
            .compactMap { ($0[kCGWindowNumber as String] as? NSNumber)?.uint32Value }
        if ids.isEmpty && !warned {
            warned = true
            log.notice("no Menubar window found; the HUD won't follow the menu bar")
        }
        return read()
    }
}
