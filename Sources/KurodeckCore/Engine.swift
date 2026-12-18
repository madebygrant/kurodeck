import CoreGraphics
import Foundation

public struct Binding {
    public let modifiers: [String]
    public let key: String
    // What the key does, for messages that have to name it.
    public let purpose: String
    public let action: @MainActor () -> Void
    // When the key comes back up, for keys that care.
    public var release: (@MainActor () -> Void)?
}

// One loaded config's worth of state. Reloading builds a new one.
@MainActor
public final class Engine {
    public let config: Config
    let platform: Platform
    let scheduler: Scheduler
    let waits: Waits
    private(set) var switcher: Switcher!
    private(set) var layouts: Layouts!
    private(set) var overlay: Overlay?
    private(set) var drag: SlotDrag?
    private(set) var dive: Dive!
    private(set) var ice: Ice?
    private(set) var hud: Hud?
    private(set) var music: Music!
    // `kurodeck set` values by push name, kept for an item added later.
    private(set) var pushed: [String: String] = [:]
    // In the order they first reported.
    var agents: [AgentSession] = []
    // What the open picker listed; a pick is an index into it, so a change to
    // the folders since doesn't shift it.
    enum Picking {
        case launcher([URL]), music([URL]), tracks([URL]), bluetooth([BluetoothDevice]), windows([WinID]), 
            wifi([WiFiNetwork?]), wifiOn, outputs([OutputChoice?]), theme, agents([String], app: String?)
    }
    private var picking: Picking?
    private var powerCheck: Cancellable?
    private var pendingOff: PowerOff?
    // The apps a restart or shutdown asked to quit, for its log.
    private var quitting: [String] = []
    private var rules: Rules?
    public private(set) var profile: String?

    // Entry key -> the window the switcher placed for it; profiles reuse it.
    private var registry: [String: WinID] = [:]
    private var placedAt: [WinID: Double] = [:]
    private var lastAlert: [String: Double] = [:]
    private var lastCycle = -Double.infinity
    private var lastBatch = 0
    // The batch of the key whose action is running now, if any.
    private(set) var recording: Int?
    // The latest key's batch, and the latest that changed something: a key
    // that changes nothing mustn't cost the step before it.
    private var latest: UndoBatch?
    private var undoBatch: UndoBatch?
    // Per profile, as moved by the split keys.
    var splitShifts: [String: Double]
    // The prompt asks on every keystroke, too often for Accessibility across every app.
    var findCache: (at: Double, list: [(label: String, ref: WinID)])?

    // What one key changed: each moved window's frame from before it, and the
    // switcher state to go back to.
    struct UndoBatch {
        let id: Int
        let at: Double
        var frames: [WinID: CGRect] = [:]
        let profile: String?
        let index: Int
        let maximized: Bool
        let focused: WinID?
    }

    nonisolated static let launchTimeout = 5.0
    // Older than this, undo would throw away whatever you've arranged since.
    static let undoWindow = 60.0
    // An app's own resize this soon after a placement gets clamped (Ghostty
    // snapping to its cell grid); later ones are the user's.
    static let clampWindow = 1.0
    static let snapTolerance: CGFloat = 24

    public init(config: Config, platform: Platform, scheduler: Scheduler) {
        self.config = config
        self.platform = platform
        self.scheduler = scheduler
        waits = Waits(scheduler: scheduler)
        splitShifts = platform.storedSplits()
        if let list = config.rules, !list.isEmpty { rules = Rules(engine: self, rules: list) }
        platform.observe(apps: Set(config.apps.values.map(\.app)).union(rules?.apps ?? []))
        layouts = Layouts(engine: self)
        dive = Dive(engine: self)
        let start = config.bestProfile(saved: savedProfile, connected: screenNames)
        if config.isOn(config.ice) { ice = Ice(engine: self) }
        switcher = Switcher(engine: self, startProfile: start)
        music = Music(engine: self, block: config.music)
        if let block = config.hud, config.isOn(block) {
            hud = Hud(engine: self, block: block)
            if block.hidden != true { hud?.show() }
        }
        stateChanged()
        if config.isOn(config.overlay) {
            overlay = Overlay(engine: self, delay: config.overlay?.delay ?? 1.0)
        }
        if config.dragsToSlots { drag = SlotDrag(engine: self) }
        platform.watchInput(keys: overlay != nil || drag != nil, drags: drag != nil)
    }

    // What a reload carries over: ICE armed and the HUD shown or hidden are
    // choices made with a key, which saving the config mustn't undo.
    public struct Carry {
        let ice: Ice.Carry?
        let hudVisible: Bool?
        // Playback isn't stopped by a reload, so neither is its queue.
        let music: Music.Carry
        // Scripts set these once and don't know about the reload.
        let pushed: [String: String]
        let agents: [AgentSession]
    }

    public var carry: Carry { Carry(ice: ice?.carry, hudVisible: hud?.visible, music: music.carry, pushed: pushed, agents: agents) }

    public func adopt(_ c: Carry) {
        pushed = c.pushed
        agents = c.agents
        if let state = c.ice { ice?.adopt(state) }
        music.adopt(c.music)
        music.publish()
        if let visible = c.hudVisible, let hud, visible != hud.visible { hud.toggle() }
        hud?.refresh()
    }

    public func stop() {
        // Said, so a reload mid-wait doesn't leave a power-off that never comes.
        if powerOffPending, let off = pendingOff {
            cancelPowerOff()
            platform.showAlert(Notice("\(off.noun) cancelled", "The config reloaded while apps were quitting."))
        }
        waits.cancelAll()
        layouts.stop()
        switcher.stop()
        overlay?.stop()
        drag?.stop()
        dive.stop()
        ice?.stop()
        hud?.hide()
        platform.watchInput(keys: false, drags: false)
    }

