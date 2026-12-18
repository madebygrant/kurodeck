import CoreGraphics
import Foundation

public struct WinID: Hashable, Sendable, CustomStringConvertible {
    public let pid: Int32
    public let id: UInt32
    public init(pid: Int32, id: UInt32) {
        self.pid = pid
        self.id = id
    }
    public var description: String { "#\(id)" }
}

public struct WindowInfo: Sendable, Equatable {
    public let ref: WinID
    public let title: String
    public let isStandard: Bool
    public let frame: CGRect
    public init(ref: WinID, title: String, isStandard: Bool, frame: CGRect) {
        self.ref = ref
        self.title = title
        self.isStandard = isStandard
        self.frame = frame
    }
}

public struct AppProcess: Sendable, Equatable {
    public let pid: Int32
    public let name: String?
    public let bundleID: String?
    public init(pid: Int32, name: String?, bundleID: String?) {
        self.pid = pid
        self.name = name
        self.bundleID = bundleID
    }

    // Config entries hold a name or a bundle id.
    public func matches(_ app: String) -> Bool { name == app || bundleID == app }
}

// Frames in top-left coordinates, as AX and CoreGraphics use.
public struct ScreenInfo: Sendable {
    public let name: String
    public let frame: CGRect
    public let usable: CGRect
    public init(name: String, frame: CGRect, usable: CGRect) {
        self.name = name
        self.frame = frame
        self.usable = usable
    }
}

public enum PlatformEvent: Sendable {
    case appLaunched(AppProcess)
    case appActivated(AppProcess)
    case appQuit(Int32)
    // A window appeared or retitled: anything waiting on this app re-checks.
    case windowsChanged(AppProcess)
    case windowResized(WinID)
    case screensChanged
    // From the input tap, only while watchInput asks for them.
    case modifiersChanged(Set<Modifier>)
    case keyDown
    // Left-button drags and releases, top-left screen coordinates.
    case mouseDragged(CGPoint)
    case mouseUp(CGPoint)
    // On a HUD item that has actions, by `HudRow.action`.
    case hudClicked(Int)
    case hudScrolled(Int, delta: Int)
    // On one of the `apps` item's tabs, numbered from 0.
    case hudTabClicked(Int, tab: Int)
    // An item picked in a `toggleMenu` menu, numbered from 0 in its items.
    case picked(Int)
    // One of the open menu's keys, by its id, with the item selected when pressed.
    case menuKey(String, row: Int?)
    // A segment of the mark's arc, numbered from 0 ring by ring.
    case arcPicked(Int)
    // A right click on a HUD item.
    case hudRightClicked(Int)
    // The track playing reached its end.
    case audioEnded
    case mediaKey(MediaKey)
    // The HUD bars took space (`to`) or gave it back (`from`); usable areas have
    // already changed.
    case hudSpaceChanged(from: [CGRect], to: [CGRect])
    // The output volume or mute changed, from anywhere.
    case volumeChanged
    // A disconnect asked for here is done.
    case bluetoothChanged
    // A connect asked for here finished, made or not.
    case bluetoothConnectEnded(ok: Bool)
}

// A restart or a shutdown, which the mark's menu runs once every app has quit.
public enum PowerOff: Sendable, Equatable {
    case restart, shutDown

    var noun: String { self == .restart ? "Restart" : "Shutdown" }
    var verb: String { self == .restart ? "restart" : "shut down" }
    var doing: String { self == .restart ? "Restarting" : "Shutting down" }
}

public struct Battery: Sendable, Equatable {
    public let percent: Int
    public let charging: Bool
    // On the adapter, charging or held at its limit.
    public let pluggedIn: Bool

    public init(percent: Int, charging: Bool, pluggedIn: Bool) {
        self.percent = percent
        self.charging = charging
        self.pluggedIn = pluggedIn
    }
}

public enum OutputKind: Sendable, Equatable {
    case headphones(Headphones), speakers, display
    // Virtual and Multi-Output devices, which say nothing of where they play.
    case other
}

public struct AudioOutput: Sendable, Equatable {
    public let id: UInt32
    public let name: String
    public let current: Bool
    public let kind: OutputKind
    // Its volume can't be changed here, as an HDMI or DisplayPort display's often can't.
    public let fixedLevel: Bool

    public init(id: UInt32, name: String, current: Bool, kind: OutputKind = .speakers, fixedLevel: Bool = false) {
        self.id = id
        self.name = name
        self.current = current
        self.kind = kind
        self.fixedLevel = fixedLevel
    }
}

