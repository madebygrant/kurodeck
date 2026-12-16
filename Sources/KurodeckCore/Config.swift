import CoreGraphics
import Foundation

public struct Insets: Codable, Sendable, Equatable {
    public var top: Double?
    public var left: Double?
    public var bottom: Double?
    public var right: Double?

    public init(top: Double? = nil, left: Double? = nil, bottom: Double? = nil, right: Double? = nil) {
        self.top = top
        self.left = left
        self.bottom = bottom
        self.right = right
    }
}

// Fractions (0..1) of a screen's usable area, top-left origin.
public struct Slot: Codable, Sendable {
    public var screen: String
    public var x: Double?
    public var y: Double?
    public var w: Double?
    public var h: Double?

    public init(screen: String, x: Double? = nil, y: Double? = nil, w: Double? = nil, h: Double? = nil) {
        self.screen = screen
        self.x = x
        self.y = y
        self.w = w
        self.h = h
    }
}

public struct AppEntry: Codable, Sendable, Equatable {
    // App name as macOS reports it, or a bundle id.
    public var app: String
    public var titleSuffix: String?
    public var profileDir: String?
    public var launch: String?
    // Tells two windows of one app apart: a chip on the switcher's tab, and a
    // border flashed in `color` on switching to it.
    public var tag: String?
    public var color: String?

    public init(app: String, titleSuffix: String? = nil, profileDir: String? = nil, launch: String? = nil,
                tag: String? = nil, color: String? = nil) {
        self.app = app
        self.titleSuffix = titleSuffix
        self.profileDir = profileDir
        self.launch = launch
        self.tag = tag
        self.color = color
    }

    // Built the same way by the switcher and the profile applier, so the
    // window registry lines up between them.
    public var key: String { app + "\0" + (titleSuffix ?? "") }
}

public struct SwitcherBlock: Sendable {
    public var anchor: String
    public var anchorSlot: String
    public var otherSlot: String
    public var fullSlot: String
    public var apps: [String]
    public var start: String?

    public var startIndex: Int {
        guard let start else { return 0 }
        return apps.firstIndex(of: start) ?? 0
    }
}

public struct Placement: Sendable {
    public var app: String
    public var slot: String
    public var useSwitcherWindow: Bool?
}

public struct Profile: Sendable {
    public var screens: [String]?
    public var switcher: SwitcherBlock
    public var slots: [String]?
    public var place: [Placement]?
    // Slot to region name; the overlay and prompt show `left`, not
    // `netrunner.left`. Top-level slots have no entry.
    public var labels: [String: String] = [:]
    // As written, for `save` to copy.
    var spec: ProfileSpec

    // Slot-move key order: `slots` if given, else the slots `place` uses in
    // order of first appearance, which is how someone reads the profile.
    public var slotOrder: [String] {
        if let slots, !slots.isEmpty { return slots }
        var seen: Set<String> = []
        return (place ?? []).map(\.slot).filter { seen.insert($0).inserted }
    }
}

// An optional feature: off without its block, and `enabled: false` turns it
// off without deleting it.
public protocol FeatureBlock {
    var enabled: Bool? { get }
}

public struct Feature: Sendable, FeatureBlock {
    public var enabled: Bool?
}

public struct SlotMoveBlock: Sendable, FeatureBlock {
    public var enabled: Bool?
    // Dragging a window with the move keys' modifiers held drops it in a slot.
    public var drag: Bool?
}

// Each new window of an app the profiles don't place goes straight to a slot.
public struct Rule: Codable, Sendable {
    public var app: String
    public var titleSuffix: String?
    public var slot: String
}

public struct PeekBlock: Sendable, FeatureBlock {
    public var enabled: Bool?
    // Seconds a switcher number must be held to count as a peek; a quicker
    // tap switches as usual.
    public var after: Double?
}

public struct EdgesBlock: Codable, Sendable, Equatable {
    // A red line on top while an app records from the mic, unmuted.
    public var onAir: Bool?
    // With a meeting item, the frame breathes green from a minute before a meeting to two after it starts.
    public var meeting: Bool?
    // The built-in's bottom edge as the charge, off the adapter at 20% and under.
    public var battery: Bool?
}