    public func handle(_ event: PlatformEvent) {
        switch event {
        case let .appLaunched(p):
            switcher.appLaunched(p)
            waits.appChanged(p)
            keepClearOfBars(p.pid)
        case let .appActivated(p):
            switcher.activated(p)
            dive.refresh()
            keepClearOfBars(p.pid)
            // The span's lit screen and clock follow the focused window.
            hud?.refresh()
        case let .appQuit(pid):
            rules?.appQuit(pid)
            ice?.appQuit(pid)
        case let .windowsChanged(p):
            waits.appChanged(p)
            rules?.windowsChanged(p)
            keepClearOfBars(p.pid)
        case let .windowResized(ref):
            if let at = placedAt[ref], scheduler.now - at <= Self.clampWindow { clamp(ref) }
        case .screensChanged:
            // Frames from before a display change would land on the wrong screen.
            forgetUndo()
            layouts.screensChanged()
            ice?.screensChanged()
            hud?.refresh()
        case let .modifiersChanged(mods):
            overlay?.modifiersChanged(mods)
            drag?.modifiersChanged()
        case .keyDown:
            overlay?.keyDown()
        case let .mouseDragged(point):
            drag?.dragged(to: point)
        case let .mouseUp(point):
            drag?.released(at: point)
        case let .hudClicked(i):
            if i == HudRows.markItem { togglePower() } else { hud?.clicked(i) }
        case let .hudScrolled(i, delta):
            hud?.scrolled(i, delta)
        case let .hudTabClicked(i, tab):
            hud?.tabClicked(i, tab: tab)
        case let .menuKey(id, row):
            switch picking {
            case let .tracks(listed): music.trackKey(id, row: row, listed: listed)
            case .outputs: outputKey(id)
            case .wifi where id == "off":
                platform.dismissMenu(Self.wifiTitle)
                platform.setWiFiPower(false)
                hud?.refresh()
            default: break
            }
        case let .arcPicked(i):
            guard arcShown.indices.contains(i) else { break }
            switch arcShown[i] {
            // The only choice while a power-off waits.
            case nil:
                let off = pendingOff
                cancelPowerOff()
                platform.showAlert(Notice("\(off?.noun ?? "Shutdown") cancelled"))
            case .lock: platform.lock()
            case .sleep: platform.sleepNow()
            case .theme: toggleTheme()
            case .editConfig: platform.openConfig()
            case .quit: quitAll(then: nil)
            // Held to get here, which is the asking.
            case .restart: quitAll(then: .restart)
            case .shutDown: quitAll(then: .shutDown)
            }
        case let .picked(i):
            switch picking {
            case let .launcher(urls) where urls.indices.contains(i): platform.open(url: urls[i])
            case let .windows(refs) where refs.indices.contains(i):
                findCache = nil
                platform.focus(refs[i])
            case let .music(folders) where folders.indices.contains(i): music.play(folder: folders[i])
            case let .tracks(listed): music.pickedTrackRow(i, listed: listed)
            case .theme where Palette.presetNames.indices.contains(i):
                do { _ = try setTheme(Palette.presetNames[i]) } catch {
                    platform.showAlert(Notice("Theme not changed", "\(error)"))
                }
            case let .agents(ids, app) where ids.indices.contains(i): focusAgent(ids[i], app: app)
            // Aligned with the menu's items: nil for its headings.
            case let .outputs(list) where list.indices.contains(i):
                switch list[i] {
                case let .output(id): platform.setAudioOutput(id)
                case .mic: toggleMic()
                case nil: break
                }
                hud?.refresh()
            // Aligned with the menu's items: nil for its headings.
            case let .wifi(rows) where rows.indices.contains(i):
                guard let net = rows[i], !net.current else { break }
                hud?.wifiNote(.joining)
                platform.joinWiFi(net.name) { [weak self] ok in
                    self?.hud?.wifiNote(ok ? nil : .failed, for: Hud.wifiFailedFor)
                    if !ok { self?.platform.showAlert(Notice("Couldn't join \(net.name)", Self.wifiJoinHelp)) }
                }
            case .wifiOn where i == 0:
                platform.setWiFiPower(true)
                hud?.refresh()
            case let .bluetooth(devices) where devices.indices.contains(i):
                if !devices[i].connected { hud?.bluetoothConnecting() }
                platform.setBluetooth(devices[i].address, connected: !devices[i].connected)
                hud?.refresh()
            default: break
            }
        case let .hudRightClicked(i):
            hud?.rightClicked(i)
        case .audioEnded:
            music.ended()
        case let .mediaKey(key):
            music.media(key)
        case .volumeChanged:
            hud?.refresh()
            // The meter follows the volume keys while it's open.
            let (pick, menu) = outputsMenu()
            updateMenu(pick, menu)
        case .bluetoothChanged:
            hud?.refresh()
        case let .bluetoothConnectEnded(ok):
            hud?.bluetoothConnectEnded(ok: ok)
        case let .hudSpaceChanged(old, new):
            hudSpaceChanged(from: old, to: new)
        }
    }

    // Each bound key runs its command. A switch number also reports its
    // release, for peek.
    public var bindings: [Binding] {
        let peeks = config.isOn(config.peek)
        return config.keyBindings.map { b in
            let command = b.command
            var release: (@MainActor () -> Void)?
            if peeks, case let .show(n) = command { release = { [weak self] in self?.switcherReleased(n - 1) } }
            // Any hotkey is a chord, not a look, even when the tap can't see it.
            return Binding(modifiers: b.modifiers, key: b.key, purpose: b.purpose, action: { [weak self] in
                self?.overlay?.keyDown()
                self?.press(command)
            }, release: release)
        }
    }

    // A key's command. Unlike `run`, a switch keeps peek, a cycle skips the
    // throttle meant for scroll bursts, and a key that can't act does nothing.
    func press(_ command: Command) {
        switch command {
        case let .show(n): switcherPressed(n - 1)
        case let .cycle(step): switcher.step(step)
        case let .move(n): moveFocused(toSlot: n - 1)
        default: _ = try? run(command)
        }
    }

    // MARK: Peek

    // The switcher number held down, when it went down, and the undo step it
    // made. Set only while held, so only with peek on: nothing else clears it.
    private var peekPress: (index: Int, at: Double, batch: Int?)?

    func switcherPressed(_ i: Int) {
        guard config.isOn(config.peek) else { return switcher.press(i) }
        let now = scheduler.now
        // Key repeat, however long the hold.
        if let p = peekPress, p.index == i { return }
        let before = undoBatch?.id
        switcher.press(i)
        let made = undoBatch.flatMap { $0.id != before ? $0.id : nil }
        // Undoing a launch midway would strand the window when it lands.
        peekPress = (i, now, switcher.launching ? nil : made)
    }

