import CoreGraphics
import Foundation

// The split keys, `find` and `save`: arranging by hand, then keeping it.
extension Engine {
    // MARK: Split

    static let splitStep = 0.05

    static func splitKey(_ profile: String) -> String { "split." + profile }

    func splitShift(_ profile: String) -> Double {
        if let s = splitShifts[profile] { return s }
        let s = platform.storedNumber(Self.splitKey(profile)) ?? 0
        splitShifts[profile] = s
        return s
    }

    func splitLine(_ profile: String?) -> (SplitLine, SwitcherBlock)? {
        guard let profile, let block = config.profiles[profile]?.switcher,
              let a = config.slots[block.anchorSlot], let o = config.slots[block.otherSlot],
              let line = SplitLine(a, o)
        else { return nil }
        return (line, block)
    }

    // -1 left (or up), 1 right (or down), 0 back to the config's. Windows in
    // either slot follow, whichever app they belong to.
    func split(_ step: Int) {
        guard let name = profile, let (line, block) = splitLine(name) else { return }
        let old = splitShift(name)
        let raw = step == 0 ? 0 : old + Double(step) * Self.splitStep
        let new = (min(max(raw, line.range.lowerBound), line.range.upperBound) * 1000).rounded() / 1000
        guard new != old else { return }
        // Gathered before any moves, while CoreGraphics still has the old frames.
        let moves = [block.anchorSlot, block.otherSlot].map { slot in
            let before = frame(ofSlot: slot)
            return (slot, platform.onScreenWindows(meeting: before).filter { inSlot($0.frame, before) }.map(\.ref))
        }
        splitShifts[name] = new
        platform.storeNumber(new == 0 ? nil : new, Self.splitKey(name))
        // Undo would put windows back on the old line while the line stays moved.
        forgetUndo()
        for (slot, refs) in moves {
            let target = frame(ofSlot: slot)
            for ref in refs { place(ref, in: target) }
        }
        stateChanged()
    }

    // Close enough to count as placed there: Ghostty snaps its size to its cell grid.
    func inSlot(_ f: CGRect, _ slot: CGRect) -> Bool {
        abs(f.minX - slot.minX) <= 8 && abs(f.minY - slot.minY) <= 8
            && abs(f.width - slot.width) <= 40 && abs(f.height - slot.height) <= 40
    }

    // MARK: Find

    // "App · title", numbered where two read the same, frontmost first.
    func findables() -> [(label: String, ref: WinID)] {
        if let c = findCache, scheduler.now - c.at < 2 { return c.list }
        let base = platform.allWindows().map { app, w in
            let title = w.title.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
            return (label: title.isEmpty || title == app ? app : "\(app) · \(title)", ref: w.ref)
        }
        var counts: [String: Int] = [:]
        for w in base { counts[w.label.lowercased(), default: 0] += 1 }
        let list = base.map { w in counts[w.label.lowercased()]! > 1 ? (label: "\(w.label) \(w.ref)", ref: w.ref) : w }
        findCache = (scheduler.now, list)
        return list
    }

    // A whole line from the list picks that window; otherwise every word must appear.
    func found(_ query: String) -> [(label: String, ref: WinID)] {
        let list = findables()
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        if let exact = list.first(where: { $0.label.lowercased() == q }) { return [exact] }
        let words = q.split(separator: " ").filter { $0 != "·" }
        return list.filter { w in words.allSatisfy { w.label.lowercased().contains($0) } }
    }

    func focusFound(_ query: String) {
        guard let hit = found(query).first else { return }
        findCache = nil
        platform.focus(hit.ref)
    }

    // MARK: Save

    // The config apps' on-screen windows, each in the slot it sits in or a new
    // one made to fit. A new profile takes the active one's switcher and has no
    // key; an existing one keeps everything but its `place`.
    func save(_ name: String) throws -> String {
        guard let text = platform.readConfig() else { throw CommandError("couldn't read the config file") }
        let active = profile.flatMap { config.profiles[$0] }
        guard let base = config.profiles[name] ?? active else { throw CommandError("no profile to take a switcher from") }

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
                var slotName = name + ref.prefix(1).uppercased() + ref.dropFirst()
                var n = 2
                while config.slots[slotName] != nil || newSlots.contains(where: { $0.name == slotName }) {
                    slotName = name + ref.prefix(1).uppercased() + ref.dropFirst() + "\(n)"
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
        let placeJSON = "[\n" + place.map { "  { \"app\": \(ConfigText.quoted($0.app)), \"slot\": \(ConfigText.quoted($0.slot)) },\n" }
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
            platform.storeNumber(shift, Self.splitKey(name))
        }
        let made = newSlots.isEmpty ? "" : ", \(newSlots.count) new slot\(newSlots.count == 1 ? "" : "s")"
        let how = existed ? "" : "; `apply \(name)` or add a key to bind it"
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
