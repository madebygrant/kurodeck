import Foundation

// One hotkey: modifiers and a key, running a command the CLI also takes.
public struct KeyBinding: Sendable, Equatable {
    public let modifiers: [String]
    public let key: String
    public let command: Command
    // What a message names it by: `keys.ctrl+alt.f`.
    public let purpose: String
}

extension Config {
    // `"1-9": "switch"` is switch 1 to switch 9 on the keys 1 to 9.
    static let rangeVerbs = ["switch", "move"]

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
                   let lo = Int(key.prefix(1)), let hi = Int(key.suffix(1)) {
                    guard lo <= hi else { throw ConfigError("\(at): a range runs low to high, like 1-9") }
                    guard rangeVerbs.contains(text) else {
                        throw ConfigError("\(at): a range binds \(rangeVerbs.joined(separator: " or ")), like \"1-9\": \"switch\"")
                    }
                    expanded = (lo...hi).map { ("\($0)", "\(text) \($0)") }
                }
                for (k, words) in expanded {
                    guard KeyNames.code(k) != nil else { throw ConfigError("\(at): '\(k)' is not a key Kurodeck knows") }
                    let command: Command
                    do {
                        command = try Command(words.split(separator: " ").map(String.init))
                    } catch let e as CommandError {
                        throw ConfigError("\(at): \(e.description)")
                    }
                    if command == .status { throw ConfigError("\(at): status prints its answer, so it can't be a key; run `kurodeck status`") }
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

    public func binding(for command: Command) -> KeyBinding? {
        keyBindings.first { $0.command == command }
    }

    // Holding these shows the switcher's overlay, and slot move's; slot move's
    // also arm drag to slot. Any number counts, not only 1.
    public var switchModifiers: [String]? {
        keyBindings.first { if case .show = $0.command { true } else { false } }?.modifiers
    }
    public var moveModifiers: [String]? {
        keyBindings.first { if case .move = $0.command { true } else { false } }?.modifiers
    }

    // A key for a feature that's off would do nothing. The HUD's keys with
    // `enabled: false` stay in the file unbound, so it can be turned off briefly.
    func boundOnlyIfOn(_ all: [KeyBinding]) throws -> [KeyBinding] {
        try all.filter { b in
            let feature: (name: String, fix: String, on: Bool, present: Bool)?
            switch b.command {
            case .ice: feature = ("ICE", "add ice: true to features", isOn(ice), ice != nil)
            case .hud: feature = ("the HUD", "add \"hud\": {}", isOn(hud), hud != nil)
            case .move, .moveTo: feature = ("slot move", "add slotMove: true to features", isOn(slotMove), slotMove != nil)
            default: feature = nil
            }
            guard let feature else { return true }
            if !feature.present {
                throw ConfigError("\(b.purpose) binds \(b.command.text), but \(feature.name) is off; \(feature.fix)")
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
