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
        #expect(try last(s).items == [.row("Speakers"), .row("AirPods", marker: .on)])
        s.platform.closePicker()
        s.platform.bluetoothDevices = [BluetoothDevice(name: "Keyboard", address: "k", connected: true)]
        engine.handle(.hudClicked(1))
        #expect(try last(s).items == [.row("Keyboard", marker: .on)])
    }

    @Test func theQueuesActionsStayOutOfTheFilter() throws {
        let (s, engine) = try scene(#"["music"]"#)
        _ = try engine.run(.music(.pick))
        s.platform.closePicker()
        engine.handle(.picked(1))
        _ = try engine.run(.music(.tracks))
        let menu = try last(s)
        #expect(menu.actions == Music.tracksHead)
        #expect(menu.items[Music.tracksHead] == .row("One", marker: .on))
    }

    @Test func whatMatchedIsFoundIgnoringCase() {
        #expect(pickerHighlights("Dream of Arrakis", "arr") == [NSRange(location: 9, length: 3)])
        #expect(pickerHighlights("Night on Arrakis", "night ark") == [NSRange(location: 0, length: 5)])
        #expect(pickerHighlights("Gom Jabbar", "").isEmpty)
    }

    @Test func wifiGroupsTheCurrentNetworkAndTurnsOffFromTheLastRow() throws {
        let (s, engine) = try scene(#"["wifi"]"#)
        engine.handle(.hudClicked(0))
        s.platform.wifiScans.first?([WiFiNetwork(name: "Attic", secure: true, current: false)])
        // Not joined to any: no Current heading.
        #expect(try last(s).items == [.heading("Nearby"), .row("Attic"), .row("Turn Wi-Fi off")])
        engine.handle(.picked(0))
        #expect(s.platform.wifiJoins.isEmpty)
        engine.handle(.picked(2))
        #expect(s.platform.wifiPower == [false])
    }

    @Test func aMenuKeyWithNoMenuOpenDoesNothing() throws {
        let (s, engine) = try scene(#"["music"]"#)
        engine.handle(.menuKey("shuffle"))
        #expect(s.platform.menus.isEmpty)
        #expect(engine.music.shuffle == false)
    }
}
