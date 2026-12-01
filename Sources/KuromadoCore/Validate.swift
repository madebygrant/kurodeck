extension Config {
    // Checked at load, or a typo surfaces on a keypress halfway through a profile switch.
    public func validate() throws {
        _ = try nonEmptyModifiers(keys.switcher, "keys.switcher")
        try key(keys.maximize, "keys.maximize")
        if let k = keys.previous { try key(k, "keys.previous") }
        if let k = keys.undo { try key(k, "keys.undo") }
        if let k = keys.prompt { try key(k, "keys.prompt") }
        if let k = keys.dive { try key(k, "keys.dive") }
        if let k = keys.ice { try key(k, "keys.ice") }
        if let k = keys.hud { try key(k, "keys.hud") }
        if let k = keys.help { try key(k, "keys.help") }
        if let split = keys.split {
            guard split.count == 2, split[0].lowercased() != split[1].lowercased() else {
                throw ConfigError("keys.split needs two different keys: left (or up), then right (or down)")
            }
            for k in split { try key(k, "keys.split") }
        }
        if let hud { try validateHud(hud) }
        if let mods = keys.profile { _ = try nonEmptyModifiers(mods, "keys.profile") }
        if let mods = keys.slotMove { _ = try nonEmptyModifiers(mods, "keys.slotMove") }
        if let after = peek?.after, after < 0 {
            throw ConfigError("peek.after can't be negative")
        }
        if let delay = overlay?.delay, delay < 0 {
            throw ConfigError("overlay.delay can't be negative")
        }
        if isOn(slotMove) && keys.slotMove == nil {
            throw ConfigError("slotMove is on but keys.slotMove is missing")
        }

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
            if let k = p.key {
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

    // Two bindings on one combo: the second fails to register, and the key
    // silently does the first one's job.
    private func checkCollisions() throws {
        var combos: [String: String] = [:]
        for h in hotkeys {
            let set = (try? KeyNames.modifiers(h.modifiers)) ?? []
            let combo = Modifier.allCases.filter(set.contains).map(\.rawValue).joined(separator: "+") + "+" + h.key.lowercased()
            if let other = combos[combo] {
                throw ConfigError("\(combo) is bound twice: \(other) and \(h.purpose)")
            }
            combos[combo] = h.purpose
        }
    }

    // By name: the order profile keys are bound in.
    var keyedProfiles: [(name: String, profile: Profile)] {
        profiles.filter { $0.value.key != nil }.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
    }

    // Bound only with the feature on, so `enabled: false` keeps the key in the file.
    var iceKey: String? { isOn(ice) ? keys.ice : nil }
    var hudKey: String? { isOn(hud) ? keys.hud : nil }

    // Every hotkey the config binds, in the order the engine binds them.
    public var hotkeys: [(modifiers: [String], key: String, purpose: String)] {
        let sw = keys.switcher
        var out = (0..<maxSwitcherApps).map { (sw, "\($0 + 1)", "switcher app \($0 + 1)") }
        out += [(sw, "left", "switcher left"), (sw, "right", "switcher right"), (sw, keys.maximize, "maximize")]
        if let k = keys.previous { out.append((sw, k, "switcher previous")) }
        if let k = keys.undo { out.append((sw, k, "undo")) }
        if let k = keys.prompt { out.append((sw, k, "command prompt")) }
        if let k = keys.dive { out.append((sw, k, "deep dive")) }
        if let k = iceKey { out.append((sw, k, "ice")) }
        if let k = hudKey { out.append((sw, k, "hud")) }
        if let split = keys.split {
            out += [(sw, split[0], "split left"), (sw, split[1], "split right")]
        }
        if let k = keys.help { out.append((sw, k, "key sheet")) }
        for (name, p) in keyedProfiles {
            out.append((p.modifier ?? keys.profile ?? [], p.key!, "profile '\(name)'"))
        }
        if isOn(slotMove), let mods = keys.slotMove {
            out += (0..<maxSlotMoveKeys).map { (mods, "\($0 + 1)", "slot move \($0 + 1)") }
        }
        return out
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
