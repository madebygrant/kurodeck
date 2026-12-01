import CoreGraphics
import Foundation

// `save`: where the windows are now, written to the config as a profile.
extension Engine {
    // The config apps' on-screen windows, each in the slot it sits in or a new
    // one made to fit. A new profile takes the active one's switcher and has no
    // key; an existing one keeps everything but its `place`.
    func save(_ name: String) throws -> String {
        guard let text = platform.readConfig() else { throw CommandError("couldn't read the config file") }
        let active = profile.flatMap { config.profiles[$0] }
        guard let base = config.profiles[name] ?? active else { throw CommandError("no profile to take a switcher from") }
        // A layout profile has no `place` to replace, and writing one into it
        // is an unknown key.
        if config.profiles[name]?.labels != nil { throw CommandError("save can't write over a layout profile yet") }

        var used: Set<WinID> = []
        var candidates: [(ref: String, win: WindowInfo)] = []
        // Titled entries first, so an untitled one can't take their windows.
        let entries = config.apps.sorted { ($0.value.titleSuffix == nil ? 1 : 0, $0.key) < ($1.value.titleSuffix == nil ? 1 : 0, $1.key) }
        for (ref, entry) in entries {
            let reserved = entry.titleSuffix == nil ? config.reservedSuffixes(entry.app) : []
            for w in standardWindows(entry.app) where !used.contains(w.ref) {
                if let suffix = entry.titleSuffix, !w.title.hasSuffix(suffix) { continue }
                if entry.titleSuffix == nil, reserved.contains(where: { w.title.hasSuffix($0) }) { continue }
                used.insert(w.ref)
                candidates.append((ref, w))
            }
        }
        let onScreen = platform.onScreenFrames(Set(candidates.map(\.win.ref)))
        // The active profile's slots win a tie with lookalikes.
        let preferred = Set((active?.slotOrder ?? []) + [active?.switcher.anchorSlot, active?.switcher.otherSlot].compactMap { $0 })
        let slotNames = config.slots.keys.sorted { (preferred.contains($0) ? 0 : 1, $0) < (preferred.contains($1) ? 0 : 1, $1) }
        let slotFrames = slotNames.map { ($0, frame(ofSlot: $0)) }

        var place: [(app: String, slot: String)] = []
        var newSlots: [(name: String, slot: Slot)] = []
        for (ref, w) in candidates {
            guard let f = onScreen[w.ref] else { continue }
            let score = { (s: CGRect) in abs(f.minX - s.minX) + abs(f.minY - s.minY) + abs(f.width - s.width) + abs(f.height - s.height) }
            if let hit = slotFrames.filter({ inSlot(f, $0.1) }).min(by: { score($0.1) < score($1.1) }) {
                place.append((ref, hit.0))
            } else if let made = newSlots.first(where: { inSlot(f, config.frame(of: $0.slot, screens: platform.screens)) }) {
                place.append((ref, made.name))
            } else if let slot = slot(fitting: f) {
                let stem = name + ref.prefix(1).uppercased() + String(ref.dropFirst())
                var slotName = stem
                var n = 2
                while config.slots[slotName] != nil || newSlots.contains(where: { $0.name == slotName }) {
                    slotName = stem + "\(n)"
                    n += 1
                }
                newSlots.append((slotName, slot))
                place.append((ref, slotName))
            }
        }
        guard !place.isEmpty else { throw CommandError("none of the config's apps has a window on screen") }

        var out = text
        for (slotName, slot) in newSlots {
            out = try ConfigText.set(out, ["slots", slotName], to: Self.json(slot))
        }
        // Switcher apps keep reusing the switcher's window, as the profile had them.
        let reuse = Set((base.place ?? []).filter { $0.useSwitcherWindow == true }.map(\.app))
        let placeJSON = "[\n" + place.map {
            let flag = reuse.contains($0.app) ? ", \"useSwitcherWindow\": true" : ""
            return "  { \"app\": \(ConfigText.quoted($0.app)), \"slot\": \(ConfigText.quoted($0.slot))\(flag) },\n"
        }
            .joined() + "]"
        let existed = config.profiles[name] != nil
        if existed {
            out = try ConfigText.set(out, ["profiles", name, "place"], to: placeJSON)
        } else {
            out = try ConfigText.set(out, ["profiles", name], to: Self.json(newProfile: base, place: placeJSON))
        }
        do {
            _ = try Config.decode(Data(out.utf8))
        } catch {
            throw CommandError("not saved: the result wouldn't load (\(error))")
        }
        try platform.writeConfig(out)
        // The split the windows sit on comes with them.
        if !existed, let from = profile, case let shift = splitShift(from), shift != 0 {
            storeSplit(shift, for: name)
        }
        let made = newSlots.isEmpty ? "" : ", \(newSlots.count) new slot\(newSlots.count == 1 ? "" : "s")"
        let bind = config.keys == nil ? "bind \"apply \(name)\" in keys" : "add a key to bind it"
        let how = existed ? "" : "; `apply \(name)` or \(bind)"
        return "Saved \(name): \(place.count) window\(place.count == 1 ? "" : "s")\(made)\(how)"
    }

