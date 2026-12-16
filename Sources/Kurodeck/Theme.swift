import AppKit
import KurodeckCore

// One look for everything Kurodeck draws: the prompt, the key overlay and the
// effects. Near-black panels, an accent line, monospace type.
enum Theme {
    // Set from the config's `theme` on each load. Windows built before a
    // change keep the old colours until they're rebuilt.
    @MainActor static var palette = Palette.standard

    @MainActor static var accent: NSColor { color(palette.accent) }
    @MainActor static var onAccent: NSColor { color(palette.onAccent) }
    @MainActor static var danger: NSColor { color(palette.danger) }
    @MainActor static var muted: NSColor { color(palette.muted) }
    @MainActor static var soft: NSColor { color(palette.soft) }
    @MainActor static var bright: NSColor { color(palette.bright) }
    @MainActor static var panel: NSColor { color(palette.panel, alpha: 0.96) }
    // Overlay cards sit over your windows, so a touch see-through.
    @MainActor static var card: NSColor { color(palette.panel, alpha: 0.8) }
    @MainActor static var border: NSColor { accent.withAlphaComponent(0.8) }
    static let radius: CGFloat = 12

    // A gauge's small label, from `theme.labelSize`; set on each load.
    @MainActor static var labelSize: CGFloat = 8
    // The config's `theme.font`, when installed; set on each load.
    @MainActor static var family: String? { didSet { fonts = [:] } }
    // Looking a family up costs about 40 times a lookup by name, and the bar
    // asks for its fonts on every redraw.
    @MainActor private static var fonts: [Int: NSFont] = [:]

    // The family's nearest weight, else Nordwand Mono, bundled under the OFL
    // (Resources/Fonts). The system monospace stands in if those didn't load.
    @MainActor
    static func mono(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
        let key = Int((size * 10).rounded()) * 16 + managerWeight(weight)
        if let f = fonts[key] { return f }
        let f = family.flatMap { NSFontManager.shared.font(withFamily: $0, traits: [], weight: managerWeight(weight), size: size) }
            ?? NSFont(name: "Nordwand-Mono-" + nordwandStyle(weight), size: size) ?? .monospacedSystemFont(ofSize: size, weight: weight)
        fonts[key] = f
        return f
    }

    static func installed(_ family: String) -> Bool { NSFontManager.shared.availableMembers(ofFontFamily: family) != nil }

    // NSFontManager's 0...15 scale: 5 is regular, 9 bold.
    private static func managerWeight(_ weight: NSFont.Weight) -> Int {
        switch weight {
        case ..<NSFont.Weight.medium: 5
        case ..<NSFont.Weight.semibold: 6
        case ..<NSFont.Weight.bold: 8
        default: 9
        }
    }

    private static func nordwandStyle(_ weight: NSFont.Weight) -> String {
        // Only these four weights ship.
        switch weight {
        case ..<NSFont.Weight.medium: "Regular"
        case ..<NSFont.Weight.semibold: "Medium"
        case ..<NSFont.Weight.bold: "SemiBold"
        default: "Bold"
        }
    }

    // The menu bar mark in gold, glowing, where a header would say KURODECK.
    @MainActor
    static func mark(_ size: CGFloat) -> NSImageView {
        let v = NSImageView(image: StatusIcon.mark(accent))
        v.imageScaling = .scaleProportionallyUpOrDown
        v.frame.size = NSSize(width: size, height: size)
        v.wantsLayer = true
        v.layer?.shadowColor = accent.cgColor
        v.layer?.shadowRadius = 3
        v.layer?.shadowOpacity = 0.6
        v.layer?.shadowOffset = .zero
        v.layer?.masksToBounds = false
        return v
    }

    private static func color(_ c: RGB, alpha: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: c.r, green: c.g, blue: c.b, alpha: alpha)
    }

    // Section labels, as the prompt's header reads: KURODECK  //  SWITCHER.
    static func header(_ section: String) -> String { "KURODECK  //  " + section }
}