public enum Headphones: Sendable, Equatable {
    case airPods, airPodsPro, airPodsMax, other

    // In any case, so a renamed "Grant's Airpods" still counts.
    public init?(name: String) {
        let name = name.lowercased()
        let letters = name.filter(\.isLetter)
        if letters.contains("airpodspro") { self = .airPodsPro }
        else if letters.contains("airpodsmax") { self = .airPodsMax }
        else if letters.contains("airpods") { self = .airPods }
        // "buds" alone only as a word, as it hides inside others ("Rosebuds").
        else if ["headphone", "headset", "earbud", "earphone"].contains(where: name.contains)
            || name.split(whereSeparator: { !$0.isLetter }).contains("buds") { self = .other }
        else { return nil }
    }
}

public enum WiFiState: Sendable, Equatable {
    case off, disconnected, connected
}

public struct WiFiNetwork: Sendable, Equatable {
    public let name: String
    public let secure: Bool
    public let current: Bool

    public init(name: String, secure: Bool, current: Bool) {
        self.name = name
        self.secure = secure
        self.current = current
    }
}

public struct BluetoothDevice: Sendable, Equatable {
    public let name: String
    public let address: String
    public let connected: Bool

    public init(name: String, address: String, connected: Bool) {
        self.name = name
        self.address = address
        self.connected = connected
    }
}

// Who can AirDrop to this Mac. `other` keeps a value a newer macOS might
// write, so it shows as it is rather than as one of these.
public enum AirDropMode: Sendable, Equatable {
    case off, contacts, everyone
    case other(String)

    // Unset is Contacts Only, macOS's default.
    public init(setting: String?) {
        switch setting {
        case nil, "Contacts Only": self = .contacts
        case "Off": self = .off
        case "Everyone": self = .everyone
        case let s?: self = .other(s)
        }
    }

    public var setting: String {
        switch self {
        case .off: "Off"
        case .contacts: "Contacts Only"
        case .everyone: "Everyone"
        case let .other(s): s
        }
    }
}

// Everything the engine needs from macOS, so tests can swap in a fake.
@MainActor
public protocol Platform: AnyObject {
    var screens: [ScreenInfo] { get }
    var isTrusted: Bool { get }

    func processes(named app: String) -> [AppProcess]
    // The display name of whatever process owns `pid`.
    func processName(pid: Int32) -> String?
    func windows(pid: Int32) -> [WindowInfo]
    func mainWindow(pid: Int32) -> WindowInfo?
    func focusedWindow(pid: Int32) -> WindowInfo?
    // The window with keyboard focus, whichever app owns it.
    func frontmostWindow() -> WindowInfo?
    // The front app's topmost window, from CoreGraphics: no Accessibility call,
    // so a hung app can't stall the overlay or the keys that ask.
    func frontmostWindowSummary() -> (ref: WinID, frame: CGRect, app: String)?
    // Native full screen: the window owns its own Space and won't take a frame.
    func isFullScreen(_ ref: WinID) -> Bool
    func window(_ ref: WinID) -> WindowInfo?
    func isMinimized(_ ref: WinID) -> Bool

    // Unminimizes first.
    func setFrame(_ ref: WinID, _ frame: CGRect)
    func setPosition(_ ref: WinID, _ point: CGPoint)
    func raise(_ ref: WinID)
    func focus(_ ref: WinID)

    // Titles of the app's windows on other Spaces; nil where it can't be read.
    func offSpaceWindowTitles(_ app: String) -> [String?]
    // Mustn't call into the app over Accessibility: it guards against hung apps.
    func hasWindow(pid: Int32, in frame: CGRect) -> Bool

    // False when the entry has no launch recipe of its own.
    func spawn(_ entry: AppEntry) -> Bool
    func open(_ app: String)
    // In the entry's `profileDir`, where the browser opens it as a tab.
    func openInProfile(_ entry: AppEntry, url: String)
    func openNewWindow(pid: Int32)

    // Apps whose window events should reach the engine.
    func observe(apps: Set<String>)
    func watchResize(_ ref: WinID)

    func savedProfile(_ key: String) -> String?
    func saveProfile(_ name: String, _ key: String)
    func showAlert(_ notice: Notice)