    // A rebind drops the releases of keys held through it, which would leave
    // a number ignored as a repeat.
    public func keysRebound() { peekPress = nil }

    // Held past `peek.after`, the key was a look: going back is the undo of
    // its own switch, which also returns focus to where it was.
    func switcherReleased(_ i: Int) {
        guard let p = peekPress, p.index == i else { return }
        peekPress = nil
        guard let batch = p.batch, scheduler.now - p.at >= (config.peek?.after ?? 0.4),
              undoBatch?.id == batch
        else { return }
        undo()
    }

    // Moves whatever window has focus, so an app Kurodeck doesn't know about
    // still lands somewhere sane. A key past the active profile's count does nothing.
    func moveFocused(toSlot i: Int) {
        guard let name = profile, let order = config.profiles[name]?.slotOrder, i < order.count,
              let win = platform.frontmostWindow(),
              // A sheet or palette stretched to a slot is never what was meant.
              win.isStandard, !platform.isFullScreen(win.ref)
        else { return }
        let slot = order[i]
        undoable { place(win.ref, in: frame(ofSlot: slot)) }
    }

    // Runs a key's action as one undo step. Moves outside a key, like the
    // placing at load, aren't undoable.
    func undoable(_ action: () -> Void) {
        guard recording == nil else { return action() }
        lastBatch += 1
        // CoreGraphics, not Accessibility: a hung front app mustn't stall every key.
        let start = UndoBatch(id: lastBatch, at: scheduler.now, profile: profile, index: switcher.index,
                              maximized: switcher.maximized, focused: platform.frontmostWindowSummary()?.ref)
        latest = start
        recording = start.id
        action()
        recording = nil
        let changed = latest?.frames.isEmpty == false || profile != start.profile
            || switcher.index != start.index || switcher.maximized != start.maximized
        if changed { undoBatch = latest }
    }

    func forgetUndo() {
        undoBatch = nil
        latest = nil
    }

    // Undoing is itself undoable, so a second press puts things back.
    public func undo() {
        guard let batch = undoBatch, scheduler.now - batch.at <= Self.undoWindow else { return }
        // Only meaningful within one profile: a switch resets the flip target.
        let shown = batch.profile == profile ? switcher.index : nil
        undoable {
            layouts.cancel()
            if let name = batch.profile { setProfile(name) }
            switcher.restore(index: batch.index, maximized: batch.maximized, shown: shown)
            // Restoring a frame would bring a minimized window back up.
            for (ref, frame) in batch.frames where !platform.isMinimized(ref) {
                guard let now = platform.window(ref)?.frame, now != frame else { continue }
                latest?.frames[ref] = now
                platform.setFrame(ref, frame)
                ice?.placed(ref, frame)
            }
            if let ref = batch.focused { platform.focus(ref) }
        }
        // A peek's return or an undone switch changes the slot as much as a switch.
        if switcher.index != shown ?? switcher.index { glitch() }
        stateChanged()
    }

    public func apply(profile name: String) { layouts.apply(name) }

    // From the CLI or a URL. Throws what the caller should show.
    public func run(_ command: Command) throws -> String {
        try validate(command)
        switch command {
        case .status: return status.joined(separator: "\n")
        case .ping: break
        case .maximize: switcher.toggleMaximize()
        case .previous: switcher.flip()
        case .undo: undo()
        case .dive: toggleDive()
        case .ice: toggleIce()
        case .hud: hud?.toggle()
        // Throttled: a scroll wired to it sends bursts.
        case let .cycle(step): cycle(step)
        case let .apply(name): layouts.apply(name)
        case let .show(n): switcher.press(n - 1)
        case let .move(n): moveFocused(toSlot: n - 1)
        case let .showApp(name): switcher.press(switcherIndex(named: name)!)
        case let .moveTo(name): moveFocused(toSlot: slotIndex(named: name)!)
        case let .find(query): focusFound(query)
        case let .send(ref): sendPage(to: ref)
        case let .split(step): split(step)
        case let .save(name): return try save(name)
        case .keys: showKeys()
        case .prompt: platform.showPrompt()
        case .launcher: toggleLauncher(under: hud?.barItem("launcher"))
        case .mic: return toggleMic()
        case let .set(name, value):
            pushed[name] = value
            hud?.refresh()
        case let .clear(name):
            pushed[name] = nil
            hud?.refresh()
        case let .agent(state, session, folder, pid): report(state, session: session, folder: folder, pid: pid)
        case .windows:
            // Closing needs no list, and building one asks every app.
            if platform.pickerShowing(Self.windowsTitle) {
                platform.closeMenu(Self.windowsTitle, under: nil)
                return ""
            }
            // Not the one you're in: Return straight away goes to the one before.
            let current = platform.frontmostWindow()?.ref
            let list = windowLabels().filter { $0.ref != current }
            // Picked by row, so a repeat only needs telling apart by eye.
            var seen: [String: Int] = [:]
            let labels = list.map { w in
                seen[w.label, default: 0] += 1
                return seen[w.label]! > 1 ? "\(w.label) (\(seen[w.label]!))" : w.label
            }
            toggleMenu(.windows(list.map(\.ref)), Menu(title: Self.windowsTitle, items: labels.map { .row($0) }, filters: true), under: nil)
        case let .music(action):
            let item = hud?.barItem("music")
            switch action {
            case .pick: music.pick(under: item)
            case .tracks: music.browse(under: item)
            case .toggle: music.toggle(under: item)
            case .next: music.step(1)
            case .previous: music.previous()
            case .shuffle: music.toggleShuffle()
            }
        case let .playMusic(name):
            // Here rather than in `validate`, which would look at the disk a second time.
            guard let source = music.source(named: name) else {
                throw CommandError("no folder or playlist `\(name)` under \(music.root.path)")
            }
            music.play(folder: source)
        }
        return ""
    }

    // Under the bar's `launcher` item if it's showing, else near the top of the screen.
    func toggleLauncher(under item: Int?) {
        let apps = platform.installedApps()
        toggleMenu(.launcher(apps.map(\.url)), Menu(title: "apps", items: apps.map { .row($0.name) }, filters: true), under: item)
    }

