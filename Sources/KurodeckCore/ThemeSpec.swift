import Foundation

public struct RGB: Sendable, Equatable {
    public var r, g, b: Double

    public init(_ hex: UInt32) {
        r = Double(hex >> 16 & 0xFF) / 255
        g = Double(hex >> 8 & 0xFF) / 255
        b = Double(hex & 0xFF) / 255
    }

    public init?(hex text: String) {
        let digits = text.hasPrefix("#") ? text.dropFirst() : Substring(text)
        // UInt32(_:radix:) takes a leading + or -, which isn't a colour.
        guard digits.count == 6, digits.allSatisfy(\.isHexDigit), let n = UInt32(digits, radix: 16) else { return nil }
        self.init(n)
    }
}

// `panel` is opaque here; the app adds the see-through. It should stay dark:
// the dive's dimming and scanlines are drawn for a dark panel.
public struct Palette: Sendable, Equatable {
    public var accent, onAccent, danger, muted, soft, bright, panel: RGB

    public static let presets: [String: Palette] = [
        // Dark text on the accent: white on a bright accent is too faint.
        "kuro": Palette(accent: RGB(0xE3A83B), onAccent: RGB(0x141414), danger: RGB(0xFF3B6B),
                        muted: RGB(0x7D8694), soft: RGB(0xC3C9D4), bright: RGB(0xFFFFFF), panel: RGB(0x07090D)),
        "phosphor": Palette(accent: RGB(0x39FF88), onAccent: RGB(0x06140C), danger: RGB(0xFF4D4D),
                            muted: RGB(0x6E8A7A), soft: RGB(0xBFE8CF), bright: RGB(0xFFFFFF), panel: RGB(0x040A06)),
        // Amber for danger: red sits too near the magenta to stand out.
        "synth": Palette(accent: RGB(0xFF4FD8), onAccent: RGB(0x14061A), danger: RGB(0xFFB020),
                         muted: RGB(0x8A7E9E), soft: RGB(0xD6CCE8), bright: RGB(0xFFFFFF), panel: RGB(0x0B0712)),
        "glacier": Palette(accent: RGB(0x5CC8FF), onAccent: RGB(0x06121A), danger: RGB(0xFF5C7A),
                           muted: RGB(0x7A8A99), soft: RGB(0xC8D6E2), bright: RGB(0xFFFFFF), panel: RGB(0x060A10)),
        // The Sodium Rain style's tokens: phosphor, on-neon, signal-red, ink-muted,
        // its soft white, ink and void. It forbids pure white, so bright is ink.
        "sodium-rain": Palette(accent: RGB(0x3DDC97), onAccent: RGB(0x07090F), danger: RGB(0xFF5A6A),
                               muted: RGB(0x8A97A8), soft: RGB(0xB8C4D2), bright: RGB(0xE6EDF5), panel: RGB(0x07090F)),
    ]
    public static let presetNames = ["kuro", "phosphor", "synth", "glacier", "sodium-rain"]
    public static let standard = presets["kuro"]!
}

// `"theme": "phosphor"`, or `{ "base": "phosphor", "accent": "#00E5FF" }` to
// change some colours of a preset (kuro unless `base` says).
struct ThemeSpec: Decodable {
    var palette: Palette
    // A font family for everything Kurodeck draws; Nordwand Mono unless set.
    var font: String?
    // Points for a gauge's small label; 8 unless set.
    var labelSize: Double?

    static let colours: [(name: String, path: WritableKeyPath<Palette, RGB> & Sendable)] = [
        ("accent", \.accent), ("onAccent", \.onAccent), ("danger", \.danger),
        ("muted", \.muted), ("soft", \.soft), ("bright", \.bright), ("panel", \.panel),
    ]
    static let keys = Set(colours.map(\.name) + ["base", "font", "labelSize"])

    init(from decoder: Decoder) throws {
        if let name = try? decoder.singleValueContainer().decode(String.self) {
            palette = try Self.preset(name, at: "theme")
            return
        }
        guard let c = try? decoder.container(keyedBy: AnyKey.self) else {
            throw ConfigError("theme should be a preset name or an object of colours")
        }
        try rejectUnknownKeys(decoder, Self.keys)
        let base = try c.decodeIfPresent(String.self, forKey: AnyKey(stringValue: "base"))
        palette = try base.map { try Self.preset($0, at: "theme.base") } ?? .standard
        font = try c.decodeIfPresent(String.self, forKey: AnyKey(stringValue: "font"))?.trimmingCharacters(in: .whitespaces)
        if let font, font.isEmpty {
            throw ConfigError("theme.font is empty; name a font family, e.g. \"JetBrains Mono\", or leave it out for Nordwand Mono")
        }
        labelSize = try c.decodeIfPresent(Double.self, forKey: AnyKey(stringValue: "labelSize"))
        if let size = labelSize, !(6...12).contains(size) { throw ConfigError("theme.labelSize should be 6 to 12 points") }
        for (name, path) in Self.colours {
            guard let text = try c.decodeIfPresent(String.self, forKey: AnyKey(stringValue: name)) else { continue }
            guard let rgb = RGB(hex: text) else { throw ConfigError("theme.\(name) '\(text)' should be a colour like \"#E3A83B\"") }
            palette[keyPath: path] = rgb
        }
    }

    private static func preset(_ name: String, at: String) throws -> Palette {
        guard let p = Palette.presets[name] else {
            throw ConfigError("\(at) '\(name)' should be \(Palette.presetNames.joined(separator: ", "))")
        }
        return p
    }
}