public struct HudBlock: Codable, Sendable, FeatureBlock {
    public var enabled: Bool?
    // top or bottom (the default) for a bar across the screen, or a corner
    // (topLeft, topRight, bottomLeft, bottomRight) for a panel.
    public var position: String?
    // A `screens` ref, "all" for a bar on every screen, or "span" for one bar's
    // ends on the outer screens; unset is the first screen.
    public var screen: String?
    // A bar's left and right ends; a panel lists `right` after `items`.
    public var items: [HudItem]?
    public var right: [HudItem]?
    // With "span", the right end of the leftmost screen's bar, where it meets the next.
    public var middle: [HudItem]?
    // A bar keeps windows off it; false lets them under.
    public var reserve: Bool?
    // A top bar moves down while a hiding menu bar shows, and back after.
    public var followMenuBar: Bool?
    // Starts hidden until its key or `kurodeck hud`.
    public var hidden: Bool?
    // A bar's edge scans while an agent runs and pulses red when one starts
    // waiting; false keeps it still.
    public var agentMotion: Bool?
    // On a bar, items at their normal reading draw as shapes, not words.
    public var quiet: Bool?
    // With "span", the bar on screens without the focused window dims; false keeps it lit.
    public var dimUnfocused: Bool?
    // Light along the screens' edges, each on unless false.
    public var edges: EdgesBlock?

    public static let positions = ["top", "bottom", "topLeft", "topRight", "bottomLeft", "bottomRight"]
    public static let allScreens = "all"
    public static let spanScreens = "span"
    public static let defaultItems: [HudItem] = ["profile", "app", "ice"].map { HudItem(item: $0) }
    public static let defaultRight: [HudItem] = ["date", "time"].map { HudItem(item: $0) }

    // Each module entry becomes its items, in its place, each knowing its module.
    mutating func listModules() throws {
        var id = 0
        func flat(_ list: [HudItem]?, _ name: String) throws -> [HudItem]? {
            try list.map { entries in
                try entries.enumerated().flatMap { i, entry -> [HudItem] in
                    let at = "hud.\(name)[\(i)]"
                    // `items` makes a module; its name is optional.
                    guard entry.module != nil || entry.items != nil else {
                        if entry.fold != nil {
                            throw ConfigError("\(at): fold belongs to a module, e.g. { \"module\": \"LINK\", \"items\": [\"wifi\"] }")
                        }
                        return [entry]
                    }
                    let kinds = [entry.item, entry.text, entry.shell, entry.push].compactMap { $0 }.count
                    let name = (entry.module ?? "").trimmingCharacters(in: .whitespaces)
                    guard kinds == 0, let inner = entry.items, !inner.isEmpty else {
                        throw ConfigError("\(at) is a module: give it its items, as { \"module\": \"LINK\", \"items\": [\"wifi\"] }; the name is optional")
                    }
                    if inner.contains(where: { $0.module != nil }) { throw ConfigError("\(at): a module can't hold another module") }
                    // Stood on end, a longer name won't fit the bar's height.
                    if name.count > 5 { throw ConfigError("\(at).module '\(name)' is too long; up to 5 letters, as it stands on end") }
                    id += 1
                    let group = HudGroup(name: name.uppercased(), fold: entry.fold == true, id: id)
                    return inner.enumerated().map { j, child in
                        var item = child
                        item.group = group
                        item.source = "\(at).items[\(j)]"
                        return item
                    }
                }
            }
        }
        items = try flat(items, "items")
        middle = try flat(middle, "middle")
        right = try flat(right, "right")
    }

    public var placement: HudPlacement {
        let p = position ?? "bottom"
        if let corner = HudCorner(rawValue: p) { return .corner(corner) }
        return .bar(top: p == "top", reserve: reserve != false, split: screen == Self.spanScreens)
    }
}

// One HUD line: a built-in (`"time"`, or `{ "item": "time", "format": "HH:mm" }`),
// fixed `text`, a `shell` command whose first line of output shows, or a
// `push` name whose value `kurodeck set` sends in.
// The module an item was listed in: one framed group on the bar.
public struct HudGroup: Codable, Sendable, Equatable {
    public let name: String
    // Folds to its tag while every item in it rests.
    public let fold: Bool
    // Which listing, so two modules of one name stay two.
    public let id: Int
}

