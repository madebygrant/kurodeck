import CoreGraphics

// ICE: windows Kurodeck placed are held where they are. One dragged or resized
// away snaps back with a red pulse; Kurodeck's own moves set a new home.
@MainActor
final class Ice {
    private unowned let engine: Engine
    private(set) var on = false
    private var known: Set<WinID> = []
    private var homes: [WinID: CGRect] = [:]
    // An app may resize itself just after a move (Ghostty's cell grid), so a
    // nearby settled frame becomes the home; `anywhere` takes any frame, for
    // after a display change.
    private var settling: [WinID: (until: Double, anywhere: Bool)] = [:]
    private var snaps: [WinID: [Double]] = [:]
    private var poll: Cancellable?

    static let pollInterval = 0.5
    // Rounding and Retina half-points; less than this isn't a move.
    static let tolerance: CGFloat = 2
    // An app's own correction stays within this; further is a drag.
    static let settleTolerance: CGFloat = 40
    // Covers macOS moving windows off a gone display, and the profile re-apply 1s later.
    static let screenSettle = 2.0
    // A window that fights back this often is left alone rather than looped on.
    static let maxSnaps = 3
    static let snapWindow = 10.0

    init(engine: Engine) {
        self.engine = engine
    }

    var count: Int { homes.count }

    // Across a config reload, so saving the config doesn't disarm it.
    struct Carry {
        let on: Bool
        let known: Set<WinID>
        let homes: [WinID: CGRect]
    }
    var carry: Carry { Carry(on: on, known: known, homes: homes) }

    func adopt(_ c: Carry) {
        known.formUnion(c.known)
        guard c.on, !on else { return }
        on = true
        homes = c.homes
        check()
    }

    // Moved by Kurodeck for a reason that isn't a placement (the HUD bar's
    // space): a held window's home follows it.
    func moved(_ ref: WinID, to frame: CGRect) {
        if homes[ref] != nil { homes[ref] = frame }
    }

    func toggle() { on ? stop() : start() }

    func start() {
        guard !on else { return }
        on = true
        snaps = [:]
        let frames = engine.platform.onScreenFrames(known)
        homes = frames
        // Windows sharing a slot would stack their borders.
        var seen: Set<String> = []
        engine.platform.icePulse(frames.values.filter { seen.insert("\($0)").inserted }, armed: true)
        check()
    }

    func stop() {
        poll?.cancel()
        poll = nil
        guard on else { return }
        on = false
        homes = [:]
        settling = [:]
    }

    func placed(_ ref: WinID, _ frame: CGRect) {
        known.insert(ref)
        guard on else { return }
        homes[ref] = frame
        settling[ref] = (engine.scheduler.now + Engine.clampWindow, false)
    }

    // Homes on the old screens would strand windows off the edge.
    func screensChanged() {
        guard on else { return }
        let until = engine.scheduler.now + Self.screenSettle
        for ref in homes.keys { settling[ref] = (until, true) }
    }

    func appQuit(_ pid: Int32) {
        known = known.filter { $0.pid != pid }
        homes = homes.filter { $0.key.pid != pid }
        settling = settling.filter { $0.key.pid != pid }
    }

    private func check() {
        poll?.cancel()
        poll = engine.scheduler.after(Self.pollInterval) { [weak self] in self?.check() }
        // Mid-drag: the snap waits for the button to come up.
        guard !homes.isEmpty, !engine.platform.leftMouseDown else { return }
        let now = engine.scheduler.now
        // On screen only: setting a minimized window's frame unminimizes it.
        let frames = engine.platform.onScreenFrames(Set(homes.keys))
        for (ref, home) in homes {
            guard let frame = frames[ref] else { continue }
            if let s = settling[ref] {
                guard now >= s.until else { continue }
                settling[ref] = nil
                if s.anywhere || close(frame, home, within: Self.settleTolerance) {
                    homes[ref] = frame
                    continue
                }
            }
            guard !close(frame, home, within: Self.tolerance) else { continue }
            // Native full screen never matches, and asking again each poll would
            // cost an Accessibility call; let it go instead.
            if engine.platform.isFullScreen(ref) {
                homes[ref] = nil
                continue
            }
            let recent = (snaps[ref] ?? []).filter { now - $0 < Self.snapWindow }
            guard recent.count < Self.maxSnaps else {
                homes[ref] = nil
                continue
            }
            snaps[ref] = recent + [now]
            engine.platform.setFrame(ref, home)
            settling[ref] = (now + Engine.clampWindow, false)
            engine.platform.icePulse([home], armed: false)
        }
    }

    private func close(_ a: CGRect, _ b: CGRect, within d: CGFloat) -> Bool {
        abs(a.minX - b.minX) <= d && abs(a.minY - b.minY) <= d
            && abs(a.width - b.width) <= d && abs(a.height - b.height) <= d
    }
}
