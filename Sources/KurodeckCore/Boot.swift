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

// When a boot at login plays. The desktop is still drawing and the bar's
// screen may not be connected yet, so it waits until a few seconds after
// launch and a moment after the last screen change, but no longer than `cap`.
public enum LoginBoot: Equatable {
    case now
    case wait(Double)
    case giveUp

    // Launched this soon after the Mac started is taken as launched at login;
    // a relaunch in those minutes just waits a few seconds too.
    public static let window = 300.0
    static let settle = 4.0, screenSettle = 2.0, cap = 15.0

    // Seconds since launch and since the last screen change; `canBoot` is
    // whether there's a bar to boot yet.
    public static func decide(sinceLaunch: Double, sinceScreenChange: Double?, canBoot: Bool) -> LoginBoot {
        let left = cap - sinceLaunch
        guard left > 0 else { return canBoot ? .now : .giveUp }
        let quiet = max(settle - sinceLaunch, screenSettle - (sinceScreenChange ?? .infinity))
        if quiet <= 0 { return canBoot ? .now : .wait(left) }
        return .wait(min(quiet, left))
    }
}
