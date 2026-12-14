import AppKit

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
    // How near the top the pointer is before the menu bar is worth watching.
    private static let band: CGFloat = 4

    // From `showBars`, after it frames each bar; keeps a bar that's down, down.
    static func layout(_ bars: [NSWindow], top: Bool) {
        flush = !follows || !top ? [] : bars.compactMap { bar in
            guard bar.isVisible, let screen = bar.screen?.frame, bar.frame.maxY >= screen.maxY - 0.5 else { return nil }
            return (bar, bar.frame)
        }
        guard !flush.isEmpty else { return stop() }
        apply()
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
        flush.forEach { $0.bar.setFrame($0.frame, display: false) }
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
        let t = Timer(timeInterval: 1.0 / 60, repeats: true) { _ in MainActor.assumeIsolated { tick() } }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        tick()
    }

    private static func tick() {
        let bounds = menuBars()
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        for (bar, frame) in flush {
            let top = primaryHeight - frame.maxY
            // The menu bar on this bar's screen: the one across its top.
            let shown = bounds.first { $0.minX < frame.maxX && $0.maxX > frame.minX && abs($0.minY - top) <= $0.height + 1 }
            drops[ObjectIdentifier(bar)] = shown.map { min(max($0.maxY - top, 0), $0.height) } ?? 0
        }
        apply()
        if drops.values.allSatisfy({ $0 == 0 }) && !nearTop {
            timer?.invalidate()
            timer = nil
        }
    }

    private static func apply() {
        for (bar, frame) in flush {
            let y = frame.minY - (drops[ObjectIdentifier(bar)] ?? 0)
            if bar.frame.minY != y { bar.setFrameOrigin(NSPoint(x: frame.minX, y: y)) }
        }
    }

    // The window server's "Menubar" windows, found once by name and then read
    // by id, which is cheap enough for every frame.
    private static func menuBars() -> [CGRect] {
        func read() -> [CGRect] {
            ids.compactMap { id in
                let info = (CGWindowListCopyWindowInfo(.optionIncludingWindow, id) as? [[String: Any]])?.first
                return (info?[kCGWindowBounds as String] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0) }
            }
        }
        let found = read()
        if found.count == ids.count, !found.isEmpty { return found }
        let all = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] ?? []
        ids = all.filter { ($0[kCGWindowName as String] as? String) == "Menubar" && ($0[kCGWindowOwnerName as String] as? String) == "Window Server" }
            .compactMap { ($0[kCGWindowNumber as String] as? NSNumber)?.uint32Value }
        return read()
    }
}