    func watchInput(keys: Bool, drags: Bool)
    // Read live, for when a modifier release was missed.
    var heldModifiers: Set<Modifier> { get }
    func showPrompt()
    // Dims every screen but `hole`, the focused window; nil dims everything.
    func showDive(hole: CGRect?)
    func hideDive()
    func glitch(_ rect: CGRect)
    // A thin border in an app entry's colour, on switching to it.
    func flashBorder(_ rect: CGRect, color: RGB)
    // Red edges on `rects`: all of them as ICE arms, one as a window snaps back.
    func icePulse(_ rects: [CGRect], armed: Bool)
    // Other apps' normal on-screen windows meeting `rect`, from CoreGraphics.
    func onScreenWindows(meeting rect: CGRect) -> [(ref: WinID, frame: CGRect)]
    // From CoreGraphics, so polling can't stall on a hung app. On-screen windows only.
    func onScreenFrames(_ refs: Set<WinID>) -> [WinID: CGRect]
    var leftMouseDown: Bool { get }
    // `screens` are whole frames, one bar each; a corner panel uses the first.
    // The platform clears the menu bar and Dock. A reserving bar comes off its
    // screen's usable area, and a change to that posts `hudSpaceChanged`.
    func showHud(_ rows: HudRows, at placement: HudPlacement, screens: [CGRect])
    func hideHud()
    // Light along the screens' edges; nil, or nothing on, takes it away.
    func showEdges(_ edges: Edges)
    // A line travelling the bars' edge, on until turned off; Reduce Motion
    // leaves it off.
    func agentScan(_ on: Bool)
    // One red pulse along the bars' edge; none under Reduce Motion.
    func agentPulse()
    // What the bars take off their screens now, as `hudSpaceChanged` last said.
    var hudSpace: [CGRect] { get }
    // Whether a top bar moves aside for a menu bar that hides and shows.
    func followMenuBar(_ on: Bool)
    // `sh -c`, off the main thread; `done` gets its output, trimmed, on main,
    // or `ERR <status>` or `TIMEOUT` when it printed nothing.
    func runShell(_ command: String, timeout: Double, _ done: @escaping @MainActor (String) -> Void)
    // The dropdown under a bar item, showing `command`'s output; open again closes it.
    func toggleHudPopup(item: Int, title: String, command: String, timeout: Double)
    // The same dropdown with lines Kurodeck wrote; a `# ` line is a heading.
    func toggleHudPopup(item: Int, title: String, lines: [String])
    // New lines for that dropdown if it's still open; otherwise nothing.
    func updateHudPopup(item: Int, lines: [String])
    // A menu under that bar item or, when nil, near the top of the screen with
    // the pointer; the same title again closes it. A pick closes it and posts `picked`.
    func toggleMenu(_ menu: Menu, under item: Int?)
    // New contents for the menu with that title if it's open; otherwise nothing.
    func updateMenu(_ menu: Menu)
    // Closes the menu with that title, whichever bar it hangs from; a toggle
    // would move it to the bar under the pointer instead.
    func dismissMenu(_ title: String)
    // The arc from the bar's mark; open already, it closes. A pick closes it and
    // posts `arcPicked`.
    func toggleArc(_ arc: Arc)
    // A menu with this title is open, which a toggle would close.
    func pickerShowing(_ title: String) -> Bool
    func subfolders(of folder: URL) -> [URL]
    func isFolder(_ url: URL) -> Bool
    func isFile(_ url: URL) -> Bool
    // Audio files anywhere under `folder`, in any order, listed off the main
    // thread; `done` gets them on main.
    func audioFiles(in folder: URL, _ done: @escaping @MainActor ([URL]) -> Void)
    // A playlist's tracks in its order, the ones that exist and would play; read
    // off the main thread like `audioFiles`.
    func playlistTracks(in file: URL, _ done: @escaping @MainActor ([URL]) -> Void)
    // From the start, replacing whatever played; false if it can't be played.
    // The end posts `audioEnded`.
    func playAudio(_ url: URL) -> Bool
    func pauseAudio()
    func resumeAudio()
    func stopAudio()
    // Seconds into the track loaded, playing or paused, and how long it is; nil with none.
    var audioPosition: Double? { get }
    var audioDuration: Double? { get }
    // Control Center's Now Playing, which also brings the media keys here as
    // `mediaKey`; nil clears it and lets them go.
    func showNowPlaying(_ state: NowPlayingState?)
    var airDropMode: AirDropMode { get }
    func setAirDropMode(_ mode: AirDropMode)
    // Paired devices; nil while Bluetooth is off. Connecting is async and ends
    // in `bluetoothConnectEnded`.
    var bluetoothDevices: [BluetoothDevice]? { get }
    // Turned down in Privacy & Security, which reads as no devices.
    var bluetoothDenied: Bool { get }
    // Read access turned down; a calendar not yet asked about isn't.
    var calendarDenied: Bool { get }
    func setBluetooth(_ address: String, connected: Bool)
    // Apps with a Dock icon, by name; Finder and Kurodeck stay, so they aren't here.
    var quittableApps: [String] { get }
    // Asks each of those to quit, as Cmd-Q would: one with unsaved work asks first.
    func quitApps()
    func powerOff(_ off: PowerOff)
    // The boot log's panel, kept up while a restart or shutdown waits on apps;
    // nil closes it. A line that isn't ok leaves it up until a click.
    // In whatever opens .json files.
    func openConfig()
    func showPowerLog(_ lines: [BootLine]?, title: String)
    // The bars sweep away right to left, then `done`; they come back if the
    // Mac is still on a few seconds later.
    func sweepOut(_ done: @escaping @MainActor () -> Void)
    // Devices that play sound, the default one `current`.
    var audioOutputs: [AudioOutput] { get }
    func setAudioOutput(_ id: UInt32)
    func lock()
    func sleepNow()
    // The default input's mute; nil with no input or none it can mute.
    var micMuted: Bool? { get }
    // Some app is recording from the default input.
    var micInUse: Bool { get }
    var micName: String? { get }
    func setMicMuted(_ muted: Bool)
    // Keeping the Mac and its display awake, since when; nil when it isn't.
    var awakeSince: Date? { get }
    // Nil on a Mac without one.
    var battery: Battery? { get }
    // Badges on Dock icons (unread counts), by the icon's name.
    func dockBadges() -> [String: String]
    func parentPid(_ pid: Int32) -> Int32?
    // When the process started; nil once it's gone.
    func processStart(pid: Int32) -> Double?
    func setAwake(_ on: Bool)
    // Nil with no Wi-Fi. Network names need Location, which `wifiDenied` says
    // was turned down; the scan and the join run off main, `done` on main. A
    // scan gets nil when Location's prompt is turned down or goes unanswered.
    var wifi: WiFiState? { get }
    // The joined network's strength, 0 to 1; nil when not joined.
    var wifiSignal: Double? { get }
    var wifiDenied: Bool { get }
    func scanWiFi(_ done: @escaping @MainActor ([WiFiNetwork]?) -> Void)
    func joinWiFi(_ name: String, _ done: @escaping @MainActor (Bool) -> Void)
    // False when macOS wouldn't switch it.
    @discardableResult func setWiFiPower(_ on: Bool) -> Bool
    // Read off the main thread; `done` gets them on main.
    func audioTags(_ url: URL, _ done: @escaping @MainActor (AudioTags) -> Void)
    // The `.app` bundles in ~/Applications, and /Applications and
    // /System/Applications with their Utilities folders; one per name, sorted.
    func installedApps() -> [(name: String, url: URL)]
    var wallClock: Date { get }
    // The default output's volume (0...1); nil when it has none, as HDMI often doesn't.
    var volume: (level: Double, muted: Bool)? { get }
    // The default output when it's headphones, wired or Bluetooth; nil for speakers.
    var headphones: Headphones? { get }
    func setVolume(_ level: Double)
    func setMuted(_ muted: Bool)
    var systemUptime: Double { get }
    func showOverlay(_ elements: [OverlayElement])
    func hideOverlay()

