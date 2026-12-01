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

    public init(app: String, titleSuffix: String? = nil, profileDir: String? = nil, launch: String? = nil) {
        self.app = app
        self.titleSuffix = titleSuffix
        self.profileDir = profileDir
        self.launch = launch
    }

    // Built the same way by the switcher and the profile applier, so the
    // window registry lines up between them.
    public var key: String { app + "\0" + (titleSuffix ?? "") }
}

public struct Keys: Codable, Sendable {
    public var switcher: [String]
    public var slotMove: [String]?
    public var profile: [String]?
    public var maximize: String
    // Both ride on `switcher`; unset means unbound.
    public var previous: String?
    public var undo: String?
    // Also on `switcher`: the command prompt, and deep dive on and off.
    public var prompt: String?
    public var dive: String?
    // Also on `switcher`: ICE and the HUD, on and off.
    public var ice: String?
    public var hud: String?
    // Also on `switcher`: two keys that move the line between the anchor and
    // the other slot, left (or up) and right (or down).
    public var split: [String]?
    // Also on `switcher`: a sheet of every key.
    public var help: String?
}

public struct SwitcherBlock: Codable, Sendable {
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

public struct Placement: Codable, Sendable {
    public var app: String
    public var slot: String
    public var useSwitcherWindow: Bool?
}

public struct Profile: Codable, Sendable {
    // Unset for a profile applied only by name, as `save` writes them.
    public var key: String?
    public var modifier: [String]?
    public var screens: [String]?
    public var switcher: SwitcherBlock
    public var slots: [String]?
    public var place: [Placement]?
    // Slot to region name, set only by lowering a layout profile; the overlay
    // and prompt show `left`, not `netrunner.left`. Never read from the file.
    public var labels: [String: String]?

    private enum CodingKeys: String, CodingKey { case key, modifier, screens, switcher, slots, place }

    init(key: String?, modifier: [String]?, screens: [String]?, switcher: SwitcherBlock, slots: [String]?, place: [Placement]?) {
        self.key = key
        self.modifier = modifier
        self.screens = screens
        self.switcher = switcher
        self.slots = slots
        self.place = place
    }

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

public struct Feature: Codable, Sendable, FeatureBlock {
    public var enabled: Bool?
}

public struct SlotMoveBlock: Codable, Sendable, FeatureBlock {
    public var enabled: Bool?
    // Hold keys.slotMove while dragging a window to drop it in a slot. On unless false.
    public var drag: Bool?
}

// Each new window of an app the profiles don't place goes straight to a slot.
public struct Rule: Codable, Sendable {
    public var app: String
    public var titleSuffix: String?
    public var slot: String
}

public struct PeekBlock: Codable, Sendable, FeatureBlock {
    public var enabled: Bool?
    // Seconds a switcher number must be held to count as a peek; a quicker
    // tap switches as usual.
    public var after: Double?
}

public struct HudBlock: Codable, Sendable, FeatureBlock {
    public var enabled: Bool?
    // top or bottom (the default) for a bar across the screen, or a corner
    // (topLeft, topRight, bottomLeft, bottomRight) for a panel.
    public var position: String?
    // A `screens` ref; unset is the first screen.
    public var screen: String?
    // A bar's left and right ends; a panel lists `right` after `items`.
    public var items: [HudItem]?
    public var right: [HudItem]?
    // A bar keeps windows off it; false lets them under.
    public var reserve: Bool?
    // Starts hidden until its key or `kuromado hud`.
    public var hidden: Bool?

    public static let positions = ["top", "bottom", "topLeft", "topRight", "bottomLeft", "bottomRight"]
    public static let defaultItems: [HudItem] = ["profile", "app", "ice"].map { HudItem(item: $0) }
    public static let defaultRight: [HudItem] = ["date", "time"].map { HudItem(item: $0) }

    public var placement: HudPlacement {
        let p = position ?? "bottom"
        if let corner = HudCorner(rawValue: p) { return .corner(corner) }
        return .bar(top: p == "top", reserve: reserve != false)
    }
}

// One HUD line: a built-in (`"time"`, or `{ "item": "time", "format": "HH:mm" }`),
// fixed `text`, or a `shell` command whose first line of output shows.
public struct HudItem: Codable, Sendable, Equatable {
    public var item: String?
    public var label: String?
    // A date format (Unicode TR35) for time and date.
    public var format: String?
    public var text: String?
    public var shell: String?
    // Seconds between shell runs; 10 unless set.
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

    public static let builtIns = ["profile", "app", "apps", "ice", "dive", "volume", "time", "date", "uptime", "meeting"]