    // The slot whose frame is `f`, on the screen holding most of it.
    private func slot(fitting f: CGRect) -> Slot? {
        func area(_ s: ScreenInfo) -> CGFloat {
            let r = s.frame.intersection(f)
            return r.isNull ? 0 : r.width * r.height
        }
        guard let screen = platform.screens.max(by: { area($0) < area($1) }), area(screen) > 0 else { return nil }
        let ref = config.screens.sorted { $0.key < $1.key }.first { screen.name.contains($0.value) }?.key ?? screen.name
        let i = config.screenInsets?[ref] ?? Insets()
        let gap = config.gap ?? 0
        let u = screen.usable
        let x0 = u.minX + (i.left ?? 0), y0 = u.minY + (i.top ?? 0)
        let w0 = u.width - (i.left ?? 0) - (i.right ?? 0), h0 = u.height - (i.top ?? 0) - (i.bottom ?? 0)
        func frac(_ v: Double) -> Double { (min(max(v, 0), 1) * 1000).rounded() / 1000 }
        let x = frac((f.minX - gap - x0) / w0), y = frac((f.minY - gap - y0) / h0)
        return Slot(screen: ref, x: x, y: y, w: min(frac((f.width + 2 * gap) / w0), 1 - x),
                    h: min(frac((f.height + 2 * gap) / h0), 1 - y))
    }

    private static func number(_ v: Double) -> String {
        v == v.rounded() ? String(Int(v)) : String(format: "%g", v)
    }

    static func json(_ slot: Slot) -> String {
        var parts = ["\"screen\": \(ConfigText.quoted(slot.screen))"]
        for (k, v) in [("x", slot.x), ("y", slot.y), ("w", slot.w), ("h", slot.h)] {
            if let v { parts.append("\"\(k)\": \(number(v))") }
        }
        return "{ " + parts.joined(separator: ", ") + " }"
    }

    private static func json(newProfile p: Profile, place: String) -> String {
        let sw = p.switcher
        var lines: [String] = []
        if let screens = p.screens, !screens.isEmpty {
            lines.append("\"screens\": [" + screens.map(ConfigText.quoted).joined(separator: ", ") + "],")
        }
        var switcher = [
            "\"anchor\": \(ConfigText.quoted(sw.anchor)), \"anchorSlot\": \(ConfigText.quoted(sw.anchorSlot)),",
            "\"otherSlot\": \(ConfigText.quoted(sw.otherSlot)), \"fullSlot\": \(ConfigText.quoted(sw.fullSlot)),",
            "\"apps\": [" + sw.apps.map(ConfigText.quoted).joined(separator: ", ") + "],",
        ]
        if let start = sw.start { switcher.append("\"start\": \(ConfigText.quoted(start)),") }
        lines.append("\"switcher\": {\n" + switcher.map { "  " + $0 }.joined(separator: "\n") + "\n},")
        lines.append("\"place\": " + place + ",")
        let body = lines.joined(separator: "\n").split(separator: "\n", omittingEmptySubsequences: false).map { "  " + $0 }
        return "{\n" + body.joined(separator: "\n") + "\n}"
    }
}
