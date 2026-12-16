import CoreGraphics
import Foundation
import Testing
@testable import KurodeckCore

@MainActor
struct SplitTests {
    private func scene() throws -> (Scene, Engine, zed: WinID, dev: WinID) {
        var s = Scene()
        s.edits = [(#""f": "maximize""#, #""f": "maximize", "-": "split left", "=": "split right", "k": "keys""#)]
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

    @Test func theWindowPickerListsEveryWindowAndFocusesThePick() throws {
        let (s, engine) = try scene()
        _ = try engine.run(.windows)
        let picker = try #require(s.platform.pickers.last)
        #expect(picker.title == "windows")
        #expect(picker.item == nil)
        #expect(picker.choices.count == 4)
        #expect(picker.choices.contains("Helium · x - Development"))
        // Same-titled windows are told apart by count, not by number.
        #expect(picker.choices.filter { $0.hasPrefix("Slack") } == ["Slack · general", "Slack · general (2)"])
        let i = try #require(picker.choices.firstIndex(of: "Helium · x - Development"))
        engine.handle(.picked(i))
        #expect(s.platform.focusLog.last == s.platform.windows(pid: s.platform.process("Helium").pid).first?.ref)
    }

    @Test func theWindowPickerLeavesOutTheWindowYoureIn() throws {
        let (s, engine) = try scene()
        let zed = s.platform.windows(pid: s.platform.process("Zed").pid)[0]
        s.platform.frontmostPid = zed.ref.pid
        s.platform.focused[zed.ref.pid] = zed.ref
        _ = try engine.run(.windows)
        #expect(s.platform.pickers.last?.choices.count == 3)
        #expect(s.platform.pickers.last?.choices.contains("Zed") == false)
    }

    @Test func closingTheWindowPickerBuildsNoList() throws {
        let (s, engine) = try scene()
        _ = try engine.run(.windows)
        #expect(s.platform.pickerShowing(Engine.windowsTitle))
        _ = try engine.run(.windows)
        #expect(s.platform.pickers.last?.choices == [])
        #expect(!s.platform.pickerShowing(Engine.windowsTitle))
    }

    @Test func noMatchIsAnError() throws {
        let (_, engine) = try scene()
        #expect(throws: CommandError.self) { try engine.validate(.find("photoshop")) }
    }
}

@MainActor
struct SaveTests {
    // desk's layout owns Zed, Dev and Herdr; Work and Ghostty are the others.
    private func scene() throws -> (Scene, Engine, work: WinID, ghostty: WinID) {
        let s = Scene()
        s.platform.addWindow("Zed")
        s.platform.addWindow("Helium", title: "x - Development")
        s.platform.addWindow("Herdr")
        let work = s.platform.addWindow("Helium", title: "y - Work")
        let ghostty = s.platform.addWindow("Ghostty")
        s.platform.configText = "// mine\n" + s.json()
        let engine = try s.start()
        s.clock.advance(2)
        return (s, engine, work, ghostty)
    }

    @Test func aNewProfileTakesTheLayoutAndTheRegionsWindowsSitIn() throws {
        let (s, engine, work, ghostty) = try scene()
        s.platform.setFrameDirectly(work, right)
        s.platform.setFrameDirectly(ghostty, CGRect(x: 500, y: 250, width: 1000, height: 500))
        let reply = try engine.run(.save("research"))
        #expect(reply.hasPrefix("Saved research: 2 other windows, 1 new slot"))
        let text = try #require(s.platform.configText)
        #expect(text.hasPrefix("// mine\n"))
        #expect(text.contains(#""also": { "work": "right", "ghostty": "researchGhostty" }"#))
        let saved = try Config.decode(Data(text.utf8))
        let p = try #require(saved.profiles["research"])
        #expect(p.switcher.anchor == "zed")
        #expect(p.switcher.apps == ["dev", "herdr"])
        let slot = try #require(saved.slots["researchGhostty"])
        #expect((slot.screen, slot.x, slot.y, slot.w, slot.h) == ("external", 0.25, 0.25, 0.5, 0.5))
        // Unbound until a key says so.
        #expect(saved.keyBindings.count == (try s.config().keyBindings.count))
    }

    @Test func anExistingProfileKeepsAllButItsAlso() throws {
        let (s, engine, work, _) = try scene()
        s.platform.setFrameDirectly(work, full)
        _ = try engine.run(.save("desk"))
        let saved = try Config.decode(Data(s.platform.configText!.utf8))
        #expect(saved.profiles["desk"]?.switcher.apps == ["dev", "herdr"])
        #expect(s.platform.configText!.contains(#""also": { "work": "full", "ghostty": "deskGhostty" }"#))
    }

    @Test func aSecondWindowOfAnOwnedAppIsKept() throws {
        let (s, engine, _, _) = try scene()
        let zed2 = s.platform.addWindow("Zed")
        s.platform.setFrameDirectly(zed2, right)
        _ = try engine.run(.save("research"))
        #expect(s.platform.configText!.contains(#""zed": "right""#))
    }

    @Test func anAppWithNothingOnScreenKeepsItsEntry() throws {
        var s = Scene()
        s.edits = [(#""also": { "work": "full" }"#, #""also": { "work": "full", "ghostty": "left" }"#)]
        s.platform.addWindow("Zed")
        let ghostty = s.platform.addWindow("Ghostty")
        s.platform.configText = s.json()
        let engine = try s.start()
        s.clock.advance(2)
        s.platform.offScreen = [ghostty]
        _ = try engine.run(.save("desk"))
        #expect(s.platform.configText!.contains(#""also": { "ghostty": "left", "work": "full" }"#))
    }

    // External unplugged: twin's regions fall back onto the one screen, and
    // only `main` is really there.
    @Test func aDisconnectedScreensRegionIsntPicked() throws {
        var s = Scene()
        s.edits = [(#""external": "LF32""#, #""external": "Nowhere""#), (#""main": "Built-in""#, #""main": "LF32""#)]
        let work = s.platform.addWindow("Helium", title: "y - Work")
        s.platform.configText = s.json()
        let engine = try s.start()
        s.clock.advance(2)
        engine.apply(profile: "twin")
        s.clock.advance(2)
        s.platform.setFrameDirectly(work, full)
        _ = try engine.run(.save("research"))
        #expect(s.platform.configText!.contains(#""work": "main""#))
    }

    @Test func aResultThatWouldntLoadIsntWritten() throws {
        var s = Scene()
        s.features = ["slotMove": "true"]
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
        #expect(try Command(url: URL(string: "kurodeck://save/x")!).allowedFromURL == false)
        #expect(try Command(url: URL(string: "kurodeck://apply/desk")!).allowedFromURL)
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
        s.edits = [(#""f": "maximize""#, #""f": "maximize", "k": "keys", "/": "prompt""#)]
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
        #expect(try Command(["windows"]) == .windows)
        #expect(throws: CommandError.self) { try Command(["windows", "slack"]) }
        #expect(try Command(["split", "Up"]) == .split(-1))
        #expect(try Command(["split", "reset"]) == .split(0))
        #expect(try Command(["save", "deep-work"]) == .save("deep-work"))
        #expect(throws: CommandError.self) { try Command(["save", "a/b"]) }
        #expect(throws: CommandError.self) { try Command(["split", "2"]) }
        #expect(throws: CommandError.self) { try Command(["find"]) }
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

    private func row(_ s: Scene) -> HudRow? { s.platform.hud?.left.first }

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
        bad.extra = #""hud": { "items": [{ "item": "time", "alertBelow": 5 }] },"#
        #expect(throws: ConfigError("hud.items[0]: alertBelow only applies to battery")) { try bad.config() }
        bad.extra = #""hud": { "items": [{ "item": "battery", "alertBelow": 150 }] },"#
        #expect(throws: ConfigError("hud.items[0].alertBelow should be 0 to 100")) { try bad.config() }
        var tagged = Scene()
        tagged.edits = [(#""profileDir": "Default" }"#, #""profileDir": "Default", "color": "blue" }"#)]
        #expect(throws: ConfigError(##"apps.dev.color 'blue' should be a colour like "#5CC8FF""##)) { try tagged.config() }
        tagged.edits = [(#""profileDir": "Default" }"#, #""profileDir": "Default", "tag": " " }"#)]
        #expect(throws: ConfigError(#"apps.dev.tag is empty; give a short word like "WORK""#)) { try tagged.config() }
        tagged.edits = [(#""f": "maximize""#, #""f": "maximize", "o": "send zed""#)]
        #expect(throws: ConfigError("keys.ctrl+alt.o sends to 'zed', which isn't an apps entry with a profileDir")) { try tagged.config() }
        var themed = Scene()
        themed.extra = #""theme": { "base": "phosphor", "font": "JetBrains Mono" },"#
        #expect(try themed.config().font == "JetBrains Mono")
        #expect(try themed.config().palette == Palette.presets["phosphor"])
        themed.extra = #""theme": { "font": " JetBrains Mono " },"#
        #expect(try themed.config().font == "JetBrains Mono")
        themed.extra = #""theme": { "font": " " },"#
        #expect(throws: ConfigError(#"theme.font is empty; name a font family, e.g. "JetBrains Mono", or leave it out for Nordwand Mono"#)) {
            try themed.config()
        }
        bad.extra = #""hud": { "items": ["badge"] },"#
        #expect(throws: ConfigError("hud.items[0]: badge needs app, the name under its Dock icon")) { try bad.config() }
        bad.extra = #""hud": { "items": [{ "item": "time", "app": "Mail" }] },"#
        #expect(throws: ConfigError("hud.items[0]: app only applies to badge and agents")) { try bad.config() }
        bad.extra = #""hud": { "items": [{ "item": "time", "doneFor": 5 }] },"#
        #expect(throws: ConfigError("hud.items[0]: doneFor only applies to agents")) { try bad.config() }
        bad.extra = #""hud": { "items": [{ "item": "agents", "doneFor": -1 }] },"#
        #expect(throws: ConfigError("hud.items[0].doneFor can't be negative")) { try bad.config() }
        bad.extra = #""hud": { "items": [{ "push": "x", "shell": "y" }] },"#
        #expect(throws: ConfigError("hud.items[0] needs exactly one of item, text, shell or push")) { try bad.config() }
        bad.extra = #""hud": { "items": [{ "push": "a b" }] },"#
        #expect(throws: ConfigError("hud.items[0].push 'a b' should be letters, digits, - and _, as `kurodeck set` takes it")) { try bad.config() }
        bad.extra = #""hud": { "items": [{ "text": "hi", "hideWhen": "0" }] },"#
        #expect(throws: ConfigError("hud.items[0]: hideWhen doesn't apply to text, which never changes")) { try bad.config() }
        bad.extra = #""hud": { "items": [{ "item": "awake", "hideWhen": " " }] },"#
        #expect(throws: ConfigError(#"hud.items[0].hideWhen is empty; give a value like "0" or a test like "< 80""#)) { try bad.config() }
        bad.extra = #""hud": { "items": [{ "item": "awake", "hideWhen": "< lots" }] },"#
        #expect(throws: ConfigError("hud.items[0].hideWhen '< lots' needs a number after <")) { try bad.config() }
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
        #expect(s.platform.hud?.left.count == 1)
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