    // Connected first, then by name.
    // Connected first, marked with a dot the filter's words never match.
    func toggleBluetooth(under item: Int?) {
        if platform.bluetoothDenied { return platform.open(url: Self.bluetoothPrivacy) }
        let paired = platform.bluetoothDevices
        let devices = (paired ?? [])
            .sorted { ($0.connected ? 0 : 1, $0.name.lowercased()) < ($1.connected ? 0 : 1, $1.name.lowercased()) }
        let rows: [MenuItem] = devices.map { .row($0.name, marker: $0.connected ? .on : .none) }
        toggleMenu(.bluetooth(devices), Menu(title: paired == nil ? "bluetooth/off" : "bluetooth", items: rows), under: item)
    }

    enum PowerChoice {
        case theme, editConfig, lock, sleep, quit, restart, shutDown
    }
    // What's harmless nearest the mark; what ends the session, held, further out.
    static let powerRings: [[PowerChoice]] = [[.lock, .sleep, .theme, .editConfig], [.quit, .restart, .shutDown]]
    // What the arc showed, in its numbering; nil is cancelling a power-off.
    private var arcShown: [PowerChoice?] = []
    static let powerOffWait = 30.0

    func arcSegment(_ choice: PowerChoice) -> ArcSegment {
        let n = platform.quittableApps.count
        let apps = n == 1 ? "1 app" : "\(n) apps"
        switch choice {
        case .lock: return ArcSegment("LOCK")
        case .sleep: return ArcSegment("SLEEP")
        case .theme: return ArcSegment("THEME")
        case .editConfig: return ArcSegment("CONFIG")
        case .quit: return ArcSegment("QUIT ALL", hold: true, note: "Quits \(apps).")
        case .restart: return ArcSegment("RESTART", hold: true, note: "Quits \(apps) first.")
        case .shutDown: return ArcSegment("SHUT DOWN", hold: true, note: "Quits \(apps) first.")
        }
    }

    var powerOffPending: Bool { powerCheck != nil }

    // While a restart or shutdown waits on apps, the mark offers only to cancel it.
    func togglePower() {
        if powerOffPending, let off = pendingOff {
            arcShown = [nil]
            return platform.toggleArc(Arc(rings: [[ArcSegment("CANCEL " + off.noun.uppercased())]]))
        }
        arcShown = Self.powerRings.flatMap { $0 }
        platform.toggleArc(Arc(rings: Self.powerRings.map { $0.map(arcSegment) }))
    }

    // Powers off only once every app has gone, so one still asking about
    // unsaved work keeps it, and nothing's left for macOS to reopen.
    func quitAll(then off: PowerOff?) {
        cancelPowerOff()
        quitting = platform.quittableApps
        platform.quitApps()
        guard let off else { return }
        pendingOff = off
        powerOffWhenQuit(by: scheduler.now + Self.powerOffWait)
        // On a bar the log says so, and how to cancel.
        if powerOffPending, !hudBoots {
            platform.showAlert(Notice("\(off.doing) once every app has quit", "Click the Kurodeck mark to cancel."))
        }
    }

    func cancelPowerOff() {
        let wasUp = powerCheck != nil || pendingOff != nil
        powerCheck?.cancel()
        powerCheck = nil
        pendingOff = nil
        if wasUp { platform.showPowerLog(nil, title: "") }
    }

    static let powerLogShown = 8

    // The boot log in reverse: each app quitting, then what happens next.
    func powerLines(_ off: PowerOff, left: [String], gaveUp: Bool) -> [BootLine] {
        var lines = quitting.prefix(Self.powerLogShown).map { app in
            !left.contains(app) ? BootLine(app.uppercased(), "CLOSED")
                : BootLine(app.uppercased(), gaveUp ? "STILL OPEN" : "QUITTING", ok: !gaveUp)
        }
        if quitting.count > Self.powerLogShown { lines.append(BootLine("+\(quitting.count - Self.powerLogShown)", "MORE")) }
        if !gaveUp, !left.isEmpty { lines.append(BootLine("CANCEL", "CLICK THE MARK")) }
        lines.append(gaveUp ? BootLine("STATUS", "NOT \(off.doing.uppercased())", ok: false) : BootLine("STATUS", off.doing.uppercased()))
        return lines
    }

    private func showPowerLog(_ off: PowerOff, left: [String], gaveUp: Bool) {
        guard hudBoots else { return }
        platform.showPowerLog(powerLines(off, left: left, gaveUp: gaveUp), title: "KURODECK · " + off.noun.uppercased())
    }

    private func powerOffWhenQuit(by deadline: Double) {
        powerCheck = nil
        guard let off = pendingOff else { return }
        let left = platform.quittableApps
        if left.isEmpty {
            pendingOff = nil
            showPowerLog(off, left: [], gaveUp: false)
            let platform = self.platform
            return platform.sweepOut { platform.powerOff(off) }
        }
        guard scheduler.now < deadline else {
            pendingOff = nil
            showPowerLog(off, left: left, gaveUp: true)
            if hudBoots { return }
            return platform.showAlert(Notice("Not \(off.doing.lowercased())", "Still open: \(left.joined(separator: ", ")). Quit it, then try again."))
        }
        showPowerLog(off, left: left, gaveUp: false)
        powerCheck = scheduler.after(0.5) { [weak self] in self?.powerOffWhenQuit(by: deadline) }
    }

    static let themeTitle = "theme"

    // The presets, the one in use marked; a custom theme marks none.
    func toggleTheme() {
        let current = Palette.presetNames.first { Palette.presets[$0] == config.palette }
        let rows: [MenuItem] = Palette.presetNames.map { .row($0, marker: $0 == current ? .on : .none) }
        toggleMenu(.theme, Menu(title: Self.themeTitle, items: rows, preselect: nil), under: HudRows.markItem)
    }

    // Written to the config's `theme`, which the reload then applies. A theme
    // that's an object gets a new `base`, so its own colours stay on top.
    func setTheme(_ name: String) throws -> String {
        guard let text = platform.readConfig() else { throw CommandError("couldn't read the config file") }
        let out = try (try? ConfigText.set(text, ["theme", "base"], to: ConfigText.quoted(name)))
            ?? ConfigText.set(text, ["theme"], to: ConfigText.quoted(name))
        _ = try Config.decode(Data(out.utf8))
        try platform.writeConfig(out)
        return "theme \(name)"
    }

