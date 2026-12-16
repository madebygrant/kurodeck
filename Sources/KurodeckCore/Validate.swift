import Foundation

extension Config {
    // Checked at load, or a typo surfaces on a keypress halfway through a profile switch.
    public func validate() throws {
        if let hud { try validateHud(hud) }
        // A relative root would resolve against wherever Kurodeck happened to start.
        if let root = music?.root, !(root as NSString).expandingTildeInPath.hasPrefix("/") {
            throw ConfigError("music.root '\(root)' should be a full path or start with ~")
        }
        // A peek of 0 counts every release as a peek, undoing every switch.
        if let after = peek?.after, !(after > 0 && after.isFinite) {
            throw ConfigError("features.peek should be more than 0 seconds, or false")
        }
        if let delay = overlay?.delay, !(delay >= 0 && delay.isFinite) {
            throw ConfigError("features.overlay can't be negative")
        }
        if isOn(slotMove) && moveModifiers == nil {
            throw ConfigError("features.slotMove is on but no key is bound to move")
        }
        try checkCommandNames()

        for (ref, entry) in apps {
            if let color = entry.color, RGB(hex: color) == nil {
                throw ConfigError("apps.\(ref).color '\(color)' should be a colour like \"#5CC8FF\"")
            }
            if let tag = entry.tag, tag.trimmingCharacters(in: .whitespaces).isEmpty {
                throw ConfigError("apps.\(ref).tag is empty; give a short word like \"WORK\"")
            }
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

        // Lowering already checked names and slots; these limits are the keys'.
        for (name, p) in profiles.sorted(by: { $0.key < $1.key }) {
            let at = "profiles.\(name)"
            if p.switcher.apps.count > 9 {
                throw ConfigError("\(at).cycle has \(p.switcher.apps.count) apps; number keys stop at 9")
            }
            if isOn(slotMove) && p.slotOrder.count > 9 {
                throw ConfigError("\(at) has \(p.slotOrder.count) regions for slot move; number keys stop at 9")
            }
            for ref in p.screens ?? [] where screens[ref] == nil {
                throw ConfigError("\(at).screens names unknown screen '\(ref)'")
            }
        }
        try checkCollisions()
    }

    // A key whose command names a profile, app or slot that doesn't exist
    // would do nothing when pressed, with nobody told why.
    private func checkCommandNames() throws {
        let appNames = Set(profiles.values.flatMap(\.switcher.apps).flatMap { ref in
            [ref, prettyName(ref), apps[ref]?.app ?? ref].map { $0.lowercased() }
        })
        let slotNames = Set(profiles.values.flatMap { p in p.slotOrder.map { (p.labels[$0] ?? $0).lowercased() } })
        for b in keyBindings {
            switch b.command {
            case let .apply(name) where profiles[name] == nil:
                throw ConfigError("\(b.purpose) applies '\(name)', which isn't a profile; there's \(profiles.keys.sorted().joined(separator: ", "))")
            case let .showApp(name) where !appNames.contains(name.lowercased()):
                throw ConfigError("\(b.purpose) switches to '\(name)', which no profile cycles")
            case let .send(ref) where apps[ref]?.profileDir == nil:
                throw ConfigError("\(b.purpose) sends to '\(ref)', which isn't an apps entry with a profileDir")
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
        if hud.followMenuBar != nil, hud.position != "top" {
            throw ConfigError("hud.followMenuBar only applies to a bar at the top (position top)")
        }
        if hud.reserve != nil, case .corner = hud.placement {
            throw ConfigError("hud.reserve only applies to a bar (position top or bottom)")
        }
        if let ref = hud.screen, [HudBlock.allScreens, HudBlock.spanScreens].contains(ref) {
            if case .corner = hud.placement { throw ConfigError("hud.screen '\(ref)' only applies to a bar (position top or bottom)") }
            if screens[ref] != nil {
                throw ConfigError("hud.screen '\(ref)' means every screen; rename the screens entry '\(ref)' to use it as a screen")
            }
        } else if let ref = hud.screen, screens[ref] == nil {
            throw ConfigError("hud.screen names unknown screen '\(ref)'")
        }
        if hud.middle != nil, hud.screen != HudBlock.spanScreens {
            throw ConfigError("hud.middle only applies with screen \"span\"; put these in items or right")
        }
        let lists = [("items", hud.items ?? []), ("middle", hud.middle ?? []), ("right", hud.right ?? [])]
        for (list, items) in lists {
            for (i, item) in items.enumerated() {
                let at = item.source ?? "hud.\(list)[\(i)]"
                let kinds = [item.item, item.text, item.shell, item.push].compactMap { $0 }.count
                guard kinds == 1 else { throw ConfigError("\(at) needs exactly one of item, text, shell or push") }
                if let push = item.push, push.isEmpty || !push.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }) {
                    throw ConfigError("\(at).push '\(push)' should be letters, digits, - and _, as `kurodeck set` takes it")
                }
                for (key, rule) in [("hideWhen", item.hideWhen), ("quietWhen", item.quietWhen)] {
                    guard let rule else { continue }
                    if item.text != nil { throw ConfigError("\(at): \(key) doesn't apply to text, which never changes") }
                    let r = rule.trimmingCharacters(in: .whitespaces)
                    if r.isEmpty { throw ConfigError("\(at).\(key) is empty; give a value like \"0\" or a test like \"< 80\"") }
                    if let (op, limit) = Hud.hideComparison(r), limit.isNaN {
                        throw ConfigError("\(at).\(key) '\(rule)' needs a number after \(op)")
                    }
                }
                if let name = item.item, !HudItem.builtIns.contains(name) {
                    throw ConfigError("\(at) '\(name)' isn't a HUD item; there's \(HudItem.builtIns.joined(separator: ", "))")
                }
                if item.format != nil && !["time", "date", "meeting"].contains(item.item ?? "") {
                    throw ConfigError("\(at): format only applies to time, date and meeting")
                }
                if item.item == "badge" && item.app == nil { throw ConfigError("\(at): badge needs app, the name under its Dock icon") }
                if item.app != nil && !["badge", "agents"].contains(item.item ?? "") {
                    throw ConfigError("\(at): app only applies to badge and agents")
                }
                if let done = item.doneFor {
                    if item.item != "agents" { throw ConfigError("\(at): doneFor only applies to agents") }
                    if done < 0 { throw ConfigError("\(at).doneFor can't be negative") }
                }
                if let every = item.every {
                    if item.shell == nil && item.item != "badge" { throw ConfigError("\(at): every only applies to shell and badge") }
                    if every < 1 { throw ConfigError("\(at).every must be at least 1 second") }
                }
                if let before = item.alertBefore {
                    if item.item != "meeting" { throw ConfigError("\(at): alertBefore only applies to meeting") }
                    if before < 0 { throw ConfigError("\(at).alertBefore can't be negative") }
                }
                if let below = item.alertBelow {
                    if item.item != "battery" { throw ConfigError("\(at): alertBelow only applies to battery") }
                    if !(0...100).contains(below) { throw ConfigError("\(at).alertBelow should be 0 to 100") }
                }
                if let above = item.alertAbove {
                    if item.meter != true && !["volume", "battery", "wifi"].contains(item.item ?? "") {
                        throw ConfigError("\(at): alertAbove only applies to a gauge: volume, battery, wifi or a meter")
                    }
                    if !(0...100).contains(above) { throw ConfigError("\(at).alertAbove should be 0 to 100") }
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

    // A rule's slot is a region, taken from whichever profile is on, or a custom slot.
    private func slot(_ ref: String, _ field: String) throws {
        let regions = Set(profiles.values.flatMap(\.labels.values))
        guard slots[ref] != nil || regions.contains(ref) else { throw ConfigError("\(field) names unknown slot '\(ref)'") }
    }
}
