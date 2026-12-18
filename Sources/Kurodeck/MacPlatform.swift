import AppKit
import IOKit.ps
import ApplicationServices
import AudioToolbox
import CoreAudio
import IOKit.pwr_mgt
import KurodeckCore

// Private, but stable for a decade; Hammerspoon and every tiling manager use it.
@_silgen_name("_AXUIElementGetWindow")
private func _AXUIElementGetWindow(_ element: AXUIElement, _ id: UnsafeMutablePointer<CGWindowID>) -> AXError

// Builds an element for any of an app's windows, other Spaces included. AltTab
// relies on it for the same reason.
@_silgen_name("_AXUIElementCreateWithRemoteToken")
private func _AXUIElementCreateWithRemoteToken(_ token: CFData) -> Unmanaged<AXUIElement>?

private func axCopy(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
    return value
}

private func axElement(_ value: CFTypeRef?) -> AXUIElement? {
    guard let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
    return (value as! AXUIElement)
}

private func axElements(_ value: CFTypeRef?) -> [AXUIElement] {
    (value as? [AnyObject])?.compactMap { axElement($0) } ?? []
}

private func axSet(_ element: AXUIElement, _ attribute: String, _ value: CFTypeRef) {
    AXUIElementSetAttributeValue(element, attribute as CFString, value)
}

@MainActor
final class MacPlatform: Platform {
    var onEvent: ((PlatformEvent) -> Void)?

    // AX handles behind the WinIDs the engine holds; refreshed on every lookup.
    private var elements: [WinID: AXUIElement] = [:]
    private var observers: [pid_t: AXObserver] = [:]
    // Apps Kurodeck only placed once (slot move): resize events for the clamp,
    // without app-wide window and title events.
    private var resizeObservers: [pid_t: AXObserver] = [:]
    private var watchedApps: Set<String> = []
    private var notes: [(NotificationCenter, NSObjectProtocol)] = []
    private let keyTap = KeyTap()