    static let outputsTitle = "output"

    enum OutputChoice: Equatable {
        case output(UInt32), mic
    }

    func toggleOutputs(under item: Int?) {
        if platform.pickerShowing(Self.outputsTitle) { return platform.closeMenu(Self.outputsTitle, under: item) }
        let (pick, menu) = outputsMenu()
        toggleMenu(pick, menu, under: item)
    }

    // The level over the outputs, grouped by kind, then the mic.
    func outputsMenu() -> (Picking, Menu) {
        var items: [MenuItem] = [], choices: [OutputChoice?] = []
        let outputs = platform.audioOutputs
        let groups: [(String, (OutputKind) -> Bool)] = [
            ("Headphones", { if case .headphones = $0 { true } else { false } }),
            ("Speakers", { $0 == .speakers }), ("Displays", { $0 == .display }), ("Other", { $0 == .other }),
        ]
        for (heading, belongs) in groups {
            let group = outputs.filter { belongs($0.kind) }
            guard !group.isEmpty else { continue }
            items.append(.heading(heading))
            choices.append(nil)
            for o in group {
                items.append(.row(MenuRow(o.name, meta: o.fixedLevel ? "FIXED LEVEL" : nil,
                                          glyph: Self.kindGlyph(o.kind), marker: o.current ? .on : .off, tone: o.current ? .current : .plain)))
                choices.append(.output(o.id))
            }
        }
        if let muted = platform.micMuted {
            items.append(.heading("Input"))
            choices.append(nil)
            items.append(.row(MenuRow(platform.micName ?? "Microphone", meta: muted ? "MUTED" : "ON",
                                      glyph: muted ? "mic.slash" : "mic", tone: muted ? .danger : .plain)))
            choices.append(.mic)
        }
        let v = platform.volume
        let level = LevelMeter(level: v?.level, muted: v?.muted ?? false)
        return (.outputs(choices), Menu(title: Self.outputsTitle, items: items, preselect: nil, keys: outputKeys, instrument: .level(level)))
    }

    static func kindGlyph(_ kind: OutputKind) -> String {
        switch kind {
        case let .headphones(h): Hud.headphonesIcon(h)
        case .speakers: "hifispeaker"
        case .display: "display"
        case .other: "waveform"
        }
    }

    private var outputKeys: [MenuKey] {
        [MenuKey("switch", on: .return, name: "switch"), MenuKey("quieter", on: .left, name: nil),
         MenuKey("louder", on: .right, name: "level", caps: [.left, .right]),
         MenuKey("mic", on: .char("m"), name: platform.micMuted == true ? "unmute mic" : "mute mic")]
    }

    static let levelStep = 0.05

    private func outputKey(_ id: String) {
        switch id {
        case "quieter", "louder":
            guard let v = platform.volume else { return }
            platform.setVolume(min(1, max(0, v.level + (id == "louder" ? Self.levelStep : -Self.levelStep))))
            if v.muted { platform.setMuted(false) }
        case "mic": toggleMic()
        default: return
        }
        hud?.refresh()
        let (pick, menu) = outputsMenu()
        updateMenu(pick, menu)
    }

    @discardableResult
    func toggleMic() -> String {
        guard let muted = platform.micMuted else { return "no mic to mute" }
        platform.setMicMuted(!muted)
        hud?.refresh()
        return muted ? "mic on" : "mic muted"
    }

    static let wifiTitle = "wifi"
    static let wifiOffTitle = "wifi/off"
    static let locationPrivacy = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices")!
    static let wifiJoinHelp = "A network with a password joins here once you've joined it from the Wi-Fi menu."

    // A click on the bar's item: off if on, on if off. Not mid-scan or
    // mid-join, which switching off would fail as if the network had.
    func switchWiFi() {
        guard let state = platform.wifi, hud?.wifiNote != .scanning, hud?.wifiNote != .joining else { return }
        [Self.wifiTitle, Self.wifiOffTitle].filter(platform.pickerShowing).forEach(platform.dismissMenu)
        if !platform.setWiFiPower(state == .off) { hud?.wifiNote(.failed, for: Hud.wifiFailedFor) }
        hud?.refresh()
    }

    // The networks to join, or with Wi-Fi off, the offer to turn it on.
    // Scans first, so the list opens a moment after the click.
    func toggleWiFi(under item: Int?) {
        guard let state = platform.wifi else { return }
        if let open = [Self.wifiTitle, Self.wifiOffTitle].first(where: platform.pickerShowing) {
            return platform.closeMenu(open, under: item)
        }
        // A second click mid-scan would get a second list, which closes the first.
        guard hud?.wifiNote != .scanning else { return }
        if state == .off { return toggleMenu(.wifiOn, Menu(title: Self.wifiOffTitle, items: [.row("Turn Wi-Fi on")]), under: item) }
        if platform.wifiDenied { return platform.open(url: Self.locationPrivacy) }
        hud?.wifiNote(.scanning)
        platform.scanWiFi { [weak self] networks in
            guard let self else { return }
            hud?.wifiNote(nil)
            // Location turned down at its prompt, or left unanswered.
            guard let networks else {
                if platform.wifiDenied { platform.open(url: Self.locationPrivacy) }
                return
            }
            let list = networks.sorted { ($0.current ? 0 : 1, $0.name.lowercased()) < ($1.current ? 0 : 1, $1.name.lowercased()) }
            var items: [MenuItem] = [], rows: [WiFiNetwork?] = []
            for (heading, group) in [("Current", list.filter(\.current)), ("Nearby", list.filter { !$0.current })] where !group.isEmpty {
                items.append(.heading(heading))
                rows.append(nil)
                items += group.map { .row($0.secure ? $0.name : "\($0.name) (open)", marker: $0.current ? .on : .none) }
                rows += group.map { $0 }
            }
            let keys = [MenuKey("join", on: .return, name: "join"), MenuKey("off", on: .tab, name: "wi-fi off")]
            toggleMenu(.wifi(rows), Menu(title: Self.wifiTitle, items: items, filters: true, keys: keys), under: item)
        }
    }

    static let windowsTitle = "windows"
    static let bluetoothPrivacy = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Bluetooth")!

