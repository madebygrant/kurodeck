import CoreGraphics
import Foundation
@testable import KurodeckCore

@MainActor
final class FakeClock: Scheduler {
    private struct Job {
        let at: Double
        let seq: Int
        let action: @MainActor () -> Void
    }

    private(set) var now = 0.0
    private var jobs: [Int: Job] = [:]
    private var seq = 0

    @discardableResult
    func after(_ seconds: Double, _ action: @escaping @MainActor () -> Void) -> Cancellable {
        seq += 1
        let id = seq
        jobs[id] = Job(at: now + seconds, seq: id, action: action)
        return Cancellable { [weak self] in self?.jobs[id] = nil }
    }

    // Runs due jobs in time order, including ones they schedule.
    func advance(_ seconds: Double) {
        let end = now + seconds
        while let next = jobs.values.filter({ $0.at <= end + 1e-9 }).min(by: { ($0.at, $0.seq) < ($1.at, $1.seq) }) {
            jobs[next.seq] = nil
            now = max(now, next.at)
            next.action()
        }
        now = end
    }
}

@MainActor
final class FakePlatform: Platform {
    var screens = [
        ScreenInfo(name: "LF32TU87", frame: CGRect(x: 0, y: 0, width: 2000, height: 1000),
                   usable: CGRect(x: 0, y: 0, width: 2000, height: 1000)),
    ]
    var isTrusted = true

    private(set) var procs: [AppProcess] = []
    private var order: [WinID] = []
    private var wins: [WinID: WindowInfo] = [:]
    var main: [Int32: WinID] = [:]
    var focused: [Int32: WinID] = [:]
    var offSpace: [String: [String?]] = [:]
    var saved: [String: String] = [:]

    private(set) var launches: [String] = []
    private(set) var focusLog: [WinID] = []
    private(set) var raised: [WinID] = []
    private(set) var alerts: [String] = []
    private(set) var observed: Set<String> = []
    // An app's own reaction to being sized, like Ghostty snapping wider.
    var afterSetFrame: ((WinID, CGRect) -> CGRect)?

    private var nextPid: Int32 = 100
    private var nextWin: UInt32 = 1

    @discardableResult
    func addApp(_ name: String, bundleID: String? = nil) -> AppProcess {
        if let p = procs.first(where: { $0.name == name }) { return p }
        let p = AppProcess(pid: nextPid, name: name, bundleID: bundleID ?? "com.test.\(name.lowercased())")
        nextPid += 1
        procs.append(p)
        return p
    }

    @discardableResult
    func addWindow(_ app: String, title: String = "", frame: CGRect = CGRect(x: 10, y: 10, width: 300, height: 200), standard: Bool = true) -> WinID {
        let p = addApp(app)
        let ref = WinID(pid: p.pid, id: nextWin)
        nextWin += 1
        order.append(ref)
        wins[ref] = WindowInfo(ref: ref, title: title, isStandard: standard, frame: frame)
        return ref
    }

    func process(_ app: String) -> AppProcess { procs.first { $0.name == app }! }
    func frame(_ ref: WinID) -> CGRect { wins[ref]!.frame }

    func setFrameDirectly(_ ref: WinID, _ frame: CGRect) {
        let w = wins[ref]!
        wins[ref] = WindowInfo(ref: ref, title: w.title, isStandard: w.isStandard, frame: frame)
    }

    func retitle(_ ref: WinID, _ title: String) {
        let w = wins[ref]!
        wins[ref] = WindowInfo(ref: ref, title: title, isStandard: w.isStandard, frame: w.frame)
    }

    // MARK: Platform

    func processes(named app: String) -> [AppProcess] { procs.filter { $0.matches(app) } }
    func processName(pid: Int32) -> String? { procs.first { $0.pid == pid }?.name }
    func windows(pid: Int32) -> [WindowInfo] { order.filter { $0.pid == pid }.compactMap { wins[$0] } }
    func mainWindow(pid: Int32) -> WindowInfo? { main[pid].flatMap { wins[$0] } }
    func focusedWindow(pid: Int32) -> WindowInfo? { focused[pid].flatMap { wins[$0] } }
    var frontmostPid: Int32?
    var fullScreen: Set<WinID> = []
    // Accessibility on the real platform, which a hung app can stall.
    private(set) var frontmostLookups = 0
    func frontmostWindow() -> WindowInfo? {
        frontmostLookups += 1
        return frontmostPid.flatMap { focusedWindow(pid: $0) }
    }
    func isFullScreen(_ ref: WinID) -> Bool { fullScreen.contains(ref) }
    func frontmostWindowSummary() -> (ref: WinID, frame: CGRect, app: String)? {
        guard let w = frontmostPid.flatMap({ focusedWindow(pid: $0) }), let name = processName(pid: w.ref.pid) else { return nil }
        return (w.ref, w.frame, name)
    }

