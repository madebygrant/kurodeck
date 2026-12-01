import CoreGraphics
import Foundation
import Testing
@testable import KuromadoCore

@MainActor
struct SplitTests {
    private func scene() throws -> (Scene, Engine, zed: WinID, dev: WinID) {
        var s = Scene()
        s.edits = [(#""maximize": "f""#, #""maximize": "f", "split": ["-", "="], "help": "k""#)]
        let zed = s.platform.addWindow("Zed")
        let dev = s.platform.addWindow("Helium", title: "x - Development")
        let engine = try s.start()
        s.clock.advance(2)
        return (s, engine, zed, dev)
    }

    @Test func movesTheLineAndTheWindowsOnIt() throws {
        let (s, engine, zed, dev) = try scene()
        _ = try engine.run(.split(1))
        #expect(s.platform.frame(zed) == CGRect(x: 0, y: 0, width: 1100, height: 1000))
        #expect(s.platform.frame(dev) == CGRect(x: 1100, y: 0, width: 900, height: 1000))
        #expect(s.platform.splits == ["desk": 0.05])
        _ = try engine.run(.split(0))
        #expect(s.platform.frame(zed) == left)
        #expect(s.platform.frame(dev) == right)
        #expect(s.platform.splits.isEmpty)
    }

    @Test func stopsShortOfSqueezingASlotAway() throws {
        let (s, engine, zed, _) = try scene()
        for _ in 0..<20 { _ = try engine.run(.split(1)) }
        #expect(s.platform.frame(zed).width == 1700)
    }

    @Test func theNextSwitchLandsOnTheMovedLine() throws {
        let (s, engine, _, _) = try scene()
        let herdr = s.platform.addWindow("Herdr")
        _ = try engine.run(.split(-1))
        _ = try engine.run(.show(2))
        #expect(s.platform.frame(herdr) == CGRect(x: 900, y: 0, width: 1100, height: 1000))
    }

    @Test func aReloadKeepsTheLine() throws {
        let (s, engine, zed, _) = try scene()
        _ = try engine.run(.split(1))
        let again = try s.start()
        _ = try again.run(.apply("desk"))
        #expect(s.platform.frame(zed).width == 1100)
        withExtendedLifetime(engine) {}
    }

    @Test func aGoneProfilesSplitIsDropped() throws {
        let (s, engine, _, _) = try scene()
        s.platform.storeSplits(["renamed": 0.1])
        let again = try s.start()
        _ = try again.run(.split(1))
        #expect(s.platform.splits == ["desk": 0.05])
        withExtendedLifetime(engine) {}
    }

    @Test func aProfileWithoutASharedEdgeHasNoSplit() throws {
        let (s, engine, _, _) = try scene()
        s.platform.screens.append(ScreenInfo(name: "Built-in", frame: CGRect(x: 2000, y: 0, width: 1000, height: 800),
                                             usable: CGRect(x: 2000, y: 0, width: 1000, height: 800)))
        _ = try engine.run(.apply("offgrid"))
        #expect(throws: CommandError.self) { try engine.validate(.split(1)) }
    }

    @Test func undoDoesntCrossAMovedLine() throws {
        let (s, engine, zed, _) = try scene()
        _ = try engine.run(.maximize)
        _ = try engine.run(.split(1))
        engine.undo()
        #expect(s.platform.frame(zed).width == 1100)
    }

    @Test func lineArithmetic() {
        let a = Slot(screen: "s", x: 0, w: 0.5), b = Slot(screen: "s", x: 0.5, w: 0.499)
        let line = SplitLine(b, a)!
        let (nb, na) = line.moved(b, a, by: 0.1)
        #expect(na.w == 0.6)
        #expect(nb.x == 0.6)
        #expect(abs(nb.w! - 0.399) < 1e-9)
        let top = Slot(screen: "s", y: 0, h: 0.75), bottom = Slot(screen: "s", y: 0.75, h: 0.25)
        #expect(SplitLine(top, bottom)?.range.upperBound == 0.1)
        #expect(SplitLine(top, Slot(screen: "s", x: 0.5, w: 0.5)) == nil)
    }
}

@MainActor
struct FindTests {
    private func scene() throws -> (Scene, Engine) {
        let s = Scene()
        s.platform.addWindow("Zed")
        s.platform.addWindow("Helium", title: "x - Development")
        s.platform.addWindow("Slack", title: "general")
        s.platform.addWindow("Slack", title: "general")
        return (s, try s.start())
    }

    @Test func completesByAppAndTitleWords() throws {
        let (_, engine) = try scene()
        #expect(engine.completions(for: "find dev") == ["find Helium · x - Development"])
        #expect(engine.completions(for: "find ").count == 4)
        // Two windows reading the same are told apart by number.
        #expect(engine.completions(for: "find slack gen").allSatisfy { $0.contains("#") })
    }

    @Test func focusesTheBestMatch() throws {
        let (s, engine) = try scene()
        _ = try engine.run(.find("helium · x - development"))
        #expect(s.platform.focusLog.last == s.platform.windows(pid: s.platform.process("Helium").pid).first?.ref)
        let slack = s.platform.windows(pid: s.platform.process("Slack").pid)[1].ref
        _ = try engine.run(.find("Slack · general \(slack)"))
        #expect(s.platform.focusLog.last == slack)
    }

    @Test func noMatchIsAnError() throws {
        let (_, engine) = try scene()
        #expect(throws: CommandError.self) { try engine.validate(.find("photoshop")) }
    }
}

@MainActor
struct SaveTests {
    private func scene() throws -> (Scene, Engine, herdr: WinID) {
        let s = Scene()
        s.platform.addWindow("Zed")
        s.platform.addWindow("Helium", title: "x - Development")
        let herdr = s.platform.addWindow("Herdr")
        s.platform.configText = "// mine\n" + s.json()
        let engine = try s.start()
        s.clock.advance(2)
        return (s, engine, herdr)
    }

    @Test func aNewProfileTakesTheSwitcherAndTheSlotsWindowsSitIn() throws {
        let (s, engine, herdr) = try scene()
        s.platform.setFrameDirectly(herdr, CGRect(x: 500, y: 250, width: 1000, height: 500))
        let reply = try engine.run(.save("research"))
        #expect(reply.contains("3 windows, 1 new slot"))
        let text = try #require(s.platform.configText)
        #expect(text.hasPrefix("// mine\n"))
        let saved = try Config.decode(Data(text.utf8))
        let p = try #require(saved.profiles["research"])
        #expect(p.key == nil)
        #expect(p.switcher.anchor == "zed")
        #expect(p.place?.map { "\($0.app)>\($0.slot)" } == ["dev>right", "herdr>researchHerdr", "zed>left"])
        let slot = try #require(saved.slots["researchHerdr"])
        #expect((slot.screen, slot.x, slot.y, slot.w, slot.h) == ("external", 0.25, 0.25, 0.5, 0.5))
        // Without a key it binds nothing.
        let before = try s.config().keyBindings.count
        #expect(saved.keyBindings.count == before)
    }

    @Test func anExistingProfileKeepsAllButItsPlace() throws {
        let (s, engine, _) = try scene()
        _ = try engine.run(.save("desk"))
        let saved = try Config.decode(Data(s.platform.configText!.utf8))
        #expect(saved.profiles["desk"]?.key == "j")
        #expect(saved.profiles["desk"]?.place?.count == 3)
        // desk reuses the switcher's Herdr window; the saved place still does.
        #expect(saved.profiles["desk"]?.place?.first { $0.app == "herdr" }?.useSwitcherWindow == true)
        #expect(saved.profiles["desk"]?.place?.first { $0.app == "zed" }?.useSwitcherWindow == nil)
    }

    @Test func aResultThatWouldntLoadIsntWritten() throws {
        var s = Scene()
        s.extra = #""slotMove": {},"#
        // Ten windows in ten new slots: more than slot move's nine number keys.
        for i in 0..<10 {
            s.platform.addWindow("Ghostty", frame: CGRect(x: 10 + i * 150, y: 300, width: 140, height: 140))
        }
        s.platform.configText = s.json()
        let engine = try s.start()
        #expect { try engine.run(.save("grid")) } throws: { "\($0)".hasPrefix("not saved") }
        #expect(s.platform.configText == s.json())
    }

    @Test func urlsCantSave() throws {
        #expect(try Command(url: URL(string: "kuromado://save/x")!).allowedFromURL == false)
        #expect(try Command(url: URL(string: "kuromado://apply/desk")!).allowedFromURL)
    }

    @Test func nothingOnScreenSavesNothing() throws {
        let s = Scene()
        s.platform.configText = s.json()
        let engine = try s.start()
        #expect(throws: CommandError.self) { try engine.run(.save("x")) }
        #expect(s.platform.configText == s.json())
    }

    @Test func editsKeepTheTextAround() throws {
        let text = """
        {
          // slots
          "a": { "x": 1 },
          "b": {
            "c": 1 // last
          },
          "e": {},
        }
        """
        let out1 = try ConfigText.set(text, ["b", "d"], to: "[1]")
        #expect(out1.contains("\"c\": 1,\n    \"d\": [1] // last"))
        let out2 = try ConfigText.set(text, ["a", "y"], to: "2")
        #expect(out2.contains("{ \"x\": 1, \"y\": 2 }"))
        let out3 = try ConfigText.set(text, ["e", "f"], to: "{\n  \"g\": 1\n}")
        #expect(out3.contains("\"e\": {\n    \"f\": {\n      \"g\": 1\n    },\n  },"))
        let out4 = try ConfigText.set(text, ["a"], to: "true")
        #expect(out4.contains("\"a\": true,\n  \"b\""))
        #expect(throws: ConfigError.self) { try ConfigText.set(text, ["zz", "q"], to: "1") }
    }
}

@MainActor
struct KeySheetTests {
    @Test func namesEveryKeyForTheActiveProfile() throws {
        var s = Scene()
        s.edits = [(#""maximize": "f""#, #""maximize": "f", "help": "k", "prompt": "/""#)]
        let engine = try s.start()
        let groups = engine.keyGroups
        #expect(groups.map(\.title) == ["Switcher", "Tools", "Profiles"])
        #expect(groups[0].rows.first == KeyGroup.Row(chord: "⌃⌥1", what: "Dev"))
        #expect(groups[1].rows.contains(KeyGroup.Row(chord: "⌃⌥K", what: "This sheet")))
        #expect(groups[2].rows.contains(KeyGroup.Row(chord: "⌃⌥⌘J", what: "Desk ●")))
        _ = try engine.run(.keys)
        #expect(s.platform.keySheets.count == 1)
        let text = ControlReply.respond(to: ["keys"], engine: engine, trusted: true)
        #expect(text.hasPrefix("SWITCHER\n  ⌃⌥1"))
        #expect(s.platform.keySheets.count == 1)
    }

    @Test func parsesTheNewCommands() throws {
        #expect(try Command(["find", "slack", "general"]) == .find("slack general"))
        #expect(try Command(["split", "Up"]) == .split(-1))
        #expect(try Command(["split", "reset"]) == .split(0))
        #expect(try Command(["save", "deep-work"]) == .save("deep-work"))
        #expect(throws: CommandError.self) { try Command(["save", "a/b"]) }
        #expect(throws: CommandError.self) { try Command(["split", "2"]) }
        #expect(throws: CommandError.self) { try Command(["find"]) }
    }

    @Test func splitNeedsTwoDifferentKeys() throws {
        var s = Scene()
        s.edits = [(#""maximize": "f""#, #""maximize": "f", "split": ["-"]"#)]
        #expect(throws: ConfigError.self) { try s.config() }
    }
}

@MainActor
struct HudActionTests {
    private func scene(_ items: String) throws -> (Scene, Engine) {
        var s = Scene()
        s.extra = #""hud": { "items": \#(items) },"#
        s.platform.addWindow("Zed")
        s.platform.addWindow("Helium", title: "x - Development")
        s.platform.addWindow("Herdr")
        return (s, try s.start())
    }

    private func row(_ s: Scene) -> HudRow? { s.platform.hud?.rows.first }

    @Test func aTabClickSwitchesAndAScrollCycles() throws {
        let (s, engine) = try scene(#"["apps"]"#)
        #expect(row(s)?.actionItem == 0)
        engine.handle(.hudTabClicked(0, tab: 1))
        #expect(engine.switcher.index == 1)
        s.clock.advance(1)
        engine.handle(.hudScrolled(0, delta: 1))
        #expect(engine.switcher.index == 0)
    }

    @Test func theNextMeetingCountsDown() throws {
        let (s, engine) = try scene(#"["meeting"]"#)
        let now = s.platform.wallClock
        #expect(row(s) == nil)
        let call = URL(string: "https://meet.google.com/abc")!
        s.platform.meetingFeed = .ready([Meeting(title: "Standup", start: now.addingTimeInterval(240),
                                                 end: now.addingTimeInterval(1140), link: call)])
        s.clock.advance(1)
        #expect(row(s)?.value == "STANDUP IN 4M")
        #expect(row(s)?.tone == .alert)
        engine.handle(.hudClicked(0))
        #expect(s.platform.opened == [call])

        s.platform.meetingFeed = .ready([Meeting(title: "Standup", start: now.addingTimeInterval(-60), end: now.addingTimeInterval(600)),
                                         Meeting(title: "Crit", start: now.addingTimeInterval(1200), end: now.addingTimeInterval(3000))])
        s.clock.advance(1)
        #expect(row(s)?.value == "STANDUP · 10M LEFT")
        s.platform.meetingFeed = .ready([Meeting(title: "Crit", start: now.addingTimeInterval(7200), end: now.addingTimeInterval(9000))])
        s.clock.advance(1)
        #expect(row(s)?.tone == .muted)
        #expect(row(s)?.value.hasPrefix("CRIT ") == true)
        s.platform.meetingFeed = .denied
        s.clock.advance(1)
        #expect(row(s)?.value == "NO CALENDAR ACCESS")
    }

    @Test func theAlertLeadIsConfigurable() throws {
        let (s, engine) = try scene(#"[{ "item": "meeting", "alertBefore": 15 }]"#)
        let now = s.platform.wallClock
        s.platform.meetingFeed = .ready([Meeting(title: "Crit", start: now.addingTimeInterval(600), end: now.addingTimeInterval(3600))])
        s.clock.advance(1)
        #expect(row(s)?.value == "CRIT IN 10M")
        #expect(row(s)?.tone == .alert)
        withExtendedLifetime(engine) {}
        var bad = Scene()
        bad.extra = #""hud": { "items": [{ "item": "time", "alertBefore": 5 }] },"#
        #expect(throws: ConfigError("hud.items[0]: alertBefore only applies to meeting")) { try bad.config() }
    }

    @Test func aDateClickShowsTodayAndTomorrow() throws {
        let (s, engine) = try scene(#"["date", "meeting"]"#)
        let day = Calendar.current.startOfDay(for: s.platform.wallClock)
        let now = s.platform.wallClock
        s.platform.meetingFeed = .ready([
            Meeting(title: "Crit", start: now.addingTimeInterval(-60), end: now.addingTimeInterval(600)),
            Meeting(title: "Freeze", start: day.addingTimeInterval(86400), end: day.addingTimeInterval(2 * 86400), allDay: true),
            Meeting(title: "Standup", start: day.addingTimeInterval(86400 + 9.5 * 3600), end: day.addingTimeInterval(86400 + 10 * 3600)),
        ])
        s.clock.advance(1)
        engine.handle(.hudClicked(0))
        let lines = try #require(s.platform.linePopups.last?.lines)
        #expect(lines.count == 5)
        #expect(lines[0].hasPrefix("# TODAY · "))
        #expect(lines[1] == "NOW: Crit")
        #expect(lines[2].hasPrefix("# TOMORROW · "))
        #expect(lines[3] == "ALL DAY: Freeze")
        #expect(lines[4] == "09:30: Standup")
        // It keeps up while open.
        s.platform.wallClock = now.addingTimeInterval(601)
        s.clock.advance(1)
        #expect(s.platform.popupUpdates.last?.contains("NOW: Crit") == false)
        // Tomorrow's events stay off the bar.
        #expect(s.platform.hud?.rows.count == 1)
    }

    @Test func aMeetingWithoutACallOpensCalendar() throws {
        let (s, engine) = try scene(#"["meeting"]"#)
        let now = s.platform.wallClock
        s.platform.meetingFeed = .ready([Meeting(title: "1:1", start: now.addingTimeInterval(60), end: now.addingTimeInterval(600))])
        s.clock.advance(1)
        engine.handle(.hudClicked(0))
        #expect(s.platform.launches.last == "open Calendar")
    }
}
