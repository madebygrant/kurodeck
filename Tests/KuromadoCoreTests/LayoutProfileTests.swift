import CoreGraphics
import Foundation
import Testing
@testable import KuromadoCore

@MainActor
struct LayoutProfileTests {
    private func layoutScene(_ profiles: String? = nil) -> Scene {
        var s = Scene()
        guard let profiles else { return s }
        let start = sceneJSON.range(of: "  \"profiles\": {")!.lowerBound
        let end = sceneJSON.range(of: "  \"defaultProfile\"")!.lowerBound
        s.edits = [(String(sceneJSON[start..<end]), profiles + "\n")]
        // Keys for profiles a test replaces would name ones that aren't there.
        s.edits.append((#""ctrl+alt+cmd": { "j": "apply desk", "t": "apply twin", "h": "apply offgrid" },"#, ""))
        return s
    }

    private func addWindows(_ s: Scene) -> [WinID] {
        [s.platform.addWindow("Zed"), s.platform.addWindow("Helium", title: "x - Development"),
         s.platform.addWindow("Helium", title: "y - Work"), s.platform.addWindow("Herdr")]
    }

    @Test func aLayoutProfilePlacesAnchorCycleAndAlso() throws {
        let s = layoutScene()
        let wins = addWindows(s)
        let engine = try s.start()
        _ = try engine.run(.apply("desk"))
        s.clock.advance(2)
        #expect(wins.map(s.platform.frame) == [left, right, full, right])
    }

    @Test func theSwitcherAndMaximizeUseTheLayoutsRegions() throws {
        let s = layoutScene()
        let wins = addWindows(s)
        let engine = try s.start()
        _ = try engine.run(.show(2))
        #expect(s.platform.frame(wins[3]) == right)
        _ = try engine.run(.maximize)
        #expect(s.platform.frame(wins[3]) == full)
    }

    @Test func slotMoveNamesRegions() throws {
        let s = layoutScene()
        let wins = addWindows(s)
        let engine = try s.start()
        #expect(engine.completions(for: "move ") == ["move left", "move right", "move full"])
        s.platform.bringToFront(wins[3])
        _ = try engine.run(.moveTo("left"))
        #expect(s.platform.frame(wins[3]) == left)
    }

    @Test func oneAppCanFillSeveralRegions() throws {
        let s = layoutScene()
        let a = s.platform.addWindow("Ghostty"), b = s.platform.addWindow("Ghostty")
        let engine = try s.start()
        _ = try engine.run(.apply("twin"))
        s.clock.advance(2)
        #expect(Set([s.platform.frame(a), s.platform.frame(b)]) == [left, right])
    }

    @Test func columnsWithABottomStrip() throws {
        let s = layoutScene(#"""
          "profiles": { "desk": { "screen": "external", "layout": { "split": "columns", "ratio": 0.6, "bottom": 0.25 },
                                  "anchor": "zed", "cycle": ["Obsidian"], "also": { "Ghostty": "bottom" } } },
        """#)
        let c = try s.config()
        let zed = c.frame(ofSlot: "desk.left", screens: s.platform.screens)
        #expect(zed == CGRect(x: 0, y: 0, width: 1200, height: 750))
        #expect(c.frame(ofSlot: "desk.right", screens: s.platform.screens) == CGRect(x: 1200, y: 0, width: 800, height: 750))
        #expect(c.frame(ofSlot: "desk.bottom", screens: s.platform.screens) == CGRect(x: 0, y: 750, width: 2000, height: 250))
        // Bare names need no `apps` entry.
        #expect(c.apps["Obsidian"]?.app == "Obsidian")
        #expect(c.profiles["desk"]?.slotOrder == ["desk.left", "desk.right", "desk.bottom"])
    }

    @Test func anchorSideRightSwapsTheRegions() throws {
        let s = layoutScene(#"""
          "profiles": { "desk": { "screen": "external", "layout": "halves", "anchorSide": "right", "anchor": "zed" } },
        """#)
        #expect(try s.config().profiles["desk"]?.switcher.anchorSlot == "desk.right")
    }

    @Test func reviewEdgeCases() throws {
        // bottom: 0 is no strip, and rows anchor top or bottom.
        let a = layoutScene(#"""
          "profiles": {
            "desk": { "screen": "external", "layout": { "split": "columns", "bottom": 0 }, "anchor": "zed" },
            "stack": { "screen": "external", "layout": { "split": "rows" }, "anchorSide": "bottom", "anchor": "zed" },
          },
        """#)
        let c = try a.config()
        #expect(c.profiles["desk"]?.slotOrder == ["desk.left", "desk.right"])
        #expect(c.profiles["stack"]?.switcher.anchorSlot == "stack.bottom")
        // An app named in a different case is the entry; a far-off name is a new app.
        let b = layoutScene(#"""
          "profiles": { "desk": { "screen": "external", "layout": "halves", "anchor": "Zed", "cycle": ["HERDR", "Obsidian"] } },
        """#)
        let d = try b.config()
        #expect(d.profiles["desk"]?.switcher.anchor == "zed")
        #expect(d.profiles["desk"]?.switcher.apps == ["herdr", "Obsidian"])
    }

    @Test func aCustomSlotCantBeShadowed() throws {
        for name in ["desk.left", "left"] {
            var s = layoutScene()
            s.extra = "\"slots\": { \"\(name)\": { \"screen\": \"external\", \"w\": 0.6 } },"
            #expect(throws: ConfigError("slots.\(name) clashes with profiles.desk's 'left' region; rename the slot")) { try s.config() }
        }
    }

    @Test func alsoTakesACustomSlot() throws {
        var s = layoutScene()
        s.extra = #""slots": { "corner": { "screen": "external", "x": 0.75, "w": 0.25, "h": 0.25 } },"#
        s.edits.append((#""also": { "work": "full" }"#, #""also": { "work": "corner" }"#))
        let c = try s.config()
        #expect(c.profiles["desk"]?.slotOrder == ["desk.left", "desk.right", "corner"])
        #expect(c.frame(ofSlot: "corner", screens: s.platform.screens) == CGRect(x: 1500, y: 0, width: 500, height: 250))
    }

    @Test func saveWritesTheNewShape() throws {
        let s = layoutScene()
        let wins = addWindows(s)
        s.platform.configText = s.json()
        let engine = try s.start()
        s.clock.advance(2)
        s.platform.setFrameDirectly(wins[2], left)
        #expect(try engine.run(.save("research")) == "Saved research: 1 other window; `apply research` or bind \"apply research\" in keys")
        let saved = try Config.decode(Data(s.platform.configText!.utf8)).profiles["research"]
        #expect(saved?.switcher.anchorSlot == "research.left")
        #expect(saved?.place?.last?.slot == "research.left")
        // Over an existing profile, only `also` changes.
        #expect(try engine.run(.save("desk")) == "Saved desk: 1 other window")
        #expect(s.platform.configText!.contains(#""also": { "work": "left" }"#))
    }

    @Test(arguments: [
        (#""desk": { "screen": "external", "layout": "halves", "anchor": "zed", "cycle": ["hedr"] }"#,
         "profiles.desk.cycle[0]: 'hedr' isn't in apps; did you mean 'herdr'? Add it to apps to use it as is"),
        (#""desk": { "screen": "external", "layout": { "split": "rows" }, "anchorSide": "left", "anchor": "zed" }"#,
         "profiles.desk.anchorSide 'left' should be top or bottom"),
        (#""desk": { "screen": "external", "layout": "halves", "anchor": "zed", "also": { "work": "middle" } }"#,
         "profiles.desk.also.work: no region 'middle'; there's left, right, full, external, main"),
        (#""desk": { "screen": "nope", "layout": "halves", "anchor": "zed" }"#,
         "profiles.desk.screen names unknown screen 'nope'; there's external, main"),
        (#""desk": { "screen": "external", "layout": "thirds", "anchor": "zed" }"#,
         "profiles.desk.layout 'thirds' isn't a layout; there's halves, full, or { split: \"columns\" }"),
        (#""desk": { "screen": "external", "layout": { "split": "columns", "ratio": 1.5 }, "anchor": "zed" }"#,
         "profiles.desk.layout.ratio = 1.5 should be between 0 and 1"),
        (#""desk": { "screen": "external", "layout": "halves", "anchor": "zed", "cylce": [] }"#,
         "profiles.desk has an unknown key `cylce`"),
        (#""desk": { "screen": "external", "layout": "halves", "anchor": "zed", "cycle": ["dev"], "start": "herdr" }"#,
         "profiles.desk starts on 'herdr', which is not in its cycle"),
    ])
    func mistakesNameTheirPlace(profile: String, message: String) {
        let s = layoutScene("  \"profiles\": { \(profile) },")
        #expect(throws: ConfigError(message)) { try s.config() }
    }
}