    // The user clicked into this window.
    func bringToFront(_ ref: WinID) {
        frontmostPid = ref.pid
        focused[ref.pid] = ref
    }
    func window(_ ref: WinID) -> WindowInfo? { wins[ref] }
    var minimized: Set<WinID> = []
    func isMinimized(_ ref: WinID) -> Bool { minimized.contains(ref) }

    func setFrame(_ ref: WinID, _ frame: CGRect) {
        setFrameDirectly(ref, afterSetFrame?(ref, frame) ?? frame)
    }

    func setPosition(_ ref: WinID, _ point: CGPoint) {
        setFrameDirectly(ref, CGRect(origin: point, size: frame(ref).size))
    }

    func raise(_ ref: WinID) { raised.append(ref) }
    func focus(_ ref: WinID) { focusLog.append(ref) }

    func offSpaceWindowTitles(_ app: String) -> [String?] { offSpace[app] ?? [] }

    func hasWindow(pid: Int32, in frame: CGRect) -> Bool {
        windows(pid: pid).contains { centre(of: $0.frame, isIn: frame) }
    }

    func spawn(_ entry: AppEntry) -> Bool {
        guard entry.launch != nil || entry.profileDir != nil else { return false }
        launches.append("spawn \(entry.app)" + (entry.profileDir.map { " \($0)" } ?? ""))
        return true
    }

    func open(_ app: String) { launches.append("open \(app)") }
    func openInProfile(_ entry: AppEntry, url: String) { launches.append("\(entry.profileDir ?? "?") \(url)") }

    func openNewWindow(pid: Int32) {
        launches.append("new \(procs.first { $0.pid == pid }?.name ?? "?")")
    }

    func observe(apps: Set<String>) { observed = apps }
    func watchResize(_ ref: WinID) {}

    func savedProfile(_ key: String) -> String? { saved[key] }
    func saveProfile(_ name: String, _ key: String) { saved[key] = name }
    // Titles, which is what a person reads first.
    func showAlert(_ notice: Notice) { alerts.append(notice.title) }

    // "event K=V K=V ..." per trigger.

