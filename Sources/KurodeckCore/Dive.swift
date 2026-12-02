import CoreGraphics

// Deep dive: every screen dims except the focused window, and the cut-out
// follows focus until it's turned off.
@MainActor
final class Dive {
    private unowned let engine: Engine
    private(set) var on = false
    private var hole: CGRect??
    private var poll: Cancellable?
    // Catches moves and resizes, which post nothing Kurodeck listens to for
    // most apps. From CoreGraphics, so a hung app can't stall it.
    static let pollInterval = 0.3

    init(engine: Engine) {
        self.engine = engine
    }

    func toggle() { on ? stop() : start() }

    func start() {
        on = true
        refresh()
    }

    func refresh() {
        guard on else { return }
        let now = engine.platform.frontmostWindowSummary()?.frame
        if hole != .some(now) {
            hole = .some(now)
            engine.platform.showDive(hole: now)
        }
        poll?.cancel()
        poll = engine.scheduler.after(Self.pollInterval) { [weak self] in self?.refresh() }
    }

    func stop() {
        poll?.cancel()
        poll = nil
        hole = nil
        guard on else { return }
        on = false
        engine.platform.hideDive()
    }
}
