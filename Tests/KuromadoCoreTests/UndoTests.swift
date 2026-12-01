import CoreGraphics
import Testing
@testable import KuromadoCore

@MainActor
struct FlipTests {
    private func scene() throws -> (Scene, Engine) {
        let s = Scene()
        s.platform.addWindow("Zed")
        s.platform.addWindow("Helium", title: "x - Development")
        s.platform.addWindow("Herdr")
        return (s, try s.start())
    }

    @Test func flipsBetweenTheLastTwoApps() throws {
        let (_, engine) = try scene()
        engine.switcher.press(1)
        engine.switcher.flip()
        #expect(engine.switcher.index == 0)
        engine.switcher.flip()
        #expect(engine.switcher.index == 1)
    }

    @Test func nothingToFlipToAtStart() throws {
        let (_, engine) = try scene()
        engine.switcher.flip()
        #expect(engine.switcher.index == 0)
    }

    @Test func repressingTheShownAppKeepsTheFlipTarget() throws {
        let (_, engine) = try scene()
        engine.switcher.press(1)
        engine.switcher.press(1)
        engine.switcher.flip()
        #expect(engine.switcher.index == 0)
    }

    @Test func aProfileSwitchForgetsTheFlipTarget() throws {
        let (_, engine) = try scene()
        engine.switcher.press(1)
        engine.layouts.apply("offgrid")
        engine.switcher.flip()
        #expect(engine.switcher.previous == nil)
    }

