import CoreGraphics
import Foundation
import Testing
@testable import KurodeckCore

// The scene's keys as a map. Profiles lose their own `key` fields, which the
// map replaces.
let keyMap = #"""
  "keys": {
    "ctrl+alt": { "1-2": "switch", "left": "cycle -1", "right": "cycle", "f": "maximize" },
    "ctrl+alt+cmd": { "j": "apply desk", "t": "apply twin", "h": "apply offgrid" },
  },
"""#

@MainActor
struct KeyMapTests {
    private func mapScene(_ keys: String = keyMap, features: [String: String] = [:], extra: String = "") -> Scene {
        var s = Scene()
        let start = sceneJSON.range(of: "  \"keys\": {")!.lowerBound
        let end = sceneJSON.range(of: "  \"profiles\": {")!.lowerBound
        s.edits = [(String(sceneJSON[start..<end]), keys + "\n")]
        s.features = features
        s.extra = extra
        return s
    }

    private func listed(_ c: Config) -> Set<String> {
        Set(c.keyBindings.map { KeyNames.glyphs($0.modifiers) + $0.key + "=" + $0.command.text })
    }

    @Test func rangesExpandAndKeysOrderDigitsLast() throws {
        let c = try mapScene(#"""
          "keys": { "ctrl+alt": { "1-3": "switch", "f": "maximize", "p": "previous" } },
        """#).config()
        #expect(c.keyBindings.map(\.key) == ["f", "p", "1", "2", "3"])
        #expect(c.keyBindings.last?.command == .show(3))
        #expect(c.keyBindings.last?.purpose == "keys.ctrl+alt.1-3")
    }

    @Test func aKeyCyclesWithoutTheScrollThrottle() throws {
        let s = mapScene()
        s.platform.addWindow("Helium", title: "x - Development")
        s.platform.addWindow("Herdr")
        let engine = try s.start()
        let next = try #require(engine.bindings.first { $0.purpose == "keys.ctrl+alt.right" })
        next.action()
        next.action()
        #expect(engine.switcher.index == 0)
    }

    @Test func switchKeysStillPeek() throws {
        let s = mapScene(features: ["peek": "true"])
        let engine = try s.start()
        #expect(engine.bindings.first { $0.purpose == "keys.ctrl+alt.1-2" }?.release != nil)
        #expect(engine.bindings.first { $0.purpose == "keys.ctrl+alt.f" }?.release == nil)
    }

    @Test func thePromptIsACommand() throws {
        let s = mapScene(#"""
          "keys": { "ctrl+alt": { "1-2": "switch", "/": "prompt" } },
        """#)
        let engine = try s.start()
        engine.bindings.first { $0.key == "/" }?.action()
        #expect(s.platform.prompts == 1)
        _ = try engine.run(Command(["prompt"]))
        #expect(s.platform.prompts == 2)
    }

    @Test func theOverlayFollowsWhereSwitchIsBound() throws {
        let s = mapScene(#"""
          "keys": { "cmd+alt": { "1-2": "switch", "m": "maximize" } },
        """#, features: ["overlay": "0.5"])
        s.platform.addWindow("Zed")
        let engine = try s.start()
        s.platform.heldModifiers = [.cmd, .alt]
        engine.handle(.modifiersChanged([.cmd, .alt]))
        s.clock.advance(1)
        let list = try #require(s.platform.overlay).compactMap { e -> [String]? in
            if case let .appList(_, _, _, max, _) = e { return max }
            return nil
        }
        #expect(list == [["⌥⌘", "M"]])
    }

    @Test func theOverlayShowsOnlyBoundKeys() throws {
        let s = mapScene(#"""
          "keys": { "ctrl+alt": { "1": "switch 1", "left": "cycle -1" }, "ctrl+cmd": { "right": "cycle" } },
        """#, features: ["overlay": "0.5"])
        s.platform.addWindow("Zed")
        let engine = try s.start()
        s.platform.heldModifiers = [.ctrl, .alt]
        engine.handle(.modifiersChanged([.ctrl, .alt]))
        s.clock.advance(1)
        let list = try #require(s.platform.overlay).compactMap { e -> ([[String]], [String])? in
            if case let .appList(_, rows, cycle, _, _) = e { return (rows.map(\.keys), cycle) }
            return nil
        }.first
        #expect(list?.0 == [["⌃⌥", "1"], []])
        #expect(list?.1 == ["⌃⌥", "←", "⌃⌘", "→"])
    }

    @Test func theSheetListsTheMap() throws {
        let engine = try mapScene(#"""
          "keys": { "ctrl+alt": { "1-2": "switch", "f": "maximize", "u": "find slack" }, "ctrl+alt+cmd": { "j": "apply desk" } },
        """#).start()
        let rows = engine.keyGroups.flatMap(\.rows)
        #expect(rows.contains(KeyGroup.Row(chord: "⌃⌥F", what: "Fill the screen")))
        #expect(rows.contains(KeyGroup.Row(chord: "⌃⌥U", what: "find slack")))
        #expect(rows.contains(KeyGroup.Row(chord: "⌃⌥⌘J", what: "Desk ●")))
        #expect(engine.menuChord(.apply("desk"))?.key == "j")
    }

    @Test(arguments: [
        (#""keys": { "ctrl+hyper": { "f": "maximize" } },"#, "keys.ctrl+hyper: unknown modifier 'hyper'"),
        (#""keys": { "ctrl+alt": { "ü": "maximize" } },"#, "keys.ctrl+alt.ü: 'ü' is not a key Kurodeck knows"),
        (#""keys": { "ctrl+alt": { "f": "maximise" } },"#,
         "keys.ctrl+alt.f: unknown command `maximise`; try \(Command.usage)"),
        (#""keys": { "ctrl+alt": { "i": "ice" } },"#, "keys.ctrl+alt.i binds ice, but ICE is off; add ice: true to features"),
        (#""keys": { "ctrl+alt": { "1-2": "move" } },"#, "keys.ctrl+alt.1-2 binds move 1, but slot move is off; add slotMove: true to features"),
        (#""keys": { "ctrl+alt": { "9-1": "switch" } },"#, "keys.ctrl+alt.9-1: a range runs low to high, like 1-9"),
        (#""keys": { "ctrl+alt": { "1-3": "cycle" } },"#, #"keys.ctrl+alt.1-3: a range binds switch or move, like "1-9": "switch""#),
        (#""keys": { "ctrl+alt": { "j": "apply dsk" } },"#,
         "keys.ctrl+alt.j applies 'dsk', which isn't a profile; there's desk, offgrid, twin"),
        (#""keys": { "ctrl+alt": { "z": "switch zde" } },"#, "keys.ctrl+alt.z switches to 'zde', which no profile cycles"),
        (#""keys": { "ctrl+alt": { "s": "status" } },"#,
         "keys.ctrl+alt.s: status prints its answer, so it can't be a key; run `kurodeck status`"),
        (#""keys": { "ctrl+alt": { "f": "maximize" }, "alt+ctrl": { "f": "undo" } },"#,
         "ctrl+alt+f is bound twice: keys.alt+ctrl.f and keys.ctrl+alt.f"),
    ])
    func mistakesNameTheirKey(keys: String, message: String) {
        #expect(throws: ConfigError(message)) { try mapScene("  " + keys).config() }
    }

    @Test func aDisabledHudKeepsItsKeyUnbound() throws {
        let c = try mapScene(#"""
          "keys": { "ctrl+alt": { "1-2": "switch", "h": "hud" } },
        """#, extra: #""hud": { "enabled": false },"#).config()
        #expect(c.keyBindings.map(\.command) == [.show(1), .show(2)])
    }

    @Test func modifiersComeFromAnyNumber() throws {
        let c = try mapScene(#"""
          "keys": { "ctrl+alt": { "2-3": "switch" }, "ctrl+shift": { "2-4": "move" } },
        """#, extra: #""features": { "slotMove": true },"#).config()
        #expect(c.switchModifiers == ["ctrl", "alt"])
        #expect(c.moveModifiers == ["ctrl", "shift"])
        #expect(c.dragsToSlots)
    }

    @Test(arguments: ["key", "modifier"])
    func aProfileKeyBelongsInKeys(field: String) {
        var s = mapScene()
        s.edits.append((#""cycle": ["dev", "herdr"]"#, "\"cycle\": [\"dev\", \"herdr\"], \"\(field)\": \"j\""))
        #expect(throws: ConfigError("profiles.desk has a \(field); bind it in keys instead, as \"apply desk\"")) { try s.config() }
    }
}
