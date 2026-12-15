import AppKit
import KurodeckCore

// Any word goes to the CLI, so a typo errors instead of starting a second app.
// The app's own flags, and anything Launch Services passes, start with "-".
if let first = CommandLine.arguments.dropFirst().first, !first.hasPrefix("-") {
    exit(CLI.run(Array(CommandLine.arguments.dropFirst())))
}

#if DEBUG
// `swift run` has no app bundle, so the snapshots load the fonts from the repo.
if CommandLine.arguments.contains(where: { $0.hasPrefix("--snapshot-") }) {
    let fonts = (try? FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: "Resources/Fonts"),
                                                              includingPropertiesForKeys: nil)) ?? []
    CTFontManagerRegisterFontURLs(fonts.filter { $0.pathExtension == "otf" } as CFArray, .process, true, nil)
}

// Renders sample overlays to PNGs, for checking the drawing without a live screen.
if let i = CommandLine.arguments.firstIndex(of: "--snapshot-overlay"), i + 1 < CommandLine.arguments.count {
    _ = NSApplication.shared
    let dir = URL(fileURLWithPath: CommandLine.arguments[i + 1])
    let size = CGSize(width: 1440, height: 900)
    let full = CGRect(origin: .zero, size: size)
    let left = CGRect(x: 0, y: 28, width: 720, height: 872)
    let right = CGRect(x: 720, y: 28, width: 720, height: 872)
    let samples: [String: [OverlayElement]] = [
        "switcher.png": [
            .scrim(full), .anchor(left, name: "Helium Dev"),
            .appList(right, rows: [
                .init(keys: ["⌃⌥", "1"], name: "Herdr", state: .showing),
                .init(keys: ["⌃⌥", "2"], name: "Zed", state: .ready),
                .init(keys: ["⌃⌥", "3"], name: "Obsidian", state: .notRunning),
            ], cycleKeys: ["⌃⌥", "←", "→"], maximizeKeys: ["⌃⌥", "F"], maximized: false),
            .profiles(full, chips: [
                .init(key: "H", name: "Offgrid", active: false), .init(key: "J", name: "Netrunner", active: true),
                .init(key: "K", name: "Cyberdeck", active: false), .init(key: "L", name: "Hardline", active: false),
            ], sharedModifiers: "⌃⌥⌘"),
        ],
        "slotmove.png": [
            .scrim(full), .slot(left, key: "1", name: "Left Half"), .slot(right, key: "2", name: "Right Half"),
            .focused(CGRect(x: 860, y: 120, width: 440, height: 290), app: "Finder"),
            .slotHint(full, modifiers: "⌃⌥⇧", app: "Finder"),
        ],
        "drag.png": [
            .scrim(full), .dropTarget(left, name: "Left Half"), .slot(right, key: "2", name: "Right Half"),
        ],
    ]
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    for (name, elements) in samples {
        if let png = OverlayWindows.snapshot(elements, size: size) { try? png.write(to: dir.appending(path: name)) }
    }
    exit(0)
}
#endif