    // The open menu's new contents; a pick then reads the new list.
    func updateMenu(_ what: Picking, _ menu: Menu) {
        guard platform.pickerShowing(menu.title) else { return }
        picking = what
        platform.updateMenu(menu)
    }

    func toggleMenu(_ what: Picking, _ menu: Menu, under item: Int?) {
        picking = what
        platform.toggleMenu(menu, under: item)
    }

    // Checks names and counts without acting, so the prompt can keep a typo
    // open instead of closing on it.
    public func validate(_ command: Command) throws {
        let slots = slotLabels
        func checkCount(_ n: Int, _ count: Int, _ what: String) throws {
            if n > count { throw CommandError("\(profile ?? "this profile") has \(count) \(what)") }
        }
        switch command {
        case let .apply(name) where config.profiles[name] == nil:
            throw CommandError("no profile `\(name)`; there's \(config.profiles.keys.sorted().joined(separator: ", "))")
        case let .show(n): try checkCount(n, switcher.workspace.count, "switcher apps")
        case let .move(n): try checkCount(n, slots.count, "slots")
        case let .showApp(name) where switcherIndex(named: name) == nil:
            throw CommandError("no switcher app `\(name)`; there's \(switcher.block?.apps.joined(separator: ", ") ?? "none")")
        case let .moveTo(name) where slotIndex(named: name) == nil:
            throw CommandError("no slot `\(name)`; there's \(slots.joined(separator: ", "))")
        case .ice where ice == nil: throw CommandError("ice is off; add \"ice\": {} to the config")
        case .hud where hud == nil: throw CommandError("hud is off; add \"hud\": {} to the config")
        case let .find(query) where found(query).isEmpty: throw CommandError("no window matches `\(query)`")
        case let .send(ref) where config.apps[ref]?.profileDir == nil:
            let named = config.apps.filter { $0.value.profileDir != nil }.keys.sorted()
            throw CommandError("send needs an apps entry with a profileDir; there's \(named.isEmpty ? "none" : named.joined(separator: ", "))")
        case let .send(ref): _ = try sendSource(to: ref)
        case .split where splitLine(profile) == nil:
            throw CommandError("\(profile ?? "this profile")'s anchor and other slots don't share an edge, so there's no split to move")
        default: break
        }
    }

    public var diving: Bool { dive.on }
    public var iceOn: Bool? { ice?.on }
    public var hudVisible: Bool? { hud?.visible }

    private func toggleDive() {
        dive.toggle()
        hud?.refresh()
    }

    private func toggleIce() {
        ice?.toggle()
        hud?.refresh()
    }

    private func slotIndex(named name: String) -> Int? {
        (profile.flatMap { config.profiles[$0]?.slotOrder } ?? []).firstIndex { slotLabel($0).lowercased() == name.lowercased() }
    }

    // What a slot is called where people see or type it: the profile's
    // region name (`left`), else a custom slot's own.
    func slotLabel(_ slot: String) -> String {
        profile.flatMap { config.profiles[$0]?.labels[slot] } ?? slot
    }

    var slotLabels: [String] { (profile.flatMap { config.profiles[$0]?.slotOrder } ?? []).map(slotLabel) }

    // The prompt's placeholder, from this config, so it shows commands that work.
    public var promptHint: String {
        var parts: [String] = []
        if let app = switcher.block?.apps.first { parts.append("switch \(app)") }
        if let name = config.profiles.keys.sorted().first { parts.append("apply \(name)") }
        return (parts + ["dive"]).joined(separator: ", ") + "…"
    }

    // A ref, its display name or the app's own name, in any case.
    private func switcherIndex(named name: String) -> Int? {
        let want = name.lowercased()
        return (switcher.block?.apps ?? []).firstIndex { ref in
            [ref, prettyName(ref), config.apps[ref]?.app ?? ""].contains { $0.lowercased() == want }
        }
    }

    // For the prompt: whole lines the input could become, best first.
    public func completions(for input: String) -> [String] {
        let words = input.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        let finished = input.hasSuffix(" ")
        func starting(_ options: [String], _ prefix: String) -> [String] {
            options.filter { $0.lowercased().hasPrefix(prefix.lowercased()) }
        }
        if words.isEmpty { return Command.verbs }
        if words.count == 1 && !finished { return starting(Command.verbs, words[0]) }
        if words[0].lowercased() == "find" {
            let query = words.dropFirst().joined(separator: " ")
            return found(query).prefix(20).map { "find \($0.label)" }
        }
        guard words.count <= 2 else { return [] }
        let verb = words[0].lowercased()
        let partial = words.count == 2 ? words[1] : ""
        let options: [String]
        switch verb {
        case "apply": options = config.profiles.keys.sorted()
        case "switch": options = switcher.block?.apps ?? []
        case "move": options = slotLabels
        case "save": options = config.profiles.keys.sorted()
        case "split": options = ["left", "right", "reset"]
        case "send": options = config.apps.filter { $0.value.profileDir != nil }.keys.sorted()
        default: options = []
        }
        return starting(options, partial).map { "\(verb) \($0)" }
    }

    // Whenever the switcher's slot shows a different app.
    func glitch() {
        guard let block = switcher.block else { return }
        let rect = frame(ofSlot: switcher.maximized ? block.fullSlot : block.otherSlot)
        if config.isOn(config.glitch) { platform.glitch(rect) }
        let entry = switcher.workspace.indices.contains(switcher.index) ? switcher.workspace[switcher.index] : nil
        if let color = entry?.color.flatMap(RGB.init(hex:)) { platform.flashBorder(rect, color: color) }
    }

