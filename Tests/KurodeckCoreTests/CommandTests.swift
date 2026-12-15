import CoreGraphics
import Foundation
import Testing
@testable import KurodeckCore

struct CommandParseTests {
    @Test func wordsParse() throws {
        #expect(try Command(["apply", "desk"]) == .apply("desk"))
        #expect(try Command(["switch", "2"]) == .show(2))
        #expect(try Command(["move", "1"]) == .move(1))
        #expect(try Command(["cycle"]) == .cycle(1))
        #expect(try Command(["cycle", "-1"]) == .cycle(-1))
        #expect(try Command(["undo"]) == .undo)
        #expect(try Command(["switch", "herdr"]) == .showApp("herdr"))
        #expect(try Command(["move", "left"]) == .moveTo("left"))
        #expect(try Command(["dive"]) == .dive)
    }

    @Test func urlsParseLikeWords() throws {
        #expect(try Command(url: URL(string: "kurodeck://apply/desk")!) == .apply("desk"))
        #expect(try Command(url: URL(string: "kurodeck://switch/3")!) == .show(3))
        #expect(try Command(url: URL(string: "kurodeck://maximize")!) == .maximize)
    }

    @Test func badInputIsAnError() {
        #expect(throws: CommandError.self) { try Command(["switch", "0"]) }
        #expect(throws: CommandError.self) { try Command(["switch"]) }
        #expect(throws: CommandError.self) { try Command(["apply"]) }
        #expect(throws: CommandError.self) { try Command(["undo", "now"]) }
        #expect(throws: CommandError.self) { try Command(["dance"]) }
        #expect(throws: CommandError.self) { try Command(url: URL(string: "https://apply/desk")!) }
    }
}

@MainActor
struct CommandRunTests {
    @Test func applyNamesTheProfile() throws {
        let s = Scene()
        s.platform.addWindow("Zed")
        let engine = try s.start()
        s.clock.advance(3)
        _ = try engine.run(.apply("twin"))
        #expect(engine.profile == "twin")
    }

    @Test func unknownProfileIsAnError() throws {
        let engine = try Scene().start()
        #expect(throws: CommandError("no profile `nope`; there's desk, offgrid, twin")) { try engine.run(.apply("nope")) }
    }

    @Test func switchPastTheAppsIsAnError() throws {
        let engine = try Scene().start()
        #expect(throws: CommandError("desk has 2 switcher apps")) { try engine.run(.show(3)) }
    }

    @Test func moveSendsTheFocusedWindowToASlot() throws {
        let s = Scene()
        let finder = s.platform.addWindow("Finder")
        s.platform.bringToFront(finder)
        let engine = try s.start()
        _ = try engine.run(.move(2))
        #expect(s.platform.frame(finder) == right)
    }
}

struct BarClearingTests {
    let screen = CGRect(x: 0, y: 0, width: 2000, height: 1000)

    @Test func aTopBarComesOffTheTop() {
        let bar = CGRect(x: 0, y: -1, width: 2000, height: 30)
        #expect(clearing(bars: [bar], from: screen, screen: screen) == CGRect(x: 0, y: 29, width: 2000, height: 971))
    }

    @Test func aBottomBarComesOffTheBottom() {
        let bar = CGRect(x: 0, y: 970, width: 2000, height: 30)
        #expect(clearing(bars: [bar], from: screen, screen: screen) == CGRect(x: 0, y: 0, width: 2000, height: 970))
    }

    // A narrow window, like a menu extra, isn't a bar.
    @Test func itemsAndOtherScreensAreIgnored() {
        let item = CGRect(x: 100, y: 0, width: 80, height: 30)
        let elsewhere = CGRect(x: -3000, y: 0, width: 3000, height: 30)
        #expect(clearing(bars: [item, elsewhere], from: screen, screen: screen) == screen)
    }

    // Under an always-shown menu bar the usable area already starts lower.
    @Test func aBarAboveTheUsableAreaChangesNothing() {
        let usable = CGRect(x: 0, y: 30, width: 2000, height: 970)
        let bar = CGRect(x: 0, y: -1, width: 2000, height: 30)
        #expect(clearing(bars: [bar], from: usable, screen: screen) == usable)
    }
}

