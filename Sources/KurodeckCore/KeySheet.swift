// Every key the config binds, grouped and named for the active profile.
extension Engine {
    public var keyGroups: [KeyGroup] {
        typealias Row = KeyGroup.Row
        func chord(_ b: KeyBinding) -> String { KeyNames.glyphs(b.modifiers) + KeyNames.label(b.key) }
        func row(_ c: Command, _ what: String) -> Row? { config.binding(for: c).map { Row(chord: chord($0), what: what) } }
        // Two keys on the same modifiers share a row: ⌃⌥← →.
        func pair(_ a: Command, _ b: Command, _ what: String) -> [Row] {
            guard let x = config.binding(for: a), let y = config.binding(for: b) else { return [row(a, what), row(b, what)].compactMap { $0 } }
            if x.modifiers == y.modifiers { return [Row(chord: chord(x) + " " + KeyNames.label(y.key), what: what)] }
            return [Row(chord: chord(x), what: what), Row(chord: chord(y), what: what)]
        }
        let held = KeyNames.glyphs(config.switchModifiers ?? [])

        var switching = (switcher.block?.apps ?? []).enumerated().compactMap { i, ref in row(.show(i + 1), prettyName(ref)) }
        switching += pair(.cycle(-1), .cycle(1), "Previous, next app")
        switching += [row(.maximize, "Fill the screen"), row(.previous, "Back to the last app")].compactMap { $0 }
        if config.isOn(config.peek), config.switchModifiers != nil { switching.append(Row(chord: held + "1 held", what: "Peek, back on release")) }

        var tools = [row(.prompt, "Command prompt"), row(.launcher, "Open an app"), row(.windows, "Pick a window"), row(.mic, "Mute or unmute the mic"), row(.undo, "Undo, again to redo")].compactMap { $0 }
        if splitLine(profile) != nil { tools += pair(.split(-1), .split(1), "Move the split") }
        tools += [row(.dive, "Deep dive"), row(.ice, "ICE"), row(.hud, "HUD"), row(.keys, "This sheet")].compactMap { $0 }
        // Anything else bound, by the command it runs.
        for b in config.keyBindings where !Self.sheetCovers(b.command) { tools.append(Row(chord: chord(b), what: b.command.text)) }
        if overlay != nil, config.switchModifiers != nil { tools.append(Row(chord: held + " held", what: "Key overlay")) }

        let profiles = config.keyBindings.compactMap { b -> (String, KeyBinding)? in
            if case let .apply(name) = b.command { return (name, b) }
            return nil
        }.sorted { ($0.1.key.lowercased(), $0.0) < ($1.1.key.lowercased(), $1.0) }
            .map { name, b in Row(chord: chord(b), what: prettyName(name) + (name == profile ? " ●" : "")) }

        var moving: [Row] = []
        if config.isOn(config.slotMove) {
            moving = slotLabels.enumerated().compactMap { i, slot in row(.move(i + 1), prettyName(slot)) }
            if config.dragsToSlots, let mods = config.moveModifiers { moving.append(Row(chord: KeyNames.glyphs(mods) + " drag", what: "Drop in a slot")) }
        }

        var music = [row(.music(.pick), "Pick a folder"), row(.music(.toggle), "Play, pause")].compactMap { $0 }
        music += pair(.music(.previous), .music(.next), "Previous, next track")
        if let r = row(.music(.shuffle), "Shuffle") { music.append(r) }

        return [
            KeyGroup(title: "Switcher", rows: switching),
            KeyGroup(title: "Tools", rows: tools),
            KeyGroup(title: "Music", rows: music),
            KeyGroup(title: "Profiles", rows: profiles),
            KeyGroup(title: "Send to slot", rows: moving),
        ].filter { !$0.rows.isEmpty }
    }

    // The commands the sheet gives a row of their own.
    private static func sheetCovers(_ c: Command) -> Bool {
        switch c {
        case .show, .move, .apply, .cycle(-1), .cycle(1), .maximize, .previous, .prompt, .launcher, .windows, .mic, .undo, .split(-1), .split(1),
             .dive, .ice, .hud, .keys, .music: true
        default: false
        }
    }

    // For `kurodeck keys` in a terminal.
    public var keySheetText: String {
        let width = keyGroups.flatMap(\.rows).map(\.chord.count).max() ?? 0
        return keyGroups.map { g in
            ([g.title.uppercased()] + g.rows.map { "  " + $0.chord.padding(toLength: width + 2, withPad: " ", startingAt: 0) + $0.what })
                .joined(separator: "\n")
        }.joined(separator: "\n\n")
    }

    public func showKeys() { platform.toggleKeySheet(keyGroups) }
}