    // Only the windows the bar meets move: re-applying the profile would undo
    // whatever was arranged by hand, just for showing the HUD.
    func hudSpaceChanged(from olds: [CGRect], to news: [CGRect]) {
        let tolerance: CGFloat = 2
        for old in olds where !news.contains(old) {
            // Windows that were pushed off the bar's edge grow back over its space.
            let atTop = old.midY < (platform.screens.first { $0.frame.intersects(old) }?.frame.midY ?? .infinity)
            for (ref, f) in platform.onScreenWindows(meeting: old.insetBy(dx: 0, dy: -tolerance))
            where abs(atTop ? f.minY - old.maxY : f.maxY - old.minY) <= tolerance {
                let grown = atTop ? CGRect(x: f.minX, y: old.minY, width: f.width, height: f.height + old.height)
                                  : CGRect(x: f.minX, y: f.minY, width: f.width, height: f.height + old.height)
                platform.setFrame(ref, grown)
                ice?.moved(ref, to: grown)
            }
        }
        for new in news where !olds.contains(new) {
            for (ref, f) in platform.onScreenWindows(meeting: new) {
                // Clear of the bar on the side it isn't.
                let cut = f.midY > new.midY
                    ? CGRect(x: f.minX, y: new.maxY, width: f.width, height: f.maxY - new.maxY)
                    : CGRect(x: f.minX, y: f.minY, width: f.width, height: new.minY - f.minY)
                guard cut.height >= 100, !platform.isFullScreen(ref) else { continue }
                platform.setFrame(ref, cut)
                ice?.moved(ref, to: cut)
            }
        }
        hud?.refresh()
    }

    // An app's window that opens under a bar (macOS gives a new window the
    // top of the screen when the menu bar hides) moves clear of it. Again a
    // moment later, as apps often place a window after showing it.
    func keepClearOfBars(_ pid: Int32) {
        guard !platform.hudSpace.isEmpty else { return }
        clearOfBars(pid)
        _ = scheduler.after(0.5) { [weak self] in self?.clearOfBars(pid) }
    }

    private func clearOfBars(_ pid: Int32) {
        // A window being dragged is where the hand wants it, for now.
        guard !platform.leftMouseDown else { return }
        for bar in platform.hudSpace {
            guard let usable = platform.screens.first(where: { $0.frame.intersects(bar) })?.usable else { continue }
            for (ref, f) in platform.onScreenWindows(meeting: bar) where ref.pid == pid && !platform.isFullScreen(ref) {
                guard let to = Self.clear(f, of: bar, within: usable) else { continue }
                platform.setFrame(ref, to)
                ice?.moved(ref, to: to)
            }
        }
    }

    // Moved off the bar if it fits below (or above) it, else cut down to the
    // rest; nil if that leaves too little.
    static func clear(_ f: CGRect, of bar: CGRect, within usable: CGRect) -> CGRect? {
        let top = bar.midY < usable.midY
        let moved = f.offsetBy(dx: 0, dy: top ? bar.maxY - f.minY : bar.minY - f.maxY)
        if top ? moved.maxY <= usable.maxY : moved.minY >= usable.minY { return moved }
        let cut = top ? CGRect(x: f.minX, y: bar.maxY, width: f.width, height: f.maxY - bar.maxY)
                      : CGRect(x: f.minX, y: f.minY, width: f.width, height: bar.minY - f.minY)
        return cut.height >= 100 ? cut : nil
    }

    public func previewOverlay() { overlay?.preview() }
    public func switchTo(_ index: Int) { switcher.press(index) }
    public func toggleMaximize() { switcher.toggleMaximize() }

    // What the menu bar menu shows. Chords are key equivalents: the modifiers
    // and one key, which the menu draws the way macOS menus do.
    public struct MenuState {
        public struct Chord {
            public let modifiers: Set<Modifier>
            public let key: String
            public init(modifiers: Set<Modifier>, key: String) {
                self.modifiers = modifiers
                self.key = key
            }
        }
        public struct App {
            public let name: String
            public let chord: Chord?
            public let showing: Bool
            public let running: Bool
        }
        public struct ProfileItem {
            public let id: String
            public let name: String
            public let chord: Chord?
            public let active: Bool
            // False when a screen it needs isn't connected.
            public let fits: Bool
        }
        public let profileName: String?
        public let profileChord: Chord?
        public let screens: [String]
        public let apps: [App]
        public let maximizeChord: Chord?
        public let maximized: Bool
        public let profiles: [ProfileItem]
        public let overlayOn: Bool
    }

    // The key a command is bound to, as a menu draws it.
    public func menuChord(_ command: Command) -> MenuState.Chord? {
        guard let b = config.binding(for: command), let set = try? KeyNames.modifiers(b.modifiers) else { return nil }
        return .init(modifiers: set, key: b.key)
    }

    public var menuState: MenuState {
        let apps = (switcher.block?.apps ?? []).enumerated().map { i, ref in
            MenuState.App(
                name: prettyName(ref), chord: menuChord(.show(i + 1)), showing: i == switcher.index,
                running: config.apps[ref].map { !platform.processes(named: $0.app).isEmpty } ?? false
            )
        }
        // Bound profiles by key, then those applied only by name.
        let keyOf = { (id: String) in self.config.binding(for: .apply(id))?.key.lowercased() ?? "~" }
        let profiles = config.profiles.keys.sorted { (keyOf($0), $0) < (keyOf($1), $1) }
            .map { id in
                MenuState.ProfileItem(id: id, name: prettyName(id), chord: menuChord(.apply(id)),
                                      active: id == profile, fits: config.profileFits(id, connected: screenNames))
            }
        return MenuState(
            profileName: profile.map(prettyName),
            profileChord: profile.flatMap { menuChord(.apply($0)) },
            screens: screenNames, apps: apps, maximizeChord: menuChord(.maximize),
            maximized: switcher.maximized, profiles: profiles, overlayOn: overlay != nil
        )
    }

    // From `kurodeck cycle`, which a trackpad scroll can send in bursts, so one
    // step per 0.4s.
    public func cycle(_ step: Int) {
        let now = scheduler.now
        guard now - lastCycle >= 0.4 else { return }
        lastCycle = now
        switcher.step(step)
    }

    // After anything the HUD shows changes: a switch, maximize or profile.
    func stateChanged() { hud?.refresh() }

    public var status: [String] {
        var lines = ["Profile \(profile ?? "none")"] + switcher.status
        if let profile, case let shift = splitShift(profile), shift != 0 {
            lines.append(String(format: "Split moved %+.0f%%", shift * 100))
        }
        lines += ice.map { ["ICE \($0.on ? "armed, holding \($0.count) windows" : "off")"] } ?? []
        // As reported, before the bar drops dead and finished ones, to check hooks by.
        return lines + agents.map { "Agent \($0.name) \($0.state.rawValue)" + ($0.pid.map { ", pid \($0)" } ?? "") }
    }

