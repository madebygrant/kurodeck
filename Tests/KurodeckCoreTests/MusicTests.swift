import Foundation
import Testing
@testable import KurodeckCore

@MainActor
struct MusicTests {
    private let root = URL(fileURLWithPath: "/m", isDirectory: true)
    private func file(_ path: String) -> URL { URL(fileURLWithPath: "/m/" + path) }

    private func scene(_ music: String = #"{ "root": "/m" }"#) throws -> (Scene, Engine) {
        var s = Scene()
        s.extra = #""music": \#(music), "hud": { "items": ["music"] },"#
        s.platform.folders["/m"] = [URL(fileURLWithPath: "/m/Zed"), URL(fileURLWithPath: "/m/Album")]
        s.platform.audio["/m/Album"] = [file("Album/10 Ten.mp3"), file("Album/2 Two.mp3"), file("Album/1 One.flac")]
        return (s, try s.start())
    }

    private func row(_ s: Scene) -> HudRow? { s.platform.hud?.rows.first }

    private func playAlbum(_ s: Scene, _ engine: Engine) throws {
        _ = try engine.run(.music(.pick))
        engine.handle(.picked(1))
    }

    @Test func pickListsTheRootThenItsFolders() throws {
        let (s, engine) = try scene()
        #expect(row(s)?.value == "PICK A FOLDER")
        _ = try engine.run(.music(.pick))
        let picker = try #require(s.platform.pickers.last)
        #expect(picker.title == "MUSIC")
        #expect(picker.choices == ["All of m", "Album", "Zed"])
        #expect(picker.item == 0)
    }

    @Test func aFolderPlaysInTrackOrder() throws {
        let (s, engine) = try scene()
        try playAlbum(s, engine)
        #expect(s.platform.playing == file("Album/1 One.flac"))
        #expect(row(s)?.value == "1 ONE")
        engine.handle(.audioEnded)
        #expect(s.platform.playing == file("Album/2 Two.mp3"))
        engine.handle(.audioEnded)
        engine.handle(.audioEnded)
        // After the last it stops, back at the first track.
        #expect(row(s)?.tone == .muted)
        #expect(row(s)?.value == "1 ONE")
    }

    @Test func unplayableFilesAreSkipped() throws {
        let (s, engine) = try scene()
        s.platform.unplayable = [file("Album/1 One.flac")]
        try playAlbum(s, engine)
        #expect(s.platform.playing == file("Album/2 Two.mp3"))
    }

    @Test func aFolderWithoutAudioSaysSo() throws {
        let (s, engine) = try scene()
        _ = try engine.run(.music(.pick))
        engine.handle(.picked(2))
        #expect(row(s)?.value == "NO AUDIO")
        #expect(s.platform.playing == nil)
    }

    @Test func toggleAsksForAFolderUntilThereIsOne() throws {
        let (s, engine) = try scene()
        engine.handle(.hudClicked(0))
        #expect(s.platform.pickers.count == 1)
        try playAlbum(s, engine)
        engine.handle(.hudClicked(0))
        #expect(s.platform.paused)
        #expect(row(s)?.icon == "pause.fill")
        _ = try engine.run(.music(.toggle))
        #expect(!s.platform.paused)
    }

    @Test func aRightClickPicksAFolder() throws {
        let (s, engine) = try scene()
        engine.handle(.hudRightClicked(0))
        #expect(s.platform.pickers.last?.item == 0)
    }

    @Test func oneTrackPerScrollBurst() throws {
        let (s, engine) = try scene()
        try playAlbum(s, engine)
        engine.handle(.hudScrolled(0, delta: -1))
        engine.handle(.hudScrolled(0, delta: -1))
        #expect(s.platform.playing == file("Album/2 Two.mp3"))
        s.clock.advance(1)
        engine.handle(.hudScrolled(0, delta: 1))
        #expect(s.platform.playing == file("Album/1 One.flac"))
        // Previous from the first wraps to the last.
        _ = try engine.run(.music(.previous))
        #expect(s.platform.playing == file("Album/10 Ten.mp3"))
    }

    @Test func shuffleKeepsTheTrackPlaying() throws {
        let (s, engine) = try scene()
        try playAlbum(s, engine)
        _ = try engine.run(.music(.next))
        _ = try engine.run(.music(.shuffle))
        #expect(s.platform.playing == file("Album/2 Two.mp3"))
        #expect(row(s)?.icon == "shuffle")
        engine.handle(.audioEnded)
        engine.handle(.audioEnded)
        #expect(Set([s.platform.playing]).isSubset(of: [file("Album/1 One.flac"), file("Album/10 Ten.mp3")]))
        _ = try engine.run(.music(.shuffle))
        #expect(row(s)?.icon == "music.note")
    }

    @Test func aShuffleBlockShufflesFromTheStart() throws {
        let (s, engine) = try scene(#"{ "root": "/m", "shuffle": true }"#)
        try playAlbum(s, engine)
        #expect(row(s)?.icon == "shuffle")
    }

    @Test func aReloadKeepsTheQueue() throws {
        let (s, engine) = try scene()
        try playAlbum(s, engine)
        let carry = engine.carry
        engine.stop()
        let next = try s.start()
        next.adopt(carry)
        #expect(row(s)?.value == "1 ONE")
        next.handle(.audioEnded)
        #expect(s.platform.playing == file("Album/2 Two.mp3"))
    }

    @Test func aPickGoesToTheListLastOpened() throws {
        let (s, engine) = try scene()
        s.platform.apps = [("Notes", URL(fileURLWithPath: "/Applications/Notes.app"))]
        _ = try engine.run(.launcher)
        _ = try engine.run(.music(.pick))
        engine.handle(.picked(1))
        #expect(s.platform.opened.isEmpty)
        #expect(s.platform.playing == file("Album/1 One.flac"))
    }

    @Test func commandsParse() throws {
        #expect(try Command(["music"]) == .music(.pick))
        #expect(try Command(["music", "next"]) == .music(.next))
        #expect(Command.music(.pick).text == "music")
        #expect(Command.music(.shuffle).text == "music shuffle")
        for bad in [["music", "pick"], ["music", "loud"], ["music", "next", "now"]] {
            #expect(throws: CommandError.self) { try Command(bad) }
        }
    }

    @Test func anUnknownKeyIsAnError() {
        var s = Scene()
        s.extra = #""music": { "folder": "/m" },"#
        #expect(throws: ConfigError.self) { try s.config() }
    }
}
