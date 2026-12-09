import Testing
@testable import KurodeckCore

@MainActor
struct ThemeTests {
    private func config(_ theme: String?) throws -> Config {
        var s = Scene()
        if let theme { s.extra = "\"theme\": \(theme)," }
        return try s.config()
    }

    @Test func noThemeIsKuro() throws {
        #expect(try config(nil).palette == Palette.standard)
    }

    @Test func aNameIsThatPreset() throws {
        #expect(try config(#""phosphor""#).palette == Palette.presets["phosphor"])
    }

    @Test func coloursChangeTheirBase() throws {
        let p = try config(##"{ "base": "glacier", "accent": "#00e5ff", "panel": "101010" }"##).palette
        var want = Palette.presets["glacier"]!
        want.accent = RGB(0x00E5FF)
        want.panel = RGB(0x101010)
        #expect(p == want)
        #expect(try config(##"{ "danger": "#FF0000" }"##).palette.accent == Palette.standard.accent)
    }

    @Test(arguments: [
        (#""neon""#, "theme 'neon' should be kuro, phosphor, synth, glacier, sodium-rain"),
        (#"{ "base": "neon" }"#, "theme.base 'neon' should be kuro, phosphor, synth, glacier, sodium-rain"),
        (#"{ "accent": "gold" }"#, ##"theme.accent 'gold' should be a colour like "#E3A83B""##),
        (##"{ "acent": "#FFFFFF" }"##, "theme has an unknown key `acent`"),
        (##"{ "soft": "+FFFFF" }"##, ##"theme.soft '+FFFFF' should be a colour like "#E3A83B""##),
        ("3", "theme should be a preset name or an object of colours"),
    ])
    func mistakesNameTheThemeKey(theme: String, message: String) {
        #expect(throws: ConfigError(message)) { try config(theme) }
    }
}