    // MARK: Profile state

    var screenNames: [String] { platform.screens.map(\.name) }

    // Per screen setup, so undocking and re-docking each return to the last
    // profile used with those screens.
    public static func profileKey(_ screenNames: [String]) -> String {
        "profile." + screenNames.sorted().joined(separator: "|")
    }

    var savedProfile: String? { platform.savedProfile(Self.profileKey(screenNames)) }

    // Same-name calls are ignored, so re-pressing the active profile's key
    // re-places windows without resetting the switcher.
    func setProfile(_ name: String) {
        guard name != profile else { return }
        profile = name
        platform.saveProfile(name, Self.profileKey(screenNames))
        switcher?.useProfile(name, apply: false)
    }

    func applied(_ name: String) { switcher.profileApplied() }

    // MARK: Windows

    func publish(_ key: String, _ ref: WinID) { registry[key] = ref }

    func trackedWindow(_ key: String) -> WindowInfo? {
        registry[key].flatMap { platform.window($0) }
    }

    // An entry may hold a bundle id; the running process knows its display name.
    func displayName(_ app: String) -> String {
        platform.processes(named: app).lazy.compactMap(\.name).first ?? app
    }

    // The anchor and other slots follow the profile's split.
    func frame(ofSlot name: String) -> CGRect {
        guard let profile, let (line, block) = splitLine(profile), [block.anchorSlot, block.otherSlot].contains(name),
              case let shift = splitShift(profile), shift != 0,
              let a = config.slots[block.anchorSlot], let o = config.slots[block.otherSlot]
        else { return config.frame(ofSlot: name, screens: platform.screens) }
        let (anchor, other) = line.moved(a, o, by: shift)
        return config.frame(of: name == block.anchorSlot ? anchor : other, screens: platform.screens)
    }
    // A custom slot by that name, else the region in the active profile, else
    // in the first profile that has one.
    func slot(forRegion name: String) -> String {
        if config.slots[name] != nil { return name }
        let others = config.profiles.sorted { $0.key < $1.key }.map(\.value.labels)
        let mine = profile.flatMap { config.profiles[$0]?.labels }
        for labels in [mine].compactMap({ $0 }) + others {
            if let slot = labels.first(where: { $0.value == name })?.key { return slot }
        }
        return name
    }
    func usableScreen(ofSlot name: String) -> CGRect? { config.usableScreen(ofSlot: name, screens: platform.screens) }

    func standardWindows(_ app: String) -> [WindowInfo] {
        platform.processes(named: app).flatMap { platform.windows(pid: $0.pid).filter(\.isStandard) }
    }

    // The process with the most standard windows; a stray second instance has few.
    func primaryProcess(_ app: String) -> AppProcess? {
        platform.processes(named: app)
            .map { ($0, platform.windows(pid: $0.pid).filter(\.isStandard).count) }
            .max { $0.1 < $1.1 }?.0
    }

    // `batch` is the key a late placement belongs to, such as a launched app's
    // window landing; it's recorded only if that key is still the latest.
    func place(_ ref: WinID, in frame: CGRect, batch: Int? = nil) {
        if let id = batch ?? recording, latest?.id == id, latest?.frames[ref] == nil,
           let old = platform.window(ref)?.frame, old != frame {
            latest?.frames[ref] = old
            // A running key commits at its end; a late window commits its key now.
            if recording != id { undoBatch = latest }
        }
        platform.setFrame(ref, frame)
        clamp(ref)
        ice?.placed(ref, frame)
        let now = scheduler.now
        placedAt = placedAt.filter { now - $0.value <= Self.clampWindow }
        placedAt[ref] = now
        platform.watchResize(ref)
        // Backstop for an app that resizes without posting AXWindowResized.
        scheduler.after(0.5) { [weak self] in self?.clamp(ref) }
    }

    // Right edge only, so a window can't bleed onto the next screen. Falling off
    // the bottom beats overlapping the slot above. An app snapping a few points
    // wider (Ghostty's cell grid) runs off the edge instead of over its neighbour.
    func clamp(_ ref: WinID) {
        guard let f = platform.window(ref)?.frame,
              let s = usableFrame(containing: f, screens: platform.screens),
              f.maxX > s.maxX
        else { return }
        // Only off the screen itself: a right-side Dock or another screen there
        // would show it. The slot's own edge sits `gap` in from the usable one.
        let spill = CGRect(x: s.maxX, y: f.minY, width: f.maxX - s.maxX, height: f.height)
        let ownEdge = platform.screens.first { $0.usable == s }?.frame.maxX == s.maxX
        let nextScreen = platform.screens.contains { $0.usable != s && $0.frame.intersects(spill) }
        if spill.width + (config.gap ?? 0) < Self.snapTolerance && ownEdge && !nextScreen { return }
        platform.setPosition(ref, CGPoint(x: s.maxX - f.width, y: f.minY))
    }

    // MARK: Errors

    func launchBlocker(_ entry: AppEntry) -> Notice? {
        let app = entry.app
        if !platform.isTrusted {
            return Notice("Kurodeck has no Accessibility permission",
                          "Nothing moves until it's back. Turn it on, then quit and reopen Kurodeck.",
                          action: .openAccessibilitySettings)
        }
        // Only a window this entry would claim blocks it: Helium Work on another
        // Space mustn't stop Helium Development opening here.
        let reserved = entry.titleSuffix == nil ? config.reservedSuffixes(app) : []
        let ours = platform.offSpaceWindowTitles(app).contains { title in
            guard let title else { return true }
            if let suffix = entry.titleSuffix { return title.hasSuffix(suffix) }
            return !reserved.contains { title.hasSuffix($0) }
        }
        if ours {
            return Notice("\(app) has a window on another Space",
                          "Kurodeck won't open a second one. Switch to that Space, or close the window there.")
        }
        return nil
    }

    // Errors only, each at most once per 5s: a profile apply can hit the same
    // blocker for every entry.
    func alert(_ notice: Notice) {
        let key = notice.title + "\n" + notice.detail
        let now = scheduler.now
        if let last = lastAlert[key], now - last < 5 { return }
        lastAlert[key] = now
        platform.showAlert(notice)
    }
}