#if DEBUG
if let i = CommandLine.arguments.firstIndex(of: "--snapshot-effects"), i + 1 < CommandLine.arguments.count {
    _ = NSApplication.shared
    let dir = URL(fileURLWithPath: CommandLine.arguments[i + 1])
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let size = CGSize(width: 1440, height: 900)
    try? DiveWindows.snapshot(size: size, hole: CGRect(x: 720, y: 30, width: 720, height: 870))?.write(to: dir.appending(path: "dive.png"))
    try? renderGlitch(size: CGSize(width: 720, height: 870))?.write(to: dir.appending(path: "glitch.png"))
    let ice = IcePulse.edges(size: CGSize(width: 720, height: 450), label: "ICE // RESTORED")
    ice.layer?.backgroundColor = NSColor(srgbRed: 0.12, green: 0.13, blue: 0.16, alpha: 1).cgColor
    try? snapshot(ice)?.write(to: dir.appending(path: "ice.png"))
    let hud = HudWindow.content([
        HudRow("PROFILE", "NETRUNNER", .accent), HudRow("APP", "HERDR"), HudRow("APPS", "[HERDR] ZED OBSIDIAN"),
        HudRow("ICE", "ARMED · 4", .alert), HudRow("TIME", "23:41:07"), HudRow("DATE", "TUE 01 DEC"),
        HudRow("BAT", "87%"), HudRow("", "WAKE UP, NEO", .muted),
    ])
    try? snapshot(hud)?.write(to: dir.appending(path: "hud.png"))
    let bar = HudWindow.barContent(
        left: [HudRow("PROFILE", "NETRUNNER", .accent, style: .pill),
               HudRow("APPS", "", style: .tabs(["HERDR", "ZED", "OBSIDIAN"], current: 0)),
               HudRow("ICE", "ARMED · 4", .alert, icon: "snowflake", style: .chip)],
        right: [HudRow("MTG", "DESIGN CRIT IN 4M", .alert, icon: "video.fill"), HudRow("WIFI", "", icon: "wifi"), HudRow("VOL", "MUTED", .alert, icon: "speaker.slash"),
                HudRow("BAT", "80%", icon: "battery.75percent"), HudRow("DATE", "TUE 01 DEC", icon: "calendar"),
                HudRow("TIME", "11:57:21", .bright, icon: "clock")],
        size: CGSize(width: 1440, height: HudWindow.barHeight), top: true)
    try? snapshot(bar)?.write(to: dir.appending(path: "bar.png"))
    let popup = HudPopup.content(title: "WIFI", lines: [
        "Status: connected", "IP: 192.168.10.52", "Router: 192.168.10.1", "PHY Mode: 802.11ac",
        "Channel: 36 (5GHz, 40MHz)", "Signal / Noise: -43 dBm / -96 dBm",
    ])
    try? snapshot(popup)?.write(to: dir.appending(path: "popup.png"))
    let agenda = HudPopup.content(title: "AGENDA", lines: [
        "# TODAY · TUE 01 DEC", "NOW: Design crit", "16:30: 1:1 with Sam",
        "# TOMORROW · WED 02 DEC", "ALL DAY: Release freeze", "09:30: Standup", "14:00: Planning",
    ])
    try? snapshot(agenda)?.write(to: dir.appending(path: "agenda.png"))
    let row = { (c: String, w: String) in KeyGroup.Row(chord: c, what: w) }
    let keys = KeySheet.content([
        KeyGroup(title: "Switcher", rows: [row("⌃⌥1", "Herdr"), row("⌃⌥2", "Zed"), row("⌃⌥3", "Obsidian"),
                                           row("⌃⌥← →", "Previous, next app"), row("⌃⌥F", "Fill the screen"),
                                           row("⌃⌥TAB", "Back to the last app")]),
        KeyGroup(title: "Tools", rows: [row("⌃⌥/", "Command prompt"), row("⌃⌥Z", "Undo, again to redo"),
                                        row("⌃⌥- =", "Move the split"), row("⌃⌥D", "Deep dive"), row("⌃⌥I", "ICE"),
                                        row("⌃⌥H", "HUD"), row("⌃⌥K", "This sheet")]),
        KeyGroup(title: "Profiles", rows: [row("⌃⌥⌘H", "Offgrid"), row("⌃⌥⌘J", "Netrunner ●"), row("⌃⌥⌘K", "Cyberdeck")]),
        KeyGroup(title: "Send to slot", rows: [row("⌃⌥⇧1", "Left Half"), row("⌃⌥⇧2", "Right Half"), row("⌃⌥⇧ drag", "Drop in a slot")]),
    ])
    try? snapshot(keys)?.write(to: dir.appending(path: "keys.png"))
    // The menu bar mark at 1x, 2x and 4x, on a light and a dark bar.
    let marks = NSView(frame: NSRect(x: 0, y: 0, width: 260, height: 160))
    for (row, (bar, ink)) in [(NSColor(white: 0.93, alpha: 1), NSColor.black), (NSColor(white: 0.12, alpha: 1), NSColor.white)].enumerated() {
        let strip = NSView(frame: NSRect(x: 0, y: CGFloat(1 - row) * 80, width: 260, height: 80))
        strip.wantsLayer = true
        strip.layer?.backgroundColor = bar.cgColor
        for (x, side) in [(10, 18), (44, 36), (100, 72)] {
            let v = NSImageView(frame: NSRect(x: CGFloat(x), y: CGFloat(40 - side / 2), width: CGFloat(side), height: CGFloat(side)))
            v.image = StatusIcon.mark(ink)
            v.imageScaling = .scaleProportionallyUpOrDown
            strip.addSubview(v)
        }
        marks.addSubview(strip)
    }
    try? snapshot(marks)?.write(to: dir.appending(path: "mark.png"))
    let prompt = Prompt()
    prompt.title = { "UPLINK  //  NETRUNNER" }
    prompt.complete = { text in ["apply cyberdeck", "apply hardline", "apply netrunner", "apply offgrid"].filter { $0.hasPrefix(text) } }
    try? prompt.snapshot(text: "apply ")?.write(to: dir.appending(path: "prompt.png"))
    try? prompt.snapshot(text: "switch slack", error: "no switcher app `slack`; there's herdr, zed, obsidian")?
        .write(to: dir.appending(path: "prompt-error.png"))
    exit(0)
}
#endif