public struct HudItem: Codable, Sendable, Equatable {
    public var item: String?
    public var label: String?
    // A date format (Unicode TR35) for time and date.
    public var format: String?
    public var text: String?
    public var shell: String?
    public var push: String?
    // For `badge`: the app whose Dock badge shows. For `agents`: the app to
    // bring forward when an agent runs under a detached server (Herdr, tmux).
    public var app: String?
    // Seconds between shell runs, 10 unless set; between badge reads, 5.
    public var every: Double?
    // plain (the default), bright, accent, alert or muted.
    public var tone: String?
    // An SF Symbol the bar shows in place of the label, e.g. "wifi".
    public var icon: String?
    // On the bar: a command to run on click, one to run per scroll step (with
    // $DELTA 1 for up, -1 for down), and one whose output a click shows in a dropdown.
    public var click: String?
    public var scroll: String?
    public var popup: String?
    // For `meeting`: minutes before the start that it turns red; 5 unless set.
    public var alertBefore: Double?
    // For `battery`: the percentage at and under which it turns red off the
    // adapter; 20 unless set.
    public var alertBelow: Int?
    // A percentage (`18%` or `18`) as a gauge on the bar.
    public var meter: Bool?
    // For a gauge (a `meter`, volume, battery, wifi): the percentage past which its ticks and figure turn red.
    public var alertAbove: Int?
    // Off the bar while the value matches: "< 80", ">= 5", "0" or "OFF".
    public var hideWhen: String?
    // On a bar, drawn as a shape without words while the value matches, as hideWhen.
    public var quietWhen: String?
    // `{ "module": "LINK", "items": [...] }`: items framed together on a bar,
    // under the name if it has one.
    // Loading lists the items in its place, each with `group` set.
    public var module: String?
    public var items: [HudItem]?
    public var fold: Bool?
    public var group: HudGroup?
    // Where a module's item sits in the config, for errors: hud.items[1].items[0].
    public var source: String?
    // For `agents`: seconds a finished session stays listed; 60 unless set.
    public var doneFor: Double?

    public static let builtIns = ["profile", "app", "apps", "ice", "dive", "volume", "time", "date", "uptime", "meeting", "launcher", "music", "airdrop", "bluetooth", "mic", "awake", "wifi", "battery", "badge", "agents"]
    static let keys: Set<String> = ["item", "label", "format", "text", "shell", "every", "tone", "icon", "click", "scroll", "popup", "alertBefore", "alertBelow", "alertAbove", "meter", "push", "hideWhen", "quietWhen", "app", "doneFor", "module", "items", "fold"]

    public init(item: String? = nil, label: String? = nil, format: String? = nil, text: String? = nil,
                shell: String? = nil, every: Double? = nil, tone: String? = nil, icon: String? = nil,
                click: String? = nil, scroll: String? = nil, popup: String? = nil, alertBefore: Double? = nil,
                alertBelow: Int? = nil, meter: Bool? = nil, push: String? = nil, hideWhen: String? = nil,
                app: String? = nil, doneFor: Double? = nil, alertAbove: Int? = nil, quietWhen: String? = nil,
                module: String? = nil, items: [HudItem]? = nil, fold: Bool? = nil) {
        self.item = item
        self.label = label
        self.format = format
        self.text = text
        self.shell = shell
        self.every = every
        self.tone = tone
        self.icon = icon
        self.click = click
        self.scroll = scroll
        self.popup = popup
        self.alertBefore = alertBefore
        self.alertBelow = alertBelow
        self.alertAbove = alertAbove
        self.quietWhen = quietWhen
        self.module = module
        self.items = items
        self.fold = fold
        self.meter = meter
        self.push = push
        self.hideWhen = hideWhen
        self.app = app
        self.doneFor = doneFor
    }

    private struct AnyKey: CodingKey {
        let stringValue: String
        init(stringValue: String) { self.stringValue = stringValue }
        var intValue: Int? { nil }
        init?(intValue: Int) { nil }
    }

