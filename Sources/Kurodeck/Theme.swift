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

    private static func color(_ c: RGB, alpha: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: c.r, green: c.g, blue: c.b, alpha: alpha)
    }

    // Section labels, as the prompt's header reads: KURODECK  //  SWITCHER.
    static func header(_ section: String) -> String { "KURODECK  //  " + section }
}