// `Kurodeck --check` validates the config and prints where each slot lands,
// without touching any window.
if CommandLine.arguments.contains("--check") {
    _ = NSApplication.shared
    do {
        let config = try ConfigFile.load()
        let screens = MacPlatform().screens
        print("config ok: \(ConfigFile.url.path)")
        print("screens: \(screens.map(\.name).joined(separator: ", "))")
        for name in config.slots.keys.sorted() {
            let f = config.frame(ofSlot: name, screens: screens)
            print("  \(name): x=\(Int(f.minX)) y=\(Int(f.minY)) w=\(Int(f.width)) h=\(Int(f.height))")
        }
        print("keys:")
        for b in config.keyBindings { print("  \(KeyNames.glyphs(b.modifiers))\(KeyNames.label(b.key)): \(b.command.text)") }
        print("keyboard layout: \(KeyLayout.name)")
        if let font = config.font {
            print(Theme.installed(font) ? "font: \(font)" : "font: \(font) isn't installed; the HUD uses Nordwand Mono")
        }
        var clashes = 0
        for h in config.keyBindings {
            guard let code = KeyLayout.code(h.key), let mods = try? KeyNames.modifiers(h.modifiers) else { continue }
            let combo = KeyNames.glyphs(h.modifiers) + KeyNames.label(h.key)
            if code != KeyNames.code(h.key) { print("  \(combo) (\(h.purpose)) is key code \(code) on this layout") }
            if let system = SystemShortcuts.clash(code: code, modifiers: mods) {
                print("  \(combo) (\(h.purpose)) clashes with macOS: \(system)")
                clashes += 1
            }
        }
        print("\(config.keyBindings.count) hotkeys, \(clashes) clashing with macOS shortcuts")
        let saved = UserDefaults.standard.string(forKey: Engine.profileKey(screens.map(\.name)))
        print("profile at start: \(config.bestProfile(saved: saved, connected: screens.map(\.name)))")
        exit(0)
    } catch {
        FileHandle.standardError.write(Data("Kurodeck: \(error)\n".utf8))
        exit(1)
    }
}

let delegate = AppDelegate()
NSApplication.shared.delegate = delegate
NSApplication.shared.setActivationPolicy(.accessory)
NSApplication.shared.run()
