import CoreGraphics
import Foundation
import Testing
@testable import KurodeckCore

@MainActor
struct SlotMoveTests {
    private let slotMods = ["ctrl", "alt", "shift"]

    private func slotBindings(_ engine: Engine) -> [Binding] {
        engine.bindings.filter { $0.modifiers == slotMods }
    }

    private func press(_ engine: Engine, _ key: String) {
        slotBindings(engine).first { $0.key == key }!.action()
    }

    // An app Kurodeck has no entry for, focused.
    private func sceneWithFinder() throws -> (Scene, Engine, WinID) {
        var s = Scene()
        s.features = ["slotMove": "true"]
        s.platform.addWindow("Zed")
        s.platform.addWindow("Helium", title: "x - Development")
        let finder = s.platform.addWindow("Finder")
        s.platform.bringToFront(finder)
        return (s, try s.start(), finder)
    }

    @Test func orderIsTheLayoutsRegionsThenAlso() throws {
        let config = try Scene().config()
        #expect(config.profiles["desk"]?.slotOrder == ["desk.left", "desk.right", "desk.full"])
        #expect(config.profiles["twin"]?.slotOrder == ["twin.left", "twin.right"])
    }

    @Test func noBlockBindsNoKeys() throws {
        let engine = try Scene().start()
        #expect(slotBindings(engine).isEmpty)
    }

    @Test func disabledBlockBindsNoKeys() throws {
        var s = Scene()
        s.features = [:]
        #expect(slotBindings(try s.start()).isEmpty)
    }

    @Test func bindsEveryNumberTheMapNames() throws {
        let (_, engine, _) = try sceneWithFinder()
        #expect(slotBindings(engine).map(\.key) == (1...9).map(String.init))
    }

    @Test func movesTheFocusedWindowOfAnyApp() throws {
        let (s, engine, finder) = try sceneWithFinder()
        press(engine, "3")
        #expect(s.platform.frame(finder) == full)
    }

    @Test func followsTheActiveProfile() throws {
        let (s, engine, finder) = try sceneWithFinder()
        s.clock.advance(3)
        engine.apply(profile: "twin")
        press(engine, "2")
        #expect(s.platform.frame(finder) == right)
    }

    @Test func keyPastTheProfilesCountDoesNothing() throws {
        let (s, engine, finder) = try sceneWithFinder()
        let before = s.platform.frame(finder)
        s.clock.advance(3)
        engine.apply(profile: "offgrid")
        press(engine, "3")
        #expect(s.platform.frame(finder) == before)
    }

    @Test func leavesSheetsAndPalettesAlone() throws {
        let (s, engine, _) = try sceneWithFinder()
        let sheet = s.platform.addWindow("Finder", standard: false)
        s.platform.bringToFront(sheet)
        let before = s.platform.frame(sheet)
        press(engine, "1")
        #expect(s.platform.frame(sheet) == before)
    }

    @Test func leavesFullScreenWindowsAlone() throws {
        let (s, engine, finder) = try sceneWithFinder()
        s.platform.fullScreen.insert(finder)
        let before = s.platform.frame(finder)
        press(engine, "1")
        #expect(s.platform.frame(finder) == before)
    }

    @Test func movesTheFocusedWindowNotJustAnyOfTheApp() throws {
        let (s, engine, finder) = try sceneWithFinder()
        let other = s.platform.addWindow("Finder")
        s.platform.bringToFront(other)
        let before = s.platform.frame(finder)
        press(engine, "2")
        #expect(s.platform.frame(other) == right)
        #expect(s.platform.frame(finder) == before)
    }

    @Test func clashWithTheSwitcherLayerIsAConfigError() {
        var s = Scene()
        s.extra = #""features": { "slotMove": true },"#
        s.edits = [(#""ctrl+alt+cmd""#, #""alt+ctrl": { "1-9": "move" }, "ctrl+alt+cmd""#)]
        #expect(throws: ConfigError("ctrl+alt+1 is bound twice: keys.alt+ctrl.1-9 and keys.ctrl+alt.1-9")) { try s.config() }
    }

    @Test func clashWithAProfileKeyIsAConfigError() {
        var s = Scene()
        s.features = ["slotMove": "true"]
        s.edits = [(#""ctrl+alt+cmd": {"#, #""shift+ctrl+alt": { "2": "apply offgrid" }, "ctrl+alt+cmd": {"#)]
        #expect(throws: ConfigError("ctrl+alt+shift+2 is bound twice: keys.ctrl+alt+shift.1-9 and keys.shift+ctrl+alt.2")) { try s.config() }
    }

    @Test func onWithoutItsKeysIsAConfigError() {
        var s = Scene()
        s.extra = #""features": { "slotMove": true },"#
        #expect(throws: ConfigError("features.slotMove is on but no key is bound to move")) { try s.config() }
    }
}

@MainActor
struct HotkeyListTests {
    // The validator checks the config's list and the engine binds its own, so they must agree.
    @Test func engineBindsExactlyTheConfiguredHotkeys() throws {
        var s = Scene()
        s.features = ["slotMove": "true"]
        let engine = try s.start()
        let bound = engine.bindings.map { "\($0.modifiers.joined(separator: "+"))+\($0.key)" }
        let listed = try s.config().keyBindings.map { "\($0.modifiers.joined(separator: "+"))+\($0.key)" }
        #expect(bound == listed)
    }
}

@MainActor
struct MenuStateTests {
    @Test func menuListsAppsAndProfilesWithTheirKeys() throws {
        let s = Scene()
        s.platform.addWindow("Zed")
        s.platform.addWindow("Helium", title: "x - Development")
        let state = try s.start().menuState
        #expect(state.profileName == "Desk")
        #expect(state.profileChord?.key == "j")
        #expect(state.apps.map(\.name) == ["Dev", "Herdr"])
        #expect(state.apps.map(\.showing) == [true, false])
        #expect(state.apps.map(\.running) == [true, false])
        #expect(state.apps[1].chord?.modifiers == [.ctrl, .alt])
        #expect(state.apps[1].chord?.key == "2")
        #expect(state.profiles.map(\.name) == ["Offgrid", "Desk", "Twin"])
        #expect(state.profiles.map(\.active) == [false, true, false])
        #expect(state.profiles.filter { !$0.fits }.isEmpty)
    }

    @Test func profilesNeedingAMissingScreenAreMarked() throws {
        let s = Scene()
        s.platform.screens = [ScreenInfo(name: "Built-in Retina Display", frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
                                         usable: CGRect(x: 0, y: 30, width: 1440, height: 870))]
        let state = try s.start().menuState
        #expect(state.profiles.filter { !$0.fits }.map(\.name) == ["Desk", "Twin"])
    }
}