    public init(from decoder: Decoder) throws {
        if let name = try? decoder.singleValueContainer().decode(String.self) {
            self.init(item: name)
            return
        }
        // Items have the most free-form keys, so a typo like `fromat` is an error, not ignored.
        if let typo = try decoder.container(keyedBy: AnyKey.self).allKeys.first(where: { !Self.keys.contains($0.stringValue) }) {
            let at = decoder.codingPath.map { $0.intValue.map { "[\($0)]" } ?? ".\($0.stringValue)" }.joined().dropFirst()
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath,
                                                    debugDescription: "\(at) has an unknown key `\(typo.stringValue)`"))
        }
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(item: try c.decodeIfPresent(String.self, forKey: .item),
                  label: try c.decodeIfPresent(String.self, forKey: .label),
                  format: try c.decodeIfPresent(String.self, forKey: .format),
                  text: try c.decodeIfPresent(String.self, forKey: .text),
                  shell: try c.decodeIfPresent(String.self, forKey: .shell),
                  every: try c.decodeIfPresent(Double.self, forKey: .every),
                  tone: try c.decodeIfPresent(String.self, forKey: .tone),
                  icon: try c.decodeIfPresent(String.self, forKey: .icon),
                  click: try c.decodeIfPresent(String.self, forKey: .click),
                  scroll: try c.decodeIfPresent(String.self, forKey: .scroll),
                  popup: try c.decodeIfPresent(String.self, forKey: .popup),
                  alertBefore: try c.decodeIfPresent(Double.self, forKey: .alertBefore),
                  alertBelow: try c.decodeIfPresent(Int.self, forKey: .alertBelow),
                  meter: try c.decodeIfPresent(Bool.self, forKey: .meter),
                  push: try c.decodeIfPresent(String.self, forKey: .push),
                  hideWhen: try c.decodeIfPresent(String.self, forKey: .hideWhen),
                  app: try c.decodeIfPresent(String.self, forKey: .app),
                  doneFor: try c.decodeIfPresent(Double.self, forKey: .doneFor),
                  alertAbove: try c.decodeIfPresent(Int.self, forKey: .alertAbove),
                  quietWhen: try c.decodeIfPresent(String.self, forKey: .quietWhen),
                  module: try c.decodeIfPresent(String.self, forKey: .module),
                  items: try c.decodeIfPresent([HudItem].self, forKey: .items),
                  fold: try c.decodeIfPresent(Bool.self, forKey: .fold))
    }
}

public struct OverlayBlock: Sendable, FeatureBlock {
    public var enabled: Bool?
    // Long enough not to pop up while picking a number.
    public var delay: Double?
}

public struct Config: Decodable, Sendable {
    public var screens: [String: String]
    public var screenInsets: [String: Insets]?
    public var gap: Double?
    // Custom slots, beside the ones each profile's layout makes.
    public var slots: [String: Slot]
    public var apps: [String: AppEntry]
    public var keyBindings: [KeyBinding] = []
    public var profiles: [String: Profile]
    public var defaultProfile: String
    public var launchAtLoad: Bool?
    public var rules: [Rule]?
    public var hud: HudBlock?
    public var music: MusicBlock?
    // From `features`: off is no block.
    public var slotMove: SlotMoveBlock?
    public var peek: PeekBlock?
    public var glitch: Feature?
    public var ice: Feature?
    public var overlay: OverlayBlock?
    public var palette: Palette = .standard
    public var font: String?
    public var labelSize: Double?

    public func isOn(_ feature: (some FeatureBlock)?) -> Bool {
        feature.map { $0.enabled != false } ?? false
    }

    public var dragsToSlots: Bool { isOn(slotMove) && moveModifiers != nil && slotMove?.drag != false }

