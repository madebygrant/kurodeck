// Sends each new window of a rule's app to the rule's slot, once. Windows open
// at load stay put, so a config reload doesn't rearrange the desk.
@MainActor
final class Rules {
    private unowned let engine: Engine
    private let rules: [Rule]
    // Windows a rule has placed or that were already open.
    private var handled: Set<WinID> = []
    // When each unmatched window turned up. Past `matchWindow` it's left alone,
    // so a browser retitling as you change tabs can't pull it back to a slot.
    private var firstSeen: [WinID: Double] = [:]
    static let matchWindow = 5.0

    init(engine: Engine, rules: [Rule]) {
        self.engine = engine
        self.rules = rules
        for app in Set(rules.map(\.app)) {
            handled.formUnion(engine.standardWindows(app).map(\.ref))
        }
    }

    var apps: Set<String> { Set(rules.map(\.app)) }

    func appQuit(_ pid: Int32) {
        handled = handled.filter { $0.pid != pid }
        firstSeen = firstSeen.filter { $0.key.pid != pid }
    }

    func windowsChanged(_ process: AppProcess) {
        let mine = rules.filter { process.matches($0.app) }
        guard !mine.isEmpty else { return }
        let now = engine.scheduler.now
        for (ref, seen) in firstSeen where now - seen > Self.matchWindow {
            handled.insert(ref)
            firstSeen[ref] = nil
        }
        for win in engine.platform.windows(pid: process.pid) where win.isStandard && !handled.contains(win.ref) {
            let seen = firstSeen[win.ref] ?? now
            guard now - seen <= Self.matchWindow, !engine.platform.isFullScreen(win.ref) else {
                handled.insert(win.ref)
                firstSeen[win.ref] = nil
                continue
            }
            guard let rule = mine.first(where: { $0.titleSuffix.map(win.title.hasSuffix) ?? true }) else {
                // Titles often land after the window; a retitle checks again.
                firstSeen[win.ref] = seen
                continue
            }
            handled.insert(win.ref)
            firstSeen[win.ref] = nil
            place(win.ref, rule.slot)
        }
    }

    // Again shortly after: many apps restore their last frame just after the
    // window appears, over the top of ours.
    private func place(_ ref: WinID, _ slot: String) {
        let frame = engine.frame(ofSlot: engine.slot(forRegion: slot))
        engine.place(ref, in: frame)
        engine.scheduler.after(0.4) { [weak self] in
            guard let self, let now = engine.platform.window(ref)?.frame, now != frame else { return }
            engine.place(ref, in: frame)
        }
    }
}