@MainActor
struct RuleTests {
    private func scene(_ rule: String = #"{ "app": "Zoom", "slot": "left" }"#) -> Scene {
        var s = Scene()
        s.extra = #""rules": [\#(rule)],"#
        return s
    }

    @Test func aNewWindowGoesToItsSlot() throws {
        let s = scene()
        let engine = try s.start()
        let win = s.platform.addWindow("Zoom")
        engine.handle(.windowsChanged(s.platform.process("Zoom")))
        #expect(s.platform.frame(win) == left)
        #expect(s.platform.observed.contains("Zoom"))
    }

    @Test func windowsOpenAtLoadStayPut() throws {
        let s = scene()
        let win = s.platform.addWindow("Zoom")
        let before = s.platform.frame(win)
        let engine = try s.start()
        engine.handle(.windowsChanged(s.platform.process("Zoom")))
        #expect(s.platform.frame(win) == before)
    }

    @Test func aPlacedWindowIsOnlyPlacedOnce() throws {
        let s = scene()
        let engine = try s.start()
        let win = s.platform.addWindow("Zoom")
        engine.handle(.windowsChanged(s.platform.process("Zoom")))
        s.clock.advance(1)
        s.platform.setFrameDirectly(win, CGRect(x: 5, y: 5, width: 100, height: 100))
        engine.handle(.windowsChanged(s.platform.process("Zoom")))
        #expect(s.platform.frame(win) == CGRect(x: 5, y: 5, width: 100, height: 100))
    }