    static let oldShapeError = ConfigError("this config is in the old shape (switcher blocks, keys.switcher or top-level feature blocks); see the README's Configure section for the new one")

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        try Self.rejectOldShape(decoder)
        screens = try c.decode([String: String].self, forKey: .screens)
        screenInsets = try c.decodeIfPresent([String: Insets].self, forKey: .screenInsets)
        gap = try c.decodeIfPresent(Double.self, forKey: .gap)
        slots = try c.decodeIfPresent([String: Slot].self, forKey: .slots) ?? [:]
        apps = try c.decodeIfPresent([String: AppEntry].self, forKey: .apps) ?? [:]
        let keyMap = try c.decodeIfPresent([String: [String: String]].self, forKey: .keys) ?? [:]
        defaultProfile = try c.decode(String.self, forKey: .defaultProfile)
        launchAtLoad = try c.decodeIfPresent(Bool.self, forKey: .launchAtLoad)
        rules = try c.decodeIfPresent([Rule].self, forKey: .rules)
        hud = try c.decodeIfPresent(HudBlock.self, forKey: .hud)
        try hud?.listModules()
        music = try c.decodeIfPresent(MusicBlock.self, forKey: .music)
        let theme = try c.decodeIfPresent(ThemeSpec.self, forKey: .theme)
        palette = theme?.palette ?? .standard
        font = theme?.font
        labelSize = theme?.labelSize
        profiles = [:]
        if let f = try c.decodeIfPresent(FeaturesSpec.self, forKey: .features) { try lower(f) }
        for (name, spec) in try c.decode([String: ProfileSpec].self, forKey: .profiles).sorted(by: { $0.key < $1.key }) {
            try lower(name, spec)
        }
        keyBindings = try boundOnlyIfOn(Self.bindings(from: keyMap))
    }

    // Told apart by what only the old shape had, before anything else can
    // fail on it with a less useful message.
    private static func rejectOldShape(_ decoder: Decoder) throws {
        let top = try decoder.container(keyedBy: AnyKey.self)
        let names = Set(top.allKeys.map(\.stringValue))
        if !names.isDisjoint(with: ["slotMove", "peek", "glitch", "ice", "overlay"]) { throw oldShapeError }
        func has(_ block: String, _ inner: String) throws -> Bool {
            guard names.contains(block), let c = try? top.nestedContainer(keyedBy: AnyKey.self, forKey: AnyKey(stringValue: block)) else { return false }
            if block == "keys" { return c.allKeys.contains { $0.stringValue == inner } }
            return c.allKeys.contains { p in
                ((try? c.nestedContainer(keyedBy: AnyKey.self, forKey: p))?.allKeys ?? []).contains { $0.stringValue == inner }
            }
        }
        if try has("keys", "switcher") || has("profiles", "switcher") { throw oldShapeError }
    }

    enum CodingKeys: String, CodingKey, CaseIterable {
        case screens, screenInsets, gap, slots, apps, keys, profiles, defaultProfile, launchAtLoad, rules, hud, music, features, theme
    }

    public static func decode(_ data: Data) throws -> Config {
        let decoder = JSONDecoder()
        decoder.allowsJSON5 = true
        let config: Config
        do {
            config = try decoder.decode(Config.self, from: data)
        } catch let error as DecodingError {
            throw ConfigError(describe(error))
        }
        try config.validate()
        return config
    }

    // Untitled entries skip windows whose title a titled sibling claims.
    public func reservedSuffixes(_ appName: String) -> [String] {
        apps.values.compactMap { $0.app == appName ? $0.titleSuffix : nil }
    }

    // `connected` is the localized names of the screens attached now.
    public func profileFits(_ name: String, connected: [String]) -> Bool {
        (profiles[name]?.screens ?? []).allSatisfy { ref in
            guard let spec = screens[ref] else { return false }
            return connected.contains { $0.contains(spec) }
        }
    }

    // A fitting `saved` wins: it was a choice. Otherwise the fitting profiles
    // needing the most screens, so a docked layout beats the laptop one.
    public func bestProfile(saved: String?, current: String? = nil, connected: [String]) -> String {
        if let saved, profiles[saved] != nil, profileFits(saved, connected: connected) { return saved }
        var most = -1
        var fitting: Set<String> = []
        for (name, p) in profiles where profileFits(name, connected: connected) {
            let n = p.screens?.count ?? 0
            if n > most { most = n; fitting = [] }
            if n == most { fitting.insert(name) }
        }
        if let current, fitting.contains(current) { return current }
        if fitting.contains(defaultProfile) { return defaultProfile }
        return fitting.sorted().first ?? defaultProfile
    }
}

// Top-left origin, as AX uses. `inset` clears overlays macOS doesn't report;
// `gap` comes off each edge, so neighbours sit 2*gap apart.
public func frameFor(screen f: CGRect, inset: Insets?, gap: Double, slot: Slot) -> CGRect {
    let i = inset ?? Insets()
    let x0 = f.minX + (i.left ?? 0)
    let y0 = f.minY + (i.top ?? 0)
    let w0 = f.width - (i.left ?? 0) - (i.right ?? 0)
    let h0 = f.height - (i.top ?? 0) - (i.bottom ?? 0)
    return CGRect(
        x: x0 + w0 * (slot.x ?? 0) + gap,
        y: y0 + h0 * (slot.y ?? 0) + gap,
        width: w0 * (slot.w ?? 1) - 2 * gap,
        height: h0 * (slot.h ?? 1) - 2 * gap
    )
}

