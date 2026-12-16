import CoreGraphics
import Foundation
import Testing
@testable import KurodeckCore

@MainActor
struct IceTests {
    private func scene() throws -> (Scene, Engine, WinID) {
        var s = Scene()
        s.features = ["ice": "true"]
        s.edits = [(#""f": "maximize""#, #""f": "maximize", "i": "ice""#)]
        s.platform.addWindow("Zed")
        let dev = s.platform.addWindow("Helium", title: "x - Development")
        s.platform.addWindow("Herdr")
        let engine = try s.start()
        s.clock.advance(2)
        return (s, engine, dev)
    }

    @Test func armingHoldsPlacedWindowsAndPulsesThem() throws {
        let (s, engine, dev) = try scene()
        _ = try engine.run(.ice)
        #expect(engine.iceOn == true)
        #expect(s.platform.pulses.last?.armed == true)
        s.platform.setFrameDirectly(dev, CGRect(x: 300, y: 300, width: 400, height: 400))
        s.clock.advance(0.6)
        #expect(s.platform.frame(dev) == right)
        #expect(s.platform.pulses.last?.rects == [right])
        #expect(s.platform.pulses.last?.armed == false)
    }

    @Test func offLeavesMovesAlone() throws {
        let (s, _, dev) = try scene()
        let moved = CGRect(x: 300, y: 300, width: 400, height: 400)
        s.platform.setFrameDirectly(dev, moved)
        s.clock.advance(2)
        #expect(s.platform.frame(dev) == moved)
    }

    @Test func waitsForTheMouseButton() throws {
        let (s, engine, dev) = try scene()
        _ = try engine.run(.ice)
        s.platform.leftMouseDown = true
        s.platform.setFrameDirectly(dev, CGRect(x: 300, y: 300, width: 400, height: 400))
        s.clock.advance(2)
        #expect(s.platform.frame(dev) != right)
        s.platform.leftMouseDown = false
        s.clock.advance(0.6)
        #expect(s.platform.frame(dev) == right)
    }

    @Test func kurodecksOwnMovesSetTheNewHome() throws {
        let (s, engine, dev) = try scene()
        _ = try engine.run(.ice)
        _ = try engine.run(.maximize)
        s.clock.advance(3)
        #expect(s.platform.frame(dev) == full)
    }

    @Test func aSettledResizeBecomesTheHome() throws {
        let (s, engine, dev) = try scene()
        _ = try engine.run(.ice)
        // Ghostty-style: lands a few px off its slot every time it's sized.
        s.platform.afterSetFrame = { _, f in f.insetBy(dx: 0, dy: 3) }
        _ = try engine.run(.maximize)
        s.clock.advance(3)
        let settled = s.platform.frame(dev)
        #expect(settled == full.insetBy(dx: 0, dy: 3))
        #expect(s.platform.pulses.count == 1)
    }

    @Test func givesUpOnAWindowThatKeepsMoving() throws {
        let (s, engine, dev) = try scene()
        _ = try engine.run(.ice)
        let away = CGRect(x: 300, y: 300, width: 400, height: 400)
        for _ in 0..<5 {
            s.platform.setFrameDirectly(dev, away)
            s.clock.advance(1.6)
        }
        #expect(s.platform.frame(dev) == away)
        #expect(s.platform.pulses.filter { !$0.armed }.count == Ice.maxSnaps)
    }

    @Test func skipsWindowsOffScreen() throws {
        let (s, engine, dev) = try scene()
        _ = try engine.run(.ice)
        s.platform.offScreen = [dev]
        s.platform.setFrameDirectly(dev, CGRect(x: 300, y: 300, width: 400, height: 400))
        s.clock.advance(2)
        #expect(s.platform.frame(dev) != right)
    }

    @Test func undoRestoresUnderIce() throws {
        let (s, engine, dev) = try scene()
        _ = try engine.run(.ice)
        engine.bindings.first { $0.key == "f" }!.action()
        s.clock.advance(2)
        engine.undo()
        s.clock.advance(3)
        #expect(s.platform.frame(dev) == right)
    }

    @Test func offWithoutItsBlock() throws {
        let s = Scene()
        let engine = try s.start()
        #expect(engine.iceOn == nil)
        #expect(throws: CommandError("ice is off; add \"ice\": {} to the config")) { try engine.run(.ice) }
    }

    @Test func aReloadKeepsIceArmed() throws {
        let (s, engine, dev) = try scene()
        _ = try engine.run(.ice)
        let carry = engine.carry
        engine.stop()
        let next = try s.start()
        next.adopt(carry)
        #expect(next.iceOn == true)
        s.platform.setFrameDirectly(dev, CGRect(x: 300, y: 300, width: 400, height: 400))
        s.clock.advance(0.6)
        #expect(s.platform.frame(dev) == right)
    }

    @Test func aKeyWithIceOffIsAMistake() throws {
        var s = Scene()
        s.features = ["ice": "false"]
        s.edits = [(#""f": "maximize""#, #""f": "maximize", "i": "ice""#)]
        #expect(throws: ConfigError("keys.ctrl+alt.i binds ice, but ICE is off; add ice: true to features")) { try s.start() }
    }

    // A slot-moved window, which the profile re-apply after a display change won't place.
    @Test func aDisplayChangeRehomesInsteadOfStranding() throws {
        let (s, engine, _) = try scene()
        let dev = s.platform.addWindow("Finder")
        s.platform.bringToFront(dev)
        _ = try engine.run(.moveTo("left"))
        _ = try engine.run(.ice)
        // macOS pulls the window onto the remaining screen.
        let moved = CGRect(x: 0, y: 0, width: 800, height: 600)
        s.platform.setFrameDirectly(dev, moved)
        engine.handle(.screensChanged)
        s.clock.advance(Ice.screenSettle + 0.6)
        #expect(s.platform.frame(dev) == moved)
        s.platform.setFrameDirectly(dev, CGRect(x: 300, y: 300, width: 400, height: 400))
        s.clock.advance(0.6)
        #expect(s.platform.frame(dev) == moved)
    }

    @Test func aDragJustAfterAPlacementStillSnapsBack() throws {
        let (s, engine, dev) = try scene()
        _ = try engine.run(.ice)
        _ = try engine.run(.maximize)
        s.platform.setFrameDirectly(dev, CGRect(x: 300, y: 300, width: 400, height: 400))
        s.clock.advance(2)
        #expect(s.platform.frame(dev) == full)
    }

    @Test func letsGoOfFullScreenWindows() throws {
        let (s, engine, dev) = try scene()
        _ = try engine.run(.ice)
        s.platform.fullScreen = [dev]
        s.platform.setFrameDirectly(dev, CGRect(x: 0, y: 0, width: 2000, height: 1000))
        s.clock.advance(0.6)
        #expect(engine.ice?.count == 1)
    }

    @Test func dropsAQuitAppsWindows() throws {
        let (_, engine, dev) = try scene()
        _ = try engine.run(.ice)
        engine.handle(.appQuit(dev.pid))
        #expect(engine.ice?.count == 1)
    }

    @Test func armingPulsesEachSlotOnce() throws {
        let (s, engine, _) = try scene()
        engine.switchTo(1)
        _ = try engine.run(.ice)
        #expect(s.platform.pulses.last?.rects.count == 2)
    }
}

@MainActor
struct HudTests {
    private func scene(_ hud: String) throws -> (Scene, Engine) {
        var s = Scene()
        s.features = ["ice": "true"]
        s.extra = #""hud": \#(hud),"#
        s.platform.addWindow("Zed")
        s.platform.addWindow("Helium", title: "x - Development")
        s.platform.addWindow("Herdr")
        s.platform.systemUptime = 2 * 86400 + 3 * 3600 + 14 * 60
        return (s, try s.start())
    }

    private func values(_ s: Scene) -> [String] { s.platform.hud?.left.map { "\($0.label)=\($0.value)" } ?? [] }

    private func right(_ s: Scene) -> [String] { s.platform.hud?.right.map(\.label) ?? [] }

    @Test func aBottomBarWithTheDefaultItemsAtLoad() throws {
        let (s, _) = try scene("{}")
        #expect(values(s) == ["PROFILE=DESK", "APP=DEV"])
        // Date then time: one clock, the date over it.
        #expect(right(s) == ["TIME"])
        #expect(s.platform.hud?.placement == .bar(top: false, reserve: true))
        #expect(s.platform.hud?.screens == [full])
    }

    @Test func aTopBarCanLetWindowsUnder() throws {
        let (s, _) = try scene(#"{ "position": "top", "reserve": false, "right": ["uptime"] }"#)
        #expect(s.platform.hud?.placement == .bar(top: true, reserve: false))
        #expect(values(s) == ["PROFILE=DESK", "APP=DEV"])
        #expect(right(s) == ["UPTIME"])
    }

    @Test func ownItemsDropTheDefaultRight() throws {
        let (s, _) = try scene(#"{ "items": ["app"] }"#)
        #expect(right(s).isEmpty)
    }

    @Test func itemsAreConfigurable() throws {
        let (s, _) = try scene("""
        { "position": "topLeft", "items": [
            "apps", "uptime",
            { "item": "date", "format": "yyyy" , "label": "YR" },
            { "text": "WAKE UP", "tone": "muted" },
        ] }
        """)
        #expect(values(s) == ["APPS=[DEV] HERDR", "UPTIME=2d 03h 14m", "YR=2027", "=WAKE UP"])
        #expect(s.platform.hud?.left.last?.tone == .muted)
        #expect(s.platform.hud?.placement == .corner(.topLeft))
    }

    @Test func followsTheSwitcherAndIce() throws {
        let (s, engine) = try scene(#"{ "items": ["app", "ice"] }"#)
        engine.switchTo(1)
        _ = try engine.run(.ice)
        #expect(values(s) == ["APP=HERDR", "ICE=ARMED · 3"])
    }

    @Test func iceShowsAsAChipOnlyWhileArmed() throws {
        let (s, engine) = try scene(#"{ "items": ["ice"] }"#)
        #expect(values(s).isEmpty)
        _ = try engine.run(.ice)
        let row = try #require(s.platform.hud?.left.first)
        #expect(row.style == .chip && row.tone == .alert && row.icon == "snowflake")
    }

    @Test func theProfileIsAPillAndTheAppsAreTabs() throws {
        let (s, engine) = try scene(#"{ "items": ["profile", "apps"] }"#)
        engine.switchTo(1)
        #expect(s.platform.hud?.left.map(\.style) == [.pill, .tabs(["DEV", "HERDR"], current: 1)])
    }

    @Test func aBangMakesAShellValueAnAlertAndIconsOverride() throws {
        let (s, engine) = try scene(#"{ "items": [{ "shell": "x", "label": "VOL", "icon": "speaker" }] }"#)
        defer { withExtendedLifetime(engine) {} }
        s.platform.finishShell(0, "!MUTED")
        let row = try #require(s.platform.hud?.left.first)
        #expect(row.value == "MUTED" && row.tone == .alert && row.icon == "speaker")
    }

    @Test func aClickOpensThePopup() throws {
        let (s, engine) = try scene(#"{ "items": ["profile"], "right": [{ "item": "time", "label": "Now", "popup": "cal" }] }"#)
        #expect(s.platform.hud?.right.first?.actionItem == 1)
        #expect(s.platform.hud?.left.first?.actionItem == nil)
        engine.handle(.hudClicked(1))
        #expect(s.platform.popups.map(\.command) == ["cal"])
        #expect(s.platform.popups.first?.title == "NOW")
    }

    @Test func aClickRunsThenRefreshesTheItem() throws {
        let (s, engine) = try scene(#"{ "items": [{ "shell": "vol", "click": "mute", "every": 60 }] }"#)
        defer { withExtendedLifetime(engine) {} }
        s.platform.finishShell(0, "50%")
        engine.handle(.hudClicked(0))
        #expect(s.platform.shells.map(\.command) == ["vol", "mute"])
        s.platform.finishShell(1, "")
        #expect(s.platform.shells.map(\.command) == ["vol", "mute", "vol"])
        s.platform.finishShell(2, "!MUTED")
        #expect(s.platform.hud?.left.first?.value == "MUTED")
    }

    @Test func scrollStepsPassTheirDirectionAndDontPileUp() throws {
        let (s, engine) = try scene(#"{ "items": [{ "shell": "vol", "scroll": "step", "every": 60 }] }"#)
        defer { withExtendedLifetime(engine) {} }
        engine.handle(.hudScrolled(0, delta: -1))
        engine.handle(.hudScrolled(0, delta: -1))
        #expect(s.platform.shells.map(\.command) == ["vol", "export DELTA=-1; step"])
    }

    @Test func volumeScrollsAndMutesNatively() throws {
        let (s, engine) = try scene(#"{ "items": ["volume"] }"#)
        #expect(values(s) == ["VOL=50%"])
        #expect(s.platform.hud?.left.first?.actionItem == 0)
        engine.handle(.hudScrolled(0, delta: 3))
        #expect(values(s) == ["VOL=56%"])
        #expect(s.platform.hud?.left.first?.icon == "speaker.wave.2.fill")
        engine.handle(.hudClicked(0))
        #expect(values(s) == ["VOL=MUTED"])
        #expect(s.platform.hud?.left.first?.tone == .alert)
        // Scrolling unmutes, and stops at the ends.
        engine.handle(.hudScrolled(0, delta: 100))
        #expect(values(s) == ["VOL=100%"])
        #expect(s.platform.shells.isEmpty)
    }

    @Test func volumeFollowsChangesMadeElsewhere() throws {
        let (s, engine) = try scene(#"{ "items": ["volume"] }"#)
        s.platform.volume = (0.2, false)
        engine.handle(.volumeChanged)
        #expect(values(s) == ["VOL=20%"])
    }

    @Test func headphonesShowInPlaceOfTheSpeaker() throws {
        let (s, engine) = try scene(#"{ "items": ["volume"] }"#)
        s.platform.headphones = .airPodsPro
        engine.handle(.volumeChanged)
        #expect(values(s) == ["VOL=50%"])
        #expect(s.platform.hud?.left.first?.icon == "airpods.pro")
        s.platform.headphones = nil
        engine.handle(.volumeChanged)
        #expect(s.platform.hud?.left.first?.icon == "speaker.wave.2.fill")
    }

    @Test(arguments: [
        ("Grant's Airpods", Headphones.airPods),
        ("grant's airpods pro", .airPodsPro),
        ("AIRPODS-MAX", .airPodsMax),
        ("External Headphones", .other),
        ("Galaxy Buds2", .other),
        ("Sony WF Earbuds", .other),
        ("Rosebuds Speaker", nil),
        ("MacBook Air Speakers", nil),
    ] as [(String, Headphones?)])
    func headphonesByName(_ name: String, _ expected: Headphones?) {
        #expect(Headphones(name: name) == expected)
    }

    @Test func aDeviceWithoutVolumeShowsADash() throws {
        let (s, engine) = try scene(#"{ "items": ["volume"] }"#)
        s.platform.volume = nil
        engine.handle(.hudScrolled(0, delta: 1))
        engine.handle(.volumeChanged)
        #expect(values(s) == ["VOL=—"])
    }

    @Test func clickAndPopupCantShareAnItem() throws {
        var s = Scene()
        s.extra = #""hud": { "items": [{ "item": "time", "click": "a", "popup": "b" }] },"#
        #expect(throws: ConfigError("hud.items[0] can have click or popup, not both: both act on a click")) { try s.config() }
    }

    @Test func runsShellItemsOnTheirInterval() throws {
        // Held: the HUD's callbacks don't keep the engine alive.
        let (s, engine) = try scene(#"{ "items": [{ "shell": "echo hi", "label": "BAT", "every": 5 }] }"#)
        defer { withExtendedLifetime(engine) {} }
        #expect(values(s) == ["BAT=…"])
        #expect(s.platform.shells.count == 1)
        s.platform.finishShell(0, "87%")
        #expect(values(s) == ["BAT=87%"])
        s.clock.advance(4)
        #expect(s.platform.shells.count == 1)
        s.clock.advance(1)
        #expect(s.platform.shells.count == 2)
    }

    @Test func aPushedValueShowsUntilCleared() throws {
        let (s, engine) = try scene(#"{ "items": ["profile", { "push": "deploy", "icon": "shippingbox" }] }"#)
        #expect(values(s) == ["PROFILE=DESK"])
        _ = try engine.run(.set("deploy", "3 LEFT"))
        #expect(values(s) == ["PROFILE=DESK", "DEPLOY=3 LEFT"])
        #expect(s.platform.hud?.left.last?.icon == "shippingbox")
        _ = try engine.run(.set("deploy", "!FAILED"))
        #expect(s.platform.hud?.left.last?.tone == .alert && s.platform.hud?.left.last?.value == "FAILED")
        _ = try engine.run(.clear("deploy"))
        #expect(values(s) == ["PROFILE=DESK"])
    }

    @Test func aPushedValueSurvivesAReload() throws {
        let (s, engine) = try scene(#"{ "items": [{ "push": "agents", "label": "AI" }] }"#)
        // Set before its item exists counts too, for a config edited after.
        _ = try engine.run(.set("later", "1"))
        _ = try engine.run(.set("agents", "2"))
        let carry = engine.carry
        engine.stop()
        let next = try s.start()
        next.adopt(carry)
        #expect(values(s) == ["AI=2"])
        #expect(next.pushed["later"] == "1")
    }

    @Test func hideWhenTakesAQuietItemOffAndHoldsItBriefly() throws {
        let (s, engine) = try scene(#"{ "items": ["profile", { "shell": "cpu", "label": "CPU", "every": 1, "hideWhen": "< 80" }] }"#)
        defer { withExtendedLifetime(engine) {} }
        // Not its placeholder while the first run is out.
        #expect(values(s) == ["PROFILE=DESK"])
        s.platform.finishShell(0, "40%")
        #expect(values(s) == ["PROFILE=DESK"])
        s.clock.advance(1)
        s.platform.finishShell(1, "93%")
        #expect(values(s) == ["PROFILE=DESK", "CPU=93%"])
        s.clock.advance(1)
        s.platform.finishShell(2, "50%")
        #expect(values(s) == ["PROFILE=DESK", "CPU=50%"])
        s.clock.advance(Hud.hideHold)
        #expect(values(s) == ["PROFILE=DESK"])
    }

    @Test func theHoldStartsOverWhenAnItemComesBack() throws {
        let (s, engine) = try scene(#"{ "items": ["profile", { "push": "agents", "hideWhen": "0" }] }"#)
        defer { withExtendedLifetime(engine) {} }
        _ = try engine.run(.set("agents", "2"))
        s.clock.advance(60)
        _ = try engine.run(.clear("agents"))
        s.clock.advance(60)
        _ = try engine.run(.set("agents", "1"))
        s.clock.advance(1)
        _ = try engine.run(.set("agents", "0"))
        #expect(values(s) == ["PROFILE=DESK", "AGENTS=0"])
        s.clock.advance(Hud.hideHold)
        #expect(values(s) == ["PROFILE=DESK"])
    }

    private func rests(_ s: Scene) -> [HudRow.Rest?] { s.platform.hud?.left.map(\.rest) ?? [] }

    @Test func withoutQuietEveryItemSpeaks() throws {
        let (s, _) = try scene(#"{ "items": ["profile", "volume", "mic", "airdrop", "awake"] }"#)
        #expect(rests(s) == [nil, nil, nil, nil, nil])
    }

    @Test func quietRestsBuiltInsAtTheirNormalReading() throws {
        let (s, engine) = try scene(#"{ "quiet": true, "items": ["profile", "volume", "mic", "airdrop", "awake", "music", "bluetooth", "time"] }"#)
        #expect(rests(s) == [nil, .ticks, .square(lit: true), .square(lit: true), .square(lit: false), .square(lit: false), nil, nil])
        // Off normal, it speaks.
        s.platform.volume = (0.5, true)
        s.platform.micMuted = true
        s.platform.airDropMode = .everyone
        engine.hud?.refresh()
        #expect(rests(s) == [nil, nil, nil, nil, .square(lit: false), .square(lit: false), nil, nil])
    }

    @Test func theVolumeShowsItsFigureWhileItsChanged() throws {
        let (s, engine) = try scene(#"{ "quiet": true, "items": ["volume"] }"#)
        #expect(rests(s) == [.ticks])
        s.platform.volume = (0.6, false)
        engine.handle(.volumeChanged)
        #expect(rests(s) == [nil])
        s.clock.advance(Hud.volumeFor)
        engine.hud?.refresh()
        #expect(rests(s) == [.ticks])
        // A scroll on the item shows it too.
        engine.handle(.hudScrolled(0, delta: 1))
        #expect(rests(s) == [nil])
        // A change while the HUD is hidden doesn't, once it's back.
        s.clock.advance(Hud.volumeFor)
        _ = try engine.run(.hud)
        s.platform.volume = (0.2, false)
        _ = try engine.run(.hud)
        #expect(rests(s) == [.ticks])
    }

    @Test func aConfiguredToneDoesntQuietAMute() throws {
        let (s, engine) = try scene(#"{ "quiet": true, "items": [{ "item": "volume", "tone": "plain" }, "meeting"] }"#)
        s.platform.volume = (0.5, true)
        s.platform.meetingFeed = .denied
        engine.hud?.refresh()
        #expect(rests(s) == [nil, nil])
    }

    @Test func quietWhenRestsOneItemWithoutQuiet() throws {
        let (s, engine) = try scene(#"{ "items": [{ "item": "volume", "quietWhen": "< 80" }, { "push": "build", "quietWhen": "OK" }] }"#)
        _ = try engine.run(.set("build", "OK"))
        #expect(rests(s) == [.ticks, .square(lit: true)])
        _ = try engine.run(.set("build", "FAILED"))
        #expect(rests(s) == [.ticks, nil])
        // Once speaking it holds, so a value at the line doesn't flicker.
        _ = try engine.run(.set("build", "OK"))
        #expect(rests(s) == [.ticks, nil])
        s.clock.advance(Hud.hideHold)
        engine.hud?.refresh()
        #expect(rests(s) == [.ticks, .square(lit: true)])
        // Not on a corner panel, which lists words.
        let (corner, _) = try scene(#"{ "position": "topLeft", "items": [{ "item": "volume", "quietWhen": "< 80" }] }"#)
        #expect(rests(corner) == [nil])
    }

    @Test func newsSpeaksForAMinuteThenRestsLit() throws {
        let (s, engine) = try scene(#"{ "quiet": true, "items": [{ "item": "badge", "app": "Wrenfold" }] }"#)
        defer { withExtendedLifetime(engine) {} }
        s.platform.badges = ["Wrenfold": "3"]
        s.clock.advance(Hud.defaultBadgeEvery)
        #expect(rests(s) == [nil])
        s.clock.advance(Hud.newsFor)
        #expect(rests(s) == [.square(lit: true)])
        s.platform.badges = ["Wrenfold": "4"]
        s.clock.advance(Hud.defaultBadgeEvery)
        #expect(rests(s) == [nil])
        // Gone, then back with the same count: news again.
        s.clock.advance(Hud.newsFor)
        s.platform.badges = [:]
        s.clock.advance(Hud.defaultBadgeEvery)
        s.platform.badges = ["Wrenfold": "4"]
        s.clock.advance(Hud.defaultBadgeEvery)
        #expect(rests(s) == [nil])
    }

    @Test func aBadgeShowsWhileItsAppHasOne() throws {
        let (s, engine) = try scene(#"{ "items": ["profile", { "item": "badge", "app": "Wrenfold", "label": "MAIL" }, { "item": "badge", "app": "Slack" }] }"#)
        defer { withExtendedLifetime(engine) {} }
        #expect(values(s) == ["PROFILE=DESK"])
        s.platform.badges = ["Wrenfold": "3", "Slack": "•"]
        s.clock.advance(Hud.defaultBadgeEvery)
        #expect(values(s) == ["PROFILE=DESK", "MAIL=3", "SLACK=•"])
        // One walk of the Dock per read, whatever the number of items.
        #expect(s.platform.badgeReads == 2)
        s.platform.badges = [:]
        s.clock.advance(Hud.defaultBadgeEvery)
        #expect(values(s) == ["PROFILE=DESK"])
        s.platform.badges = ["Wrenfold": "1"]
        s.clock.advance(Hud.defaultBadgeEvery)
        engine.handle(.hudClicked(1))
        #expect(s.platform.launches.last == "open Wrenfold")
    }

    @Test func agentsCountBySessionAndWaitingIsRed() throws {
        let (s, engine) = try scene(#"{ "items": ["profile", { "item": "agents", "doneFor": 30 }] }"#)
        defer { withExtendedLifetime(engine) {} }
        #expect(values(s) == ["PROFILE=DESK"])
        _ = try engine.run(.agent(.running, session: "a", folder: "/code/site", pid: 900))
        _ = try engine.run(.agent(.running, session: "b", folder: "/code/api", pid: 901))
        #expect(values(s) == ["PROFILE=DESK", "AGENTS=2 RUNNING"])
        _ = try engine.run(.agent(.waiting, session: "b", folder: "/code/api", pid: 901))
        #expect(values(s) == ["PROFILE=DESK", "AGENTS=1 WAITING · 1 RUNNING"])
        #expect(s.platform.hud?.left.last?.tone == .alert)
        _ = try engine.run(.agent(.done, session: "c", folder: "/code/docs", pid: 902))
        #expect(s.platform.hud?.left.last?.parts == [HudPart("1 WAITING", .alert), HudPart("1 RUNNING", .accent), HudPart("1 DONE", .plain)])
        _ = try engine.run(.agent(.end, session: "c", folder: "/code/docs", pid: 902))
        _ = try engine.run(.agent(.done, session: "a", folder: "/code/site", pid: 900))
        _ = try engine.run(.agent(.end, session: "b", folder: "/code/api", pid: 901))
        #expect(values(s) == ["PROFILE=DESK", "AGENTS=1 DONE"])
        s.clock.advance(30)
        #expect(values(s) == ["PROFILE=DESK"])
    }

    @Test func anAgentWhoseProcessDiedIsDropped() throws {
        let (s, engine) = try scene(#"{ "items": ["agents"] }"#)
        defer { withExtendedLifetime(engine) {} }
        _ = try engine.run(.agent(.running, session: "a", folder: "/code/site", pid: 900))
        _ = try engine.run(.agent(.running, session: "b", folder: "/code/api", pid: nil))
        #expect(values(s) == ["AGENTS=2 RUNNING"])
        s.platform.dead = [900]
        s.clock.advance(1)
        #expect(values(s) == ["AGENTS=1 RUNNING"])
        // With no process to watch, only silence ends it.
        s.clock.advance(Engine.agentSilence)
        #expect(values(s) == [])
    }

    @Test func pickingAnAgentFocusesTheWindowItRunsIn() throws {
        let (s, engine) = try scene(#"{ "items": ["agents"] }"#)
        defer { withExtendedLifetime(engine) {} }
        s.platform.addWindow("Ghostty", title: "api — zsh")
        let site = s.platform.addWindow("Ghostty", title: "✳ site")
        // agent 900 under shell 800 under the terminal.
        s.platform.parents = [900: 800, 800: site.pid]
        _ = try engine.run(.agent(.running, session: "a", folder: "/code/site", pid: 900))
        _ = try engine.run(.agent(.waiting, session: "b", folder: "/code/api", pid: nil))
        engine.handle(.hudClicked(0))
        #expect(s.platform.pickers.last?.choices == ["api\tWAITING", "site\tRUNNING"])
        engine.handle(.picked(1))
        #expect(s.platform.focusLog.last == site)
        engine.handle(.hudClicked(0))
        engine.handle(.hudClicked(0))
        engine.handle(.picked(0))
        #expect(s.platform.alerts.last == "No window for api")
    }

    @Test func anAgentUnderADetachedServerBringsItsAppForward() throws {
        let (s, engine) = try scene(#"{ "items": [{ "item": "agents", "app": "Herdr" }] }"#)
        defer { withExtendedLifetime(engine) {} }
        // claude 900 under a shell under herdr-core 700, whose parent is launchd.
        s.platform.parents = [900: 800, 800: 700, 700: 1]
        _ = try engine.run(.agent(.waiting, session: "a", folder: "/code/site", pid: 900))
        engine.handle(.hudClicked(0))
        engine.handle(.picked(0))
        #expect(s.platform.launches.last == "open Herdr")
        #expect(s.platform.alerts.isEmpty)
    }

    @Test func aReusedPidDoesNotKeepACrashedAgent() throws {
        let (s, engine) = try scene(#"{ "items": ["agents"] }"#)
        defer { withExtendedLifetime(engine) {} }
        s.platform.starts[900] = 50
        _ = try engine.run(.agent(.waiting, session: "a", folder: "/code/site", pid: 900))
        #expect(values(s) == ["AGENTS=1 WAITING"])
        s.platform.starts[900] = 80
        s.clock.advance(1)
        #expect(values(s) == [])
    }

    @Test func eachAgentsItemKeepsDoneForItsOwnTime() throws {
        let (s, engine) = try scene(#"{ "items": [{ "item": "agents", "doneFor": 10 }], "right": [{ "item": "agents", "doneFor": 300 }] }"#)
        defer { withExtendedLifetime(engine) {} }
        _ = try engine.run(.agent(.done, session: "a", folder: "/code/site", pid: nil))
        s.clock.advance(10)
        #expect(values(s) == [])
        #expect(s.platform.hud?.right.map(\.value) == ["1 DONE"])
        s.clock.advance(290)
        #expect(s.platform.hud?.right.isEmpty == true)
    }

    @Test func aWindowNamingTheFolderAsAWordWins() throws {
        let (s, engine) = try scene(#"{ "items": ["agents"] }"#)
        defer { withExtendedLifetime(engine) {} }
        s.platform.addWindow("Ghostty", title: "webapp — zsh")
        let app = s.platform.addWindow("Ghostty", title: "app — zsh")
        s.platform.parents = [900: app.pid]
        _ = try engine.run(.agent(.running, session: "a", folder: "/code/app", pid: 900))
        engine.handle(.hudClicked(0))
        engine.handle(.picked(0))
        #expect(s.platform.focusLog.last == app)
    }

    @Test func taggedAppsCarryTheirTagOnTheTabs() throws {
        var s = Scene()
        s.edits = [(#""profileDir": "Default" }"#, ##""profileDir": "Default", "tag": "dev", "color": "#5CC8FF" }"##)]
        s.extra = #""hud": { "items": ["apps"] },"#
        s.platform.addWindow("Zed")
        s.platform.addWindow("Helium", title: "x - Development")
        s.platform.addWindow("Herdr")
        let engine = try s.start()
        guard case let .tabs(_, _, tags)? = s.platform.hud?.left.first?.style else { Issue.record("no tabs"); return }
        #expect(tags == [HudTag("DEV", RGB(0x5CC8FF)), nil])
        // Switching to it flashes its colour on the slot; to an untagged one, nothing.
        engine.switcher.press(1)
        #expect(s.platform.borders.isEmpty)
        engine.switcher.press(0)
        #expect(s.platform.borders.map(\.rect) == [CGRect(x: 1000, y: 0, width: 1000, height: 1000)] && s.platform.borders.first?.color == RGB(0x5CC8FF))
    }

    @Test func sendOpensTheFrontPageInTheOtherProfile() throws {
        let (s, engine) = try scene(#"{ "items": ["profile"] }"#)
        defer { withExtendedLifetime(engine) {} }
        // Not from another app: Helium's front window could be any profile.
        func front(_ app: String) { s.platform.bringToFront(s.platform.windows(pid: s.platform.process(app).pid)[0].ref) }
        front("Zed")
        #expect(throws: CommandError("send takes the page from the Helium window in front; switch to one first")) {
            try engine.run(.send("work"))
        }
        front("Helium")
        _ = try engine.run(.send("work"))
        #expect(s.platform.shells.last?.command.contains(#"tell application id "com.test.helium" to get URL of active tab"#) == true)
        s.platform.finishShell(s.platform.shells.count - 1, "https://example.com/a\n")
        #expect(s.platform.launches.last == "Profile 1 https://example.com/a")
        // A failed run's ERR or TIMEOUT is no page.
        for failed in ["ERR 1", "TIMEOUT", ""] {
            _ = try engine.run(.send("work"))
            s.platform.finishShell(s.platform.shells.count - 1, failed)
            #expect(s.platform.alerts.last == "Couldn't read Helium's page")
        }
        #expect(s.platform.launches.last == "Profile 1 https://example.com/a")
        #expect(throws: CommandError("this window is already dev")) { try engine.run(.send("dev")) }
        #expect(throws: CommandError("send needs an apps entry with a profileDir; there's dev, work")) { try engine.run(.send("zed")) }
    }

    @Test func theEdgeScansWhileAnAgentRunsAndPulsesOncePerWait() throws {
        let (s, engine) = try scene(#"{ "position": "top", "items": ["agents"] }"#)
        defer { withExtendedLifetime(engine) {} }
        #expect(s.platform.scans.isEmpty)
        _ = try engine.run(.agent(.running, session: "a", folder: "/code/site", pid: nil))
        _ = try engine.run(.agent(.running, session: "b", folder: "/code/api", pid: nil))
        #expect(s.platform.scans == [true])
        _ = try engine.run(.agent(.waiting, session: "a", folder: "/code/site", pid: nil))
        _ = try engine.run(.agent(.waiting, session: "a", folder: "/code/site", pid: nil))
        #expect(s.platform.agentPulses == 1)
        _ = try engine.run(.agent(.running, session: "a", folder: "/code/site", pid: nil))
        _ = try engine.run(.agent(.waiting, session: "a", folder: "/code/site", pid: nil))
        #expect(s.platform.agentPulses == 2)
        _ = try engine.run(.agent(.done, session: "b", folder: "/code/api", pid: nil))
        #expect(s.platform.scans == [true, false])
        s.clock.advance(5)
        #expect(s.platform.scans == [true, false])
    }

    @Test func agentMotionOffOrACornerPanelKeepsTheEdgeStill() throws {
        for hud in [#"{ "agentMotion": false, "items": ["agents"] }"#, #"{ "position": "topRight", "items": ["agents"] }"#] {
            let (s, engine) = try scene(hud)
            _ = try engine.run(.agent(.running, session: "a", folder: "/code/site", pid: nil))
            _ = try engine.run(.agent(.waiting, session: "b", folder: "/code/api", pid: nil))
            #expect(s.platform.scans.isEmpty && s.platform.agentPulses == 0, "\(hud)")
        }
    }

    @Test func agentsSurviveAReload() throws {
        let (s, engine) = try scene(#"{ "items": ["agents"] }"#)
        _ = try engine.run(.agent(.waiting, session: "a", folder: "/code/site", pid: 900))
        let carry = engine.carry
        engine.stop()
        let next = try s.start()
        next.adopt(carry)
        #expect(values(s) == ["AGENTS=1 WAITING"])
    }

    @Test func hideWhenMatchesBuiltInValues() throws {
        let (s, engine) = try scene(#"{ "items": ["profile", { "item": "awake", "hideWhen": "off" }] }"#)
        #expect(values(s) == ["PROFILE=DESK"])
        s.platform.setAwake(true)
        engine.hud?.refresh()
        #expect(values(s) == ["PROFILE=DESK", "AWAKE=00h 00m"])
    }

    @Test func hideWhenRules() {
        let cases: [(String, String, Bool)] = [
            ("79%", "< 80", true), ("80%", "< 80", false), ("80", "<= 80", true), ("0", "> 0", false),
            ("3", ">=3", true), ("0", "0", true), ("0%", "0", true), ("0.0", "0", true), ("10", "0", false),
            ("OFF", "off", true), ("ON", "OFF", false), ("…", "< 80", false), ("NONE", "> 1", false),
        ]
        for (value, rule, hides) in cases { #expect(Hud.hides(value, when: rule) == hides, "\(value) \(rule)") }
    }

    @Test func aSlowShellNeverStacks() throws {
        let (s, engine) = try scene(#"{ "items": [{ "shell": "sleep 100", "every": 1 }] }"#)
        defer { withExtendedLifetime(engine) {} }
        s.clock.advance(10)
        #expect(s.platform.shells.count == 1)
    }

    @Test func redrawsOnlyOnChange() throws {
        let (s, engine) = try scene(#"{ "items": ["profile"] }"#)
        defer { withExtendedLifetime(engine) {} }
        s.clock.advance(10)
        #expect(s.platform.hudDraws == 1)
    }

    @Test func hiddenStartsHiddenAndToggles() throws {
        let (s, engine) = try scene(#"{ "hidden": true }"#)
        #expect(s.platform.hud == nil)
        _ = try engine.run(.hud)
        #expect(s.platform.hud != nil)
        _ = try engine.run(.hud)
        #expect(s.platform.hud == nil)
    }

    @Test func movesWithTheScreen() throws {
        let (s, engine) = try scene(#"{ "items": ["profile"] }"#)
        let moved = CGRect(x: 0, y: 0, width: 2560, height: 1440)
        s.platform.screens = [ScreenInfo(name: "LF32TU87", frame: moved, usable: moved)]
        engine.handle(.screensChanged)
        #expect(s.platform.hud?.screens == [moved])
    }

    @Test func allPutsABarOnEveryScreen() throws {
        let (s, engine) = try scene(#"{ "screen": "all" }"#)
        #expect(s.platform.hud?.screens == [full])
        let side = CGRect(x: 2000, y: 0, width: 1440, height: 900)
        s.platform.screens.append(ScreenInfo(name: "Built-in", frame: side, usable: side))
        engine.handle(.screensChanged)
        #expect(s.platform.hud?.screens == [full, side])
    }

    @Test func spanSplitsTheBarAcrossScreensLeftToRight() throws {
        let (s, engine) = try scene(#"{ "position": "top", "screen": "span" }"#)
        let left = CGRect(x: -3008, y: 0, width: 3008, height: 1692)
        s.platform.screens.append(ScreenInfo(name: "LF32TU87", frame: left, usable: left))
        engine.handle(.screensChanged)
        #expect(s.platform.hud?.screens == [left, full])
        #expect(s.platform.hud?.placement == .bar(top: true, reserve: true, split: true))
    }

    @Test func aSplitBarPutsTheMarkAndLeftItemsFirstAndTheRightItemsLast() {
        let l = [HudRow("A", "1")], r = [HudRow("B", "2")]
        let split = HudPlacement.bar(top: true, reserve: true, split: true)
        #expect(split.bar(0, of: 3, left: l, right: r) == (l, [], true))
        #expect(split.bar(1, of: 3, left: l, right: r) == ([], [], false))
        #expect(split.bar(2, of: 3, left: l, right: r) == ([], r, false))
        // One screen: the whole bar.
        #expect(split.bar(0, of: 1, left: l, right: r) == (l, r, true))
        #expect(HudPlacement.bar(top: true, reserve: true).bar(1, of: 2, left: l, right: r) == (l, r, true))
        // Middle ends the first bar; on one screen it's left off.
        let m = [HudRow("M", "3")]
        #expect(split.bar(0, of: 2, left: l, middle: m, right: r) == (l, m, true))
        #expect(split.bar(1, of: 2, left: l, middle: m, right: r) == ([], r, false))
        #expect(split.bar(0, of: 1, left: l, middle: m, right: r) == (l, r, true))
    }

    @Test func middleItemsKeepTheirOwnPlaceAndIndex() throws {
        let (s, engine) = try scene(#"{ "screen": "span", "items": ["profile"], "middle": ["launcher"], "right": ["airdrop"] }"#)
        #expect(s.platform.hud?.middle.map(\.label) == ["LAUNCH"])
        #expect(s.platform.hud?.middle.first?.actionItem == 1)
        #expect(s.platform.hud?.right.first?.actionItem == 2)
        engine.handle(.hudClicked(1))
        #expect(s.platform.pickers.last?.title == "apps")
        _ = try engine.run(.hud)
        #expect(s.platform.hud == nil)
    }

    @Test func onTwoScreensTheLightFollowsTheFocusedWindow() throws {
        let (s, engine) = try scene(#"{ "position": "top", "screen": "span", "middle": ["volume"], "right": ["date", "time"] }"#)
        let left = CGRect(x: -3008, y: 0, width: 3008, height: 1692)
        s.platform.screens.append(ScreenInfo(name: "LF32TU87", frame: left, usable: left))
        let there = s.platform.addWindow("Zed", frame: CGRect(x: -2000, y: 100, width: 800, height: 600))
        s.platform.bringToFront(there)
        engine.handle(.screensChanged)
        var rows = try #require(s.platform.hudRows)
        // The clock stays where it's set, and lit when its bar dims.
        #expect(rows.right.map(\.label) == ["TIME"] && rows.right.first?.steady == true)
        #expect(rows.focus == 0 && rows.dim)
        let here = s.platform.addWindow("Finder", frame: CGRect(x: 100, y: 100, width: 800, height: 600))
        s.platform.bringToFront(here)
        engine.hud?.refresh()
        rows = try #require(s.platform.hudRows)
        #expect(rows.focus == 1 && rows.right.map(\.label) == ["TIME"])
        // The desktop clicked, no window: the lit screen stays.
        s.platform.frontmostPid = nil
        engine.hud?.refresh()
        #expect(s.platform.hudRows?.focus == 1)
    }

    @Test func dimUnfocusedFalseKeepsEveryBarLit() throws {
        let (s, engine) = try scene(#"{ "screen": "span", "dimUnfocused": false, "right": ["time"] }"#)
        let left = CGRect(x: -3008, y: 0, width: 3008, height: 1692)
        s.platform.screens.append(ScreenInfo(name: "LF32TU87", frame: left, usable: left))
        engine.handle(.screensChanged)
        #expect(s.platform.hudRows?.dim == false)
    }

    @Test func aModuleListsItsItemsInPlaceEachFramedByIt() throws {
        let (s, engine) = try scene(#"{ "items": ["profile", { "module": "aud", "items": ["mic", "volume"] }, "time"] }"#)
        let rows = try #require(s.platform.hud?.left)
        #expect(rows.map(\.label) == ["PROFILE", "MIC", "VOL", "TIME"])
        #expect(rows.map { $0.module?.name } == [nil, "AUD", "AUD", nil])
        #expect(rows[1].module?.state == .quiet)
        // Its items keep their own clicks, by their place in the flat list.
        #expect(rows[1].actionItem == 1 && rows[2].actionItem == 2)
        s.platform.micMuted = true
        engine.hud?.refresh()
        #expect(s.platform.hud?.left[2].module?.state == .alert)
    }

    @Test func anAccentItemIsntNewsAndADateInAnotherModuleStaysThere() throws {
        let (s, _) = try scene(#"{ "items": [{ "module": "X", "items": [{ "text": "hi", "tone": "accent" }, "date"] }, "time"] }"#)
        let rows = try #require(s.platform.hud?.left)
        #expect(rows.map(\.label) == ["", "DATE", "TIME"])
        #expect(rows[0].module?.state == .quiet)
    }

    @Test func aModuleNeedsNoName() throws {
        let (s, _) = try scene(#"{ "items": [{ "items": ["mic", "volume"] }, "time"] }"#)
        let rows = try #require(s.platform.hud?.left)
        #expect(rows.map { $0.module?.name } == ["", "", nil])
        #expect(rows[0].module?.id == rows[1].module?.id)
    }

    @Test func aModuleWithMailIsNews() throws {
        let (s, engine) = try scene(#"{ "items": [{ "module": "SIG", "items": [{ "item": "badge", "app": "Wrenfold" }, "mic"] }] }"#)
        defer { withExtendedLifetime(engine) {} }
        s.platform.badges = ["Wrenfold": "3"]
        s.clock.advance(Hud.defaultBadgeEvery)
        #expect(s.platform.hud?.left.map { $0.module?.state } == [.news, .news])
    }

    @Test func aModuleNeedsANameAndItemsAndNoModuleInside() {
        for (hud, error) in [
            (#"{ "items": [{ "module": "A", "items": [] }] }"#, "hud.items[0] is a module: give it its items, as { \"module\": \"LINK\", \"items\": [\"wifi\"] }; the name is optional"),
            (#"{ "items": [{ "module": "A", "item": "time", "items": ["date"] }] }"#, "hud.items[0] is a module: give it its items, as { \"module\": \"LINK\", \"items\": [\"wifi\"] }; the name is optional"),
            (#"{ "items": [{ "module": "A", "items": [{ "module": "B", "items": ["time"] }] }] }"#, "hud.items[0]: a module can't hold another module"),
            (#"{ "items": [{ "item": "time", "fold": true }] }"#, "hud.items[0]: fold belongs to a module, e.g. { \"module\": \"LINK\", \"items\": [\"wifi\"] }"),
            (#"{ "items": [{ "module": "NETWORK", "items": ["wifi"] }] }"#, "hud.items[0].module 'NETWORK' is too long; up to 5 letters, as it stands on end"),
            // A mistake inside a module names its place there.
            (#"{ "items": ["profile", { "module": "A", "items": ["mic", "bogus"] }] }"#, "hud.items[1].items[1] 'bogus' isn't a HUD item; there's \(HudItem.builtIns.joined(separator: ", "))"),
        ] {
            #expect(throws: ConfigError(error)) { try scene(hud) }
        }
    }

    @Test func theEdgesGoOnAirWhileTheMicRecordsUnmuted() throws {
        let (s, engine) = try scene(#"{ "items": ["time"] }"#)
        #expect(s.platform.edges == Edges())
        s.platform.micInUse = true
        engine.hud?.refresh()
        #expect(s.platform.edges == Edges(onAir: true))
        s.platform.micMuted = true
        engine.hud?.refresh()
        #expect(s.platform.edges == Edges())
        // Hiding the HUD takes the light away too.
        s.platform.micMuted = false
        engine.hud?.refresh()
        _ = try engine.run(.hud)
        #expect(s.platform.edges == Edges())
    }

    @Test func theEdgesBreatheAsAMeetingStartsAndShowALowBattery() throws {
        let (s, engine) = try scene(#"{ "items": ["time", "meeting"] }"#)
        let now = s.platform.wallClock
        s.platform.meetingFeed = .ready([Meeting(title: "Crit", start: now.addingTimeInterval(90), end: now.addingTimeInterval(1800))])
        s.platform.battery = Battery(percent: 15, charging: false, pluggedIn: false)
        engine.hud?.refresh()
        // Not yet a minute out.
        #expect(s.platform.edges == Edges(battery: 0.15))
        s.platform.wallClock = now.addingTimeInterval(45)
        engine.hud?.refresh()
        #expect(s.platform.edges == Edges(meeting: true, battery: 0.15))
        s.platform.wallClock = now.addingTimeInterval(90 + 121)
        s.platform.battery = Battery(percent: 15, charging: true, pluggedIn: true)
        engine.hud?.refresh()
        #expect(s.platform.edges == Edges())
    }

    @Test func eachEdgeCanBeTurnedOff() throws {
        let (s, engine) = try scene(#"{ "items": ["time"], "edges": { "onAir": false, "battery": false } }"#)
        s.platform.micInUse = true
        s.platform.battery = Battery(percent: 5, charging: false, pluggedIn: false)
        // No meeting item, so the calendar isn't read for the frame.
        let now = s.platform.wallClock
        s.platform.meetingFeed = .ready([Meeting(title: "Crit", start: now.addingTimeInterval(30), end: now.addingTimeInterval(1800))])
        engine.hud?.refresh()
        #expect(s.platform.edges == Edges())
    }

    @Test func spanPutsTheHigherOfStackedScreensFirst() throws {
        let (s, engine) = try scene(#"{ "screen": "span" }"#)
        let above = CGRect(x: 0, y: -1440, width: 2560, height: 1440)
        s.platform.screens.append(ScreenInfo(name: "Above", frame: above, usable: above))
        engine.handle(.screensChanged)
        #expect(s.platform.hud?.screens == [above, full])
    }

    @Test func aBarThatStaysPutMovesNothing() throws {
        let (s, engine) = try scene("{}")
        let bar = CGRect(x: 0, y: 0, width: 2000, height: 28)
        let other = CGRect(x: 2000, y: 0, width: 1440, height: 28)
        let w = s.platform.addWindow("Finder", frame: CGRect(x: 100, y: 28, width: 600, height: 472))
        engine.handle(.hudSpaceChanged(from: [bar], to: [bar, other]))
        #expect(s.platform.frame(w) == CGRect(x: 100, y: 28, width: 600, height: 472))
    }

    @Test func aBarsScreenGoingAwayGivesBackOnlyItsSpace() throws {
        let (s, engine) = try scene("{}")
        let bar = CGRect(x: 0, y: 0, width: 2000, height: 28)
        let gone = CGRect(x: 2000, y: 0, width: 1440, height: 28)
        let under = s.platform.addWindow("Finder", frame: CGRect(x: 100, y: 28, width: 600, height: 472))
        let underGone = s.platform.addWindow("Notes", frame: CGRect(x: 2100, y: 28, width: 600, height: 472))
        engine.handle(.hudSpaceChanged(from: [bar, gone], to: [bar]))
        #expect(s.platform.frame(under) == CGRect(x: 100, y: 28, width: 600, height: 472))
        #expect(s.platform.frame(underGone) == CGRect(x: 2100, y: 0, width: 600, height: 500))
    }

    @Test func aReloadKeepsItHidden() throws {
        let (s, engine) = try scene("{}")
        _ = try engine.run(.hud)
        let carry = engine.carry
        engine.stop()
        let next = try s.start()
        next.adopt(carry)
        #expect(s.platform.hud == nil)
        #expect(next.hudVisible == false)
    }

    @Test func theBarsSpaceMovesOnlyTheWindowsItMeets() throws {
        let (s, engine) = try scene("{}")
        let bar = CGRect(x: 0, y: 0, width: 2000, height: 28)
        let finder = s.platform.addWindow("Finder", frame: CGRect(x: 100, y: 0, width: 600, height: 500))
        let away = CGRect(x: 100, y: 600, width: 600, height: 300)
        let notes = s.platform.addWindow("Notes", frame: away)
        engine.handle(.hudSpaceChanged(from: [], to: [bar]))
        #expect(s.platform.frame(finder) == CGRect(x: 100, y: 28, width: 600, height: 472))
        #expect(s.platform.frame(notes) == away)
        engine.handle(.hudSpaceChanged(from: [bar], to: []))
        #expect(s.platform.frame(finder) == CGRect(x: 100, y: 0, width: 600, height: 500))
    }

    @Test func aWindowOpeningUnderTheBarMovesClear() throws {
        let (s, engine) = try scene("{}")
        let bar = CGRect(x: 0, y: 0, width: 2000, height: 28)
        s.platform.hudSpace = [bar]
        let usable = CGRect(x: 0, y: 28, width: 2000, height: 1172)
        s.platform.screens = [ScreenInfo(name: "Built-in", frame: CGRect(x: 0, y: 0, width: 2000, height: 1200), usable: usable)]
        let small = s.platform.addWindow("Finder", frame: CGRect(x: 100, y: 0, width: 600, height: 500))
        let tall = s.platform.addWindow("Finder", frame: CGRect(x: 800, y: 0, width: 600, height: 1200))
        let other = s.platform.addWindow("Notes", frame: CGRect(x: 100, y: 10, width: 600, height: 500))
        engine.handle(.windowsChanged(s.platform.process("Finder")))
        // Room below: it moves down whole. None: it's cut to fit.
        #expect(s.platform.frame(small) == CGRect(x: 100, y: 28, width: 600, height: 500))
        #expect(s.platform.frame(tall) == CGRect(x: 800, y: 28, width: 600, height: 1172))
        // Only the app that opened one; another's left under the bar is its own.
        #expect(s.platform.frame(other) == CGRect(x: 100, y: 10, width: 600, height: 500))
        engine.handle(.appActivated(s.platform.process("Notes")))
        #expect(s.platform.frame(other) == CGRect(x: 100, y: 28, width: 600, height: 500))
    }

    @Test func aDraggedWindowIsLeftUnderTheBar() throws {
        let (s, engine) = try scene("{}")
        s.platform.hudSpace = [CGRect(x: 0, y: 0, width: 2000, height: 28)]
        let w = s.platform.addWindow("Finder", frame: CGRect(x: 100, y: 0, width: 600, height: 500))
        s.platform.leftMouseDown = true
        engine.handle(.windowsChanged(s.platform.process("Finder")))
        s.clock.advance(1)
        #expect(s.platform.frame(w) == CGRect(x: 100, y: 0, width: 600, height: 500))
    }

    @Test func theBarsSpaceKeepsUndo() throws {
        let (s, engine) = try scene("{}")
        let dev = s.platform.windows(pid: s.platform.process("Helium").pid)[0].ref
        engine.bindings.first { $0.key == "f" }!.action()
        #expect(s.platform.frame(dev) == full)
        engine.handle(.hudSpaceChanged(from: [], to: [CGRect(x: 0, y: 0, width: 2000, height: 28)]))
        engine.undo()
        // The right slot; `right` here is the helper above.
        #expect(s.platform.frame(dev) == CGRect(x: 1000, y: 0, width: 1000, height: 1000))
    }

    @Test func aBottomBarCutsFromBelow() throws {
        let (s, engine) = try scene("{}")
        let bar = CGRect(x: 0, y: 972, width: 2000, height: 28)
        let w = s.platform.addWindow("Finder", frame: CGRect(x: 0, y: 500, width: 600, height: 500))
        engine.handle(.hudSpaceChanged(from: [], to: [bar]))
        #expect(s.platform.frame(w) == CGRect(x: 0, y: 500, width: 600, height: 472))
        engine.handle(.hudSpaceChanged(from: [bar], to: []))
        #expect(s.platform.frame(w) == CGRect(x: 0, y: 500, width: 600, height: 500))
    }

    @Test func aReloadHidesIt() throws {
        let (s, engine) = try scene("{}")
        engine.stop()
        #expect(s.platform.hud == nil)
    }

    @Test func badItemsFailAtLoad() throws {
        let cases: [(String, String)] = [
            (#"{ "items": ["weather"] }"#, "hud.items[0] 'weather' isn't a HUD item; there's \(HudItem.builtIns.joined(separator: ", "))"),
            (#"{ "items": [{ "text": "a", "shell": "b" }] }"#, "hud.items[0] needs exactly one of item, text, shell or push"),
            (#"{ "items": [{ "item": "app", "format": "HH" }] }"#, "hud.items[0]: format only applies to time, date and meeting"),
            (#"{ "items": [{ "shell": "x", "every": 0 }] }"#, "hud.items[0].every must be at least 1 second"),
            (#"{ "items": [{ "item": "time", "every": 5 }] }"#, "hud.items[0]: every only applies to shell and badge"),
            (#"{ "items": [{ "item": "time", "fromat": "HH" }] }"#, "hud.items[0] has an unknown key `fromat`"),
            (#"{ "items": [{ "item": "app", "tone": "neon" }] }"#, "hud.items[0].tone 'neon' should be plain, bright, accent, alert or muted"),
            (#"{ "position": "middle" }"#, "hud.position 'middle' should be one of top, bottom, topLeft, topRight, bottomLeft, bottomRight"),
            (#"{ "right": ["weather"] }"#, "hud.right[0] 'weather' isn't a HUD item; there's \(HudItem.builtIns.joined(separator: ", "))"),
            (#"{ "screen": "tv" }"#, "hud.screen names unknown screen 'tv'"),
            (#"{ "position": "topLeft", "reserve": true }"#, "hud.reserve only applies to a bar (position top or bottom)"),
            (#"{ "position": "topLeft", "screen": "all" }"#, "hud.screen 'all' only applies to a bar (position top or bottom)"),
            (#"{ "position": "topLeft", "screen": "span" }"#, "hud.screen 'span' only applies to a bar (position top or bottom)"),
            (#"{ "middle": ["time"] }"#, "hud.middle only applies with screen \"span\"; put these in items or right"),
        ]
        for (hud, message) in cases {
            var s = Scene()
            s.extra = #""hud": \#(hud),"#
            #expect(throws: ConfigError(message)) { try s.config() }
        }
    }

    @Test func theLauncherListsAppsAndOpensThePick() throws {
        let (s, engine) = try scene(#"{ "items": ["launcher"] }"#)
        let notes = URL(fileURLWithPath: "/Applications/Notes.app")
        s.platform.apps = [("Ghostty", URL(fileURLWithPath: "/Applications/Ghostty.app")), ("Notes", notes)]
        #expect(s.platform.hud?.left.first?.actionItem == 0)
        engine.handle(.hudClicked(0))
        #expect(s.platform.pickers.last?.choices == ["Ghostty", "Notes"])
        #expect(s.platform.pickers.last?.item == 0)
        // Picks are by what was listed, even if /Applications changed since.
        s.platform.apps = []
        engine.handle(.picked(1))
        #expect(s.platform.opened == [notes])
        engine.handle(.picked(5))
        #expect(s.platform.opened == [notes])
    }

    @Test func theLauncherCommandHangsFromTheBarOnlyWhileItShows() throws {
        let (s, engine) = try scene(#"{ "right": ["time", "launcher"] }"#)
        _ = try engine.run(.launcher)
        // The default left items come first: profile, app, ice.
        #expect(s.platform.pickers.last?.item == 4)
        _ = try engine.run(.hud)
        _ = try engine.run(.launcher)
        #expect(s.platform.pickers.count == 2)
        #expect(s.platform.pickers.last?.item == nil)
    }

    @Test func theLauncherCommandWorksWithoutTheItem() throws {
        let (s, engine) = try scene(#"{ "position": "topLeft", "items": ["launcher"] }"#)
        _ = try engine.run(.launcher)
        #expect(s.platform.pickers.last?.item == nil)
    }

    @Test func aMeterItemShowsItsPercentageAsALevel() throws {
        let (s, _) = try scene(#"{ "items": [{ "text": "18%", "label": "CPU", "meter": true }, { "text": "n/a", "meter": true }, { "text": "40%" }] }"#)
        let rows = try #require(s.platform.hud?.left)
        #expect(rows[0].style == .gauge(0.18))
        #expect(rows[0].value == "18%")
        // Not a number: text, as without `meter`.
        #expect(rows[1].style == .text)
        #expect(rows[2].style == .text)
        #expect(Hud.meterLevel("!95%") == nil)
        #expect(Hud.meterLevel("250") == 1)
    }

    @Test func aMeterPastItsAlertLineTurnsRed() throws {
        let (s, _) = try scene(#"{ "items": [{ "text": "91%", "label": "CPU", "meter": true, "alertAbove": 80 }, { "text": "40%", "meter": true, "alertAbove": 80 }] }"#)
        let rows = try #require(s.platform.hud?.left)
        #expect(rows[0].style == .gauge(0.91, warn: 0.8) && rows[0].tone == .alert)
        #expect(rows[1].style == .gauge(0.4, warn: 0.8) && rows[1].tone == .plain)
        #expect(throws: (any Error).self) { try scene(#"{ "items": [{ "text": "4", "alertAbove": 80 }] }"#) }
        // A built-in gauge takes the line too.
        let (loud, _) = try scene(#"{ "items": [{ "item": "volume", "alertAbove": 40 }] }"#)
        #expect(loud.platform.hud?.left.first?.style == .gauge(0.5, warn: 0.4) && loud.platform.hud?.left.first?.tone == .alert)
    }

    @Test func readingsWithALevelAreGauges() throws {
        let (s, engine) = try scene(#"{ "items": ["volume", "wifi", "bluetooth"] }"#)
        s.platform.bluetoothDevices = [BluetoothDevice(name: "Keyboard", address: "k", connected: true),
                                       BluetoothDevice(name: "Pods", address: "p", connected: true)]
        engine.hud?.refresh()
        let rows = try #require(s.platform.hud?.left)
        // Bluetooth is a count to click, not a level.
        #expect(rows.map(\.style) == [.gauge(0.5), .gauge(0.75), .text])
        s.platform.wifiSignal = nil
        engine.hud?.refresh()
        // No reading, no gauge.
        #expect(s.platform.hud?.left[1].style == .text)
    }

    @Test func dateAndTimeApartStayApart() throws {
        let (s, _) = try scene(#"{ "items": ["date", "volume", "time"] }"#)
        #expect(s.platform.hud?.left.map(\.label) == ["DATE", "VOL", "TIME"])
        let (popup, _) = try scene(#"{ "items": ["date", { "item": "time", "popup": "cal" }] }"#)
        // A time with its own popup keeps it.
        #expect(popup.platform.hud?.left.map(\.label) == ["DATE", "TIME"])
        let (corner, _) = try scene(#"{ "position": "topLeft", "items": ["date", "time"] }"#)
        // A corner panel lists rows, so it keeps both.
        #expect(corner.platform.hud?.left.map(\.label) == ["DATE", "TIME"])
    }

    @Test func onlyTheTrackAirDropAndMeetingFlicker() throws {
        let (s, _) = try scene(#"{ "items": ["airdrop", "time", { "item": "music" }] }"#)
        #expect(s.platform.hud?.left.map(\.flicker) == [true, false, true])
    }

    @Test func theBootLogSumsUpWhatStarted() throws {
        let (_, engine) = try scene(#"{ "position": "top", "screen": "span" }"#)
        #expect(engine.hudBoots)
        let clean = engine.bootLines(hotkeyProblems: [], trusted: true)
        #expect(clean.map(\.label) == ["SCREENS", "PROFILE", "HOTKEYS", "ACCESS", "STATUS"])
        #expect(clean.first?.value == "1 · SPAN")
        #expect(clean.last == BootLine("STATUS", "HUD ONLINE"))
        let bad = engine.bootLines(hotkeyProblems: ["⌃⌥W taken"], trusted: false)
        #expect(bad[2].ok == false && bad[2].value.hasSuffix("1 WON'T WORK"))
        #expect(bad[3] == BootLine("ACCESS", "ACCESSIBILITY OFF", ok: false))
        #expect(bad.last == BootLine("STATUS", "2 TO FIX", ok: false))
    }

    @Test func theBootLogChecksOnlyWhatTheHudShows() throws {
        let (plain, engine) = try scene(#"{ "position": "top", "items": ["time"] }"#)
        plain.platform.calendarDenied = true
        plain.platform.bluetoothDenied = true
        #expect(!engine.hudUses("meeting"))
        #expect(engine.bootLines(hotkeyProblems: [], trusted: true)[3] == BootLine("ACCESS", "OK"))
        let (s, both) = try scene(#"{ "position": "top", "screen": "span", "middle": ["meeting"], "right": ["bluetooth"] }"#)
        s.platform.calendarDenied = true
        s.platform.bluetoothDenied = true
        #expect(both.hudUses("meeting") && both.hudUses("bluetooth"))
        #expect(both.bootLines(hotkeyProblems: [], trusted: true)[3] == BootLine("ACCESS", "CALENDAR BLUETOOTH OFF", ok: false))
    }

    @Test func theMarkOpensAnArcWithTheSessionFurtherOut() throws {
        let (s, engine) = try scene(#"{ "position": "top" }"#)
        s.platform.quittableApps = ["Zed", "Helium"]
        engine.handle(.hudClicked(HudRows.markItem))
        let arc = try #require(s.platform.arcs.last)
        #expect(arc.rings.map { $0.map(\.label) } == [["LOCK", "SLEEP", "THEME", "CONFIG"], ["QUIT ALL", "RESTART", "SHUT DOWN"]])
        // Only what ends the session is held, and it says what it'll quit.
        #expect(arc.rings[0].allSatisfy { !$0.hold } && arc.rings[1].allSatisfy(\.hold))
        #expect(arc.rings[1][2].note == "Quits 2 apps first.")
        s.platform.pickArc(4, engine)
        #expect(s.platform.quits == 1 && s.platform.shutDowns == 0)
        // A second click closes it.
        engine.handle(.hudClicked(HudRows.markItem))
        engine.handle(.hudClicked(HudRows.markItem))
        #expect(!s.platform.arcOpen)
    }

    @Test func theMarkLocksAndSleeps() throws {
        let (s, engine) = try scene(#"{ "position": "top" }"#)
        pick(.editConfig, engine)
        #expect(s.platform.configOpens == 1)
        pick(.lock, engine)
        pick(.sleep, engine)
        #expect(s.platform.locks == 1 && s.platform.sleeps == 1 && s.platform.quits == 0)
    }

    private func pick(_ choice: Engine.PowerChoice, _ engine: Engine) {
        engine.handle(.hudClicked(HudRows.markItem))
        engine.handle(.arcPicked(Engine.powerRings.flatMap { $0 }.firstIndex(of: choice)!))
    }

    private func askShutDown(_ engine: Engine) { pick(.shutDown, engine) }

    @Test func aHeldShutDownQuitsAppsThenShutsDown() throws {
        let (s, engine) = try scene(#"{ "position": "top" }"#)
        s.platform.quittableApps = ["Zed"]
        engine.handle(.hudClicked(HudRows.markItem))
        #expect(s.platform.quits == 0)
        engine.handle(.arcPicked(6))
        #expect(s.platform.quits == 1 && s.platform.powerOffs == [.shutDown])
    }

    @Test func restartGoesTheSameWay() throws {
        let (s, engine) = try scene(#"{ "position": "top" }"#)
        s.platform.quittableApps = ["Pages"]
        s.platform.holdouts = ["Pages"]
        pick(.restart, engine)
        #expect(s.platform.powerLogs.last?.title == "KURODECK · RESTART")
        #expect(s.platform.powerLogs.last?.lines == [BootLine("PAGES", "QUITTING"), BootLine("CANCEL", "CLICK THE MARK"),
                                                     BootLine("STATUS", "RESTARTING")])
        engine.handle(.hudClicked(HudRows.markItem))
        #expect(s.platform.arcs.last?.rings == [[ArcSegment("CANCEL RESTART")]])
        s.platform.holdouts = []
        s.platform.quittableApps = []
        s.clock.advance(0.6)
        #expect(s.platform.powerOffs == [.restart])
    }

    @Test func shutDownWaitsForSlowAppsAndGivesUpOnHoldouts() throws {
        let (s, engine) = try scene(#"{ "position": "top" }"#)
        s.platform.quittableApps = ["Zed", "Xcode"]
        s.platform.slow = ["Xcode"]
        askShutDown(engine)
        #expect(s.platform.shutDowns == 0)
        // On a bar the log says what's left instead of an alert.
        #expect(s.platform.powerLogs.last?.lines == [BootLine("ZED", "CLOSED"), BootLine("XCODE", "QUITTING"),
                                                     BootLine("CANCEL", "CLICK THE MARK"), BootLine("STATUS", "SHUTTING DOWN")])
        s.platform.quittableApps = []
        s.clock.advance(0.6)
        #expect(s.platform.powerLogs.last?.lines?.last == BootLine("STATUS", "SHUTTING DOWN"))
        #expect(s.platform.sweptOut == 1 && s.platform.shutDowns == 1)

        s.platform.quittableApps = ["Pages"]
        s.platform.holdouts = ["Pages"]
        askShutDown(engine)
        s.clock.advance(Engine.powerOffWait + 1)
        #expect(s.platform.shutDowns == 1)
        #expect(s.platform.alerts.last != "Not shutting down")
        #expect(s.platform.powerLogs.last?.lines == [BootLine("PAGES", "STILL OPEN", ok: false),
                                                     BootLine("STATUS", "NOT SHUTTING DOWN", ok: false)])
        #expect(!engine.powerOffPending && s.platform.sweptOut == 1)
    }

    @Test func aCornerPanelAlertsInsteadOfALog() throws {
        let (s, engine) = try scene(#"{ "position": "topRight" }"#)
        s.platform.quittableApps = ["Pages"]
        s.platform.holdouts = ["Pages"]
        engine.quitAll(then: .shutDown)
        #expect(s.platform.alerts.last == "Shutting down once every app has quit" && s.platform.powerLogs.isEmpty)
        s.clock.advance(Engine.powerOffWait + 1)
        #expect(s.platform.alerts.last == "Not shutting down" && s.platform.powerLogs.isEmpty)
    }

    @Test func theMarkPicksATheme() throws {
        let (s, engine) = try scene(#"{ "position": "top" }"#)
        s.platform.configText = s.json()
        pick(.theme, engine)
        #expect(s.platform.pickers.last?.title == Engine.themeTitle)
        #expect(s.platform.pickers.last?.choices.first == "● kuro")
        engine.handle(.picked(Palette.presetNames.firstIndex(of: "glacier")!))
        let saved = try Config.decode(Data(s.platform.configText!.utf8))
        #expect(saved.palette == Palette.presets["glacier"])

        // A theme of its own keeps its colours over the new base.
        s.platform.configText = s.json().replacingOccurrences(of: "{", with: ##"{ "theme": { "base": "kuro", "accent": "#00E5FF" },"##,
                                                               options: [], range: s.json().range(of: "{"))
        _ = try engine.setTheme("synth")
        let mine = try Config.decode(Data(s.platform.configText!.utf8))
        #expect(mine.palette.accent == RGB(hex: "#00E5FF") && mine.palette.danger == Palette.presets["synth"]!.danger)

        // A font with no base keeps the font; the pick adds a base beside it.
        s.platform.configText = s.json().replacingOccurrences(of: "{", with: #"{ "theme": { "font": "JetBrains Mono" },"#,
                                                               options: [], range: s.json().range(of: "{"))
        _ = try engine.setTheme("phosphor")
        let font = try Config.decode(Data(s.platform.configText!.utf8))
        #expect(font.font == "JetBrains Mono" && font.palette == Palette.presets["phosphor"])
    }

    @Test func rightClickingVolumePicksTheOutput() throws {
        let (s, engine) = try scene(#"{ "items": ["volume"] }"#)
        s.platform.audioOutputs = [AudioOutput(id: 7, name: "MacBook Pro Speakers", current: true),
                                   AudioOutput(id: 9, name: "AirPods", current: false)]
        engine.handle(.hudRightClicked(0))
        #expect(s.platform.pickers.last?.title == Engine.outputsTitle)
        #expect(s.platform.pickers.last?.choices == ["# Speakers", "● MacBook Pro Speakers", "AirPods", "# Input", "MacBook Air Microphone\tON"])
        engine.handle(.picked(2))
        #expect(s.platform.outputSets == [9])
    }

    @Test func aPendingShutDownCanBeCancelled() throws {
        let (s, engine) = try scene(#"{ "position": "top" }"#)
        s.platform.quittableApps = ["Pages"]
        s.platform.holdouts = ["Pages"]
        askShutDown(engine)
        engine.handle(.hudClicked(HudRows.markItem))
        #expect(s.platform.arcs.last?.rings == [[ArcSegment("CANCEL SHUTDOWN")]])
        engine.handle(.arcPicked(0))
        #expect(!engine.powerOffPending && s.platform.alerts.last == "Shutdown cancelled")
        #expect(s.platform.powerLogs.last?.lines == nil)
        s.platform.quittableApps = []
        s.clock.advance(1)
        #expect(s.platform.shutDowns == 0)

        // Quitting alone also drops one that's waiting, as does a reload.
        s.platform.quittableApps = ["Pages"]
        askShutDown(engine)
        engine.quitAll(then: nil)
        #expect(!engine.powerOffPending)
        askShutDown(engine)
        engine.stop()
        #expect(!engine.powerOffPending && s.platform.alerts.last == "Shutdown cancelled")
    }

    @Test func theBatteryIconFollowsTheCharge() throws {
        let (s, engine) = try scene(#"{ "position": "top", "items": [{ "item": "battery", "meter": true }] }"#)
        func row() -> HudRow? { s.platform.hud?.left.first }
        #expect(row() == nil)
        // Never more than there is, full from 95.
        for (percent, icon) in [(100, "battery.100percent"), (95, "battery.100percent"), (94, "battery.75percent"),
                                (75, "battery.75percent"), (74, "battery.50percent"), (63, "battery.50percent"),
                                (50, "battery.50percent"), (49, "battery.25percent"), (25, "battery.25percent"),
                                (24, "battery.0percent"), (8, "battery.0percent")] {
            s.platform.battery = Battery(percent: percent, charging: false, pluggedIn: false)
            engine.hud?.refresh()
            #expect(row()?.icon == icon)
            #expect(row()?.value == "\(percent)%")
        }
        #expect(row()?.tone == .alert && row()?.style == .gauge(0.08))
        s.platform.battery = Battery(percent: 8, charging: true, pluggedIn: true)
        engine.hud?.refresh()
        #expect(row()?.icon == "battery.100percent.bolt" && row()?.tone == .plain)
        s.platform.battery = Battery(percent: 80, charging: false, pluggedIn: true)
        engine.hud?.refresh()
        #expect(row()?.icon == "powerplug")
    }

    @Test func alertBelowSetsWhenTheBatteryTurnsRed() throws {
        let (s, engine) = try scene(#"{ "position": "top", "items": [{ "item": "battery", "alertBelow": 30 }] }"#)
        s.platform.battery = Battery(percent: 30, charging: false, pluggedIn: false)
        engine.hud?.refresh()
        #expect(s.platform.hud?.left.first?.tone == .alert)
        s.platform.battery = Battery(percent: 31, charging: false, pluggedIn: false)
        engine.hud?.refresh()
        #expect(s.platform.hud?.left.first?.tone == .plain)
    }

    @Test func micMutesFromTheBarAndTheCommand() throws {
        let (s, engine) = try scene(#"{ "position": "top", "items": ["mic"] }"#)
        #expect(s.platform.hud?.left.first?.value == "ON")
        engine.handle(.hudClicked(0))
        #expect(s.platform.micMuted == true)
        #expect(s.platform.hud?.left.first == HudRow("MIC", "MUTED", .alert, icon: "mic.slash.fill", actionItem: 0))
        #expect(try engine.run(.mic) == "mic on")
        s.platform.micMuted = nil
        engine.hud?.refresh()
        #expect(s.platform.hud?.left.first?.value == "NONE")
        #expect(try engine.run(.mic) == "no mic to mute")
    }

    @Test func awakeCountsUpWhileOn() throws {
        let (s, engine) = try scene(#"{ "position": "top", "items": ["awake"] }"#)
        #expect(s.platform.hud?.left.first?.value == "OFF")
        engine.handle(.hudClicked(0))
        #expect(s.platform.awakeSince != nil)
        s.platform.wallClock = s.platform.wallClock.addingTimeInterval(3720)
        engine.hud?.refresh()
        #expect(s.platform.hud?.left.first?.value == "01h 02m")
        engine.handle(.hudClicked(0))
        #expect(s.platform.awakeSince == nil)
    }

    @Test func aClickTurnsWiFiOffAndOn() throws {
        let (s, engine) = try scene(#"{ "position": "top", "items": ["wifi"] }"#)
        engine.handle(.hudClicked(0))
        #expect(s.platform.wifiPower == [false])
        s.platform.wifi = .off
        engine.handle(.hudClicked(0))
        #expect(s.platform.wifiPower == [false, true])
        // No list: that's the right-click.
        #expect(s.platform.wifiScans.isEmpty && s.platform.pickers.isEmpty)
        // An open offer to turn it on closes with the click.
        engine.handle(.hudRightClicked(0))
        #expect(s.platform.pickerShowing(Engine.wifiOffTitle))
        engine.handle(.hudClicked(0))
        #expect(!s.platform.pickerShowing(Engine.wifiOffTitle))
    }

    @Test func aClickWaitsOutAJoinAndSaysWhenSwitchingFails() throws {
        let (s, engine) = try scene(#"{ "position": "top", "items": ["wifi"] }"#)
        engine.handle(.hudRightClicked(0))
        engine.handle(.hudClicked(0))
        // Mid-scan: left alone.
        #expect(s.platform.wifiPower.isEmpty)
        s.platform.wifiScans.first?([])
        s.platform.wifiPowerFails = true
        engine.handle(.hudClicked(0))
        #expect(s.platform.hud?.left.first?.value == "FAILED")
    }

    @Test func wifiScansThenJoins() throws {
        let (s, engine) = try scene(#"{ "position": "top", "items": ["wifi"] }"#)
        #expect(s.platform.hud?.left.first?.icon == "wifi")
        engine.handle(.hudRightClicked(0))
        #expect(s.platform.hud?.left.first?.value == "SCANNING")
        // Clicked again mid-scan: still the one scan, so one list.
        engine.handle(.hudRightClicked(0))
        #expect(s.platform.wifiScans.count == 1)
        s.platform.wifiScans.first?([WiFiNetwork(name: "Cafe", secure: false, current: false),
                                     WiFiNetwork(name: "Home", secure: true, current: true),
                                     WiFiNetwork(name: "Attic", secure: true, current: false)])
        #expect(s.platform.pickers.last?.choices == ["# Current", "● Home", "# Nearby", "Attic", "Cafe (open)"])
        engine.handle(.picked(3))
        #expect(s.platform.wifiJoins.map(\.name) == ["Attic"])
        #expect(s.platform.hud?.left.first?.value == "JOINING")
        s.platform.wifiJoins.first?.done(false)
        #expect(s.platform.hud?.left.first?.value == "FAILED")
        #expect(s.platform.alerts.last == "Couldn't join Attic")
        s.clock.advance(Hud.wifiFailedFor + 0.1)
        #expect(s.platform.hud?.left.first?.value == "")
    }

    @Test func wifiOffOffersToTurnItOnAndDeniedOpensSettings() throws {
        let (s, engine) = try scene(#"{ "position": "top", "items": ["wifi"] }"#)
        s.platform.wifi = .off
        engine.handle(.hudRightClicked(0))
        #expect(s.platform.pickers.last?.choices == ["Turn Wi-Fi on"])
        #expect(s.platform.pickers.last?.title == Engine.wifiOffTitle)
        engine.handle(.picked(0))
        #expect(s.platform.wifiPower == [true])

        let (d, denied) = try scene(#"{ "position": "top", "items": ["wifi"] }"#)
        d.platform.wifiDenied = true
        denied.handle(.hudRightClicked(0))
        #expect(d.platform.opened.last == Engine.locationPrivacy)
        #expect(d.platform.wifiScans.isEmpty)

        // Turned down at the prompt the scan waited on.
        let (p, prompted) = try scene(#"{ "position": "top", "items": ["wifi"] }"#)
        prompted.handle(.hudRightClicked(0))
        p.platform.wifiDenied = true
        p.platform.wifiScans.first?(nil)
        #expect(p.platform.opened.last == Engine.locationPrivacy)
        #expect(p.platform.hud?.left.first?.value == "")
        #expect(p.platform.pickers.isEmpty)
    }

    @Test func aTopBarFollowsTheMenuBarUnlessTurnedOff() throws {
        let (s, _) = try scene(#"{ "position": "top" }"#)
        #expect(s.platform.followsMenuBar == true)
        let (off, _) = try scene(#"{ "position": "top", "followMenuBar": false }"#)
        #expect(off.platform.followsMenuBar == false)
        #expect(throws: ConfigError.self) { try self.scene(#"{ "position": "bottom", "followMenuBar": false }"#) }
    }

    @Test func theBarDropsByWhatOfTheMenuBarShows() {
        let top = CGFloat(0), (minX, maxX) = (CGFloat(0), CGFloat(1440))
        func drop(_ bars: [CGRect]) -> CGFloat { MenuBarFollow.drop(menuBars: bars, screenTop: top, minX: minX, maxX: maxX) }
        #expect(drop([CGRect(x: 0, y: -30, width: 1440, height: 30)]) == 0)
        #expect(drop([CGRect(x: 0, y: -8, width: 1440, height: 30)]) == 22)
        #expect(drop([CGRect(x: 0, y: 0, width: 1440, height: 30)]) == 30)
        // Another screen's menu bar, beside or far above, isn't this one's.
        #expect(drop([CGRect(x: -3008, y: -792, width: 3008, height: 30)]) == 0)
        #expect(drop([CGRect(x: 0, y: -900, width: 1440, height: 30)]) == 0)
        #expect(drop([]) == 0)
    }

    @Test func aBootAtLoginWaitsForTheScreensToSettle() {
        func at(_ t: Double, screen: Double? = nil, bar: Bool = true) -> LoginBoot {
            LoginBoot.decide(sinceLaunch: t, sinceScreenChange: screen, canBoot: bar)
        }
        #expect(at(0) == .wait(4))
        #expect(at(4) == .now)
        // A screen just connected: two quiet seconds first.
        #expect(at(5, screen: 0.5) == .wait(1.5))
        // No bar yet waits for its screen, until the cap.
        #expect(at(5, bar: false) == .wait(10))
        #expect(at(15, bar: false) == .giveUp)
        // A screen that keeps changing can't hold it past the cap.
        #expect(at(14, screen: 0) == .wait(1))
        #expect(at(15, screen: 0) == .now)
    }

    @Test func aCornerPanelOrHiddenHudDoesntBoot() throws {
        let (_, corner) = try scene(#"{ "position": "topLeft" }"#)
        #expect(!corner.hudBoots)
        let (_, hidden) = try scene(#"{ "hidden": true }"#)
        #expect(!hidden.hudBoots)
    }

    @Test func bluetoothShowsWhatsConnected() throws {
        let (s, engine) = try scene(#"{ "items": ["bluetooth"] }"#)
        #expect(values(s) == ["BT=0"])
        s.platform.bluetoothDevices = [
            BluetoothDevice(name: "Magic Keyboard", address: "a", connected: true),
            BluetoothDevice(name: "Grant's AirPods Pro", address: "b", connected: true),
        ]
        engine.handle(.bluetoothChanged)
        #expect(values(s) == ["BT=2"])
        s.platform.bluetoothDevices = nil
        engine.handle(.bluetoothChanged)
        #expect(values(s) == ["BT=OFF"])
    }

    @Test func bluetoothListsConnectedFirstAndTogglesThePick() throws {
        let (s, engine) = try scene(#"{ "items": ["bluetooth"] }"#)
        s.platform.bluetoothDevices = [
            BluetoothDevice(name: "Mouse", address: "m", connected: false),
            BluetoothDevice(name: "AirPods", address: "p", connected: false),
            BluetoothDevice(name: "Keyboard", address: "k", connected: true),
        ]
        #expect(s.platform.hud?.left.first?.actionItem == 0)
        engine.handle(.hudClicked(0))
        #expect(s.platform.pickers.last?.title == "bluetooth")
        #expect(s.platform.pickers.last?.choices == ["● Keyboard", "AirPods", "Mouse"])
        engine.handle(.picked(0))
        engine.handle(.picked(1))
        #expect(s.platform.bluetoothSets.map(\.address) == ["k", "p"])
        #expect(s.platform.bluetoothSets.map(\.connected) == [false, true])
    }

    @Test func bluetoothShowsConnectingThenFailedForAMoment() throws {
        let (s, engine) = try scene(#"{ "items": ["bluetooth"] }"#)
        s.platform.bluetoothDevices = [BluetoothDevice(name: "AirPods", address: "p", connected: false)]
        engine.handle(.hudClicked(0))
        engine.handle(.picked(0))
        #expect(values(s) == ["BT=CONNECTING"])
        engine.handle(.bluetoothConnectEnded(ok: false))
        #expect(values(s) == ["BT=FAILED"])
        #expect(s.platform.hud?.left.first?.tone == .alert)
        s.clock.advance(Hud.bluetoothFailedFor + 1)
        #expect(values(s) == ["BT=0"])
        // A disconnect has nothing to wait for.
        s.platform.bluetoothDevices = [BluetoothDevice(name: "AirPods", address: "p", connected: true)]
        engine.handle(.hudClicked(0))
        engine.handle(.picked(0))
        #expect(values(s) == ["BT=1"])
    }

    @Test func refusedBluetoothSaysSoAndOpensTheSetting() throws {
        let (s, engine) = try scene(#"{ "items": ["bluetooth"] }"#)
        s.platform.bluetoothDenied = true
        engine.handle(.bluetoothChanged)
        #expect(values(s) == ["BT=NO ACCESS"])
        engine.handle(.hudClicked(0))
        #expect(s.platform.pickers.isEmpty)
        #expect(s.platform.opened == [Engine.bluetoothPrivacy])
    }

    @Test func everyBuiltInIsClickableOrPlainlyNot() {
        // A new built-in lands here first, so taking clicks is a choice.
        #expect(Set(HudItem.builtIns).subtracting(Hud.clickable) == ["profile", "app", "ice", "dive", "time", "uptime", "battery"])
    }

    @Test func aCustomisedBluetoothItemRunsItsOwnClick() throws {
        let (s, engine) = try scene(#"{ "items": [{ "item": "bluetooth", "click": "true" }] }"#)
        engine.handle(.hudClicked(0))
        #expect(s.platform.pickers.isEmpty)
    }

    @Test func airDropSwitchesBetweenEveryoneAndContacts() throws {
        let (s, engine) = try scene(#"{ "items": ["airdrop"] }"#)
        #expect(values(s) == ["AIRDROP=CONTACTS"])
        engine.handle(.hudClicked(0))
        // Shown at once, written once the clicks stop.
        #expect(values(s) == ["AIRDROP=EVERYONE"])
        #expect(s.platform.airDropMode == .contacts)
        s.clock.advance(1)
        #expect(s.platform.airDropMode == .everyone)
        #expect(s.platform.hud?.left.first?.tone == .accent)
        engine.handle(.hudClicked(0))
        s.clock.advance(1)
        #expect(s.platform.airDropMode == .contacts)
        s.platform.airDropMode = .off
        engine.handle(.hudClicked(0))
        s.clock.advance(1)
        #expect(s.platform.airDropMode == .everyone)
    }

    @Test func quickAirDropClicksWriteOnce() throws {
        let (s, engine) = try scene(#"{ "items": ["airdrop"] }"#)
        engine.handle(.hudClicked(0))
        engine.handle(.hudClicked(0))
        engine.handle(.hudClicked(0))
        s.clock.advance(1)
        #expect(s.platform.airDropWrites == [.everyone])
        // Back where it started: nothing to write.
        engine.handle(.hudClicked(0))
        engine.handle(.hudClicked(0))
        s.clock.advance(1)
        #expect(s.platform.airDropWrites == [.everyone])
    }

    @Test func hidingTheHudWritesAPendingAirDropClick() throws {
        let (s, engine) = try scene(#"{ "items": ["airdrop"] }"#)
        engine.handle(.hudClicked(0))
        _ = try engine.run(.hud)
        #expect(s.platform.airDropMode == .everyone)
    }

    @Test func anUnknownAirDropSettingShowsAsItIs() throws {
        let (s, engine) = try scene(#"{ "items": ["airdrop"] }"#)
        s.platform.airDropMode = AirDropMode(setting: "Everyone For 10 Minutes")
        // Anything that refreshes the bar.
        engine.handle(.volumeChanged)
        #expect(values(s) == ["AIRDROP=EVERYONE FOR 10 MINUTES"])
        #expect(s.platform.hud?.left.first?.tone == .muted)
        #expect(AirDropMode(setting: nil) == .contacts)
        #expect(AirDropMode(setting: "Everyone For 10 Minutes").setting == "Everyone For 10 Minutes")
    }

    @Test func aCustomisedAirDropItemRunsItsOwnClick() throws {
        let (s, engine) = try scene(#"{ "items": [{ "item": "airdrop", "click": "true" }] }"#)
        engine.handle(.hudClicked(0))
        s.clock.advance(1)
        #expect(s.platform.airDropMode == .contacts)
        #expect(s.platform.airDropWrites.isEmpty)
    }

    @Test func pickerMatchesPutPrefixesFirst() {
        let apps = ["Activity Monitor", "Calendar", "Notes", "Photo Booth", "Photos", "Terminal"]
        #expect(pickerMatches(apps, "") == Array(apps.indices))
        #expect(pickerMatches(apps, "ot") == [2, 3, 4])
        #expect(pickerMatches(apps, "pho") == [3, 4])
        #expect(pickerMatches(apps, "t") == [5, 0, 2, 3, 4])
        #expect(pickerMatches(apps, "act mon") == [0])
        #expect(pickerMatches(apps, "zz").isEmpty)
    }

    @Test func allCantAlsoBeAScreenName() throws {
        var s = Scene()
        s.extra = #""hud": { "screen": "all" },"#
        s.edits = [(#""main": "Built-in""#, #""main": "Built-in", "all": "LF32""#)]
        #expect(throws: ConfigError("hud.screen 'all' means every screen; rename the screens entry 'all' to use it as a screen")) {
            try s.config()
        }
    }

    @Test func formatsUptime() {
        #expect(Hud.duration(59 * 60) == "00h 59m")
        #expect(Hud.duration(86400 + 60) == "1d 00h 01m")
    }
}