    init() {
        keyTap.onEvent = { [weak self] in self?.onEvent?($0) }
        HudWindow.onEvent = { [weak self] in self?.onEvent?($0) }
        let ws = NSWorkspace.shared.notificationCenter
        listen(ws, NSWorkspace.didLaunchApplicationNotification) { $0.launched($1) }
        listen(ws, NSWorkspace.didActivateApplicationNotification) { $0.onEvent?(.appActivated($0.process($1))) }
        listen(ws, NSWorkspace.didTerminateApplicationNotification) { $0.terminated($1.processIdentifier) }
        let screenNote = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.onEvent?(.screensChanged) }
        }
        notes.append((NotificationCenter.default, screenNote))
    }

    private func listen(_ center: NotificationCenter, _ name: Notification.Name, _ handler: @escaping @MainActor (MacPlatform, NSRunningApplication) -> Void) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated {
                guard let self, let app else { return }
                handler(self, app)
            }
        }
        notes.append((center, token))
    }

    private func process(_ app: NSRunningApplication) -> AppProcess {
        AppProcess(pid: app.processIdentifier, name: app.localizedName, bundleID: app.bundleIdentifier)
    }

    // MARK: Screens and permission

    var screens: [ScreenInfo] {
        // Cocoa is bottom-left from the menu-bar screen; AX is top-left.
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        func flip(_ r: NSRect) -> CGRect {
            CGRect(x: r.minX, y: primaryHeight - r.maxY, width: r.width, height: r.height)
        }
        // The HUD bar's space, which visibleFrame doesn't know about.
        let bars = hudReserved
        let list = NSScreen.screens.map { s in
            let frame = flip(s.frame)
            return ScreenInfo(name: s.localizedName, frame: frame,
                              usable: clearing(bars: bars, from: flip(s.visibleFrame), screen: frame))
        }
        return list
    }

    var isTrusted: Bool { AXIsProcessTrusted() }

    // MARK: Lookup

    func processName(pid: Int32) -> String? {
        NSRunningApplication(processIdentifier: pid)?.localizedName
    }

    func parentPid(_ pid: Int32) -> Int32? { Proc.parent(pid) }
    func processStart(pid: Int32) -> Double? { Proc.started(pid) }

    // The Dock's items carry their badge as AXStatusLabel.
    func dockBadges() -> [String: String] {
        guard let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else { return [:] }
        var out: [String: String] = [:]
        for list in axElements(axCopy(axApp(dock.processIdentifier), kAXChildrenAttribute)) {
            for item in axElements(axCopy(list, kAXChildrenAttribute)) {
                guard let title = axCopy(item, kAXTitleAttribute) as? String,
                      let badge = axCopy(item, "AXStatusLabel") as? String, !badge.isEmpty else { continue }
                out[title] = badge
            }
        }
        return out
    }

    func processes(named app: String) -> [AppProcess] {
        NSWorkspace.shared.runningApplications
            .filter { !$0.isTerminated && ($0.localizedName == app || $0.bundleIdentifier == app) }
            .map(process)
    }

    private func axApp(_ pid: pid_t) -> AXUIElement {
        let el = AXUIElementCreateApplication(pid)
        // A hung app would otherwise block the main thread for the 6s default.
        AXUIElementSetMessagingTimeout(el, 1.0)
        return el
    }

    private func windowID(_ el: AXUIElement) -> CGWindowID? {
        var id: CGWindowID = 0
        return _AXUIElementGetWindow(el, &id) == .success ? id : nil
    }

    // `remember` keeps the handle for later lookups by WinID.
    private func info(_ el: AXUIElement, _ pid: pid_t, remember: Bool = true) -> WindowInfo? {
        var subrole: CFTypeRef?
        // A closed window's element still yields its id, so check it's alive.
        if AXUIElementCopyAttributeValue(el, kAXSubroleAttribute as CFString, &subrole) == .invalidUIElement { return nil }
        guard let id = windowID(el) else { return nil }
        let ref = WinID(pid: pid, id: id)
        if remember { elements[ref] = el }
        var point = CGPoint.zero
        var size = CGSize.zero
        if let v = axCopy(el, kAXPositionAttribute) { AXValueGetValue(v as! AXValue, .cgPoint, &point) }
        if let v = axCopy(el, kAXSizeAttribute) { AXValueGetValue(v as! AXValue, .cgSize, &size) }
        return WindowInfo(
            ref: ref,
            title: axCopy(el, kAXTitleAttribute) as? String ?? "",
            isStandard: (subrole as? String) == kAXStandardWindowSubrole,
            frame: CGRect(origin: point, size: size)
        )
    }

    func windows(pid: Int32) -> [WindowInfo] {
        axElements(axCopy(axApp(pid), kAXWindowsAttribute)).compactMap { info($0, pid) }
    }

    func mainWindow(pid: Int32) -> WindowInfo? {
        axElement(axCopy(axApp(pid), kAXMainWindowAttribute)).flatMap { info($0, pid) }
    }

    func focusedWindow(pid: Int32) -> WindowInfo? {
        axElement(axCopy(axApp(pid), kAXFocusedWindowAttribute)).flatMap { info($0, pid) }
    }

    // The system-wide focused app is where keystrokes go; NSWorkspace's
    // frontmost app lags it just after cmd-Tab and misses non-activating panels.
    func frontmostWindow() -> WindowInfo? {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 1.0)
        var pid: pid_t = 0
        if let app = axElement(axCopy(system, kAXFocusedApplicationAttribute)),
           AXUIElementGetPid(app, &pid) == .success {
            return focusedWindow(pid: pid)
        }
        return NSWorkspace.shared.frontmostApplication.flatMap { focusedWindow(pid: $0.processIdentifier) }
    }

    func frontmostWindowSummary() -> (ref: WinID, frame: CGRect, app: String)? {
        guard let app = NSWorkspace.shared.frontmostApplication, let name = app.localizedName else { return nil }
        let pid = app.processIdentifier
        // On-screen windows come front to back, so the first match is the topmost.
        let list = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]) ?? []
        for info in list {
            guard (info[kCGWindowOwnerPID as String] as? pid_t) == pid,
                  (info[kCGWindowLayer as String] as? Int) == 0,
                  let number = info[kCGWindowNumber as String] as? CGWindowID,
                  let b = bounds(info), b.width >= 100, b.height >= 100
            else { continue }
            return (WinID(pid: pid, id: number), b, name)
        }
        return nil
    }

    func isMinimized(_ ref: WinID) -> Bool {
        element(ref).flatMap { axCopy($0, kAXMinimizedAttribute) as? Bool } ?? false
    }

    func isFullScreen(_ ref: WinID) -> Bool {
        element(ref).flatMap { axCopy($0, "AXFullScreen") as? Bool } ?? false
    }

    func window(_ ref: WinID) -> WindowInfo? {
        if let el = elements[ref], let found = info(el, ref.pid), found.ref == ref { return found }
        elements[ref] = nil
        return windows(pid: ref.pid).first { $0.ref == ref }
    }

    private func element(_ ref: WinID) -> AXUIElement? {
        window(ref) == nil ? nil : elements[ref]
    }

    // MARK: Actions

    func setFrame(_ ref: WinID, _ r: CGRect) {
        guard let el = element(ref) else { return }
        if (axCopy(el, kAXMinimizedAttribute) as? Bool) == true { axSet(el, kAXMinimizedAttribute, kCFBooleanFalse) }
        // AXEnhancedUserInterface (Chromium) animates every move, so it's off
        // meanwhile. Size, move, size: an app refuses a size that won't fit at
        // the old position.
        let app = axApp(ref.pid)
        let enhanced = (axCopy(app, "AXEnhancedUserInterface") as? Bool) ?? false
        if enhanced { axSet(app, "AXEnhancedUserInterface", kCFBooleanFalse) }
        var size = r.size
        var origin = r.origin
        axSet(el, kAXSizeAttribute, AXValueCreate(.cgSize, &size)!)
        axSet(el, kAXPositionAttribute, AXValueCreate(.cgPoint, &origin)!)
        axSet(el, kAXSizeAttribute, AXValueCreate(.cgSize, &size)!)
        if enhanced { axSet(app, "AXEnhancedUserInterface", kCFBooleanTrue) }
    }

    func setPosition(_ ref: WinID, _ p: CGPoint) {
        guard let el = element(ref) else { return }
        var p = p
        axSet(el, kAXPositionAttribute, AXValueCreate(.cgPoint, &p)!)
    }

    func raise(_ ref: WinID) {
        guard let el = element(ref) else { return }
        AXUIElementPerformAction(el, kAXRaiseAction as CFString)
    }

    // AXFrontmost works from a background agent, where
    // NSRunningApplication.activate can be refused since macOS 14.
    func focus(_ ref: WinID) {
        guard let el = element(ref) else { return }
        if (axCopy(el, kAXMinimizedAttribute) as? Bool) == true { axSet(el, kAXMinimizedAttribute, kCFBooleanFalse) }
        axSet(axApp(ref.pid), kAXFrontmostAttribute, kCFBooleanTrue)
        axSet(el, kAXMainAttribute, kCFBooleanTrue)
        AXUIElementPerformAction(el, kAXRaiseAction as CFString)
    }

    // MARK: CoreGraphics queries

    private func cgWindows() -> [[String: Any]] {
        (CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]) ?? []
    }

    private func bounds(_ info: [String: Any]) -> CGRect? {
        guard let dict = info[kCGWindowBounds as String] as! CFDictionary? else { return nil }
        return CGRect(dictionaryRepresentation: dict)
    }

    // AX only lists this Space's windows, and CoreGraphics has no titles without
    // Screen Recording. So CoreGraphics finds the off-Space windows and remote
    // AX elements read their titles.
    func offSpaceWindowTitles(_ app: String) -> [String?] {
        let all = cgWindows()
        var out: [String?] = []
        for p in processes(named: app) {
            let seen = Set(windows(pid: p.pid).map(\.ref.id))
            let hidden = all.compactMap { info -> CGWindowID? in
                guard (info[kCGWindowOwnerPID as String] as? pid_t) == p.pid,
                      (info[kCGWindowLayer as String] as? Int) == 0,
                      (info[kCGWindowIsOnscreen as String] as? Bool) != true,
                      let number = info[kCGWindowNumber as String] as? CGWindowID, !seen.contains(number),
                      let b = bounds(info), b.width >= 100, b.height >= 100
                else { return nil }
                return number
            }
            guard !hidden.isEmpty else { continue }
            // Without titles every one might be ours, as before.
            guard let titles = remoteWindowTitles(pid: p.pid, finding: Set(hidden)) else {
                out += hidden.map { _ in nil }
                continue
            }
            // Ids with no standard window are surfaces apps park off screen.
            out += hidden.compactMap { titles[$0] }
        }
        return out
    }

    // Probes element ids until every window in `finding` is titled. Long-running
    // browsers number windows past AltTab's 1000, hence the higher ceiling;
    // about 0.1s per 1000. Nil when the private call fails or the app hangs.
    private func remoteWindowTitles(pid: pid_t, finding: Set<CGWindowID>) -> [CGWindowID: String]? {
        var token = Data(count: 20)
        withUnsafeBytes(of: pid) { token.replaceSubrange(0..<4, with: $0) }
        withUnsafeBytes(of: UInt32(0x636F_636F)) { token.replaceSubrange(8..<12, with: $0) }
        var titles: [CGWindowID: String] = [:]
        // Ids run roughly in order, so a long gap means they've run out: a
        // surface that isn't a window would otherwise cost the full ceiling.
        var lastLive: UInt64 = 0
        for elementID: UInt64 in 0..<10_000 {
            if finding.isSubset(of: titles.keys) || elementID - lastLive > 1000 { break }
            withUnsafeBytes(of: elementID) { token.replaceSubrange(12..<20, with: $0) }
            guard let el = _AXUIElementCreateWithRemoteToken(token as CFData)?.takeRetainedValue() else { return nil }
            AXUIElementSetMessagingTimeout(el, 0.2)
            var subrole: CFTypeRef?
            let err = AXUIElementCopyAttributeValue(el, kAXSubroleAttribute as CFString, &subrole)
            if err == .cannotComplete { return nil }
            if err != .invalidUIElement { lastLive = elementID }
            guard (subrole as? String) == kAXStandardWindowSubrole, let id = windowID(el) else { continue }
            titles[id] = axCopy(el, kAXTitleAttribute) as? String ?? ""
        }
        return titles
    }

    func hasWindow(pid: Int32, in frame: CGRect) -> Bool {
        cgWindows().contains { info in
            guard (info[kCGWindowOwnerPID as String] as? pid_t) == pid,
                  (info[kCGWindowLayer as String] as? Int) == 0,
                  let b = bounds(info)
            else { return false }
            return centre(of: b, isIn: frame)
        }
    }

    // MARK: Launching

    private func run(_ path: String, _ args: [String]) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        do { try p.run() } catch { log.error("\(path) failed: \(error.localizedDescription)") }
    }

    func spawn(_ entry: AppEntry) -> Bool {
        if let launch = entry.launch {
            run("/bin/sh", ["-c", launch])
            return true
        }
        if let dir = entry.profileDir {
            run("/usr/bin/open", ["-na", entry.app, "--args", "--profile-directory=\(dir)", "--new-window"])
            return true
        }
        return false
    }

    func openInProfile(_ entry: AppEntry, url: String) {
        guard let dir = entry.profileDir else { return }
        run("/usr/bin/open", ["-na", entry.app, "--args", "--profile-directory=\(dir)", url])
    }

    // On a running app with no windows, `open` sends a reopen, which makes most
    // apps open one.
    func open(_ app: String) {
        let byID = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app) != nil
        run("/usr/bin/open", [byID ? "-b" : "-a", app])
    }

    func openNewWindow(pid: Int32) {
        let paths = [["File", "New Window"], ["File", "New window"], ["Shell", "New Window"], ["Window", "New Window"]]
        for path in paths where pressMenuItem(pid: pid, path: path) { return }
        axSet(axApp(pid), kAXFrontmostAttribute, kCFBooleanTrue)
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: nil, virtualKey: 45, keyDown: down) // n
            e?.flags = .maskCommand
            e?.postToPid(pid)
        }
    }

    private func pressMenuItem(pid: pid_t, path: [String]) -> Bool {
        guard var node = axElement(axCopy(axApp(pid), kAXMenuBarAttribute)) else { return false }
        for (i, title) in path.enumerated() {
            let children = axElements(axCopy(node, kAXChildrenAttribute))
            guard let item = children.first(where: { (axCopy($0, kAXTitleAttribute) as? String) == title }) else {
                return false
            }
            if i == path.count - 1 {
                if (axCopy(item, kAXEnabledAttribute) as? Bool) == false { return false }
                return AXUIElementPerformAction(item, kAXPressAction as CFString) == .success
            }
            guard let menu = axElements(axCopy(item, kAXChildrenAttribute)).first else { return false }
            node = menu
        }
        return false
    }

    // MARK: Window events

    func observe(apps: Set<String>) {
        watchedApps = apps
        for app in NSWorkspace.shared.runningApplications where isWatched(app) {
            attach(app.processIdentifier)
        }
    }

    private func isWatched(_ app: NSRunningApplication) -> Bool {
        watchedApps.contains { $0 == app.localizedName || $0 == app.bundleIdentifier }
    }

    // A just-launched app may not answer AX yet, so attaching retries briefly.
    private func launched(_ app: NSRunningApplication) {
        let proc = process(app)
        onEvent?(.appLaunched(proc))
        guard isWatched(app) else { return }
        Task { @MainActor [weak self] in
            for delay in [0.0, 0.3, 1.0, 2.0] {
                try? await Task.sleep(for: .seconds(delay))
                guard let self, !app.isTerminated else { return }
                if self.attach(proc.pid) {
                    // A window may have appeared before the observer did.
                    self.onEvent?(.windowsChanged(proc))
                    return
                }
            }
        }
    }

    private func terminated(_ pid: pid_t) {
        onEvent?(.appQuit(pid))
        for obs in [observers.removeValue(forKey: pid), resizeObservers.removeValue(forKey: pid)].compactMap({ $0 }) {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(obs), .defaultMode)
        }
        elements = elements.filter { $0.key.pid != pid }
    }

    private var refcon: UnsafeMutableRawPointer { Unmanaged.passUnretained(self).toOpaque() }

    private func makeObserver(_ pid: pid_t) -> AXObserver? {
        var created: AXObserver?
        let status = AXObserverCreate(pid, { _, element, notification, refcon in
            guard let refcon else { return }
            let platform = Unmanaged<MacPlatform>.fromOpaque(refcon).takeUnretainedValue()
            let name = notification as String
            MainActor.assumeIsolated { platform.axEvent(element, name) }
        }, &created)
        guard status == .success, let obs = created else { return nil }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(obs), .defaultMode)
        return obs
    }

    @discardableResult
    private func attach(_ pid: pid_t) -> Bool {
        if observers[pid] != nil { return true }
        guard let obs = resizeObservers[pid] ?? makeObserver(pid) else { return false }
        resizeObservers[pid] = obs
        let app = axApp(pid)
        let added = AXObserverAddNotification(obs, app, kAXWindowCreatedNotification as CFString, refcon)
        guard added == .success || added == .notificationAlreadyRegistered else { return false }
        AXObserverAddNotification(obs, app, kAXTitleChangedNotification as CFString, refcon)
        resizeObservers[pid] = nil
        observers[pid] = obs
        return true
    }

    func watchResize(_ ref: WinID) {
        guard let el = elements[ref] else { return }
        let obs = observers[ref.pid] ?? resizeObservers[ref.pid] ?? makeObserver(ref.pid)
        guard let obs else { return }
        if observers[ref.pid] == nil { resizeObservers[ref.pid] = obs }
        AXObserverAddNotification(obs, el, kAXWindowResizedNotification as CFString, refcon)
    }

    private func axEvent(_ element: AXUIElement, _ notification: String) {
        var pid: pid_t = 0
        AXUIElementGetPid(element, &pid)
        guard let app = NSRunningApplication(processIdentifier: pid) else { return }
        switch notification {
        case kAXWindowCreatedNotification:
            // Titles often arrive after the window (Helium), and some apps only
            // post title changes on the window itself.
            if let obs = observers[pid] {
                AXObserverAddNotification(obs, element, kAXTitleChangedNotification as CFString, refcon)
            }
            onEvent?(.windowsChanged(process(app)))
        case kAXTitleChangedNotification:
            onEvent?(.windowsChanged(process(app)))
        case kAXWindowResizedNotification:
            if let id = windowID(element) { onEvent?(.windowResized(WinID(pid: pid, id: id))) }
        default:
            break
        }
    }

    // MARK: Storage and alerts

    func savedProfile(_ key: String) -> String? { UserDefaults.standard.string(forKey: key) }
    func saveProfile(_ name: String, _ key: String) { UserDefaults.standard.set(name, forKey: key) }
    func showAlert(_ notice: Notice) { Toasts.show(notice) }

    func watchInput(keys: Bool, drags: Bool) { keys ? keyTap.start(drags: drags) : keyTap.stop() }
    var heldModifiers: Set<Modifier> { KeyTap.held }
    var onPrompt: (() -> Void)?
    func showPrompt() { onPrompt?() }
    func showDive(hole: CGRect?) { DiveWindows.show(hole: hole) }
    func hideDive() { DiveWindows.hide() }
    func glitch(_ rect: CGRect) { Glitch.flash(rect) }
    func flashBorder(_ rect: CGRect, color: RGB) {
        TagBorder.flash(rect, color: NSColor(srgbRed: color.r, green: color.g, blue: color.b, alpha: 1))
    }
    func icePulse(_ rects: [CGRect], armed: Bool) { IcePulse.flash(rects, armed: armed) }
    // The HUD bars' frames while they keep windows off them.
    private var hudReserved: [CGRect] = []
    private var hudRelease: DispatchWorkItem?

    func showHud(_ rows: HudRows, at placement: HudPlacement, screens: [CGRect]) {
        hudRelease?.cancel()
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        // Clear of the menu bar and Dock; the bars' own space isn't taken off yet.
        let areas = screens.compactMap { screen -> CGRect? in
            let ns = NSScreen.screens.first { s in
                CGRect(x: s.frame.minX, y: primaryHeight - s.frame.maxY, width: s.frame.width, height: s.frame.height) == screen
            } ?? (screens.count == 1 ? NSScreen.screens.first : nil)
            guard let ns else { return nil }
            return CGRect(x: ns.visibleFrame.minX, y: primaryHeight - ns.visibleFrame.maxY,
                          width: ns.visibleFrame.width, height: ns.visibleFrame.height)
        }
        // No screen to draw on, as mid-reconfiguration: nothing left up on a stale frame.
        guard let first = areas.first else {
            HudPopup.close()
            HudWindow.hide()
            return reserveHud([])
        }
        switch placement {
        case let .corner(corner):
            HudWindow.showPanel(rows.left + rows.middle + rows.right, corner: corner, in: first)
            reserveHud([])
        case let .bar(top, reserve, _):
            let h = HudWindow.barHeight
            let rects = areas.map { CGRect(x: $0.minX, y: top ? $0.minY : $0.maxY - h, width: $0.width, height: h) }
            HudWindow.showBars(rows, in: rects, placement: placement, top: top, passThrough: !reserve)
            reserveHud(reserve ? rects : [])
        }
    }

    // Briefly late, so a config reload's hide and show don't refit every window twice.
    // MARK: Volume

    private var audioDevice: AudioDeviceID?
    private var audioWatched = false

    private static func address(_ selector: AudioObjectPropertySelector, output: Bool = true) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: output ? kAudioDevicePropertyScopeOutput : kAudioObjectPropertyScopeGlobal,
                                   mElement: kAudioObjectPropertyElementMain)
    }

    private func outputDevice() -> AudioDeviceID? {
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var addr = Self.address(kAudioHardwarePropertyDefaultOutputDevice, output: false)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &id) == noErr,
              id != 0 else { return nil }
        return id
    }

    // Listeners on the default output, moved when the default changes (headphones
    // plugged in), so keyboard volume keys show on the bar too.
    private func watchAudio() {
        guard !audioWatched else { return }
        audioWatched = true
        var addr = Self.address(kAudioHardwarePropertyDefaultOutputDevice, output: false)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &addr, .main) { [weak self] _, _ in
            MainActor.assumeIsolated {
                self?.attachAudio()
                self?.onEvent?(.volumeChanged)
            }
        }
        attachAudio()
    }

    private let audioListener: AudioObjectPropertyListenerBlock = { _, _ in
        DispatchQueue.main.async { MainActor.assumeIsolated { MacPlatform.audioChanged?() } }
    }
    private static var audioChanged: (() -> Void)?

    private func attachAudio() {
        if let old = audioDevice {
            for sel in [kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyMute, kAudioDevicePropertyDataSource] {
                var addr = Self.address(sel)
                AudioObjectRemovePropertyListenerBlock(old, &addr, nil, audioListener)
            }
        }
        audioDevice = outputDevice()
        Self.audioChanged = { [weak self] in self?.onEvent?(.volumeChanged) }
        guard let id = audioDevice else { return }
        for sel in [kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyMute, kAudioDevicePropertyDataSource] {
            var addr = Self.address(sel)
            AudioObjectAddPropertyListenerBlock(id, &addr, nil, audioListener)
        }
    }

    var volume: (level: Double, muted: Bool)? {
        watchAudio()
        guard let id = audioDevice else { return nil }
        var level = Float32(0)
        var size = UInt32(MemoryLayout<Float32>.size)
        var addr = Self.address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume)
        // A volume it can't change (HDMI, some USB) shows as a dash, not a dead control.
        var settable: DarwinBoolean = false
        guard AudioObjectHasProperty(id, &addr), AudioObjectIsPropertySettable(id, &addr, &settable) == noErr, settable.boolValue,
              AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &level) == noErr
        else { return nil }
        return (Double(level), muted(id) ?? (level == 0 && unmuteLevel != nil))
    }

    // Nil when the device has no mute; then muting sets the volume to zero.
    private func muted(_ id: AudioDeviceID) -> Bool? {
        var value = UInt32(0)
        var size = UInt32(MemoryLayout<UInt32>.size)
        var addr = Self.address(kAudioDevicePropertyMute)
        var settable: DarwinBoolean = false
        guard AudioObjectHasProperty(id, &addr), AudioObjectIsPropertySettable(id, &addr, &settable) == noErr, settable.boolValue,
              AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &value) == noErr
        else { return nil }
        return value != 0
    }

    func setVolume(_ level: Double) {
        guard let id = audioDevice else { return }
        var value = Float32(level)
        var addr = Self.address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume)
        AudioObjectSetPropertyData(id, &addr, 0, nil, UInt32(MemoryLayout<Float32>.size), &value)
    }

    // Without a mute, the level before it is kept to come back to.
    private var unmuteLevel: Double?

    func setMuted(_ muted: Bool) {
        guard let id = audioDevice else { return }
        if self.muted(id) == nil {
            if muted {
                unmuteLevel = volume?.level
                setVolume(0)
            } else {
                setVolume(unmuteLevel ?? 0.5)
                unmuteLevel = nil
            }
            return
        }
        var value = UInt32(muted ? 1 : 0)
        var addr = Self.address(kAudioDevicePropertyMute)
        AudioObjectSetPropertyData(id, &addr, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value)
    }

    func toggleHudPopup(item: Int, title: String, command: String, timeout: Double) {
        HudPopup.toggle(item: item, title: title, command: command, timeout: timeout) { [weak self] c, t, done in
            self?.runShell(c, timeout: t, done)
        }
    }

    func toggleHudPopup(item: Int, title: String, lines: [String]) {
        HudPopup.toggle(item: item, title: title, lines: lines)
    }

    func updateHudPopup(item: Int, lines: [String]) { HudPopup.update(item: item, lines: lines) }

    func toggleMenu(_ menu: Menu, under item: Int?) {
        HudPopup.cover = { [weak self] in self?.artwork[$0] }
        HudPopup.toggle(item: item, menu: menu)
    }
    func toggleArc(_ arc: Arc) { ArcMenu.toggle(arc) }
    func updateMenu(_ menu: Menu) { HudPopup.update(menu: menu) }
    func dismissMenu(_ title: String) { if HudPopup.showing(title: title) { HudPopup.close() } }

    func pickerShowing(_ title: String) -> Bool { HudPopup.showing(title: title) }

    func subfolders(of folder: URL) -> [URL] {
        let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey],
                                                                 options: .skipsHiddenFiles)) ?? []
        // Resolved first: for a symlink, isDirectory describes the link, not the folder.
        return urls.filter { url in
            (try? url.resolvingSymlinksInPath().resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true && url.pathExtension != "app"
        }
    }

    func isFolder(_ url: URL) -> Bool {
        var dir: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &dir) && dir.boolValue
    }

    func isFile(_ url: URL) -> Bool {
        var dir: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &dir) && !dir.boolValue
    }

    func playlistTracks(in file: URL, _ done: @escaping @MainActor ([URL]) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            // A `.m3u` predates UTF-8 and is often Latin-1, which reads any bytes at all.
            let text = (try? String(contentsOf: file, encoding: .utf8)) ?? (try? String(contentsOf: file, encoding: .isoLatin1)) ?? ""
            let base = file.deletingLastPathComponent()
            let files = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty && !$0.hasPrefix("#") }
                .compactMap { entry -> URL? in
                    if entry.hasPrefix("file://") { return URL(string: entry).flatMap { $0.isFileURL ? $0 : nil } }
                    if entry.hasPrefix("/") { return URL(fileURLWithPath: entry) }
                    // Relative entries, such as earworm's `../Folder/01 - Song.m4a`, are from the playlist's folder.
                    return base.appendingPathComponent(entry).standardizedFileURL
                }
                .filter { Self.audioTypes.contains($0.pathExtension.lowercased()) && FileManager.default.fileExists(atPath: $0.path) }
            DispatchQueue.main.async { MainActor.assumeIsolated { done(files) } }
        }
    }

    private nonisolated static let audioTypes: Set<String> = ["mp3", "m4a", "aac", "wav", "aif", "aiff", "flac", "caf"]

    func audioFiles(in folder: URL, _ done: @escaping @MainActor ([URL]) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let walk = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil,
                                                      options: [.skipsHiddenFiles, .skipsPackageDescendants])
            let files = (walk?.allObjects as? [URL] ?? []).filter { Self.audioTypes.contains($0.pathExtension.lowercased()) }
            DispatchQueue.main.async { MainActor.assumeIsolated { done(files) } }
        }
    }

    private lazy var player = AudioPlayer { [weak self] in self?.onEvent?(.audioEnded) }

    func playAudio(_ url: URL) -> Bool {
        LevelsView.level = { [weak player] in player?.level }
        return player.play(url)
    }
    func pauseAudio() { player.pause() }
    func resumeAudio() { player.resume() }
    func stopAudio() { player.stop() }
    var audioPosition: Double? { player.position }
    var audioDuration: Double? { player.duration }

    private lazy var nowPlaying = NowPlaying { [weak self] in self?.onEvent?(.mediaKey($0)) }

    // No API for this: the setting sharingd reads, then a restart of sharingd so it
    // takes effect.
    private static let sharing = "com.apple.sharingd" as CFString
    private static let discoverable = "DiscoverableMode" as CFString
    // The bar asks every second; a read goes to cfprefsd, so a change made in
    // Control Center shows within this many seconds.
    private static let airDropFresh = 5.0
    private var airDropRead: (mode: AirDropMode, at: Date)?

    private lazy var bluetooth = Bluetooth(
        onChange: { [weak self] in self?.onEvent?(.bluetoothChanged) },
        onConnectEnded: { [weak self] in self?.onEvent?(.bluetoothConnectEnded(ok: $0)) })
    var bluetoothDevices: [BluetoothDevice]? { bluetooth.devices }
    var bluetoothDenied: Bool { bluetooth.denied }
    var calendarDenied: Bool { calendar.denied }

    private var quittable: [NSRunningApplication] {
        NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && $0.processIdentifier != ProcessInfo.processInfo.processIdentifier
                && $0.bundleIdentifier != "com.apple.finder" && !$0.isTerminated
        }
    }
    var quittableApps: [String] { quittable.map { $0.localizedName ?? $0.bundleIdentifier ?? "?" } }
    func quitApps() { quittable.forEach { $0.terminate() } }

    // Through System Events, which macOS asks about once under Automation.
    // Off main: the call waits on that prompt, and the keys and HUD mustn't.
    func powerOff(_ off: PowerOff) {
        let command = off == .restart ? "restart" : "shut down"
        DispatchQueue.global(qos: .userInitiated).async {
            var error: NSDictionary?
            NSAppleScript(source: "tell application \"System Events\" to \(command)")?.executeAndReturnError(&error)
            guard let error else { return }
            let message = "\(error[NSAppleScript.errorMessage] ?? error)"
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    HudWindow.unsweep()
                    Toasts.show(Notice("Couldn't \(command)",
                                       "Allow Kurodeck to control System Events in System Settings > Privacy & Security > Automation.",
                                       code: message))
                }
            }
        }
    }

    func openConfig() { NSWorkspace.shared.open(ConfigFile.url) }

    // Read again only when macOS says a power source changed, or after a
    // minute in case a notice was missed; the bar asks every second.
    var battery: Battery? {
        if let cached = BatteryWatch.cached, Date().timeIntervalSince(cached.at) < 60 { return cached.value }
        BatteryWatch.start()
        let value = readBattery()
        BatteryWatch.cached = (value, Date())
        return value
    }

    private func readBattery() -> Battery? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef]
        else { return nil }
        for source in list {
            guard let d = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  (d[kIOPSTypeKey] as? String) == kIOPSInternalBatteryType,
                  let now = d[kIOPSCurrentCapacityKey] as? Int, let max = d[kIOPSMaxCapacityKey] as? Int, max > 0
            else { continue }
            return Battery(percent: Int((Double(now) / Double(max) * 100).rounded()),
                           charging: d[kIOPSIsChargingKey] as? Bool ?? false,
                           pluggedIn: (d[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue)
        }
        return nil
    }
    func showPowerLog(_ lines: [BootLine]?, title: String) { HudWindow.powerLog(lines, title: title) }
    func sweepOut(_ done: @escaping @MainActor () -> Void) { HudWindow.sweepOut(done) }
    var audioOutputs: [AudioOutput] { AudioOutputs.list }
    var headphones: Headphones? { AudioOutputs.headphones }
    func setAudioOutput(_ id: UInt32) { AudioOutputs.setDefault(id) }

    // The lock the menu bar's Lock Screen uses, from a private framework;
    // without it, the display sleeps, which locks when a password is required.
    func lock() {
        if let login = dlopen("/System/Library/PrivateFrameworks/login.framework/Versions/Current/login", RTLD_LAZY),
           let lock = dlsym(login, "SACLockScreenImmediate") {
            typealias Lock = @convention(c) () -> Int32
            _ = unsafeBitCast(lock, to: Lock.self)()
            return
        }
        try? Process.run(URL(fileURLWithPath: "/usr/bin/pmset"), arguments: ["displaysleepnow"])
    }

    func sleepNow() {
        try? Process.run(URL(fileURLWithPath: "/usr/bin/pmset"), arguments: ["sleepnow"])
    }

    private let mic = Mic()
    var micMuted: Bool? { mic.muted }
    var micName: String? { mic.name }
    var micInUse: Bool { mic.inUse }
    func setMicMuted(_ muted: Bool) { mic.set(muted: muted) }

    private var awakeAssertion: IOPMAssertionID?
    private(set) var awakeSince: Date?

    // Like `caffeinate -d`: neither the display nor the Mac idles to sleep.
    func setAwake(_ on: Bool) {
        if let awakeAssertion { IOPMAssertionRelease(awakeAssertion) }
        awakeAssertion = nil
        awakeSince = nil
        guard on else { return }
        var id = IOPMAssertionID(0)
        guard IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
                                          IOPMAssertionLevel(kIOPMAssertionLevelOn), "Kurodeck keep awake" as CFString, &id) == kIOReturnSuccess
        else { return }
        awakeAssertion = id
        awakeSince = Date()
    }

    private lazy var wifiReader = WiFi()
    var wifi: WiFiState? { wifiReader.state }
    var wifiSignal: Double? { wifiReader.signal }
    var wifiDenied: Bool { wifiReader.denied }
    func scanWiFi(_ done: @escaping @MainActor ([WiFiNetwork]?) -> Void) { wifiReader.scan(done) }
    func joinWiFi(_ name: String, _ done: @escaping @MainActor (Bool) -> Void) { wifiReader.join(name, done) }
    func setWiFiPower(_ on: Bool) -> Bool { wifiReader.setPower(on) }

    func setBluetooth(_ address: String, connected: Bool) { bluetooth.set(address, connected: connected) }

    var airDropMode: AirDropMode {
        if let r = airDropRead, Date().timeIntervalSince(r.at) < Self.airDropFresh { return r.mode }
        CFPreferencesAppSynchronize(Self.sharing)
        let mode = AirDropMode(setting: CFPreferencesCopyAppValue(Self.discoverable, Self.sharing) as? String)
        airDropRead = (mode, Date())
        return mode
    }

    func setAirDropMode(_ mode: AirDropMode) {
        CFPreferencesSetAppValue(Self.discoverable, mode.setting as CFString, Self.sharing)
        CFPreferencesAppSynchronize(Self.sharing)
        airDropRead = (mode, Date())
        run("/usr/bin/killall", ["sharingd"])
    }

    // By file, from `audioTags`; one album's worth is small.
    private var artwork: [URL: NSImage] = [:]

    func showNowPlaying(_ state: NowPlayingState?) {
        nowPlaying.show(state, elapsed: player.position, duration: player.duration, artwork: state?.track.flatMap { artwork[$0] })
    }

    func audioTags(_ url: URL, _ done: @escaping @MainActor (AudioTags) -> Void) {
        Task { @MainActor [weak self] in
            let (tags, image) = await readAudioTags(url)
            if let image { self?.artwork[url] = image }
            done(tags)
        }
    }

    func installedApps() -> [(name: String, url: URL)] {
        let home = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications").path
        let folders = ["/Applications", "/Applications/Utilities", home, "/System/Applications", "/System/Applications/Utilities"]
        var seen: Set<String> = []
        var apps: [(name: String, url: URL)] = []
        for folder in folders {
            let urls = (try? FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: folder, isDirectory: true),
                                                                     includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
            // The first folder's copy wins, so an installed app shadows a system one of the same name.
            for url in urls where url.pathExtension == "app" {
                let name = url.deletingPathExtension().lastPathComponent
                if seen.insert(name).inserted { apps.append((name, url)) }
            }
        }
        return apps.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func followMenuBar(_ on: Bool) { MenuBar.follows = on }

    func agentScan(_ on: Bool) { HudWindow.agentScan(on) }
    func agentPulse() { HudWindow.agentPulse() }

    func showEdges(_ edges: Edges) { EdgeLight.show(edges) }

    func hideHud() {
        HudPopup.close()
        HudWindow.hide()
        hudRelease?.cancel()
        let release = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.reserveHud([]) } }
        hudRelease = release
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: release)
    }

    var hudSpace: [CGRect] { hudReserved }

    private func reserveHud(_ rects: [CGRect]) {
        guard rects != hudReserved else { return }
        let old = hudReserved
        hudReserved = rects
        // Not from inside the engine's own call.
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated { self?.onEvent?(.hudSpaceChanged(from: old, to: rects)) }
        }
    }

    func onScreenWindows(meeting rect: CGRect) -> [(ref: WinID, frame: CGRect)] {
        let me = ProcessInfo.processInfo.processIdentifier
        let list = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]) ?? []
        return list.compactMap { info in
            guard let pid = info[kCGWindowOwnerPID as String] as? pid_t, pid != me,
                  (info[kCGWindowLayer as String] as? Int) == 0,
                  let number = info[kCGWindowNumber as String] as? CGWindowID,
                  let b = bounds(info), b.width >= 100, b.height >= 100, b.intersects(rect)
            else { return nil }
            return (WinID(pid: pid, id: number), b)
        }
    }
    var leftMouseDown: Bool { NSEvent.pressedMouseButtons & 1 != 0 }
    var wallClock: Date { Date() }
    var systemUptime: Double { ProcessInfo.processInfo.systemUptime }

    func onScreenFrames(_ refs: Set<WinID>) -> [WinID: CGRect] {
        guard !refs.isEmpty else { return [:] }
        let list = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]) ?? []
        var out: [WinID: CGRect] = [:]
        for info in list {
            guard let pid = info[kCGWindowOwnerPID as String] as? pid_t,
                  let number = info[kCGWindowNumber as String] as? CGWindowID,
                  case let ref = WinID(pid: pid, id: number), refs.contains(ref),
                  let b = bounds(info)
            else { continue }
            out[ref] = b
        }
        return out
    }

    // Answers within `timeout` whatever the command does: a background child can hold
    // the pipe open after `sh` exits, so the reply never waits on the pipe closing.
    func runShell(_ command: String, timeout: Double, _ done: @escaping @MainActor (String) -> Void) {
        let run = ShellRun(done)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", command]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        pipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil } else { run.append(data) }
        }
        // Output written just before exit can land a moment after it.
        p.terminationHandler = { p in
            let status = p.terminationStatus
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.1) { run.finish(status: status) }
        }
        do { try p.run() } catch { return run.finish(status: -1) }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
            if p.isRunning { p.terminate() }
            pipe.fileHandleForReading.readabilityHandler = nil
            run.finish(timedOut: true)
        }
    }
    func showOverlay(_ elements: [OverlayElement]) { OverlayWindows.show(elements) }
    func hideOverlay() { OverlayWindows.hide() }

    // A short timeout per app: one hung app mustn't stall the prompt for long.
    // Handles aren't kept, or every find would add every window to `elements`.
    func allWindows() -> [(app: String, window: WindowInfo)] {
        let me = ProcessInfo.processInfo.processIdentifier
        let stack = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]) ?? []
        var depth: [CGWindowID: Int] = [:]
        for (i, info) in stack.enumerated() {
            if let n = info[kCGWindowNumber as String] as? CGWindowID { depth[n] = i }
        }
        var out: [(app: String, window: WindowInfo)] = []
        for app in NSWorkspace.shared.runningApplications
        where app.activationPolicy == .regular && !app.isTerminated && app.processIdentifier != me {
            let el = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(el, 0.1)
            for w in axElements(axCopy(el, kAXWindowsAttribute)) {
                guard let info = info(w, app.processIdentifier, remember: false), info.isStandard else { continue }
                out.append((app.localizedName ?? "?", info))
            }
        }
        // Minimized windows aren't on screen, so they go last.
        return out.sorted { (depth[$0.window.ref.id] ?? .max) < (depth[$1.window.ref.id] ?? .max) }
    }

    func storedSplits() -> [String: Double] { UserDefaults.standard.dictionary(forKey: "splits") as? [String: Double] ?? [:] }
    func storeSplits(_ splits: [String: Double]) { UserDefaults.standard.set(splits, forKey: "splits") }

    func readConfig() -> String? { try? String(contentsOf: ConfigFile.url, encoding: .utf8) }
    // In place, not by rename, so the file keeps its permissions and any link
    // to it. The old text goes to config.json.bak first, in case the write fails.
    func writeConfig(_ text: String) throws {
        if let old = readConfig() {
            try old.write(to: ConfigFile.url.appendingPathExtension("bak"), atomically: true, encoding: .utf8)
        }
        let handle = try FileHandle(forWritingTo: ConfigFile.url)
        defer { try? handle.close() }
        try handle.truncate(atOffset: 0)
        try handle.write(contentsOf: Data(text.utf8))
    }

    private let calendar = Meetings()
    func meetings() -> MeetingFeed { calendar.feed }
    func open(url: URL) { NSWorkspace.shared.open(url) }
    func toggleKeySheet(_ groups: [KeyGroup]) { KeySheet.toggle(groups) }
}

// One `runShell` call's output, collected off the main thread and answered once.
private final class ShellRun: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()
    private var done: (@MainActor (String) -> Void)?

    init(_ done: @escaping @MainActor (String) -> Void) { self.done = done }

    func append(_ chunk: Data) {
        lock.withLock { data.append(chunk) }
    }

    func finish(status: Int32 = 0, timedOut: Bool = false) {
        let (reply, text): ((@MainActor (String) -> Void)?, String) = lock.withLock {
            defer { done = nil }
            return (done, String(decoding: data, as: UTF8.self))
        }
        guard let reply else { return }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let output = !trimmed.isEmpty ? trimmed : timedOut ? "TIMEOUT" : status != 0 ? "ERR \(status)" : ""
        DispatchQueue.main.async { MainActor.assumeIsolated { reply(output) } }
    }
}

@MainActor
private enum BatteryWatch {
    static var cached: (value: Battery?, at: Date)?
    private static var source: CFRunLoopSource?

    static func start() {
        guard source == nil else { return }
        source = IOPSNotificationCreateRunLoopSource({ _ in
            MainActor.assumeIsolated { BatteryWatch.cached = nil }
        }, nil)?.takeRetainedValue()
        if let source { CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode) }
    }
}