    // Every regular app's standard windows on this Space, minimized ones too,
    // frontmost first. Focusing one unminimizes it.
    func allWindows() -> [(app: String, window: WindowInfo)]
    // Each profile's split, by name.
    func storedSplits() -> [String: Double]
    func storeSplits(_ splits: [String: Double])
    // The config file as text; a write is picked up by the reload on save.
    func readConfig() -> String?
    func writeConfig(_ text: String) throws
    // Cheap enough to ask every second: the platform caches and refetches.
    func meetings() -> MeetingFeed
    func open(url: URL)
    // Shown until a key, a click or this again.
    func toggleKeySheet(_ groups: [KeyGroup])
}

public struct Meeting: Sendable, Equatable {
    public let title: String
    public let start: Date
    public let end: Date
    // A video call link from the event's URL, location or notes.
    public let link: URL?
    public let allDay: Bool
    public init(title: String, start: Date, end: Date, link: URL? = nil, allDay: Bool = false) {
        self.title = title
        self.start = start
        self.end = end
        self.link = link
        self.allDay = allDay
    }
}

// What the screens' edges show: a red line on top while the mic is live,
// the frame breathing green as a meeting starts, and the built-in's bottom
// edge as a low battery, lit to its charge.
public struct Edges: Sendable, Equatable {
    public var onAir = false
    public var meeting = false
    public var battery: Double?
    public init(onAir: Bool = false, meeting: Bool = false, battery: Double? = nil) {
        self.onAir = onAir
        self.meeting = meeting
        self.battery = battery
    }
    public var any: Bool { onAir || meeting || battery != nil }
}

