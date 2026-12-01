// Every key the config binds, grouped and named for the active profile.
extension Engine {
    public var keyGroups: [KeyGroup] {
        typealias Row = KeyGroup.Row
        let keys = config.keys
        let sw = keys.switcher
        func chord(_ mods: [String], _ key: String) -> String { KeyNames.glyphs(mods) + KeyNames.label(key) }

        var switching = (switcher.block?.apps ?? []).enumerated().map { i, ref in
            Row(chord: chord(sw, "\(i + 1)"), what: prettyName(ref))
        }
        switching.append(Row(chord: KeyNames.glyphs(sw) + "← →", what: "Previous, next app"))
        switching.append(Row(chord: chord(sw, keys.maximize), what: "Fill the screen"))
        if let k = keys.previous { switching.append(Row(chord: chord(sw, k), what: "Back to the last app")) }
        if config.isOn(config.peek) { switching.append(Row(chord: KeyNames.glyphs(sw) + "1 held", what: "Peek, back on release")) }

        var tools: [Row] = []
        if let k = keys.prompt { tools.append(Row(chord: chord(sw, k), what: "Command prompt")) }
        if let k = keys.undo { tools.append(Row(chord: chord(sw, k), what: "Undo, again to redo")) }
        if let split = keys.split, splitLine(profile) != nil {
            tools.append(Row(chord: chord(sw, split[0]) + " " + KeyNames.label(split[1]), what: "Move the split"))
        }
        if let k = keys.dive { tools.append(Row(chord: chord(sw, k), what: "Deep dive")) }
        if let k = config.iceKey { tools.append(Row(chord: chord(sw, k), what: "ICE")) }
        if let k = config.hudKey { tools.append(Row(chord: chord(sw, k), what: "HUD")) }
        if let k = keys.help { tools.append(Row(chord: chord(sw, k), what: "This sheet")) }
        if overlay != nil { tools.append(Row(chord: KeyNames.glyphs(sw) + " held", what: "Key overlay")) }

        let profiles = config.keyedProfiles.sorted { ($0.profile.key!.lowercased(), $0.name) < ($1.profile.key!.lowercased(), $1.name) }
            .map { name, p in
                Row(chord: chord(p.modifier ?? keys.profile ?? [], p.key!), what: prettyName(name) + (name == profile ? " ●" : ""))
            }

        var moving: [Row] = []
        if config.isOn(config.slotMove), let mods = keys.slotMove {
            let slots = profile.flatMap { config.profiles[$0]?.slotOrder } ?? []
            moving = slots.enumerated().map { i, slot in Row(chord: chord(mods, "\(i + 1)"), what: prettyName(slot)) }
            if config.dragsToSlots { moving.append(Row(chord: KeyNames.glyphs(mods) + " drag", what: "Drop in a slot")) }
        }

        return [
            KeyGroup(title: "Switcher", rows: switching),
            KeyGroup(title: "Tools", rows: tools),
            KeyGroup(title: "Profiles", rows: profiles),
            KeyGroup(title: "Send to slot", rows: moving),
        ].filter { !$0.rows.isEmpty }
    }

    // For `kuromado keys` in a terminal.
    public var keySheetText: String {
        let width = keyGroups.flatMap(\.rows).map(\.chord.count).max() ?? 0
        return keyGroups.map { g in
            ([g.title.uppercased()] + g.rows.map { "  " + $0.chord.padding(toLength: width + 2, withPad: " ", startingAt: 0) + $0.what })
                .joined(separator: "\n")
        }.joined(separator: "\n\n")
    }

    public func showKeys() { platform.toggleKeySheet(keyGroups) }
}
