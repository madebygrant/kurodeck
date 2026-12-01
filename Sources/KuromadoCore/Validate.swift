extension Config {
    // Checked at load, or a typo surfaces on a keypress halfway through a profile switch.
    public func validate() throws {
        if let keys { try validateOldKeys(keys) }
        if let hud { try validateHud(hud) }
        // A peek of 0 counts every release as a peek, undoing every switch.
        if let after = peek?.after, !(after > 0 && after.isFinite) {
            throw ConfigError("\(usesFeatures ? "features.peek" : "peek.after") should be more than 0 seconds\(usesFeatures ? ", or false" : "")")
        }
        if let delay = overlay?.delay, !(delay >= 0 && delay.isFinite) {
            throw ConfigError("\(usesFeatures ? "features.overlay" : "overlay.delay") can't be negative")
        }
        if isOn(slotMove) && moveModifiers == nil {
            let on = usesFeatures ? "features.slotMove" : "slotMove"
            throw ConfigError(keys == nil ? "\(on) is on but no key is bound to move" : "\(on) is on but keys.slotMove is missing")
        }
        try checkCommandNames()

        let managed = Set(apps.values.map(\.app))
        for (i, rule) in (rules ?? []).enumerated() {
            try slot(rule.slot, "rules[\(i)]")
            if managed.contains(rule.app) {
                throw ConfigError("rules[\(i)]: \(rule.app) is in apps, so profiles place it; drop one or the other")
            }
        }

        guard profiles[defaultProfile] != nil else {
            throw ConfigError("defaultProfile '\(defaultProfile)' is not a profile")
        }
        for (ref, slot) in slots {
            for (field, v) in [("x", slot.x), ("y", slot.y), ("w", slot.w), ("h", slot.h)] {
                if let v, !(0...1).contains(v) {
                    throw ConfigError("slot '\(ref)' \(field) = \(v) is outside 0..1")
                }
            }
        }

        for (name, p) in profiles.sorted(by: { $0.key < $1.key }) {
            let at = "profile '\(name)'"
            if keys == nil, p.key != nil || p.modifier != nil {
                throw ConfigError("\(at) has a \(p.key != nil ? "key" : "modifier"); bind it in keys instead, as \"apply \(name)\"")
            }
            if let k = p.key, let keys {
                try key(k, "\(at) key")
                guard let mods = p.modifier ?? keys.profile else {
                    throw ConfigError("\(at) has no modifier and keys.profile is missing")
                }
                _ = try nonEmptyModifiers(mods, "\(at) modifier")
            }

            let sw = p.switcher
            try app(sw.anchor, "\(at) switcher.anchor")
            try slot(sw.anchorSlot, "\(at) switcher.anchorSlot")
            try slot(sw.otherSlot, "\(at) switcher.otherSlot")
            try slot(sw.fullSlot, "\(at) switcher.fullSlot")
            for ref in sw.apps { try app(ref, "\(at) switcher.apps") }
            if sw.apps.count > 9 {
                throw ConfigError("\(at) switcher.apps has \(sw.apps.count) apps; number keys stop at 9")
            }
            if let start = sw.start, !sw.apps.contains(start) {
                throw ConfigError("\(at) starts on '\(start)', which is not in its switcher apps")
            }
            for item in p.place ?? [] {
                try app(item.app, "\(at) place")
                try slot(item.slot, "\(at) place")
            }
            for s in p.slots ?? [] { try slot(s, "\(at) slots") }
            if let list = p.slots, let dup = list.first(where: { s in list.filter { $0 == s }.count > 1 }) {
                throw ConfigError("\(at) slots lists '\(dup)' twice")
            }
            if isOn(slotMove) && p.slotOrder.count > 9 {
                throw ConfigError("\(at) has \(p.slotOrder.count) slots for slot move; number keys stop at 9")
            }
            for ref in p.screens ?? [] where screens[ref] == nil {
                throw ConfigError("\(at) screens names unknown screen '\(ref)'")
            }
        }
        try checkCollisions()
    }

    // The older keys block's own fields, checked before they're bound.
    private func validateOldKeys(_ keys: Keys) throws {
        _ = try nonEmptyModifiers(keys.switcher, "keys.switcher")
        try key(keys.maximize, "keys.maximize")
        for (k, field) in [(keys.previous, "previous"), (keys.undo, "undo"), (keys.prompt, "prompt"), (keys.dive, "dive"),
                           (keys.ice, "ice"), (keys.hud, "hud"), (keys.help, "help")] {
            if let k { try key(k, "keys.\(field)") }
        }
        if let split = keys.split {
            guard split.count == 2, split[0].lowercased() != split[1].lowercased() else {
                throw ConfigError("keys.split needs two different keys: left (or up), then right (or down)")
            }
            for k in split { try key(k, "keys.split") }
        }
        if let mods = keys.profile { _ = try nonEmptyModifiers(mods, "keys.profile") }
        if let mods = keys.slotMove { _ = try nonEmptyModifiers(mods, "keys.slotMove") }
    }

    // A key whose command names a profile, app or slot that doesn't exist
    // would do nothing when pressed, with nobody told why.
    private func checkCommandNames() throws {
        let appNames = Set(profiles.values.flatMap(\.switcher.apps).flatMap { ref in
            [ref, prettyName(ref), apps[ref]?.app ?? ref].map { $0.lowercased() }
        })
        let slotNames = Set(profiles.values.flatMap { p in p.slotOrder.map { (p.labels?[$0] ?? $0).lowercased() } })
        for b in keyBindings {
            switch b.command {
            case let .apply(name) where profiles[name] == nil:
                throw ConfigError("\(b.purpose) applies '\(name)', which isn't a profile; there's \(profiles.keys.sorted().joined(separator: ", "))")
            case let .showApp(name) where !appNames.contains(name.lowercased()):
                throw ConfigError("\(b.purpose) switches to '\(name)', which no profile cycles")
            case let .moveTo(name) where !slotNames.contains(name.lowercased()):
                throw ConfigError("\(b.purpose) moves to '\(name)', which isn't a slot of any profile")
            default: break
            }
        }
    }

    // Two bindings on one combo: the second fails to register, and the key
    // silently does the first one's job.
    private func checkCollisions() throws {
        var combos: [String: String] = [:]
        for b in keyBindings {
            let set = (try? KeyNames.modifiers(b.modifiers)) ?? []
            let combo = Modifier.allCases.filter(set.contains).map(\.rawValue).joined(separator: "+") + "+" + b.key.lowercased()
            if let other = combos[combo] {
                throw ConfigError("\(combo) is bound twice: \(other) and \(b.purpose)")
            }
            combos[combo] = b.purpose
        }
    }

    private func validateHud(_ hud: HudBlock) throws {
        if let p = hud.position, !HudBlock.positions.contains(p) {
            throw ConfigError("hud.position '\(p)' should be one of \(HudBlock.positions.joined(separator: ", "))")
        }
        if hud.reserve != nil, case .corner = hud.placement {
            throw ConfigError("hud.reserve only applies to a bar (position top or bottom)")
        }
        if let ref = hud.screen, screens[ref] == nil { throw ConfigError("hud.screen names unknown screen '\(ref)'") }
        let lists = [("items", hud.items ?? []), ("right", hud.right ?? [])]
        for (list, items) in lists {
            for (i, item) in items.enumerated() {
                let at = "hud.\(list)[\(i)]"
                let kinds = [item.item, item.text, item.shell].compactMap { $0 }.count
                guard kinds == 1 else { throw ConfigError("\(at) needs exactly one of item, text or shell") }
                if let name = item.item, !HudItem.builtIns.contains(name) {
                    throw ConfigError("\(at) '\(name)' isn't a HUD item; there's \(HudItem.builtIns.joined(separator: ", "))")
                }
                if item.format != nil && !["time", "date", "meeting"].contains(item.item ?? "") {
                    throw ConfigError("\(at): format only applies to time, date and meeting")
                }
                if let every = item.every {
                    if item.shell == nil { throw ConfigError("\(at): every only applies to shell") }
                    if every < 1 { throw ConfigError("\(at).every must be at least 1 second") }
                }
                if let before = item.alertBefore {
                    if item.item != "meeting" { throw ConfigError("\(at): alertBefore only applies to meeting") }
                    if before < 0 { throw ConfigError("\(at).alertBefore can't be negative") }
                }
                if item.click != nil && item.popup != nil {
                    throw ConfigError("\(at) can have click or popup, not both: both act on a click")
                }
                if let tone = item.tone, !HudRow.Tone.allCases.map(\.rawValue).contains(tone) {
                    throw ConfigError("\(at).tone '\(tone)' should be plain, bright, accent, alert or muted")
                }
            }
        }
    }

    private func app(_ ref: String, _ field: String) throws {
        guard apps[ref] != nil else { throw ConfigError("\(field) names unknown app '\(ref)'") }
    }

    private func slot(_ ref: String, _ field: String) throws {
        guard slots[ref] != nil else { throw ConfigError("\(field) names unknown slot '\(ref)'") }
    }

    private func key(_ name: String, _ field: String) throws {
        guard KeyNames.code(name) != nil else { throw ConfigError("\(field) '\(name)' is not a key Kuromado knows") }
    }

    // An empty list would bind the bare key and take over typing.
    private func nonEmptyModifiers(_ names: [String], _ field: String) throws -> Set<Modifier> {
        let set: Set<Modifier>
        do { set = try KeyNames.modifiers(names) } catch let e as ConfigError {
            throw ConfigError("\(field): \(e.description)")
        }
        guard !set.isEmpty else { throw ConfigError("\(field) needs at least one modifier") }
        return set
    }
}
