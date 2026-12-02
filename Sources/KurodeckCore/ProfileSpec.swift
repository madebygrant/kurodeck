import Foundation

// A profile as a screen, a layout and its apps. Lowered at load into the
// slots, switcher block and place list the engine runs on.
struct ProfileSpec: Decodable, Sendable {
    var screen: String
    var layout: LayoutSpec
    var anchor: String
    // "right" puts the anchor in the layout's second region.
    var anchorSide: String?
    var cycle: [String]?
    // Other apps, each to a region or a list of them (one window per region).
    var also: [String: Regions]?
    var start: String?
    // Screens the profile needs before it's picked at load or on a dock.
    var screens: [String]?

    static let keys: Set<String> = ["screen", "layout", "anchor", "anchorSide", "cycle", "also", "start", "screens"]

    enum Regions: Decodable, Sendable {
        case one(String), many([String])
        init(from decoder: Decoder) throws {
            let c = try decoder.singleValueContainer()
            if let s = try? c.decode(String.self) { self = .one(s) } else { self = .many(try c.decode([String].self)) }
        }
        var list: [String] {
            switch self {
            case let .one(s): [s]
            case let .many(l): l
            }
        }
    }

    init(from decoder: Decoder) throws {
        let given = Set(try decoder.container(keyedBy: AnyKey.self).allKeys.map(\.stringValue))
        let at = decoder.codingPath.map(\.stringValue).joined(separator: ".")
        if let k = ["key", "modifier"].first(where: given.contains) {
            throw ConfigError("\(at) has a \(k); bind it in keys instead, as \"apply \(decoder.codingPath.last?.stringValue ?? "")\"")
        }
        let missing = ["screen", "layout", "anchor"].filter { !given.contains($0) }
        if missing.count == 3 { throw ConfigError("\(at) needs a screen, layout and anchor") }
        if let field = missing.first { throw ConfigError("\(at) needs a \(field)") }
        try rejectUnknownKeys(decoder, Self.keys)
        let c = try decoder.container(keyedBy: CodingKeys.self)
        screen = try c.decode(String.self, forKey: .screen)
        layout = try c.decode(LayoutSpec.self, forKey: .layout)
        anchor = try c.decode(String.self, forKey: .anchor)
        anchorSide = try c.decodeIfPresent(String.self, forKey: .anchorSide)
        cycle = try c.decodeIfPresent([String].self, forKey: .cycle)
        also = try c.decodeIfPresent([String: Regions].self, forKey: .also)
        start = try c.decodeIfPresent(String.self, forKey: .start)
        screens = try c.decodeIfPresent([String].self, forKey: .screens)
    }

    private enum CodingKeys: String, CodingKey {
        case screen, layout, anchor, anchorSide, cycle, also, start, screens
    }
}

// "halves" or "full", or { split: "columns" | "rows", ratio, bottom }.
enum LayoutSpec: Decodable, Sendable {
    case preset(String)
    case split(String, ratio: Double?, bottom: Double?)

    static let presets = ["halves", "full"]
    static let splits = ["columns", "rows"]

    init(from decoder: Decoder) throws {
        if let name = try? decoder.singleValueContainer().decode(String.self) {
            self = .preset(name)
            return
        }
        try rejectUnknownKeys(decoder, ["split", "ratio", "bottom"])
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self = .split(try c.decode(String.self, forKey: .split), ratio: try c.decodeIfPresent(Double.self, forKey: .ratio),
                      bottom: try c.decodeIfPresent(Double.self, forKey: .bottom))
    }

    private enum CodingKeys: String, CodingKey { case split, ratio, bottom }

    // In order: the anchor takes the first region, the cycled apps the second.
    typealias Region = (name: String, x: Double, y: Double, w: Double, h: Double)

    func regions(_ at: String) throws -> [Region] {
        func fraction(_ v: Double?, _ field: String, _ fallback: Double) throws -> Double {
            guard let v else { return fallback }
            guard v > 0, v < 1 else { throw ConfigError("\(at).\(field) = \(v) should be between 0 and 1") }
            return v
        }
        switch self {
        case .preset("halves"): return [("left", 0, 0, 0.5, 1), ("right", 0.5, 0, 0.5, 1)]
        case .preset("full"): return [("full", 0, 0, 1, 1)]
        case let .preset(name):
            throw ConfigError("\(at) '\(name)' isn't a layout; there's \(Self.presets.joined(separator: ", ")), or { split: \"columns\" }")
        case let .split("columns", ratio, bottom):
            let r = try fraction(ratio, "ratio", 0.5)
            // 0 is no strip, said outright.
            let b = try bottom.map { $0 == 0 ? 0 : try fraction($0, "bottom", 0) } ?? 0
            let top: [Region] = [("left", 0, 0, r, 1 - b), ("right", r, 0, 1 - r, 1 - b)]
            return b > 0 ? top + [("bottom", 0, 1 - b, 1, b)] : top
        case let .split("rows", ratio, bottom):
            if bottom != nil { throw ConfigError("\(at).bottom only applies to columns") }
            let r = try fraction(ratio, "ratio", 0.5)
            return [("top", 0, 0, 1, r), ("bottom", 0, r, 1, 1 - r)]
        case let .split(kind, _, _):
            throw ConfigError("\(at).split '\(kind)' should be \(Self.splits.joined(separator: " or "))")
        }
    }
}

// The decoder ignores keys it doesn't know, so a typo like `cylce` would drop
// the whole field without a word.
struct AnyKey: CodingKey {
    let stringValue: String
    init(stringValue: String) { self.stringValue = stringValue }
    var intValue: Int? { nil }
    init?(intValue: Int) { nil }
}

