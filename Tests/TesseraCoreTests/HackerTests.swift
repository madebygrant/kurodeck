import CoreGraphics
import Testing
@testable import TesseraCore

@MainActor
struct PromptCommandTests {
    private func scene() throws -> (Scene, Engine) {
        var s = Scene()
        s.edits = [(#""maximize": "f""#, #""maximize": "f", "prompt": "space", "dive": "d""#)]
        s.platform.addWindow("Zed")
        s.platform.addWindow("Helium", title: "x - Development")
        s.platform.addWindow("Herdr")
        return (s, try s.start())
    }

    @Test func completesVerbsThenArguments() throws {
        let (_, engine) = try scene()
        #expect(engine.completions(for: "") == Command.verbs)
        #expect(engine.completions(for: "ap") == ["apply"])
        #expect(engine.completions(for: "apply ") == ["apply desk", "apply offgrid", "apply twin"])
        #expect(engine.completions(for: "apply T") == ["apply twin"])
        #expect(engine.completions(for: "switch h") == ["switch herdr"])
        #expect(engine.completions(for: "move ") == ["move right", "move full", "move left"])
        #expect(engine.completions(for: "undo ").isEmpty)
    }

    @Test func switchesByNameInAnyCase() throws {
        let (_, engine) = try scene()
        _ = try engine.run(.showApp("HERDR"))
        #expect(engine.switcher.index == 1)
        _ = try engine.run(.showApp("dev"))
        #expect(engine.switcher.index == 0)
    }

    @Test func movesBySlotName() throws {
        let (s, engine) = try scene()
        let finder = s.platform.addWindow("Finder")
        s.platform.bringToFront(finder)
        _ = try engine.run(.moveTo("Left"))
        #expect(s.platform.frame(finder) == left)
    }

    @Test func unknownNamesFailValidationWithoutActing() throws {
        let (_, engine) = try scene()
        #expect(throws: CommandError("no switcher app `slack`; there's dev, herdr")) { try engine.validate(.showApp("slack")) }
        #expect(throws: CommandError("no slot `top`; there's right, full, left")) { try engine.validate(.moveTo("top")) }
        #expect(engine.switcher.index == 0)
    }

    @Test func theHintUsesThisConfigsNames() throws {
        let (_, engine) = try scene()
        #expect(engine.promptHint == "switch dev, apply desk, dive…")
    }

    @Test func thePromptKeyOpensThePrompt() throws {
        let (s, engine) = try scene()
        engine.bindings.first { $0.key == "space" }!.action()
        #expect(s.platform.prompts == 1)
    }
}

@MainActor
struct DiveTests {
    private func scene() throws -> (Scene, Engine, WinID) {
        let s = Scene()
        let zed = s.platform.addWindow("Zed", frame: CGRect(x: 10, y: 20, width: 300, height: 200))
        s.platform.bringToFront(zed)
        return (s, try s.start(), zed)
    }

    @Test func cutsOutTheFocusedWindow() throws {
        let (s, engine, _) = try scene()
        _ = try engine.run(.dive)
        #expect(s.platform.dive == .some(s.platform.frame(s.platform.focused.values.first!)))
        #expect(engine.diving)
    }

    @Test func followsFocusAndMoves() throws {
        let (s, engine, zed) = try scene()
        _ = try engine.run(.dive)
        let herdr = s.platform.addWindow("Herdr", frame: CGRect(x: 500, y: 0, width: 400, height: 400))
        s.platform.bringToFront(herdr)
        engine.handle(.appActivated(s.platform.process("Herdr")))
        #expect(s.platform.dive == .some(CGRect(x: 500, y: 0, width: 400, height: 400)))
        s.platform.bringToFront(zed)
        s.platform.setFrameDirectly(zed, CGRect(x: 0, y: 0, width: 50, height: 50))
        s.clock.advance(Dive.pollInterval + 0.01)
        #expect(s.platform.dive == .some(CGRect(x: 0, y: 0, width: 50, height: 50)))
    }

    @Test func togglesOff() throws {
        let (s, engine, _) = try scene()
        _ = try engine.run(.dive)
        _ = try engine.run(.dive)
        #expect(s.platform.dive == nil)
        #expect(!engine.diving)
    }

    @Test func aReloadEndsIt() throws {
        let (s, engine, _) = try scene()
        _ = try engine.run(.dive)
        engine.stop()
        #expect(s.platform.dive == nil)
    }
}

@MainActor
struct GlitchTests {
    private func scene(_ extra: String) throws -> (Scene, Engine) {
        var s = Scene()
        s.extra = extra
        s.platform.addWindow("Zed")
        s.platform.addWindow("Helium", title: "x - Development")
        s.platform.addWindow("Herdr")
        return (s, try s.start())
    }

    @Test func flashesTheSlotOnASwitch() throws {
        let (s, engine) = try scene(#""glitch": {},"#)
        #expect(s.platform.glitches.isEmpty)
        engine.switcher.press(1)
        #expect(s.platform.glitches == [right])
    }

    @Test func offWithoutItsBlock() throws {
        let (s, engine) = try scene("")
        engine.switcher.press(1)
        #expect(s.platform.glitches.isEmpty)
    }
}

struct PromptStateTests {
    private func state() -> PromptState {
        PromptState { line in
            ["switch", "apply", "status", "apply desk", "apply twin"].filter { $0.hasPrefix(line) && $0 != line }
        }
    }

    @Test func tabTakesTheFirstSuggestionAndLeavesRoomForTheArgument() {
        var s = state()
        s.edit("ap")
        s.tab()
        #expect(s.text == "apply ")
        #expect(s.suggestions == ["apply desk", "apply twin"])
    }

    @Test func arrowsPickAndReturnRunsThePick() {
        var s = state()
        s.edit("apply ")
        s.down()
        s.down()
        #expect(s.selected == 1)
        s.up()
        #expect(s.selected == 0)
        #expect(s.submit() == "apply desk")
    }

    @Test func upPastTheTopDropsThePick() {
        var s = state()
        s.edit("apply ")
        s.down()
        s.up()
        #expect(s.selected == nil)
    }

    @Test func historyGoesBothWays() {
        var s = state()
        s.edit("status")
        _ = s.submit()
        s.edit("apply twin")
        _ = s.submit()
        s.reset()
        s.up()
        #expect(s.text == "apply twin")
        s.up()
        #expect(s.text == "status")
        s.down()
        #expect(s.text == "apply twin")
        s.down()
        #expect(s.text == "")
    }

    @Test func historyKeepsOneOfEachRepeat() {
        var s = state()
        for _ in 0..<3 {
            s.edit("status")
            _ = s.submit()
        }
        #expect(s.history == ["status"])
    }

    @Test func anEmptyLineRunsNothing() {
        var s = state()
        s.edit("   ")
        #expect(s.submit() == nil)
    }
}

@MainActor
struct GlitchReturnTests {
    @Test func aPeeksReturnGlitchesToo() throws {
        var s = Scene()
        s.extra = #""glitch": {}, "peek": {},"#
        s.platform.addWindow("Zed")
        s.platform.addWindow("Helium", title: "x - Development")
        s.platform.addWindow("Herdr")
        let engine = try s.start()
        s.clock.advance(3)
        let two = engine.bindings.first { $0.modifiers == ["ctrl", "alt"] && $0.key == "2" }!
        two.action()
        s.clock.advance(0.6)
        two.release?()
        #expect(s.platform.glitches == [right, right])
    }

    @Test func thePromptDoesNotOfferPush() {
        #expect(!Command.verbs.contains("push"))
    }
}
