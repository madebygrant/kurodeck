import AppKit

// One look for everything Kurodeck draws: the prompt, the key overlay and the
// effects. Near-black panels, a gold line, monospace type.
enum Theme {
    // The Triad gold. Text on it is dark: white on gold is too faint to read.
    static let accent = NSColor(srgbRed: 0xE3 / 255, green: 0xA8 / 255, blue: 0x3B / 255, alpha: 1)
    static let onAccent = NSColor(srgbRed: 0x14 / 255, green: 0x14 / 255, blue: 0x14 / 255, alpha: 1)
    static let danger = NSColor(srgbRed: 1, green: 0x3B / 255, blue: 0x6B / 255, alpha: 1)
    static let muted = NSColor(srgbRed: 0x7D / 255, green: 0x86 / 255, blue: 0x94 / 255, alpha: 1)
    static let soft = NSColor(srgbRed: 0xC3 / 255, green: 0xC9 / 255, blue: 0xD4 / 255, alpha: 1)
    static let panel = NSColor(srgbRed: 0x07 / 255, green: 0x09 / 255, blue: 0x0D / 255, alpha: 0.96)
    // Overlay cards sit over your windows, so a touch see-through.
    static let card = NSColor(srgbRed: 0x07 / 255, green: 0x09 / 255, blue: 0x0D / 255, alpha: 0.8)
    static let border = accent.withAlphaComponent(0.8)
    static let radius: CGFloat = 12

    // Nordwand Mono, bundled under the OFL (Resources/Fonts). The system
    // monospace stands in if the fonts didn't load.
    static func mono(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
        NSFont(name: "Nordwand-Mono-" + nordwandStyle(weight), size: size) ?? .monospacedSystemFont(ofSize: size, weight: weight)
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

    // Section labels, as the prompt's header reads: KURODECK  //  SWITCHER.
    static func header(_ section: String) -> String { "KURODECK  //  " + section }
}