func rejectUnknownKeys(_ decoder: Decoder, _ known: Set<String>) throws {
    guard let typo = try decoder.container(keyedBy: AnyKey.self).allKeys.first(where: { !known.contains($0.stringValue) }) else { return }
    let at = decoder.codingPath.map { $0.intValue.map { "[\($0)]" } ?? ".\($0.stringValue)" }.joined().dropFirst()
    throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath,
                                            debugDescription: "\(at) has an unknown key `\(typo.stringValue)`"))
}

extension Config {
    // Each profile gets its own slots, named `<profile>.<region>` so two
    // profiles' `left` can differ; `labels` keeps the short name for display.
    mutating func lower(_ name: String, _ spec: ProfileSpec) throws {
        let at = "profiles.\(name)"
        guard screens[spec.screen] != nil else {
            throw ConfigError("\(at).screen names unknown screen '\(spec.screen)'; there's \(screens.keys.sorted().joined(separator: ", "))")
        }
        var regions: [String: String] = [:]
        var labels: [String: String] = [:]
        let lowered = Set(profiles.values.flatMap(\.labels.keys))
        let custom = Set(slots.keys).subtracting(lowered)
        func add(_ region: String, _ slot: Slot) throws {
            let slotName = "\(name).\(region)"
            for clash in [slotName, region] where custom.contains(clash) {
                throw ConfigError("slots.\(clash) clashes with \(at)'s '\(region)' region; rename the slot")
            }
            slots[slotName] = slot
            regions[region] = slotName
            labels[slotName] = region
        }
        let layout = try spec.layout.regions("\(at).layout")
        for r in layout { try add(r.name, Slot(screen: spec.screen, x: r.x, y: r.y, w: r.w, h: r.h)) }
        if regions["full"] == nil { try add("full", Slot(screen: spec.screen)) }
        for ref in screens.keys.sorted() {
            if regions[ref] != nil {
                throw ConfigError("screen '\(ref)' has the same name as a region of \(at)'s layout; rename the screen")
            }
            try add(ref, Slot(screen: ref))
        }

        // A bare app name works without an `apps` entry, but one a letter or
        // two off an entry's name is far likelier a typo than a new app.
        func app(_ ref: String, _ field: String) throws -> String {
            if apps[ref] != nil { return ref }
            if let key = apps.keys.first(where: { $0.lowercased() == ref.lowercased() }) { return key }
            // Short names sit a letter apart by chance (zed, Zen), so they're exempt.
            let near = apps.keys.sorted().first { key in
                let allowed = key.count >= 7 ? 2 : key.count >= 4 ? 1 : 0
                return editDistance(key.lowercased(), ref.lowercased()) <= allowed
            }
            if let near {
                throw ConfigError("\(at).\(field): '\(ref)' isn't in apps; did you mean '\(near)'? Add it to apps to use it as is")
            }
            apps[ref] = AppEntry(app: ref)
            return ref
        }
        let order = layout.map(\.name)
        var anchorRegion = order[0]
        var otherRegion = order.count > 1 ? order[1] : order[0]
        // The second region is right of the first, or below it in rows.
        let sides = order.first == "top" ? ["top", "bottom"] : ["left", "right"]
        switch spec.anchorSide {
        case nil: break
        case sides[0]?: break
        case sides[1]?: swap(&anchorRegion, &otherRegion)
        case let side?: throw ConfigError("\(at).anchorSide '\(side)' should be \(sides[0]) or \(sides[1])")
        }
        let anchor = try app(spec.anchor, "anchor")
        let cycle = try (spec.cycle ?? []).enumerated().map { try app($1, "cycle[\($0)]") }
        let start = try spec.start.map { try app($0, "start") }
        if let start, !cycle.contains(start) {
            throw ConfigError("\(at) starts on '\(start)', which is not in its cycle")
        }

        var place = [Placement(app: anchor, slot: regions[anchorRegion]!, useSwitcherWindow: nil)]
        // The anchor in its own cycle already has its window.
        place += cycle.filter { $0 != anchor }.map { Placement(app: $0, slot: regions[otherRegion]!, useSwitcherWindow: true) }
        var used = order.map { regions[$0]! }
        for (ref, targets) in (spec.also ?? [:]).sorted(by: { $0.key < $1.key }) {
            let resolved = try app(ref, "also.\(ref)")
            for region in targets.list {
                // A custom slot, from the top-level `slots`, works anywhere.
                guard let slot = regions[region] ?? (custom.contains(region) ? region : nil) else {
                    let there = (order + ["full"] + screens.keys.sorted() + custom.sorted()).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
                    throw ConfigError("\(at).also.\(ref): no region '\(region)'; there's \(there.joined(separator: ", "))")
                }
                place.append(Placement(app: resolved, slot: slot, useSwitcherWindow: nil))
                if !used.contains(slot) { used.append(slot) }
            }
        }
        profiles[name] = Profile(
            screens: spec.screens,
            switcher: SwitcherBlock(anchor: anchor, anchorSlot: regions[anchorRegion]!, otherSlot: regions[otherRegion]!,
                                    fullSlot: regions["full"]!, apps: cycle, start: start),
            slots: used, place: place, labels: labels, spec: spec
        )
    }
}

// Levenshtein, for telling a typo from a new name.
func editDistance(_ a: String, _ b: String) -> Int {
    let a = Array(a), b = Array(b)
    if a.isEmpty { return b.count }
    if b.isEmpty { return a.count }
    var row = Array(0...b.count)
    for i in 1...a.count {
        var prev = row[0]
        row[0] = i
        for j in 1...b.count {
            let keep = row[j]
            row[j] = min(row[j] + 1, row[j - 1] + 1, prev + (a[i - 1] == b[j - 1] ? 0 : 1))
            prev = keep
        }
    }
    return row[b.count]
}
