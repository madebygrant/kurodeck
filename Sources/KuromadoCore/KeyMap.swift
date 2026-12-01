import Foundation

// One hotkey: modifiers and a key, running a command the CLI also takes.
public struct KeyBinding: Sendable, Equatable {
    public let modifiers: [String]
    public let key: String
    public let command: Command
    // What a message names it by: `keys.ctrl+alt.f`, or the old field.
    public let purpose: String
}

// `keys` as modifier groups of key -> command, or the older block with
// `switcher` and a field per action. Both become bindings.
enum KeysSource: Decodable {
    case old(Keys), map([String: [String: String]])
    // Told apart by `switcher`, so an old block's own mistakes report as theirs.
    init(from decoder: Decoder) throws {
        let isOld = try decoder.container(keyedBy: AnyKey.self).allKeys.contains { $0.stringValue == "switcher" }
        let c = try decoder.singleValueContainer()
        self = isOld ? .old(try c.decode(Keys.self)) : .map(try c.decode([String: [String: String]].self))
    }
}

extension Config {
    // `"1-9": "switch"` is switch 1 to switch 9 on the keys 1 to 9.
    static func bindings(from map: [String: [String: String]]) throws -> [KeyBinding] {
        var out: [KeyBinding] = []
        for (group, entries) in map.sorted(by: { $0.key < $1.key }) {
            let mods = group.split(separator: "+").map { $0.trimmingCharacters(in: .whitespaces) }
            do {
                guard !(try KeyNames.modifiers(mods)).isEmpty else { throw ConfigError("needs at least one modifier") }
            } catch let e as ConfigError {
                throw ConfigError("keys.\(group): \(e.description)")
            }
            for (key, text) in entries.sorted(by: { keyOrder($0.key) < keyOrder($1.key) }) {
                let at = "keys.\(group).\(key)"
                var expanded: [(String, String)] = [(key, text)]
                if let r = key.range(of: #"^\d-\d$"#, options: .regularExpression), r == key.startIndex..<key.endIndex,
                   let lo = Int(key.prefix(1)), let hi = Int(key.suffix(1)), lo <= hi {
                    expanded = (lo...hi).map { ("\($0)", "\(text) \($0)") }
                }
                for (k, words) in expanded {
                    guard KeyNames.code(k) != nil else { throw ConfigError("\(at): '\(k)' is not a key Kuromado knows") }
                    let command: Command
                    do {
                        command = try Command(words.split(separator: " ").map(String.init))
                    } catch let e as CommandError {
                        throw ConfigError("\(at): \(e.description)")
                    }
                    if command == .status { throw ConfigError("\(at): status prints its answer, so it can't be a key; run `kuromado status`") }
                    out.append(KeyBinding(modifiers: mods, key: k, command: command, purpose: at))
                }
            }
        }
        return out
    }

    // Digits in number order, after everything else alphabetically.
    private static func keyOrder(_ key: String) -> (Int, String) {
        (key.first?.isNumber == true ? 1 : 0, key)
    }

    // The older block, bound the way it always was: number keys for the
    // widest switcher list, ICE and the HUD only while they're on.
    func bindings(from k: Keys) -> [KeyBinding] {
        let sw = k.switcher
        func on(_ mods: [String], _ key: String, _ c: Command, _ purpose: String) -> KeyBinding {
            KeyBinding(modifiers: mods, key: key, command: c, purpose: purpose)
        }
        var out = (1..<maxSwitcherApps + 1).map { on(sw, "\($0)", .show($0), "switcher app \($0)") }
        out += [on(sw, "left", .cycle(-1), "switcher left"), on(sw, "right", .cycle(1), "switcher right"),
                on(sw, k.maximize, .maximize, "maximize")]
        if let key = k.previous { out.append(on(sw, key, .previous, "switcher previous")) }
        if let key = k.undo { out.append(on(sw, key, .undo, "undo")) }
        if let key = k.prompt { out.append(on(sw, key, .prompt, "command prompt")) }
        if let key = k.dive { out.append(on(sw, key, .dive, "deep dive")) }
        if let key = k.ice, isOn(ice) { out.append(on(sw, key, .ice, "ice")) }
        if let key = k.hud, isOn(hud) { out.append(on(sw, key, .hud, "hud")) }
        if let split = k.split, split.count == 2 {
            out += [on(sw, split[0], .split(-1), "split left"), on(sw, split[1], .split(1), "split right")]
        }
        if let key = k.help { out.append(on(sw, key, .keys, "key sheet")) }
        for (name, p) in profiles.sorted(by: { $0.key < $1.key }) {
            guard let key = p.key else { continue }
            out.append(on(p.modifier ?? k.profile ?? [], key, .apply(name), "profile '\(name)'"))
        }
        if isOn(slotMove), let mods = k.slotMove {
            out += (1..<maxSlotMoveKeys + 1).map { on(mods, "\($0)", .move($0), "slot move \($0)") }
        }
        return out
    }

    public func binding(for command: Command) -> KeyBinding? {
        keyBindings.first { $0.command == command }
    }

    // Holding these shows the switcher's overlay, and slot move's; slot move's
    // also arm drag to slot. Any number counts, not only 1.
    public var switchModifiers: [String]? {
        if let keys { return keys.switcher }
        return keyBindings.first { if case .show = $0.command { true } else { false } }?.modifiers
    }
    public var moveModifiers: [String]? {
        if let keys { return keys.slotMove }
        return keyBindings.first { if case .move = $0.command { true } else { false } }?.modifiers
    }

    // A feature's keys with its block off (`enabled: false`) stay in the file
    // unbound, as the old block's did; with no block at all they're a mistake.
    func boundOnlyIfOn(_ all: [KeyBinding]) throws -> [KeyBinding] {
        try all.filter { b in
            let feature: (name: String, block: String, on: Bool, present: Bool)?
            switch b.command {
            case .ice: feature = ("ICE", "ice", isOn(ice), ice != nil)
            case .hud: feature = ("the HUD", "hud", isOn(hud), hud != nil)
            case .move, .moveTo: feature = ("slot move", "slotMove", isOn(slotMove), slotMove != nil)
            default: feature = nil
            }
            guard let feature else { return true }
            if !feature.present {
                let fix = usesFeatures && feature.block != "hud" ? "add \(feature.block): true to features" : "add \"\(feature.block)\": {}"
                throw ConfigError("\(b.purpose) binds \(b.command.text), but \(feature.name) is off; \(fix)")
            }
            return feature.on
        }
    }

    // The modifiers most profile keys share, so the overlay can print them once.
    var profileModifiers: [String] {
        let applies = keyBindings.filter { if case .apply = $0.command { true } else { false } }
        let groups = Dictionary(grouping: applies) { KeyNames.glyphs($0.modifiers) }
        return groups.max { ($0.value.count, $1.key) < ($1.value.count, $0.key) }?.value.first?.modifiers ?? []
    }
}