    public init(item: String? = nil, label: String? = nil, format: String? = nil, text: String? = nil,
                shell: String? = nil, every: Double? = nil, tone: String? = nil, icon: String? = nil,
                click: String? = nil, scroll: String? = nil, popup: String? = nil, alertBefore: Double? = nil) {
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
        let known = Set(["item", "label", "format", "text", "shell", "every", "tone", "icon", "click", "scroll", "popup", "alertBefore"])
        if let typo = try decoder.container(keyedBy: AnyKey.self).allKeys.first(where: { !known.contains($0.stringValue) }) {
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
                  alertBefore: try c.decodeIfPresent(Double.self, forKey: .alertBefore))
    }
}

public struct OverlayBlock: Codable, Sendable, FeatureBlock {
    public var enabled: Bool?
    // Long enough not to pop up while picking a number.
    public var delay: Double?
}

public struct Config: Decodable, Sendable {
    public var screens: [String: String]
    public var screenInsets: [String: Insets]?
    public var gap: Double?
    public var slots: [String: Slot]
    public var apps: [String: AppEntry]
    // The older keys block, kept only to validate it; `keyBindings` is what binds.
    public var keys: Keys?
    public var keyBindings: [KeyBinding] = []
    public var profiles: [String: Profile]
    public var defaultProfile: String
    public var launchAtLoad: Bool?
    public var slotMove: SlotMoveBlock?
    public var rules: [Rule]?
    public var peek: PeekBlock?
    // A brief glitch over the slot on each switch. Skipped under Reduce Motion.
    public var glitch: Feature?
    // Holds placed windows in their slots; toggled by keys.ice or `kuromado ice`.
    public var ice: Feature?
    public var hud: HudBlock?
    public var overlay: OverlayBlock?
    // The features block turned these on, so messages name it.
    var usesFeatures = false

    public func isOn(_ feature: (some FeatureBlock)?) -> Bool {
        feature.map { $0.enabled != false } ?? false
    }

    public var dragsToSlots: Bool { isOn(slotMove) && moveModifiers != nil && slotMove?.drag != false }

    // Layout profiles lower into slots and apps of their own, so a config of
    // only those needs neither block.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        screens = try c.decode([String: String].self, forKey: .screens)
        screenInsets = try c.decodeIfPresent([String: Insets].self, forKey: .screenInsets)
        gap = try c.decodeIfPresent(Double.self, forKey: .gap)
        slots = try c.decodeIfPresent([String: Slot].self, forKey: .slots) ?? [:]
        apps = try c.decodeIfPresent([String: AppEntry].self, forKey: .apps) ?? [:]
        let keySource = try c.decode(KeysSource.self, forKey: .keys)
        defaultProfile = try c.decode(String.self, forKey: .defaultProfile)
        launchAtLoad = try c.decodeIfPresent(Bool.self, forKey: .launchAtLoad)
        slotMove = try c.decodeIfPresent(SlotMoveBlock.self, forKey: .slotMove)
        rules = try c.decodeIfPresent([Rule].self, forKey: .rules)
        peek = try c.decodeIfPresent(PeekBlock.self, forKey: .peek)
        glitch = try c.decodeIfPresent(Feature.self, forKey: .glitch)
        ice = try c.decodeIfPresent(Feature.self, forKey: .ice)
        hud = try c.decodeIfPresent(HudBlock.self, forKey: .hud)
        overlay = try c.decodeIfPresent(OverlayBlock.self, forKey: .overlay)
        profiles = [:]
        if let f = try c.decodeIfPresent(FeaturesSpec.self, forKey: .features) {
            let both = ["slotMove": slotMove != nil, "peek": peek != nil, "glitch": glitch != nil,
                        "ice": ice != nil, "overlay": overlay != nil].filter(\.value).keys.sorted()
            if let block = both.first {
                throw ConfigError(f.given.contains(block)
                    ? "\(block) is set both in features and as its own block; keep the one in features"
                    : "\(block) is its own block, but features is present; move it into features")
            }
            usesFeatures = true
            try lower(f)
        }
        for (name, source) in try c.decode([String: ProfileSource].self, forKey: .profiles).sorted(by: { $0.key < $1.key }) {
            switch source {
            case let .old(p): profiles[name] = p
            case let .new(spec): try lower(name, spec)
            }
        }
        switch keySource {
        case let .old(k):
            keys = k
            keyBindings = bindings(from: k)
        case let .map(m):
            keys = nil
            keyBindings = try boundOnlyIfOn(Self.bindings(from: m))
        }
    }

    private enum CodingKeys: String, CodingKey {
        case screens, screenInsets, gap, slots, apps, keys, profiles, defaultProfile, launchAtLoad
        case slotMove, rules, peek, glitch, ice, hud, overlay, features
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

    // Widest switcher list across profiles: that many number keys get bound.
    public var maxSwitcherApps: Int {
        profiles.values.map(\.switcher.apps.count).max() ?? 0
    }

    public var maxSlotMoveKeys: Int {
        profiles.values.map(\.slotOrder.count).max() ?? 0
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