    @Test func aTitledRuleWaitsForItsTitle() throws {
        let s = scene(#"{ "app": "Zoom", "titleSuffix": "Meeting", "slot": "left" }"#)
        let engine = try s.start()
        let win = s.platform.addWindow("Zoom")
        let before = s.platform.frame(win)
        engine.handle(.windowsChanged(s.platform.process("Zoom")))
        #expect(s.platform.frame(win) == before)
        s.platform.retitle(win, "Zoom Meeting")
        engine.handle(.windowsChanged(s.platform.process("Zoom")))
        #expect(s.platform.frame(win) == left)
    }

    @Test func aLateRetitleDoesNotPullAWindowBack() throws {
        let s = scene(#"{ "app": "Zoom", "titleSuffix": "Meeting", "slot": "left" }"#)
        let engine = try s.start()
        let win = s.platform.addWindow("Zoom")
        let before = s.platform.frame(win)
        engine.handle(.windowsChanged(s.platform.process("Zoom")))
        s.clock.advance(Rules.matchWindow + 1)
        s.platform.retitle(win, "Zoom Meeting")
        engine.handle(.windowsChanged(s.platform.process("Zoom")))
        #expect(s.platform.frame(win) == before)
    }

    @Test func aRuleForAManagedAppIsAConfigError() {
        let s = scene(#"{ "app": "Zed", "slot": "left" }"#)
        #expect(throws: ConfigError("rules[0]: Zed is in apps, so profiles place it; drop one or the other")) {
            try s.config()
        }
    }

    @Test func anUnknownSlotIsAConfigError() {
        let s = scene(#"{ "app": "Zoom", "slot": "nowhere" }"#)
        #expect(throws: ConfigError.self) { try s.config() }
    }
}

@MainActor
struct DragTests {
    private let slotMods: Set<Modifier> = [.ctrl, .alt, .shift]

    private func scene() throws -> (Scene, Engine, WinID) {
        var s = Scene()
        s.features = ["slotMove": "true"]
        let finder = s.platform.addWindow("Finder", frame: CGRect(x: 1200, y: 100, width: 300, height: 200))
        s.platform.bringToFront(finder)
        return (s, try s.start(), finder)
    }

    private func drag(_ s: Scene, _ engine: Engine, _ win: WinID, to point: CGPoint) {
        engine.handle(.mouseDragged(CGPoint(x: 1250, y: 110)))
        s.platform.setPosition(win, CGPoint(x: point.x - 50, y: point.y - 10))
        engine.handle(.mouseDragged(point))
    }

    @Test func dropsIntoTheSlotUnderThePointer() throws {
        let (s, engine, finder) = try scene()
        #expect(s.platform.watchingDrags)
        s.platform.heldModifiers = slotMods
        drag(s, engine, finder, to: CGPoint(x: 500, y: 500))
        let drawn = s.platform.overlay ?? []
        #expect(drawn.contains(.dropTarget(left, name: "Left")))
        engine.handle(.mouseUp(CGPoint(x: 500, y: 500)))
        #expect(s.platform.frame(finder) == left)
        #expect(s.platform.overlay == nil)
    }

    @Test func withoutTheModifiersNothingHappens() throws {
        let (s, engine, finder) = try scene()
        drag(s, engine, finder, to: CGPoint(x: 500, y: 500))
        #expect(s.platform.overlay == nil)
        engine.handle(.mouseUp(CGPoint(x: 500, y: 500)))
        #expect(s.platform.frame(finder) != left)
    }

    // A text selection drags too, but leaves the window where it was.
    @Test func aDragThatMovesNoWindowPlacesNothing() throws {
        let (s, engine, finder) = try scene()
        let before = s.platform.frame(finder)
        s.platform.heldModifiers = slotMods
        engine.handle(.mouseDragged(CGPoint(x: 1250, y: 150)))
        engine.handle(.mouseDragged(CGPoint(x: 500, y: 500)))
        engine.handle(.mouseUp(CGPoint(x: 500, y: 500)))
        #expect(s.platform.frame(finder) == before)
    }

    @Test func releasingTheModifiersHidesTheSlots() throws {
        let (s, engine, finder) = try scene()
        s.platform.heldModifiers = slotMods
        drag(s, engine, finder, to: CGPoint(x: 500, y: 500))
        s.platform.heldModifiers = []
        engine.handle(.modifiersChanged([]))
        #expect(s.platform.overlay == nil)
        engine.handle(.mouseUp(CGPoint(x: 500, y: 500)))
        #expect(s.platform.frame(finder) != left)
    }

    @Test func aDropIsUndoable() throws {
        var s = Scene()
        s.features = ["slotMove": "true"]
        s.edits = [(#""f": "maximize""#, #""f": "maximize", "z": "undo""#)]
        let finder = s.platform.addWindow("Finder", frame: CGRect(x: 1200, y: 100, width: 300, height: 200))
        s.platform.bringToFront(finder)
        let engine = try s.start()
        s.platform.heldModifiers = slotMods
        drag(s, engine, finder, to: CGPoint(x: 500, y: 500))
        let moved = s.platform.frame(finder)
        engine.handle(.mouseUp(CGPoint(x: 500, y: 500)))
        engine.undo()
        #expect(s.platform.frame(finder) == moved)
    }

    @Test func offWhenDragIsFalse() throws {
        var s = Scene()
        s.features = ["slotMove": "true", "dragToSlot": "false"]
        _ = try s.start()
        #expect(!s.platform.watchingDrags)
    }
}

@MainActor
struct ControlReplyTests {
    @Test func statusWorksWithoutAConfig() {
        #expect(ControlReply.respond(to: ["status"], engine: nil, trusted: false) == "No config loaded\nAccessibility off")
    }

    @Test func otherCommandsNeedAConfig() {
        let reply = ControlReply.respond(to: ["undo"], engine: nil, trusted: true)
        #expect(ControlReply.read(reply) == .failure(CommandError("no config loaded")))
    }

    @Test func errorsRoundTrip() throws {
        let engine = try Scene().start()
        let reply = ControlReply.respond(to: ["switch", "7"], engine: engine, trusted: true)
        #expect(ControlReply.read(reply) == .failure(CommandError("desk has 2 switcher apps")))
        #expect(ControlReply.read("Profile desk") == .success("Profile desk"))
    }

    @Test func setAndClearNameAPushItem() throws {
        #expect(try Command(["set", "deploy", "3", "LEFT"]) == .set("deploy", "3 LEFT"))
        #expect(try Command(["clear", "deploy"]) == .clear("deploy"))
        #expect(try Command(["set", "build", "ok\nwarn: x\n!done"]) == .set("build", "ok"))
        #expect(throws: CommandError("set takes a name and a value, e.g. `set deploy 3`")) { try Command(["set", "deploy"]) }
        #expect(throws: CommandError("clear takes only a name, e.g. `clear deploy`")) { try Command(["clear", "deploy", "x"]) }
        #expect(throws: CommandError("set takes a push item's name (letters, digits, - and _), e.g. `set deploy`")) {
            try Command(["set", "a.b", "1"])
        }
        // A web page mustn't be able to write on the bar.
        #expect(try !Command(url: URL(string: "kurodeck://set/deploy/1")!).allowedFromURL)
        #expect(try !Command(url: URL(string: "kurodeck://clear/deploy")!).allowedFromURL)
    }

    @Test func agentTakesAStateSessionAndFolder() throws {
        #expect(try Command(["agent", "Waiting", "1f2e", "/code/my site", "4121"])
            == .agent(.waiting, session: "1f2e", folder: "/code/my site", pid: 4121))
        #expect(try Command(["agent", "done", "1f2e", "/code"]) == .agent(.done, session: "1f2e", folder: "/code", pid: nil))
        #expect(throws: CommandError("agent takes running, waiting, done, end, then the session and its folder (or a hook's JSON on stdin)")) {
            try Command(["agent", "busy", "1f2e", "/code"])
        }
        #expect(throws: CommandError("agent running takes a session id and its folder, e.g. `agent running 1f2e ~/code/site`, or a hook's JSON on stdin")) {
            try Command(["agent", "running"])
        }
        #expect(throws: CommandError("agent's pid should be a process id, e.g. 4121")) { try Command(["agent", "done", "a", "/b", "x"]) }
        #expect(try !Command(["agent", "done", "a", "/b"]).waitsForReply)
        #expect(try !Command(url: URL(string: "kurodeck://agent/done/a/b")!).allowedFromURL)
    }

    @Test func sendNamesAnAppsEntry() throws {
        #expect(try Command(["send", "work"]) == .send("work"))
        #expect(throws: CommandError("send takes an apps entry with a profileDir, e.g. `send heliumWork`")) { try Command(["send"]) }
    }

    @Test func onlyCycleSkipsTheReply() throws {
        #expect(try !Command(["cycle"]).waitsForReply)
        #expect(try Command(["apply", "desk"]).waitsForReply)
    }
}

@MainActor
struct DragRecoveryTests {
    private let slotMods: Set<Modifier> = [.ctrl, .alt, .shift]