// The line two slots share when they sit side by side or one above the other,
// as an anchor and its other slot usually do.
public struct SplitLine: Equatable {
    // Side by side, so the line runs top to bottom and moves left and right.
    let sideBySide: Bool
    // Whether the first slot is the left (or top) one.
    let firstLeads: Bool
    // How far the line can move from where the config has it, each side kept
    // at least `minShare` of the screen.
    public let range: ClosedRange<Double>
    static let minShare = 0.15
    static let tolerance = 0.002

    public init?(_ a: Slot, _ b: Slot) {
        guard a.screen == b.screen else { return nil }
        func near(_ x: Double, _ y: Double) -> Bool { abs(x - y) <= Self.tolerance }
        let (ax, aw, ay, ah) = (a.x ?? 0, a.w ?? 1, a.y ?? 0, a.h ?? 1)
        let (bx, bw, by, bh) = (b.x ?? 0, b.w ?? 1, b.y ?? 0, b.h ?? 1)
        let lead: Double, trail: Double
        if near(ay, by), near(ah, bh), near(ax + aw, bx) || near(bx + bw, ax) {
            sideBySide = true
            firstLeads = near(ax + aw, bx)
            (lead, trail) = firstLeads ? (aw, bw) : (bw, aw)
        } else if near(ax, bx), near(aw, bw), near(ay + ah, by) || near(by + bh, ay) {
            sideBySide = false
            firstLeads = near(ay + ah, by)
            (lead, trail) = firstLeads ? (ah, bh) : (bh, ah)
        } else {
            return nil
        }
        guard lead > Self.minShare, trail > Self.minShare else { return nil }
        range = (Self.minShare - lead)...(trail - Self.minShare)
    }

    // Both slots with the line moved by `shift` (positive is right or down).
    public func moved(_ a: Slot, _ b: Slot, by shift: Double) -> (Slot, Slot) {
        let d = min(max(shift, range.lowerBound), range.upperBound)
        func grow(_ s: Slot) -> Slot {
            var s = s
            if sideBySide { s.w = (s.w ?? 1) + d } else { s.h = (s.h ?? 1) + d }
            return s
        }
        func shrink(_ s: Slot) -> Slot {
            var s = s
            if sideBySide {
                s.x = (s.x ?? 0) + d
                s.w = (s.w ?? 1) - d
            } else {
                s.y = (s.y ?? 0) + d
                s.h = (s.h ?? 1) - d
            }
            return s
        }
        return firstLeads ? (grow(a), shrink(b)) : (shrink(a), grow(b))
    }
}

// Takes status bars macOS doesn't count (the HUD's) off a screen's usable
// area. A bar is a window spanning at least half the screen's width; it clips
// the top or bottom, whichever edge it sits nearer.
public func clearing(bars: [CGRect], from usable: CGRect, screen: CGRect) -> CGRect {
    var top = usable.minY
    var bottom = usable.maxY
    for bar in bars where bar.width >= screen.width / 2 && screen.intersects(bar) {
        if bar.midY < usable.midY {
            top = max(top, bar.maxY)
        } else {
            bottom = min(bottom, bar.minY)
        }
    }
    guard bottom > top else { return usable }
    return CGRect(x: usable.minX, y: top, width: usable.width, height: bottom - top)
}

public func centre(of r: CGRect, isIn frame: CGRect) -> Bool {
    let c = CGPoint(x: r.midX, y: r.midY)
    return c.x >= frame.minX && c.x <= frame.maxX && c.y >= frame.minY && c.y <= frame.maxY
}

public struct ConfigError: Error, CustomStringConvertible, Equatable {
    public let description: String
    public init(_ description: String) { self.description = description }
}

private func describe(_ error: DecodingError) -> String {
    func path(_ ctx: DecodingError.Context) -> String {
        let p = ctx.codingPath.map { $0.intValue.map { "[\($0)]" } ?? ".\($0.stringValue)" }.joined()
        return p.isEmpty ? "the top level" : String(p.dropFirst())
    }
    switch error {
    case let .keyNotFound(key, ctx):
        let at = ctx.codingPath.isEmpty ? "" : " in \(path(ctx))"
        return "missing `\(key.stringValue)`\(at)"
    case let .typeMismatch(type, ctx), let .valueNotFound(type, ctx):
        return "\(path(ctx)) should be \(type)"
    case let .dataCorrupted(ctx):
        let underlying = (ctx.underlyingError as NSError?)?.userInfo[NSDebugDescriptionErrorKey] as? String
        return underlying ?? ctx.debugDescription
    @unknown default:
        return "\(error)"
    }
}