    private(set) var watchingKeys = false
    private(set) var watchingDrags = false
    // Every overlay drawn, latest last; nil while hidden.
    private(set) var overlayDraws: [[OverlayElement]] = []
    private(set) var overlay: [OverlayElement]?
    func watchInput(keys: Bool, drags: Bool) {
        watchingKeys = keys
        watchingDrags = drags
    }
    var heldModifiers: Set<Modifier> = []
    private(set) var prompts = 0
    func showPrompt() { prompts += 1 }
    // The cut-out while diving, wrapped so a full dim (nil) differs from off.
    private(set) var dive: CGRect??
    func showDive(hole: CGRect?) { dive = .some(hole) }
    func hideDive() { dive = nil }
    private(set) var glitches: [CGRect] = []
    func glitch(_ rect: CGRect) { glitches.append(rect) }
    private(set) var borders: [(rect: CGRect, color: RGB)] = []
    func flashBorder(_ rect: CGRect, color: RGB) { borders.append((rect, color)) }
    private(set) var scans: [Bool] = []
    private(set) var agentPulses = 0
    func agentScan(_ on: Bool) { scans.append(on) }
    func agentPulse() { agentPulses += 1 }
    private(set) var pulses: [(rects: [CGRect], armed: Bool)] = []
    func icePulse(_ rects: [CGRect], armed: Bool) { pulses.append((rects, armed)) }
    // Off screen: minimized or on another Space.
    var offScreen: Set<WinID> = []
    func onScreenFrames(_ refs: Set<WinID>) -> [WinID: CGRect] {
        var out: [WinID: CGRect] = [:]
        for ref in refs where !offScreen.contains(ref) { out[ref] = wins[ref]?.frame }
        return out
    }
    var leftMouseDown = false
    var hudSpace: [CGRect] = []
    func onScreenWindows(meeting rect: CGRect) -> [(ref: WinID, frame: CGRect)] {
        order.filter { !offScreen.contains($0) && !minimized.contains($0) }
            .compactMap { ref in wins[ref].flatMap { $0.isStandard && $0.frame.intersects(rect) ? (ref, $0.frame) : nil } }
    }
    private(set) var hud: (left: [HudRow], middle: [HudRow], right: [HudRow], placement: HudPlacement, screens: [CGRect])?
    private(set) var hudDraws = 0
    private(set) var hudRows: HudRows?
    func showHud(_ rows: HudRows, at placement: HudPlacement, screens: [CGRect]) {
        hud = (rows.left, rows.middle, rows.right, placement, screens)
        hudRows = rows
        hudDraws += 1
    }
    func hideHud() { hud = nil }
    private(set) var edges = Edges()
    func showEdges(_ edges: Edges) { self.edges = edges }
    var micInUse = false
    private(set) var followsMenuBar: Bool?
    func followMenuBar(_ on: Bool) { followsMenuBar = on }
    // Commands run so far; answer them with `finishShell`.
    private(set) var shells: [(command: String, done: @MainActor (String) -> Void)] = []
    func runShell(_ command: String, timeout: Double, _ done: @escaping @MainActor (String) -> Void) {
        shells.append((command, done))
    }
    private(set) var popups: [(item: Int, title: String, command: String)] = []
    func toggleHudPopup(item: Int, title: String, command: String, timeout: Double) { popups.append((item, title, command)) }
    private(set) var linePopups: [(item: Int, title: String, lines: [String])] = []
    func toggleHudPopup(item: Int, title: String, lines: [String]) { linePopups.append((item, title, lines)) }
    private(set) var popupUpdates: [[String]] = []
    func updateHudPopup(item: Int, lines: [String]) { popupUpdates.append(lines) }
    func finishShell(_ i: Int, _ output: String) { shells[i].done(output) }
    var wallClock = Date(timeIntervalSince1970: 1_800_000_000)
    var volume: (level: Double, muted: Bool)? = (0.5, false)
    var headphones: Headphones?
    func setVolume(_ level: Double) { volume?.level = level }
    func setMuted(_ muted: Bool) { volume?.muted = muted }
    var systemUptime = 0.0
    func showOverlay(_ elements: [OverlayElement]) {
        overlayDraws.append(elements)
        overlay = elements
    }
    func hideOverlay() { overlay = nil }

