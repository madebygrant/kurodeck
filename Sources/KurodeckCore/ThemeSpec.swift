import Foundation

public struct RGB: Sendable, Equatable {
    public var r, g, b: Double

    public init(_ hex: UInt32) {
        r = Double(hex >> 16 & 0xFF) / 255
        g = Double(hex >> 8 & 0xFF) / 255
        b = Double(hex & 0xFF) / 255
    }

    init?(hex text: String) {
        let digits = text.hasPrefix("#") ? text.dropFirst() : Substring(text)
        guard digits.count == 6, let n = UInt32(digits, radix: 16) else { return nil }
        self.init(n)
    }
}

// `panel` is opaque here; the app adds the see-through.
public struct Palette: Sendable, Equatable {
    public var accent, onAccent, danger, muted, soft, panel: RGB

    public static let presets: [String: Palette] = [
        // Dark text on the accent: white on a bright accent is too faint.
        "kuro": Palette(accent: RGB(0xE3A83B), onAccent: RGB(0x141414), danger: RGB(0xFF3B6B),
                        muted: RGB(0x7D8694), soft: RGB(0xC3C9D4), panel: RGB(0x07090D)),
        "phosphor": Palette(accent: RGB(0x39FF88), onAccent: RGB(0x06140C), danger: RGB(0xFF4D4D),
                            muted: RGB(0x6E8A7A), soft: RGB(0xBFE8CF), panel: RGB(0x040A06)),
        // Amber for danger: red sits too near the magenta to stand out.
        "synth": Palette(accent: RGB(0xFF4FD8), onAccent: RGB(0x14061A), danger: RGB(0xFFB020),
                         muted: RGB(0x8A7E9E), soft: RGB(0xD6CCE8), panel: RGB(0x0B0712)),
        "glacier": Palette(accent: RGB(0x5CC8FF), onAccent: RGB(0x06121A), danger: RGB(0xFF5C7A),
                           muted: RGB(0x7A8A99), soft: RGB(0xC8D6E2), panel: RGB(0x060A10)),
    ]
    public static let presetNames = ["kuro", "phosphor", "synth", "glacier"]
    public static let standard = presets["kuro"]!
}

// `"theme": "phosphor"`, or `{ "base": "phosphor", "accent": "#00E5FF" }` to
// change some colours of a preset (kuro unless `base` says).
struct ThemeSpec: Decodable {
    var palette: Palette

    static let colours = ["accent", "onAccent", "danger", "muted", "soft", "panel"]
    static let keys = Set(colours + ["base"])

    init(from decoder: Decoder) throws {
        if let name = try? decoder.singleValueContainer().decode(String.self) {
            palette = try Self.preset(name, at: "theme")
            return
        }
        try rejectUnknownKeys(decoder, Self.keys)
        let c = try decoder.container(keyedBy: AnyKey.self)
        let base = try c.decodeIfPresent(String.self, forKey: AnyKey(stringValue: "base"))
        palette = try base.map { try Self.preset($0, at: "theme.base") } ?? .standard
        let paths: [String: WritableKeyPath<Palette, RGB>] = [
            "accent": \.accent, "onAccent": \.onAccent, "danger": \.danger,
            "muted": \.muted, "soft": \.soft, "panel": \.panel,
        ]
        for name in Self.colours {
            guard let text = try c.decodeIfPresent(String.self, forKey: AnyKey(stringValue: name)) else { continue }
            guard let rgb = RGB(hex: text) else { throw ConfigError("theme.\(name) '\(text)' should be a colour like \"#E3A83B\"") }
            palette[keyPath: paths[name]!] = rgb
        }
    }

    private static func preset(_ name: String, at: String) throws -> Palette {
        guard let p = Palette.presets[name] else {
            throw ConfigError("\(at) '\(name)' should be \(Palette.presetNames.joined(separator: ", "))")
        }
        return p
    }
}
