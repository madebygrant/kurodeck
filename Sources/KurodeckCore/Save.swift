import CoreGraphics
import Foundation

// `save`: where the windows are now, written to the config as a profile.
extension Engine {
    // A new profile takes the active one's layout, anchor and cycle; an
    // existing one keeps its own. Either way `also` becomes the other apps'
    // windows, each in the region or custom slot it sits in, or a new slot.
    func save(_ name: String) throws -> String {
        guard let text = platform.readConfig() else { throw CommandError("couldn't read the config file") }
        let existed = config.profiles[name] != nil
        guard let baseName = existed ? name : profile, let base = config.profiles[baseName] else {
            throw CommandError("no profile to take a layout from")
        }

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
        guard candidates.contains(where: { onScreen[$0.win.ref] != nil }) else {
            throw CommandError("none of the config's apps has a window on screen")
        }
        // The layout places one window each of these itself, in its own
        // regions; their other windows go in `also` like anyone's.
        let owned = Set([base.switcher.anchor] + base.switcher.apps)
        let layoutFrames = [base.switcher.anchorSlot, base.switcher.otherSlot, base.switcher.fullSlot].map(frame(ofSlot:))
        // Per owned app, the window in the layout's regions, else its first.
        func inLayout(_ win: WinID) -> Bool { onScreen[win].map { f in layoutFrames.contains { inSlot(f, $0) } } ?? false }
        var layoutsOwn: [String: WinID] = [:]
        for (ref, w) in candidates where owned.contains(ref) {
            if let kept = layoutsOwn[ref], inLayout(kept) || !inLayout(w.ref) { continue }
            layoutsOwn[ref] = w.ref
        }
        // A region on a screen that isn't connected sits on the first screen
        // instead, where it would tie with that screen's real regions.
        func connected(_ slot: String) -> Bool {
            guard let s = config.slots[slot], let spec = config.screens[s.screen] else { return true }
            return platform.screens.contains { $0.name.contains(spec) }
        }

        // On a tie (full and the screen's own region share a frame), the
        // regions the profile already uses win, then the base's over custom slots.
        let lowered = Set(config.profiles.values.flatMap(\.labels.keys))
        let rank = { (slot: String) in (base.slotOrder.firstIndex(of: slot) ?? .max, slot) }
        let targets = base.labels.filter { connected($0.key) }.sorted { rank($0.key) < rank($1.key) }
            .map { (name: $0.value, frame: frame(ofSlot: $0.key)) }
            + config.slots.keys.filter { !lowered.contains($0) && connected($0) }.sorted().map { (name: $0, frame: frame(ofSlot: $0)) }

        var also: [(app: String, regions: [String])] = []
        var newSlots: [(name: String, slot: Slot)] = []
        func add(_ ref: String, _ region: String) {
            if let i = also.firstIndex(where: { $0.app == ref }) { also[i].regions.append(region) } else { also.append((ref, [region])) }
        }
        for (ref, w) in candidates {
            guard let f = onScreen[w.ref] else { continue }
            if layoutsOwn[ref] == w.ref { continue }
            let score = { (s: CGRect) in abs(f.minX - s.minX) + abs(f.minY - s.minY) + abs(f.width - s.width) + abs(f.height - s.height) }
            if let hit = targets.filter({ inSlot(f, $0.frame) }).min(by: { score($0.frame) < score($1.frame) }) {
                add(ref, hit.name)
            } else if let made = newSlots.first(where: { inSlot(f, config.frame(of: $0.slot, screens: platform.screens)) }) {
                add(ref, made.name)
            } else if let slot = slot(fitting: f) {
                let stem = name + ref.prefix(1).uppercased() + String(ref.dropFirst())
                var slotName = stem
                var n = 2
                while config.slots[slotName] != nil || newSlots.contains(where: { $0.name == slotName }) {
                    slotName = stem + "\(n)"
                    n += 1
                }
                newSlots.append((slotName, slot))
                add(ref, slotName)
            }
        }

        // Over an existing profile, apps with nothing on screen (hidden, on
        // another Space, quit) keep their entries rather than drop out.
        if existed {
            let seen = Set(candidates.filter { onScreen[$0.win.ref] != nil }.map { $0.ref.lowercased() })
            for (ref, regions) in (base.spec.also ?? [:]).sorted(by: { $0.key < $1.key })
            where !seen.contains(ref.lowercased()) && !also.contains(where: { $0.app.lowercased() == ref.lowercased() }) {
                also.append((ref, regions.list))
            }
        }

        var out = text
        if !newSlots.isEmpty, (try? ConfigText.set(out, ["slots", "_"], to: "{}")) == nil {
            out = try ConfigText.set(out, ["slots"], to: "{}")
        }
        for (slotName, slot) in newSlots {
            out = try ConfigText.set(out, ["slots", slotName], to: Self.json(slot))
        }
        let alsoJSON = "{ " + also.map { a in
            let regions = a.regions.count == 1 ? ConfigText.quoted(a.regions[0])
                : "[" + a.regions.map(ConfigText.quoted).joined(separator: ", ") + "]"
            return "\(ConfigText.quoted(a.app)): \(regions)"
        }.joined(separator: ", ") + " }"
        if existed {
            out = try ConfigText.set(out, ["profiles", name, "also"], to: alsoJSON)
        } else {
            out = try ConfigText.set(out, ["profiles", name], to: Self.json(newProfile: base.spec, also: alsoJSON))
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
        let count = also.reduce(0) { $0 + $1.regions.count }
        let made = newSlots.isEmpty ? "" : ", \(newSlots.count) new slot\(newSlots.count == 1 ? "" : "s")"
        let how = existed ? "" : "; `apply \(name)` or bind \"apply \(name)\" in keys"
        return "Saved \(name): \(count) other window\(count == 1 ? "" : "s")\(made)\(how)"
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

    private static func json(newProfile p: ProfileSpec, also: String) -> String {
        func list(_ l: [String]) -> String { "[" + l.map(ConfigText.quoted).joined(separator: ", ") + "]" }
        let layout: String
        switch p.layout {
        case let .preset(name): layout = ConfigText.quoted(name)
        case let .split(kind, ratio, bottom):
            layout = "{ \"split\": \(ConfigText.quoted(kind))" + (ratio.map { ", \"ratio\": \(number($0))" } ?? "")
                + (bottom.map { ", \"bottom\": \(number($0))" } ?? "") + " }"
        }
        var lines = ["\"screen\": \(ConfigText.quoted(p.screen)), \"layout\": \(layout),",
                     "\"anchor\": \(ConfigText.quoted(p.anchor)),"]
        if let side = p.anchorSide { lines.append("\"anchorSide\": \(ConfigText.quoted(side)),") }
        if let cycle = p.cycle, !cycle.isEmpty { lines.append("\"cycle\": \(list(cycle)),") }
        if let start = p.start { lines.append("\"start\": \(ConfigText.quoted(start)),") }
        if let screens = p.screens, !screens.isEmpty { lines.append("\"screens\": \(list(screens)),") }
        lines.append("\"also\": \(also),")
        return "{\n" + lines.map { "  " + $0 }.joined(separator: "\n") + "\n}"
    }
}
