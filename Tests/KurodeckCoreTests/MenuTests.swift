import Foundation
import Testing
@testable import KurodeckCore

// What each menu holds, and which filter as you type: those listing your own
// stuff do, short fixed ones don't.
@MainActor
struct MenuTests {
    private func scene(_ items: String) throws -> (Scene, Engine) {
        var s = Scene()
        s.extra = #""music": { "root": "/m" }, "hud": { "position": "top", "items": \#(items) },"#
        s.platform.folders["/m"] = [URL(fileURLWithPath: "/m/Album")]
        s.platform.audio["/m/Album"] = [URL(fileURLWithPath: "/m/Album/01 - X - One.mp3")]
        s.platform.addWindow("Zed")
        s.platform.addWindow("Helium", title: "x - Development")
        return (s, try s.start())
    }

    private func last(_ s: Scene) throws -> Menu { try #require(s.platform.menus.last) }

    @Test func listsOfYourStuffFilter() throws {
        let (s, engine) = try scene(#"["launcher", "music", "agents", "wifi"]"#)
        s.platform.apps = [("Notes", URL(fileURLWithPath: "/Applications/Notes.app"))]
        var titles: [String] = []
        func opened() throws {
            let menu = try last(s)
            #expect(menu.filters, "\(menu.title)")
            titles.append(menu.title)
        }
        _ = try engine.run(.launcher)
        try opened()
        _ = try engine.run(.windows)
        try opened()
        _ = try engine.run(.music(.pick))
        try opened()
        s.platform.closePicker()
        engine.handle(.picked(1))
        _ = try engine.run(.music(.tracks))
        try opened()
        _ = try engine.run(.agent(.running, session: "a", folder: "/code/site", pid: 900))
        engine.handle(.hudClicked(2))
        try opened()
        engine.handle(.hudClicked(3))
        s.platform.wifiScans.first?([WiFiNetwork(name: "Home", secure: true, current: true)])
        try opened()
        #expect(titles == ["apps", Engine.windowsTitle, Music.foldersTitle, "queue/Album", Engine.agentsTitle, Engine.wifiTitle])
    }

    @Test func shortFixedListsDont() throws {
        let (s, engine) = try scene(#"["volume", "bluetooth"]"#)
        s.platform.audioOutputs = [AudioOutput(id: 1, name: "Speakers", current: true)]
        engine.handle(.hudRightClicked(0))
        #expect(try last(s).title == Engine.outputsTitle)
        #expect(try last(s).filters == false)
        s.platform.bluetoothDevices = (1...12).map { BluetoothDevice(name: "Pad \($0)", address: "\($0)", connected: false) }
        engine.handle(.hudClicked(1))
        // However many devices are paired.
        #expect(try last(s).title == "bluetooth")
        #expect(try last(s).filters == false)
        engine.toggleTheme()
        #expect(try last(s).title == Engine.themeTitle)
        #expect(try last(s).filters == false)
    }

    @Test func whatsInUseIsLit() throws {
        let (s, engine) = try scene(#"["volume", "bluetooth"]"#)
        s.platform.audioOutputs = [AudioOutput(id: 1, name: "Speakers", current: false), AudioOutput(id: 2, name: "AirPods", current: true)]
        engine.handle(.hudRightClicked(0))
        let markers = try last(s).rows.map(\.marker)
        #expect(markers == [.off, .on, .none])
        s.platform.closePicker()
        s.platform.bluetoothDevices = [BluetoothDevice(name: "Keyboard", address: "k", connected: true)]
        engine.handle(.hudClicked(1))
        #expect(try last(s).items == [.row("Keyboard", marker: .on)])
    }

    @Test func theQueueHasOnlySongsItsActionsAreKeys() throws {
        let (s, engine) = try scene(#"["music"]"#)
        _ = try engine.run(.music(.pick))
        s.platform.closePicker()
        engine.handle(.picked(1))
        _ = try engine.run(.music(.tracks))
        let menu = try last(s)
        #expect(menu.actions == 0)
        #expect(menu.items == [.row(MenuRow("One", meta: "NOW", marker: .number("01"), tone: .current))])
        #expect(menu.keys.map(\.id) == ["play", "next", "shuffle", "folders"])
    }

    @Test func outputsAreGroupedByKindUnderTheirLevelWithTheMicLast() throws {
        let (s, engine) = try scene(#"["volume"]"#)
        s.platform.audioOutputs = [AudioOutput(id: 1, name: "AirPods", current: true, kind: .headphones(.airPodsPro)),
                                   AudioOutput(id: 2, name: "Speakers", current: false),
                                   AudioOutput(id: 3, name: "LF32", current: false, kind: .display, fixedLevel: true),
                                   AudioOutput(id: 4, name: "Teams Audio", current: false, kind: .other)]
        engine.handle(.hudRightClicked(0))
        let menu = try last(s)
        #expect(menu.instrument == .level(LevelMeter(level: 0.5, muted: false)))
        #expect(menu.headings == ["Headphones", "Speakers", "Displays", "Other", "Input"])
        let rows = menu.rows
        #expect(rows.map(\.glyph) == ["airpods.pro", "hifispeaker", "display", "waveform", "mic"])
        #expect(rows[2].meta == "FIXED LEVEL")
        #expect(rows.last?.name == "MacBook Air Microphone")
        // The mic's row mutes it; a heading picks nothing.
        engine.handle(.picked(menu.items.count - 1))
        #expect(s.platform.micMuted == true)
        engine.handle(.hudRightClicked(0))
        engine.handle(.picked(0))
        #expect(s.platform.outputSets.isEmpty)
    }

    @Test func theMeterFollowsTheVolumeKeysWhileOpen() throws {
        let (s, engine) = try scene(#"["volume"]"#)
        s.platform.audioOutputs = [AudioOutput(id: 1, name: "Speakers", current: true)]
        engine.handle(.hudRightClicked(0))
        s.platform.volume = (0.8, false)
        engine.handle(.volumeChanged)
        #expect(s.platform.menuUpdates.last?.instrument == .level(LevelMeter(level: 0.8, muted: false)))
    }

    @Test func theOutputMenuStepsTheLevelAndMutesTheMic() throws {
        let (s, engine) = try scene(#"["volume"]"#)
        s.platform.audioOutputs = [AudioOutput(id: 1, name: "Speakers", current: true)]
        s.platform.micMuted = false
        engine.handle(.hudRightClicked(0))
        engine.handle(.menuKey("louder", row: 0))
        #expect(abs((s.platform.volume?.level ?? 0) - 0.55) < 0.0001)
        engine.handle(.menuKey("quieter", row: 0))
        engine.handle(.menuKey("quieter", row: 0))
        #expect(abs((s.platform.volume?.level ?? 0) - 0.45) < 0.0001)
        engine.handle(.menuKey("mic", row: nil))
        #expect(s.platform.micMuted == true)
        #expect(s.platform.menuUpdates.last?.keys.first { $0.id == "mic" }?.name == "unmute mic")
    }

    @Test func whatMatchedIsFoundIgnoringCase() {
        #expect(pickerHighlights("Dream of Arrakis", "arr") == [NSRange(location: 9, length: 3)])
        #expect(pickerHighlights("Night on Arrakis", "night ark") == [NSRange(location: 0, length: 5)])
        #expect(pickerHighlights("Gom Jabbar", "").isEmpty)
    }

    @Test func wifiGroupsTheCurrentNetworkAndTabTurnsItOff() throws {
        let (s, engine) = try scene(#"["wifi"]"#)
        engine.handle(.hudClicked(0))
        s.platform.wifiScans.first?([WiFiNetwork(name: "Attic", secure: true, current: false)])
        // Not joined to any: no Current heading.
        #expect(try last(s).items == [.heading("Nearby"), .row("Attic")])
        engine.handle(.picked(0))
        #expect(s.platform.wifiJoins.isEmpty)
        engine.handle(.menuKey("off", row: 1))
        #expect(s.platform.wifiPower == [false])
        #expect(!s.platform.pickerShowing(Engine.wifiTitle))
    }

    @Test func aMenuKeyWithNoMenuOpenDoesNothing() throws {
        let (s, engine) = try scene(#"["music"]"#)
        engine.handle(.menuKey("shuffle", row: nil))
        #expect(s.platform.menus.isEmpty)
        #expect(engine.music.shuffle == false)
    }
}