    func allWindows() -> [(app: String, window: WindowInfo)] {
        order.compactMap { ref in wins[ref].flatMap { w in w.isStandard ? (processName(pid: ref.pid) ?? "?", w) : nil } }
    }
    var splits: [String: Double] = [:]
    func storedSplits() -> [String: Double] { splits }
    func storeSplits(_ splits: [String: Double]) { self.splits = splits }
    var configText: String?
    func readConfig() -> String? { configText }
    func writeConfig(_ text: String) throws { configText = text }
    var meetingFeed: MeetingFeed = .waiting
    func meetings() -> MeetingFeed { meetingFeed }
    private(set) var menus: [Menu] = []
    private(set) var pickers: [(title: String, choices: [String], item: Int?)] = []
    private(set) var pickerOpen: String?
    var preselected: [Int?] { menus.map(\.preselect) }
    func toggleMenu(_ menu: Menu, under item: Int?) {
        menus.append(menu)
        pickers.append((menu.title, menu.items.map(Self.flat), item))
        pickerOpen = pickerOpen == menu.title ? nil : menu.title
    }
    private(set) var arcs: [Arc] = []
    private(set) var arcOpen = false
    func toggleArc(_ arc: Arc) {
        arcs.append(arc)
        arcOpen.toggle()
    }
    // The real arc closes itself on a pick, which the engine doesn't see.
    func pickArc(_ i: Int, _ engine: Engine) {
        arcOpen = false
        engine.handle(.arcPicked(i))
    }
    private(set) var menuUpdates: [Menu] = []
    func updateMenu(_ menu: Menu) { menuUpdates.append(menu) }
    func dismissMenu(_ title: String) { if pickerOpen == title { pickerOpen = nil } }
    // As the list drew rows before menus had parts: a dot for lit, a tab before the
    // dimmed right-hand text, "" for a rule. Existing tests compare against these.
    static func flat(_ item: MenuItem) -> String {
        switch item {
        case .rule: ""
        case let .heading(text): "# " + text
        case let .row(r): (r.marker == .on ? "● " : "") + r.name + (r.meta.map { "\t" + $0 } ?? "")
        }
    }
    func pickerShowing(_ title: String) -> Bool { pickerOpen == title }
    // The real list closes itself on a pick, which the engine doesn't see.
    func closePicker() { pickerOpen = nil }
    var folders: [String: [URL]] = [:]
    func subfolders(of folder: URL) -> [URL] { folders[folder.path] ?? [] }
    func isFolder(_ url: URL) -> Bool { folders[url.path] != nil || folders.values.joined().contains { $0.path == url.path } }
    var audio: [String: [URL]] = [:]
    // A playlist file's tracks, by its path.
    var playlists: [String: [URL]] = [:]
    func isFile(_ url: URL) -> Bool { playlists[url.path] != nil }
    func playlistTracks(in file: URL, _ done: @escaping @MainActor ([URL]) -> Void) { done(playlists[file.path] ?? []) }
    // Answered at once unless held, for a test of a slow listing.
    var holdListing = false
    private(set) var heldListings: [@MainActor ([URL]) -> Void] = []
    func audioFiles(in folder: URL, _ done: @escaping @MainActor ([URL]) -> Void) {
        let files = audio[folder.path] ?? []
        if holdListing { heldListings.append { _ in done(files) } } else { done(files) }
    }
    var audioPosition: Double?
    var audioDuration: Double?
    var bluetoothDevices: [BluetoothDevice]? = []
    var bluetoothDenied = false
    var calendarDenied = false
    var quittableApps: [String] = []
    // Apps that ignore a quit, as one asking about unsaved work does.
    var holdouts: [String] = []
    private(set) var quits = 0
    private(set) var powerOffs: [PowerOff] = []
    var shutDowns: Int { powerOffs.filter { $0 == .shutDown }.count }
    private(set) var locks = 0
    private(set) var sleeps = 0
    var micMuted: Bool? = false
    var micName: String? = "MacBook Air Microphone"
    func setMicMuted(_ muted: Bool) { if micMuted != nil { micMuted = muted } }
    var awakeSince: Date?
    var battery: Battery?
    var badges: [String: String] = [:]
    private(set) var badgeReads = 0
    func dockBadges() -> [String: String] {
        badgeReads += 1
        return badges
    }
    var parents: [Int32: Int32] = [:]
    var dead: Set<Int32> = []
    func parentPid(_ pid: Int32) -> Int32? { parents[pid] }
    var starts: [Int32: Double] = [:]
    func processStart(pid: Int32) -> Double? { dead.contains(pid) ? nil : starts[pid] ?? 1 }
    func setAwake(_ on: Bool) { awakeSince = on ? wallClock : nil }
    var wifi: WiFiState? = .connected
    var wifiSignal: Double? = 0.75
    var wifiDenied = false
    var networks: [WiFiNetwork] = []
    // Held until the test answers, as a real scan or join takes a while.
    var wifiScans: [@MainActor ([WiFiNetwork]?) -> Void] = []
    var wifiJoins: [(name: String, done: @MainActor (Bool) -> Void)] = []
    private(set) var wifiPower: [Bool] = []
    func scanWiFi(_ done: @escaping @MainActor ([WiFiNetwork]?) -> Void) { wifiScans.append(done) }
    func joinWiFi(_ name: String, _ done: @escaping @MainActor (Bool) -> Void) { wifiJoins.append((name, done)) }
    var wifiPowerFails = false
    func setWiFiPower(_ on: Bool) -> Bool {
        wifiPower.append(on)
        return !wifiPowerFails
    }
    // A slow app goes at the next check rather than at once.
    var slow: [String] = []
    func quitApps() {
        quits += 1
        quittableApps = quittableApps.filter { holdouts.contains($0) || slow.contains($0) }
    }
    func powerOff(_ off: PowerOff) { powerOffs.append(off) }
    private(set) var configOpens = 0
    func openConfig() { configOpens += 1 }
    private(set) var powerLogs: [(lines: [BootLine]?, title: String)] = []
    func showPowerLog(_ lines: [BootLine]?, title: String) { powerLogs.append((lines, title)) }
    private(set) var sweptOut = 0
    func sweepOut(_ done: @escaping @MainActor () -> Void) {
        sweptOut += 1
        done()
    }
    var audioOutputs: [AudioOutput] = []
    private(set) var outputSets: [UInt32] = []
    func setAudioOutput(_ id: UInt32) { outputSets.append(id) }
    func lock() { locks += 1 }
    func sleepNow() { sleeps += 1 }
    private(set) var bluetoothSets: [(address: String, connected: Bool)] = []
    func setBluetooth(_ address: String, connected: Bool) { bluetoothSets.append((address, connected)) }
    var airDropMode: AirDropMode = .contacts
    private(set) var airDropWrites: [AirDropMode] = []
    func setAirDropMode(_ mode: AirDropMode) {
        airDropMode = mode
        airDropWrites.append(mode)
    }
    private(set) var nowPlaying: NowPlayingState?
    func showNowPlaying(_ state: NowPlayingState?) { nowPlaying = state }
    var tags: [URL: AudioTags] = [:]
    func audioTags(_ url: URL, _ done: @escaping @MainActor (AudioTags) -> Void) { done(tags[url] ?? AudioTags()) }
    // Files that fail to play.
    var unplayable: Set<URL> = []
    private(set) var playing: URL?
    private(set) var paused = false
    // Tracks started from the top, to tell a restart from a resume.
    private(set) var plays = 0
    func playAudio(_ url: URL) -> Bool {
        guard !unplayable.contains(url) else { return false }
        plays += 1
        playing = url
        paused = false
        return true
    }
    func pauseAudio() { paused = true }
    func resumeAudio() { paused = false }
    func stopAudio() { playing = nil }
    // As the platform's player is gone once a track ends.
    func endTrack() { playing = nil }
    var apps: [(name: String, url: URL)] = []
    func installedApps() -> [(name: String, url: URL)] { apps }
    private(set) var opened: [URL] = []
    func open(url: URL) { opened.append(url) }
    private(set) var keySheets: [[KeyGroup]] = []
    func toggleKeySheet(_ groups: [KeyGroup]) { keySheets.append(groups) }
}