    @Test func keyIsBoundOnlyWhenSet() throws {
        var s = Scene()
        #expect(try s.start().bindings.allSatisfy { $0.key != "tab" })
        s.edits = [(#""f": "maximize""#, #""f": "maximize", "tab": "previous", "z": "undo""#)]
        let bindings = try s.start().bindings
        #expect(bindings.contains { $0.purpose == "keys.ctrl+alt.tab" && $0.key == "tab" && $0.modifiers == ["ctrl", "alt"] })
        #expect(bindings.contains { $0.purpose == "keys.ctrl+alt.z" && $0.key == "z" })
    }

    @Test func unknownKeyNameIsRejected() {
        var s = Scene()
        s.edits = [(#""f": "maximize""#, #""f": "maximize", "zz": "undo""#)]
        #expect(throws: ConfigError.self) { try s.config() }
    }
}

@MainActor
struct UndoTests {
    @Test func undoPutsASlotMoveBackAndRedoes() throws {
        var s = Scene()
        s.features = ["slotMove": "true"]
        let finderFrame = CGRect(x: 50, y: 60, width: 400, height: 300)
        let finder = s.platform.addWindow("Finder", frame: finderFrame)
        s.platform.bringToFront(finder)
        let engine = try s.start()
        engine.moveFocused(toSlot: 1)
        #expect(s.platform.frame(finder) == right)
        engine.undo()
        #expect(s.platform.frame(finder) == finderFrame)
        engine.undo()
        #expect(s.platform.frame(finder) == right)
    }

    @Test func undoRestoresTheProfileAndItsFrames() throws {
        let s = Scene()
        s.platform.addWindow("Zed")
        s.platform.addWindow("Helium", title: "x - Development")
        let ghostty = s.platform.addWindow("Ghostty")
        let engine = try s.start()
        let ghosttyBefore = s.platform.frame(ghostty)
        engine.layouts.apply("twin")
        #expect(engine.profile == "twin")
        engine.undo()
        #expect(engine.profile == "desk")
        #expect(s.platform.frame(ghostty) == ghosttyBefore)
    }

    @Test func reapplyingRightAfterUndoIsNotDebounced() throws {
        let s = Scene()
        s.platform.addWindow("Zed")
        let ghostty = s.platform.addWindow("Ghostty")
        let engine = try s.start()
        engine.layouts.apply("twin")
        engine.undo()
        engine.layouts.apply("twin")
        #expect(engine.profile == "twin")
        #expect(s.platform.frame(ghostty) == left)
    }

    @Test func undoGoesBackToTheAppAndFocusFromBefore() throws {
        let s = Scene()
        let zed = s.platform.addWindow("Zed")
        s.platform.addWindow("Helium", title: "x - Development")
        s.platform.addWindow("Herdr")
        let engine = try s.start()
        s.platform.bringToFront(zed)
        engine.switcher.press(1)
        engine.undo()
        #expect(engine.switcher.index == 0)
        #expect(s.platform.focusLog.last == zed)
    }

    @Test func nothingToUndoAtLoad() throws {
        let s = Scene()
        let zed = s.platform.addWindow("Zed", frame: CGRect(x: 5, y: 5, width: 300, height: 200))
        let engine = try s.start()
        engine.undo()
        #expect(s.platform.frame(zed) == left)
    }

    @Test func undoPutsMaximizeBack() throws {
        let s = Scene()
        s.platform.addWindow("Zed")
        let dev = s.platform.addWindow("Helium", title: "x - Development")
        let engine = try s.start()
        engine.switcher.toggleMaximize()
        #expect(s.platform.frame(dev) == full)
        engine.undo()
        #expect(s.platform.frame(dev) == right)
        #expect(!engine.switcher.maximized)
    }

    @Test func aKeyThatChangesNothingKeepsTheStepBefore() throws {
        var s = Scene()
        s.features = ["slotMove": "true"]
        s.platform.addWindow("Zed")
        s.platform.addWindow("Helium", title: "x - Development")
        let finderFrame = CGRect(x: 50, y: 60, width: 400, height: 300)
        let finder = s.platform.addWindow("Finder", frame: finderFrame)
        s.platform.bringToFront(finder)
        let engine = try s.start()
        engine.moveFocused(toSlot: 2)
        engine.switcher.press(0)
        engine.undo()
        #expect(s.platform.frame(finder) == finderFrame)
    }

    @Test func aLateWindowIsRecordedWithItsOwnKey() throws {
        let s = Scene()
        s.platform.addWindow("Zed")
        s.platform.addWindow("Helium", title: "x - Development")
        let engine = try s.start()
        engine.layouts.apply("desk")
        let opened = CGRect(x: 7, y: 7, width: 300, height: 200)
        let herdr = s.platform.addWindow("Herdr", frame: opened)
        engine.handle(.windowsChanged(s.platform.process("Herdr")))
        #expect(s.platform.frame(herdr) == right)
        engine.undo()
        #expect(s.platform.frame(herdr) == opened)
    }

    @Test func aLateWindowStaysOutOfALaterKeysStep() throws {
        var s = Scene()
        s.features = ["slotMove": "true"]
        s.platform.addWindow("Zed")
        s.platform.addWindow("Helium", title: "x - Development")
        let finderFrame = CGRect(x: 50, y: 60, width: 400, height: 300)
        let finder = s.platform.addWindow("Finder", frame: finderFrame)
        s.platform.bringToFront(finder)
        let engine = try s.start()
        engine.layouts.apply("desk")
        engine.moveFocused(toSlot: 2)
        let herdr = s.platform.addWindow("Herdr", frame: CGRect(x: 7, y: 7, width: 300, height: 200))
        engine.handle(.windowsChanged(s.platform.process("Herdr")))
        engine.undo()
        #expect(s.platform.frame(finder) == finderFrame)
        #expect(s.platform.frame(herdr) == right)
    }

    @Test func undoKeepsTheAnchorsLaunch() throws {
        let s = Scene()
        s.platform.addWindow("Helium", title: "x - Development")
        s.platform.addWindow("Herdr")
        let engine = try s.start()
        engine.switcher.press(1)
        engine.undo()
        let zed = s.platform.addWindow("Zed")
        engine.handle(.windowsChanged(s.platform.process("Zed")))
        #expect(s.platform.frame(zed) == left)
    }

    @Test func undoAcrossAProfileLeavesNoStaleFlipTarget() throws {
        let s = Scene()
        s.platform.addWindow("Zed")
        s.platform.addWindow("Helium", title: "x - Development")
        s.platform.addWindow("Herdr")
        let engine = try s.start()
        engine.switcher.press(1)
        engine.layouts.apply("twin")
        engine.undo()
        #expect(engine.profile == "desk")
        #expect(engine.switcher.previous == nil)
    }

    @Test func flipAfterUndoReturnsToTheAppUndoneFrom() throws {
        let s = Scene()
        s.platform.addWindow("Zed")
        s.platform.addWindow("Helium", title: "x - Development")
        s.platform.addWindow("Herdr")
        let engine = try s.start()
        engine.switcher.press(1)
        engine.undo()
        engine.switcher.flip()
        #expect(engine.switcher.index == 1)
    }

    @Test func undoExpires() throws {
        var s = Scene()
        s.features = ["slotMove": "true"]
        let finder = s.platform.addWindow("Finder", frame: CGRect(x: 50, y: 60, width: 400, height: 300))
        s.platform.bringToFront(finder)
        let engine = try s.start()
        engine.moveFocused(toSlot: 1)
        s.clock.advance(Engine.undoWindow + 1)
        engine.undo()
        #expect(s.platform.frame(finder) == right)
    }

    @Test func undoLeavesMinimizedWindowsDown() throws {
        var s = Scene()
        s.features = ["slotMove": "true"]
        let finder = s.platform.addWindow("Finder", frame: CGRect(x: 50, y: 60, width: 400, height: 300))
        s.platform.bringToFront(finder)
        let engine = try s.start()
        engine.moveFocused(toSlot: 1)
        s.platform.minimized = [finder]
        engine.undo()
        #expect(s.platform.frame(finder) == right)
    }

    @Test func keysAskCoreGraphicsNotAccessibilityForTheFrontWindow() throws {
        let s = Scene()
        s.platform.addWindow("Zed")
        s.platform.addWindow("Helium", title: "x - Development")
        s.platform.addWindow("Herdr")
        let engine = try s.start()
        engine.switcher.press(1)
        engine.switcher.toggleMaximize()
        engine.layouts.apply("twin")
        #expect(s.platform.frontmostLookups == 0)
    }

    @Test func aScreenChangeClearsUndo() throws {
        var s = Scene()
        s.features = ["slotMove": "true"]
        let finder = s.platform.addWindow("Finder", frame: CGRect(x: 50, y: 60, width: 400, height: 300))
        s.platform.bringToFront(finder)
        let engine = try s.start()
        engine.moveFocused(toSlot: 1)
        engine.handle(.screensChanged)
        engine.undo()
        #expect(s.platform.frame(finder) == right)
    }
}