public enum MeetingFeed: Sendable, Equatable {
    // Asking for calendar access, or the first fetch.
    case waiting
    case denied
    // Today's and tomorrow's events still to end, soonest first.
    case ready([Meeting])
}

// One section of the key sheet.
public struct KeyGroup: Sendable, Equatable {
    public struct Row: Sendable, Equatable {
        public let chord: String
        public let what: String
        public init(chord: String, what: String) {
            self.chord = chord
            self.what = what
        }
    }
    public let title: String
    public let rows: [Row]
    public init(title: String, rows: [Row]) {
        self.title = title
        self.rows = rows
    }
}

// An error worth interrupting for: what went wrong, then what to do about it.
public struct Notice: Sendable, Equatable {
    public enum Action: Sendable, Equatable {
        case openConfig, openAccessibilitySettings
    }
    public let title: String
    public let detail: String
    // Shown in monospace, for text the user has to find in a file.
    public let code: String?
    public let action: Action?

    public init(_ title: String, _ detail: String = "", code: String? = nil, action: Action? = nil) {
        self.title = title
        self.detail = detail
        self.code = code
        self.action = action
    }

    static func noWindow(_ app: String) -> Notice {
        Notice("No window from \(app) after \(Int(Engine.launchTimeout))s",
               "It may still be starting. Press the key again once it's up.")
    }
}

@MainActor
public final class Cancellable {
    private var onCancel: (() -> Void)?
    public init(_ onCancel: @escaping () -> Void) { self.onCancel = onCancel }
    public func cancel() {
        onCancel?()
        onCancel = nil
    }
}

@MainActor
public protocol Scheduler: AnyObject {
    var now: Double { get }
    @discardableResult
    func after(_ seconds: Double, _ action: @escaping @MainActor () -> Void) -> Cancellable
}

@MainActor
public final class MainScheduler: Scheduler {
    public init() {}
    public var now: Double { ProcessInfo.processInfo.systemUptime }

    @discardableResult
    public func after(_ seconds: Double, _ action: @escaping @MainActor () -> Void) -> Cancellable {
        let task = Task { @MainActor in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            action()
        }
        return Cancellable { task.cancel() }
    }
}

extension Config {
    // A missing monitor falls back to the first screen instead of erroring.
    public func frame(ofSlot name: String, screens list: [ScreenInfo]) -> CGRect {
        slots[name].map { frame(of: $0, screens: list) } ?? .zero
    }

    public func frame(of slot: Slot, screens list: [ScreenInfo]) -> CGRect {
        guard let screen = self.screen(of: slot, in: list) else { return .zero }
        return frameFor(screen: screen.usable, inset: screenInsets?[slot.screen], gap: gap ?? 0, slot: slot)
    }

    func screen(of slot: Slot, in list: [ScreenInfo]) -> ScreenInfo? {
        let spec = screens[slot.screen] ?? slot.screen
        return list.first(where: { $0.name.contains(spec) }) ?? list.first
    }
}

extension Config {
    // The usable area of the screen a slot lands on, after the same fallback.
    public func usableScreen(ofSlot name: String, screens list: [ScreenInfo]) -> CGRect? {
        guard let slot = slots[name] else { return nil }
        let spec = screens[slot.screen] ?? slot.screen
        return (list.first(where: { $0.name.contains(spec) }) ?? list.first)?.usable
    }
}

// The usable area of the screen holding most of `rect`.
public func usableFrame(containing rect: CGRect, screens: [ScreenInfo]) -> CGRect? {
    func area(_ s: ScreenInfo) -> CGFloat {
        let r = s.frame.intersection(rect)
        return r.isNull ? 0 : r.width * r.height
    }
    guard let best = screens.max(by: { area($0) < area($1) }), area(best) > 0 else { return nil }
    return best.usable
}

extension Platform {
    // Toggling an open menu closes it, and needs nothing but its title.
    public func closeMenu(_ title: String, under item: Int?) {
        guard pickerShowing(title) else { return }
        toggleMenu(Menu(title: title), under: item)
    }
}
