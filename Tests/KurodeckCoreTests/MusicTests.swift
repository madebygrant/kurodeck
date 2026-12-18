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

    private func row(_ s: Scene) -> HudRow? { s.platform.hud?.left.first }

    private func playAlbum(_ s: Scene, _ engine: Engine) throws {
        _ = try engine.run(.music(.pick))
        s.platform.closePicker()
        engine.handle(.picked(1))
    }

    @Test func pickListsTheRootThenItsFolders() throws {
        let (s, engine) = try scene()
        #expect(row(s)?.value == "PICK A FOLDER")
        _ = try engine.run(.music(.pick))
        let picker = try #require(s.platform.pickers.last)
        #expect(picker.title == "music")
        #expect(picker.choices == ["All of m", "Album", "Zed"])
        #expect(picker.item == 0)
    }

    @Test func aFolderPlaysInTrackOrder() throws {
        let (s, engine) = try scene()
        try playAlbum(s, engine)
        #expect(s.platform.playing == file("Album/1 One.flac"))
        #expect(row(s)?.value == "ONE")
        // The level bars move only while it plays.
        #expect(row(s)?.levels == true)
        engine.handle(.audioEnded)
        #expect(s.platform.playing == file("Album/2 Two.mp3"))
        engine.handle(.audioEnded)
        engine.handle(.audioEnded)
        // After the last it stops, back at the first track.
        #expect(row(s)?.tone == .muted && row(s)?.levels == false)
        #expect(row(s)?.value == "ONE")
    }

    @Test func playAfterTheEndStartsOver() throws {
        let (s, engine) = try scene()
        try playAlbum(s, engine)
        for _ in 0..<3 {
            s.platform.endTrack()
            engine.handle(.audioEnded)
        }
        #expect(s.platform.playing == nil)
        _ = try engine.run(.music(.toggle))
        #expect(s.platform.playing == file("Album/1 One.flac"))
        #expect(row(s)?.tone == .plain)
    }

    @Test func aSlowListingShowsLoadingAndALaterPickWins() throws {
        let (s, engine) = try scene()
        s.platform.audio["/m/Zed"] = [file("Zed/z.mp3")]
        s.platform.holdListing = true
        try playAlbum(s, engine)
        #expect(row(s)?.value == "LOADING")
        _ = try engine.run(.music(.pick))
        engine.handle(.picked(2))
        // The album's listing finishes last but was superseded.
        s.platform.heldListings[1]([])
        s.platform.heldListings[0]([])
        #expect(s.platform.playing == file("Zed/z.mp3"))
    }

    @Test func previousRestartsATrackThatsUnderway() throws {
        let (s, engine) = try scene()
        try playAlbum(s, engine)
        _ = try engine.run(.music(.next))
        s.platform.audioPosition = 10
        _ = try engine.run(.music(.previous))
        #expect(s.platform.playing == file("Album/2 Two.mp3"))
        s.platform.audioPosition = 1
        _ = try engine.run(.music(.previous))
        #expect(s.platform.playing == file("Album/1 One.flac"))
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

    @Test func aRightClickListsTheQueueOnceThereIsOne() throws {
        let (s, engine) = try scene()
        try playAlbum(s, engine)
        _ = try engine.run(.music(.next))
        engine.handle(.hudRightClicked(0))
        let picker = try #require(s.platform.pickers.last)
        #expect(picker.title == "queue/Album")
        // Each says how far it is from the one playing.
        #expect(picker.choices == ["One\t−1", "Two\tNOW", "Ten\t+1"])
        #expect(s.platform.preselected.last == 1)
        engine.handle(.picked(2))
        #expect(s.platform.playing == file("Album/10 Ten.mp3"))
    }

    @Test func tabShufflesTheOpenQueueAndShiftTabGoesBackToTheFolders() throws {
        let (s, engine) = try scene()
        try playAlbum(s, engine)
        _ = try engine.run(.music(.tracks))
        #expect(s.platform.menus.last?.keys.map(\.on) == [.return, .shiftReturn, .tab, .shiftTab])
        engine.handle(.menuKey("shuffle", row: 0))
        #expect(engine.music.shuffle)
        #expect(s.platform.playing == file("Album/1 One.flac"))
        // The list stays open, redrawn in the new order with the key's new name.
        let update = try #require(s.platform.menuUpdates.last)
        #expect(update.items.first == .row(MenuRow("One", meta: "NOW", marker: .number("01"), tone: .current)))
        #expect(update.keys.first { $0.id == "shuffle" }?.name == "shuffle on")
        engine.handle(.menuKey("folders", row: nil))
        #expect(s.platform.pickers.last?.title == "music")
    }

    @Test func theQueueOpensUnderACardOfTheTrackThatKeepsTime() throws {
        let (s, engine) = try scene()
        s.platform.tags[file("Album/1 One.flac")] = AudioTags(title: "One", artist: "Band", album: "Debut")
        try playAlbum(s, engine)
        s.platform.audioPosition = 12
        s.platform.audioDuration = 200
        _ = try engine.run(.music(.tracks))
        let card = PlayerCard(title: "One", sub: "Band · Debut", track: file("Album/1 One.flac"), playing: true, elapsed: 12, duration: 200)
        #expect(s.platform.menus.last?.instrument == .player(card))
        // Ticks while it's open, then stops.
        s.platform.audioPosition = 13
        s.clock.advance(1)
        #expect(s.platform.menuUpdates.last?.instrument == .player(PlayerCard(title: "One", sub: "Band · Debut", track: file("Album/1 One.flac"),
                                                                              playing: true, elapsed: 13, duration: 200)))
        s.platform.closePicker()
        let ticks = s.platform.menuUpdates.count
        s.clock.advance(3)
        #expect(s.platform.menuUpdates.count == ticks)
    }

    @Test func theCardsButtonsSkipAndPause() throws {
        let (s, engine) = try scene()
        try playAlbum(s, engine)
        _ = try engine.run(.music(.tracks))
        engine.handle(.menuKey(PlayerCard.skip, row: nil))
        #expect(s.platform.playing == file("Album/2 Two.mp3"))
        // The open list follows the track.
        #expect(s.platform.menuUpdates.last?.preselect == 1)
        engine.handle(.menuKey(PlayerCard.playPause, row: nil))
        #expect(engine.music.playing == false)
        engine.handle(.menuKey(PlayerCard.back, row: nil))
        #expect(s.platform.playing == file("Album/1 One.flac"))
    }

    @Test func shiftReturnPlaysTheSelectedTrackNext() throws {
        let (s, engine) = try scene()
        try playAlbum(s, engine)
        _ = try engine.run(.music(.tracks))
        engine.handle(.menuKey("next", row: 2))
        #expect(engine.music.tracks == [file("Album/1 One.flac"), file("Album/10 Ten.mp3"), file("Album/2 Two.mp3")])
        #expect(s.platform.menuUpdates.last?.rows.map(\.name) == ["One", "Ten", "Two"])
        engine.handle(.audioEnded)
        #expect(s.platform.playing == file("Album/10 Ten.mp3"))
        // The one playing stays where it is.
        engine.music.playNext(1, listed: engine.music.tracks)
        #expect(engine.music.tracks[1] == file("Album/10 Ten.mp3"))
    }

    @Test(arguments: [
        ("01 - Duke Ellington, John Coltrane - In A Sentimental Mood.m4a", "In A Sentimental Mood"),
        ("08 - Shit Boat (No Fans).m4a", "Shit Boat (No Fans)"),
        ("1-02 Title.mp3", "Title"),
        ("3. Song.flac", "Song"),
        ("Artist - Song.mp3", "Song"),
        ("ambient-house--1.mp3", "ambient-house--1"),
        ("1999.mp3", "1999"),
        ("99 Luftballons.mp3", "99 Luftballons"),
        ("07 Title.m4a", "07 Title"),
        ("1-02 - Title.mp3", "Title"),
        ("Artist - .mp3", "Artist - "),
        ("01 - .mp3", "01 - "),
    ])
    func theListShowsSongNames(_ file: String, _ name: String) {
        #expect(Music.songName(URL(fileURLWithPath: "/m/" + file), numbered: false) == name)
    }

    @Test func aNumberIsATrackNumberWhenTheWholeFolderHasThem() {
        #expect(Music.songName(URL(fileURLWithPath: "/m/07 Title.m4a"), numbered: true) == "Title")
        #expect(Music.songName(URL(fileURLWithPath: "/m/1-02 Title.mp3"), numbered: true) == "Title")
    }

    @Test func aNameTheQueueHasTwiceSaysItsFolder() throws {
        var s = Scene()
        s.extra = #""music": { "root": "/m" }, "hud": { "items": ["music"] },"#
        s.platform.folders["/m"] = []
        s.platform.audio["/m"] = [file("A/01 - X - Rain.mp3"), file("B/02 - Y - Rain.mp3"), file("B/03 - Y - Sun\tny.mp3"),
                                  file("C/99 Luftballons.mp3"), file("C/Other.mp3")]
        let engine = try s.start()
        _ = try engine.run(.music(.pick))
        s.platform.closePicker()
        engine.handle(.picked(0))
        _ = try engine.run(.music(.tracks))
        let rows = s.platform.menus.last?.rows ?? []
        #expect(rows.map(\.name) == ["Rain", "Rain", "Sun ny", "99 Luftballons", "Other"])
        #expect(rows.map(\.sub) == ["A", "B", nil, nil, nil])
    }

    @Test func aShuffleRedrawsTheOpenListSoAPickPlaysTheRowShown() throws {
        let (s, engine) = try scene()
        try playAlbum(s, engine)
        _ = try engine.run(.music(.tracks))
        _ = try engine.run(.music(.shuffle))
        let shown = try #require(s.platform.menuUpdates.last?.rows.map(\.name))
        s.platform.closePicker()
        engine.handle(.picked(2))
        #expect(s.platform.playing.map { Music.songName($0, numbered: true) } == shown[2])
    }

    @Test func pickingThePlayingTrackLetsItCarryOn() throws {
        let (s, engine) = try scene()
        try playAlbum(s, engine)
        _ = try engine.run(.music(.toggle))
        #expect(engine.music.playing == false)
        _ = try engine.run(.music(.tracks))
        s.platform.closePicker()
        let plays = s.platform.plays
        engine.handle(.picked(0))
        #expect(engine.music.playing)
        #expect(s.platform.plays == plays)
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
        #expect(engine.music.tracks.first == file("Album/2 Two.mp3"))
        #expect(Set(engine.music.tracks.dropFirst()) == [file("Album/1 One.flac"), file("Album/10 Ten.mp3")])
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
        #expect(row(s)?.value == "ONE")
        next.handle(.audioEnded)
        #expect(s.platform.playing == file("Album/2 Two.mp3"))
    }

    @Test func aReloadWithNothingQueuedTakesTheConfigsShuffle() throws {
        let (first, engine) = try scene()
        var s = first
        let carry = engine.carry
        engine.stop()
        s.extra = #""music": { "root": "/m", "shuffle": true }, "hud": { "items": ["music"] },"#
        let next = try s.start()
        next.adopt(carry)
        #expect(next.music.shuffle)
    }

    @Test func aRelativeRootIsAnError() {
        var s = Scene()
        s.extra = #""music": { "root": "Music" },"#
        #expect(throws: ConfigError("music.root 'Music' should be a full path or start with ~")) { try s.config() }
    }

    @Test func aRightClickOnACustomisedItemDoesNothing() throws {
        var s = Scene()
        s.extra = #""hud": { "items": [{ "item": "music", "click": "true" }] },"#
        let engine = try s.start()
        engine.handle(.hudRightClicked(0))
        #expect(s.platform.pickers.isEmpty)
    }

    @Test func nowPlayingFollowsTheTrack() throws {
        let (s, engine) = try scene()
        try playAlbum(s, engine)
        #expect(s.platform.nowPlaying?.title == "One")
        #expect(s.platform.nowPlaying?.album == "Album")
        #expect(s.platform.nowPlaying?.playing == true)
        engine.handle(.audioEnded)
        #expect(s.platform.nowPlaying?.title == "Two")
        _ = try engine.run(.music(.toggle))
        #expect(s.platform.nowPlaying?.playing == false)
        #expect(s.platform.nowPlaying?.stopped == false)
    }

    @Test func theKeysStayWhileAFolderLoads() throws {
        let (s, engine) = try scene()
        try playAlbum(s, engine)
        s.platform.holdListing = true
        _ = try engine.run(.music(.pick))
        engine.handle(.picked(2))
        #expect(s.platform.nowPlaying?.title == "Zed")
        // Zed has no audio, so once listed there's nothing to hold them for.
        s.platform.heldListings[0]([])
        #expect(s.platform.nowPlaying == nil)
    }

    @Test func theEndOfTheAlbumShowsStopped() throws {
        let (s, engine) = try scene()
        try playAlbum(s, engine)
        for _ in 0..<3 { engine.handle(.audioEnded) }
        #expect(s.platform.nowPlaying?.stopped == true)
        #expect(s.platform.nowPlaying?.playing == false)
    }

    @Test func aFilesOwnTagsNameIt() throws {
        let (s, engine) = try scene()
        s.platform.tags[file("Album/1 One.flac")] = AudioTags(title: "Opening", artist: "Band", album: "Debut")
        try playAlbum(s, engine)
        #expect(row(s)?.value == "OPENING")
        #expect(s.platform.nowPlaying?.title == "Opening")
        #expect(s.platform.nowPlaying?.artist == "Band")
        #expect(s.platform.nowPlaying?.album == "Debut")
        #expect(s.platform.nowPlaying?.track == file("Album/1 One.flac"))
        // Untagged, it's the song name from the file name, and the folder.
        engine.handle(.audioEnded)
        #expect(s.platform.nowPlaying?.title == "Two")
        #expect(s.platform.nowPlaying?.artist == nil)
        #expect(s.platform.nowPlaying?.album == "Album")
    }

    @Test func mediaKeysControlTheQueue() throws {
        let (s, engine) = try scene()
        engine.handle(.mediaKey(.toggle))
        // Nothing queued: no folder list pops up from a media key.
        #expect(s.platform.pickers.isEmpty)
        try playAlbum(s, engine)
        engine.handle(.mediaKey(.play))
        #expect(!s.platform.paused)
        engine.handle(.mediaKey(.pause))
        engine.handle(.mediaKey(.pause))
        #expect(s.platform.paused)
        engine.handle(.mediaKey(.toggle))
        #expect(!s.platform.paused)
        engine.handle(.mediaKey(.next))
        #expect(s.platform.playing == file("Album/2 Two.mp3"))
        engine.handle(.mediaKey(.previous))
        #expect(s.platform.playing == file("Album/1 One.flac"))
    }

    @Test func aReloadPublishesTheTrackAgain() throws {
        let (s, engine) = try scene()
        try playAlbum(s, engine)
        let carry = engine.carry
        engine.stop()
        let next = try s.start()
        next.adopt(carry)
        #expect(s.platform.nowPlaying?.title == "One")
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
        #expect(try Command(["music", "tracks"]) == .music(.tracks))
        #expect(Command.music(.pick).text == "music")
        #expect(Command.music(.shuffle).text == "music shuffle")
        for bad in [["music", "pick"], ["music", "loud"], ["music", "next", "now"]] {
            #expect(throws: CommandError.self) { try Command(bad) }
        }
    }

    @Test func playNamesAFolderUnderTheRoot() throws {
        let (s, engine) = try scene()
        _ = try engine.run(try Command(url: URL(string: "kurodeck://music/play/Album")!))
        #expect(s.platform.playing == file("Album/1 One.flac"))
        #expect(s.platform.pickers.isEmpty)
    }

    @Test func playTakesAFullPathFromTheCLI() throws {
        let (s, engine) = try scene()
        s.platform.folders["/elsewhere"] = []
        s.platform.audio["/elsewhere"] = [URL(fileURLWithPath: "/elsewhere/a.mp3")]
        _ = try engine.run(try Command(["music", "play", "/elsewhere"]))
        #expect(s.platform.playing == URL(fileURLWithPath: "/elsewhere/a.mp3"))
    }

    @Test func playRefusesAMissingFolderAndOneOutsideTheRoot() throws {
        let (s, engine) = try scene()
        s.platform.folders["/elsewhere"] = []
        for words in [["music", "play", "Nope"], ["music", "play", "../elsewhere"]] {
            #expect(throws: CommandError.self) { try engine.run(try Command(words)) }
        }
        #expect(throws: CommandError.self) { try engine.run(try Command(url: URL(string: "kurodeck://music/play/../elsewhere")!)) }
        #expect(s.platform.playing == nil)
    }

    @Test func aPlaylistPlaysInItsOwnOrderAndShuffleOffGoesBackToIt() throws {
        let (s, engine) = try scene()
        let list = [file("Album/2 Two.mp3"), file("Album/10 Ten.mp3"), file("Album/1 One.flac")]
        s.platform.playlists["/m/Album/Album.m3u8"] = list
        _ = try engine.run(try Command(["music", "play", "/m/Album/Album.m3u8"]))
        #expect(s.platform.playing == list[0])
        _ = try engine.run(.music(.shuffle))
        _ = try engine.run(.music(.shuffle))
        _ = try engine.run(.music(.tracks))
        #expect(s.platform.pickers.last?.title == "queue/Album")
        #expect(s.platform.pickers.last?.choices == ["Two\tNOW", "Ten\t+1", "One\t+2"])
    }

    @Test func playRefusesAPlaylistThatIsntThere() throws {
        let (s, engine) = try scene()
        #expect(throws: CommandError.self) { try engine.run(try Command(["music", "play", "Album/Gone.m3u8"])) }
        #expect(s.platform.playing == nil)
    }

    // `%2F` decodes inside one path component, so a URL could otherwise name a full path.
    @Test func aURLCantPlayAFullPath() throws {
        let escape = try Command(url: URL(string: "kurodeck://music/play/%2FUsers%2Fme%2FDownloads")!)
        #expect(escape == .playMusic("/Users/me/Downloads"))
        #expect(!escape.allowedFromURL)
        #expect(try Command(url: URL(string: "kurodeck://music/play/Album")!).allowedFromURL)
    }

    @Test func aPlaylistsRepeatsAreEachTheirOwnTrack() throws {
        let (s, engine) = try scene()
        let a = file("Album/1 One.flac"), b = file("Album/2 Two.mp3")
        s.platform.playlists["/m/Mix.m3u8"] = [a, b, a]
        _ = try engine.run(.playMusic("Mix.m3u8"))
        _ = try engine.run(.music(.tracks))
        s.platform.closePicker()
        engine.handle(.picked(2))
        #expect(engine.music.index == 2)
        // Shuffling on and off lands back on the same repeat, not the first.
        _ = try engine.run(.music(.shuffle))
        #expect(engine.music.tracks.count == 3)
        _ = try engine.run(.music(.shuffle))
        #expect(engine.music.index == 2)
        #expect(engine.music.tracks == [a, b, a])
    }

    @Test func pingAnswersWithoutAConfig() {
        #expect(ControlReply.respond(to: ["ping"], engine: nil, trusted: false) == "")
        #expect(throws: CommandError.self) { try Command(["ping", "now"]) }
    }

    @Test func playParses() throws {
        #expect(try Command(["music", "play", "Liked", "Songs"]) == .playMusic("Liked Songs"))
        #expect(try Command(url: URL(string: "kurodeck://music/play/Some%20Artist/Disc%201")!) == .playMusic("Some Artist/Disc 1"))
        #expect(Command.playMusic("Liked Songs").text == "music play Liked Songs")
        #expect(throws: CommandError.self) { try Command(["music", "play"]) }
    }

    @Test func anUnknownKeyIsAnError() {
        var s = Scene()
        s.extra = #""music": { "folder": "/m" },"#
        #expect(throws: ConfigError.self) { try s.config() }
    }
}