// External 2000x1000: left and right halves, plus full. Laptop: max.
let sceneJSON = """
{
  "screens": { "external": "LF32", "main": "Built-in" },
  "apps": {
    "zed":     { "app": "Zed" },
    "herdr":   { "app": "Herdr" },
    "ghostty": { "app": "Ghostty" },
    "dev":     { "app": "Helium", "titleSuffix": "Development", "profileDir": "Default" },
    "work":    { "app": "Helium", "titleSuffix": "Work", "profileDir": "Profile 1" },
  },
  "keys": {
    "ctrl+alt": { "1-9": "switch", "left": "cycle -1", "right": "cycle", "f": "maximize" },
    "ctrl+alt+cmd": { "j": "apply desk", "t": "apply twin", "h": "apply offgrid" },
  },
  "profiles": {
    "desk": {
      "screens": ["external"], "screen": "external", "layout": "halves",
      "anchor": "zed", "cycle": ["dev", "herdr"], "also": { "work": "full" },
    },
    "twin": {
      "screens": ["external"], "screen": "external", "layout": "halves",
      "anchor": "zed", "also": { "ghostty": ["left", "right"] },
    },
    "offgrid": { "screen": "main", "layout": "full", "anchor": "zed", "cycle": ["zed"] },
  },
  "defaultProfile": "desk",
  EXTRA
}
"""

let left = CGRect(x: 0, y: 0, width: 1000, height: 1000)
let right = CGRect(x: 1000, y: 0, width: 1000, height: 1000)
let full = CGRect(x: 0, y: 0, width: 2000, height: 1000)

@MainActor
struct Scene {
    let platform = FakePlatform()
    let clock = FakeClock()
    var launchAtLoad = true
    // Extra top-level JSON5 members, such as the HUD.
    var extra = ""
    // The features block, name to JSON value. slotMove also binds the move keys.
    var features: [String: String] = [:]
    // Text swaps on the scene JSON, for one-off variations.
    var edits: [(String, String)] = []

    func json() -> String {
        var top = (launchAtLoad ? "" : "\"launchAtLoad\": false,") + extra
        if !features.isEmpty {
            top += "\"features\": { " + features.sorted { $0.key < $1.key }.map { "\"\($0.key)\": \($0.value)" }.joined(separator: ", ") + " },"
        }
        var json = sceneJSON.replacingOccurrences(of: "EXTRA", with: top)
        for (from, to) in edits { json = json.replacingOccurrences(of: from, with: to) }
        if features["slotMove"] == "true", let keys = json.range(of: #""keys": {"#) {
            json.replaceSubrange(keys, with: #""keys": { "ctrl+alt+shift": { "1-9": "move" },"#)
        }
        return json
    }

    func config() throws -> Config { try Config.decode(Data(json().utf8)) }

    func start() throws -> Engine {
        try Engine(config: config(), platform: platform, scheduler: clock)
    }
}

extension Menu {
    var rows: [MenuRow] { items.compactMap { item -> MenuRow? in if case let .row(r) = item { return r } else { return nil } } }
    var headings: [String] { items.compactMap { item -> String? in if case let .heading(h) = item { return h } else { return nil } } }
}
