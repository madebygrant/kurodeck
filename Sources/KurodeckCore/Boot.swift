import Foundation

// One line of the HUD's boot log: a check Kurodeck makes as it starts.
public struct BootLine: Sendable, Equatable {
    public let label: String
    public let value: String
    public let ok: Bool

    public init(_ label: String, _ value: String, ok: Bool = true) {
        self.label = label
        self.value = value
        self.ok = ok
    }
}

extension Engine {
    // A bar is up to play the boot on; a corner panel or a hidden HUD skips it.
    public var hudBoots: Bool {
        guard let hud, hud.visible, case .bar = config.hud?.placement else { return false }
        return true
    }

    public func hudUses(_ item: String) -> Bool {
        let block = config.hud
        return ((block?.items ?? []) + (block?.middle ?? []) + (block?.right ?? [])).contains { $0.item == item }
    }

    // Permissions are checked only for what the HUD shows; the last line sums up.
    public func bootLines(hotkeyProblems: [String], trusted: Bool) -> [BootLine] {
        var missing: [String] = []
        if !trusted { missing.append("ACCESSIBILITY") }
        if hudUses("meeting") || hudUses("date"), platform.calendarDenied { missing.append("CALENDAR") }
        if hudUses("bluetooth"), platform.bluetoothDenied { missing.append("BLUETOOTH") }
        let mode = config.hud?.screen.map { [HudBlock.spanScreens, HudBlock.allScreens].contains($0) ? $0 : "ONE" } ?? "ONE"
        let keys = config.keyBindings.count
        var lines = [
            BootLine("SCREENS", "\(platform.screens.count) · \(mode.uppercased())"),
            BootLine("PROFILE", profile?.uppercased() ?? "NONE"),
            hotkeyProblems.isEmpty
                ? BootLine("HOTKEYS", "\(keys)")
                : BootLine("HOTKEYS", "\(keys) · \(hotkeyProblems.count) WON'T WORK", ok: false),
            missing.isEmpty ? BootLine("ACCESS", "OK") : BootLine("ACCESS", missing.joined(separator: " ") + " OFF", ok: false),
        ]
        let issues = lines.filter { !$0.ok }.count
        lines.append(issues == 0 ? BootLine("STATUS", "HUD ONLINE") : BootLine("STATUS", "\(issues) TO FIX", ok: false))
        return lines
    }
}
