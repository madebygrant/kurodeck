import CoreGraphics
import Foundation
import Testing
@testable import KurodeckCore

private func config(_ profiles: String, default def: String = "desk", extra: String = "") throws -> Config {
    let json = """
    {
      "screens": { "main": "Built-in", "external": "LF32" },
      "apps": {
        "zed": { "app": "Zed" },
        "dev": { "app": "Helium", "titleSuffix": "Development" },
        "work": { "app": "Helium", "titleSuffix": "Work" },
        "plain": { "app": "Helium" },
      },
      "keys": { "ctrl+alt": { "1-9": "switch", "f": "maximize" } },
      "profiles": { \(profiles) },
      "defaultProfile": "\(def)",
      \(extra)
    }
    """
    return try Config.decode(Data(json.utf8))
}

private let sw = #""screen": "main", "layout": "full", "anchor": "zed", "cycle": ["dev", "zed"]"#

private let threeProfiles = """
"desk": { "screens": ["external"], \(sw) },
"desk2": { "screens": ["external"], \(sw) },
"laptop": { \(sw) },
"""

@Test func bestProfilePrefersSavedWhenItFits() throws {
    let c = try config(threeProfiles)
    #expect(c.bestProfile(saved: "desk2", connected: ["Built-in Retina", "LF32TU87"]) == "desk2")
}

@Test func bestProfileIgnoresSavedThatDoesNotFit() throws {
    let c = try config(threeProfiles)
    #expect(c.bestProfile(saved: "desk2", connected: ["Built-in Retina"]) == "laptop")
}

@Test func bestProfilePrefersMostScreensThenCurrentThenDefault() throws {
    let c = try config(threeProfiles)
    let docked = ["Built-in Retina", "LF32TU87"]
    #expect(c.bestProfile(saved: nil, connected: docked) == "desk")
    #expect(c.bestProfile(saved: nil, current: "desk2", connected: docked) == "desk2")
    #expect(c.bestProfile(saved: nil, current: "laptop", connected: docked) == "desk")
}

@Test func frameAppliesInsetAndGap() {
    let slot = Slot(screen: "external", x: 0.5, y: 0, w: 0.5, h: 1)
    let f = frameFor(screen: CGRect(x: -2000, y: -500, width: 2000, height: 1028),
                     inset: Insets(top: 28), gap: 4, slot: slot)
    #expect(f == CGRect(x: -996, y: -468, width: 992, height: 992))
}

@Test func reservedSuffixesListTitledSiblings() throws {
    let c = try config(threeProfiles)
    #expect(Set(c.reservedSuffixes("Helium")) == ["Development", "Work"])
    #expect(c.reservedSuffixes("Zed").isEmpty)
}

@Test func startIndexFollowsStart() throws {
    let c = try config(#""desk": { \#(sw), "start": "zed" }"#)
    #expect(c.profiles["desk"]?.switcher.startIndex == 1)
}

@Test(arguments: [
    (#""desk": { "screen": "main", "layout": "full", "anchor": "plai" }"#,
     "profiles.desk.anchor: 'plai' isn't in apps; did you mean 'plain'? Add it to apps to use it as is"),
    (#""desk": { "screen": "main", "layout": "full", "anchor": "zed", "cycle": ["zed"], "start": "dev" }"#,
     "profiles.desk starts on 'dev', which is not in its cycle"),
    (#""desk": { "key": "j", "screen": "main", "layout": "full", "anchor": "zed" }"#,
     "profiles.desk has a key; bind it in keys instead, as \"apply desk\""),
    (#""desk": { "screen": "main", "layout": "full", "anchor": "zed", "cycle": ["a", "b", "c", "d", "e", "f", "g", "h", "i", "j"] }"#,
     "profiles.desk.cycle has 10 apps; number keys stop at 9"),
    (#""desk": { "screen": "main", "layout": "full", "anchor": "zed", "screens": ["tv"] }"#,
     "profiles.desk.screens names unknown screen 'tv'"),
])
func validationNamesTheProblem(profiles: String, message: String) {
    #expect(throws: ConfigError(message)) { try config(profiles) }
}

@Test func missingFieldIsReadable() {
    #expect(throws: ConfigError("profiles.desk needs a screen, layout and anchor")) {
        try config(#""desk": { "screens": ["main"] }"#)
    }
    #expect(throws: ConfigError("profiles.desk needs a layout")) {
        try config(#""desk": { "screen": "main", "anchor": "zed" }"#)
    }
}

@Test(arguments: [
    (#""desk": { "switcher": { "anchor": "zed", "anchorSlot": "left", "otherSlot": "left", "fullSlot": "max", "apps": [] } }"#, ""),
    (#""desk": { \#(sw) }"#, #""ice": {},"#),
])
func theOldShapeSaysSo(profiles: String, extra: String) {
    #expect(throws: Config.oldShapeError) { try config(profiles, extra: extra) }
}

@Test func anOldKeysBlockSaysSo() {
    let json = #"{ "screens": {}, "keys": { "switcher": ["ctrl", "alt"], "maximize": "f" }, "profiles": {}, "defaultProfile": "x" }"#
    #expect(throws: Config.oldShapeError) { try Config.decode(Data(json.utf8)) }
}

@Test func exampleConfigLoads() throws {
    let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appending(path: "../../config.example.json")
    _ = try Config.decode(Data(contentsOf: url))
}