    // The tap was off when the first drag's button came up.
    @Test func aLostReleaseDoesNotDropTheOldWindow() throws {
        var s = Scene()
        s.features = ["slotMove": "true"]
        let first = s.platform.addWindow("Finder", frame: CGRect(x: 1200, y: 100, width: 300, height: 200))
        let second = s.platform.addWindow("Notes", frame: CGRect(x: 1200, y: 500, width: 300, height: 200))
        s.platform.bringToFront(first)
        let engine = try s.start()
        engine.handle(.mouseDragged(CGPoint(x: 1250, y: 110)))
        s.platform.setPosition(first, CGPoint(x: 1100, y: 100))
        s.clock.advance(2)
        s.platform.bringToFront(second)
        s.platform.heldModifiers = slotMods
        engine.handle(.mouseDragged(CGPoint(x: 1250, y: 510)))
        s.platform.setPosition(second, CGPoint(x: 400, y: 400))
        engine.handle(.mouseDragged(CGPoint(x: 500, y: 500)))
        engine.handle(.mouseUp(CGPoint(x: 500, y: 500)))
        #expect(s.platform.frame(second) == left)
        #expect(s.platform.frame(first).origin == CGPoint(x: 1100, y: 100))
    }

    @Test func aPauseOverASlotStillDrops() throws {
        var s = Scene()
        s.features = ["slotMove": "true"]
        let win = s.platform.addWindow("Finder", frame: CGRect(x: 1200, y: 100, width: 300, height: 200))
        s.platform.bringToFront(win)
        let engine = try s.start()
        s.platform.heldModifiers = slotMods
        engine.handle(.mouseDragged(CGPoint(x: 1250, y: 110)))
        s.platform.setPosition(win, CGPoint(x: 400, y: 400))
        engine.handle(.mouseDragged(CGPoint(x: 500, y: 500)))
        s.clock.advance(2)
        engine.handle(.mouseDragged(CGPoint(x: 500, y: 501)))
        engine.handle(.mouseUp(CGPoint(x: 500, y: 501)))
        #expect(s.platform.frame(win) == left)
    }
}
