import Foundation

public enum MusicAction: String, Sendable, CaseIterable {
    case pick, tracks, toggle, next, previous, shuffle
}

// From the keyboard's media keys, headphones or Control Center.
public enum MediaKey: Sendable {
    case play, pause, toggle, next, previous
}

// A file's own title, artist and album, any of which it may lack.
public struct AudioTags: Sendable, Equatable {
    public var title: String?
    public var artist: String?
    public var album: String?

    public init(title: String? = nil, artist: String? = nil, album: String? = nil) {
        self.title = title
        self.artist = artist
        self.album = album
    }
}

// What Control Center shows; `track` is the file, for its artwork.
public struct NowPlayingState: Sendable, Equatable {
    public let title: String
    public let artist: String?
    public let album: String?
    public let track: URL?
    public let playing: Bool
    public let stopped: Bool
}

public struct MusicBlock: Decodable, Sendable {
    public var root: String?
    public var shuffle: Bool?

    public init(root: String? = nil, shuffle: Bool? = nil) {
        self.root = root
        self.shuffle = shuffle
    }

    static let keys: Set<String> = ["root", "shuffle"]

    public init(from decoder: Decoder) throws {
        try rejectUnknownKeys(decoder, Self.keys)
        let c = try decoder.container(keyedBy: AnyKey.self)
        root = try c.decodeIfPresent(String.self, forKey: AnyKey(stringValue: "root"))
        shuffle = try c.decodeIfPresent(Bool.self, forKey: AnyKey(stringValue: "shuffle"))
    }
}

// The queue, stopping after the last track; the platform makes the sound.
@MainActor
final class Music {
    private unowned let engine: Engine
    let root: URL
    // Or the playlist file the queue came from.
    private(set) var folder: URL?
    // In play order. Set through `arrange`, which keeps `positions` beside it.
    private(set) var tracks: [URL] = [] { didSet { numbered = [:] } }
    // What shuffling off goes back to: path order for a folder, a playlist's own.
    private var order: [URL] = []
    // Each track's place in `order`, which tells apart a playlist's repeats of one file.
    private var positions: [Int] = []
    // By folder: whether every track in it starts with a number, which makes
    // "07 Title" a track number rather than part of the name.
    private var numbered: [URL: Bool] = [:]
    private(set) var index = 0
    private(set) var playing = false
    // Nothing in the player: before the first track, after the last, or when
    // none would play. Play starts the track over; it can't resume.
    private(set) var stopped = true
    // Listing a folder can take a while, so it happens off the main thread;
    // a newer pick supersedes an older listing still running.
    private(set) var loading = false
    private var listing = 0
    private(set) var shuffle: Bool
    // By file, filled in as each track first plays.
    private var tags: [URL: AudioTags] = [:]

    init(engine: Engine, block: MusicBlock?) {
        self.engine = engine
        root = URL(fileURLWithPath: ((block?.root ?? "~/Music") as NSString).expandingTildeInPath, isDirectory: true)
        shuffle = block?.shuffle == true
    }

    var current: URL? { tracks.indices.contains(index) ? tracks[index] : nil }
    var title: String? { current.map(name) }

    private func name(_ url: URL) -> String { tags[url]?.title ?? Self.songName(url, numbered: isNumbered(url)) }

    private func isNumbered(_ url: URL) -> Bool {
        let folder = url.deletingLastPathComponent()
        if let known = numbered[folder] { return known }
        let all = tracks.filter { $0.deletingLastPathComponent() == folder }
            .allSatisfy { $0.lastPathComponent.firstMatch(of: /^\d{1,3}\s/) != nil }
        numbered[folder] = all
        return all
    }

    static let foldersTitle = "music"

    static func isPlaylist(_ url: URL) -> Bool { ["m3u8", "m3u"].contains(url.pathExtension.lowercased()) }

    // A folder or a playlist file. A name stays under the root, `..` or not.
    // Only the CLI can give a full path: a URL's path components are joined
    // without their leading slash.
    func source(named name: String) -> URL? {
        let url = (name.hasPrefix("/") ? URL(fileURLWithPath: name) : root.appendingPathComponent(name)).standardizedFileURL
        guard name.hasPrefix("/") || url.path.hasPrefix(root.standardizedFileURL.path + "/") else { return nil }
        let found = Self.isPlaylist(url) ? engine.platform.isFile(url) : engine.platform.isFolder(url)
        return found ? url : nil
    }

    // A playlist's name without its extension; a folder's whole, dots and all.
    private func label(of source: URL) -> String {
        Self.isPlaylist(source) ? source.deletingPathExtension().lastPathComponent : source.lastPathComponent
    }

    // The root itself first, to play everything under it, then its folders.
    func pick(under item: Int?) {
        let folders = engine.platform.subfolders(of: root).sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        let choices = [root] + folders
        let names = ["All of \(root.lastPathComponent)"] + folders.map(\.lastPathComponent)
        engine.toggleMenu(.music(choices), Menu(title: Self.foldersTitle, items: names.map { .row($0) }, filters: true), under: item)
    }

    // The queue to jump in once there is one; the folders until then.
    func browse(under item: Int?) {
        guard !tracks.isEmpty, !engine.platform.pickerShowing(Self.foldersTitle) else { return pick(under: item) }
        listTracks(under: item)
    }

    var tracksTitle: String { "queue/" + label(of: folder ?? root) }
    // Where the list opened, so going back to the folders opens them there.
    private var listedUnder: Int?

    private func listTracks(under item: Int?) {
        listedUnder = item
        engine.toggleMenu(.tracks(tracks), tracksMenu, under: item)
        tick()
    }

    // The open list, after the queue or the track changed under it.
    private func relist() { engine.updateMenu(.tracks(tracks), tracksMenu) }

    private var ticking: Cancellable?

    // Once a second while the list is open, for the card's progress.
    private func tick() {
        ticking?.cancel()
        ticking = nil
        guard engine.platform.pickerShowing(tracksTitle) else { return }
        relist()
        ticking = engine.scheduler.after(1) { [weak self] in self?.tick() }
    }

    // In play order, so a shuffled queue shows what's coming.
    private var tracksMenu: Menu {
        // A tab in a label draws as a wide gap.
        let titles = tracks.map { name($0).replacingOccurrences(of: "\t", with: " ") }
        var seen: [String: Int] = [:]
        titles.forEach { seen[$0, default: 0] += 1 }
        let rows: [MenuItem] = zip(tracks, titles).enumerated().map { i, pair in
            let (url, title) = pair
            // A name the queue has twice says which folder each is from.
            let folder = seen[title, default: 0] > 1 ? url.deletingLastPathComponent().lastPathComponent : nil
            let away = i == index ? "NOW" : i < index ? "−\(index - i)" : "+\(i - index)"
            return .row(MenuRow(title, sub: folder, meta: away, marker: .number(String(format: "%02d", i + 1)),
                                tone: i == index ? .current : .plain))
        }
        let keys = [MenuKey("play", on: .return, name: "play"), MenuKey("next", on: .shiftReturn, name: "next"),
                    MenuKey("shuffle", on: .tab, name: shuffle ? "shuffle on" : "shuffle off"),
                    MenuKey("folders", on: .shiftTab, name: "folders")]
        return Menu(title: tracksTitle, items: rows, filters: true, preselect: index, keys: keys, instrument: .player(card))
    }

    private var card: PlayerCard {
        let found = current.flatMap { tags[$0] }
        let from = found?.album ?? current?.deletingLastPathComponent().lastPathComponent
        let sub = [found?.artist, from].compactMap { $0 }.joined(separator: " · ")
        return PlayerCard(title: title ?? "Nothing playing", sub: sub.isEmpty ? nil : sub, track: current, playing: playing,
                          elapsed: stopped ? nil : engine.platform.audioPosition, duration: stopped ? nil : engine.platform.audioDuration)
    }

    func trackKey(_ id: String, row: Int?, listed: [URL]) {
        switch id {
        case "shuffle":
            toggleShuffle()
            relist()
        case "folders": pick(under: listedUnder)
        case PlayerCard.back: previous()
        case PlayerCard.playPause: toggle(under: nil)
        case PlayerCard.skip: step(1)
        case "next":
            guard let row else { return }
            playNext(row, listed: listed)
            relist()
        default: break
        }
    }

    private func arrange(_ places: [Int]) {
        positions = places
        tracks = places.map { order[$0] }
    }

    // The queue's slot for a row of the open list. The list is redrawn after every
    // change, so it is the queue; a repeat is told apart by how many came before it.
    private func slot(_ row: Int, listed: [URL]) -> Int? {
        guard listed.indices.contains(row) else { return nil }
        if listed == tracks { return row }
        let url = listed[row]
        let nth = listed[..<row].count { $0 == url }
        return tracks.indices.filter { tracks[$0] == url }.dropFirst(nth).first
    }

    // Moved to just after the playing track; the playing one stays put.
    func playNext(_ row: Int, listed: [URL]) {
        guard let from = slot(row, listed: listed), from != index else { return }
        var places = positions
        let place = places.remove(at: from)
        if from < index { index -= 1 }
        places.insert(place, at: index + 1)
        arrange(places)
    }

    // From the file name, as reading every file's tags would be slow and would
    // hold all their covers: "01 - Artist - Title" and "1-02 Title" give the title.
    // A bare number and space only goes when the folder is `numbered`, so a
    // lone "99 Luftballons" keeps its number.
    static func songName(_ url: URL, numbered: Bool) -> String {
        let file = url.deletingPathExtension().lastPathComponent
        var name = file
        let track = numbered ? /^(\d{1,3}-\d{1,3}(\s*-\s*|\.\s*|\s+)|\d{1,3}(\s*-\s*|\.\s*|\s+))/
            : /^(\d{1,3}-\d{1,3}(\s*-\s*|\.\s*|\s+)|\d{1,3}(\s*-\s*|\.\s*))/
        if let number = name.firstMatch(of: track) {
            name = String(name[number.range.upperBound...])
        }
        let parts = name.components(separatedBy: " - ")
        let title = (parts.count > 1 ? parts.dropFirst().joined(separator: " - ") : name).trimmingCharacters(in: .whitespaces)
        // An empty row would draw as a rule.
        return title.isEmpty ? file : title
    }

    func pickedTrackRow(_ row: Int, listed: [URL]) {
        guard let i = slot(row, listed: listed) else { return }
        // The track already playing carries on; a paused one resumes.
        if i == index, !stopped { return playing ? () : toggle(under: nil) }
        index = i
        start()
    }

    func play(folder: URL) {
        engine.platform.stopAudio()
        self.folder = folder
        order = []
        arrange([])
        index = 0
        playing = false
        stopped = true
        loading = true
        listing += 1
        let mine = listing
        changed()
        let listed: @MainActor ([URL]) -> Void = { [weak self] files in
            guard let self, self.listing == mine else { return }
            self.loading = false
            self.order = files
            self.arrange(self.shuffle ? Array(files.indices).shuffled() : Array(files.indices))
            self.start()
        }
        if Self.isPlaylist(folder) { return engine.platform.playlistTracks(in: folder, listed) }
        engine.platform.audioFiles(in: folder) { files in
            // By path, so albums keep track order and disc folders follow each other.
            listed(files.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending })
        }
    }

    // Unplayable files are skipped; if none play, it stops.
    private func start() {
        for _ in tracks.indices {
            if engine.platform.playAudio(tracks[index]) {
                playing = true
                stopped = false
                loadTags(tracks[index])
                return changed()
            }
            index = (index + 1) % tracks.count
        }
        playing = false
        stopped = true
        changed()
    }

    func toggle(under item: Int?) {
        guard current != nil else { return loading ? () : pick(under: item) }
        if stopped { return start() }
        if playing { engine.platform.pauseAudio() } else { engine.platform.resumeAudio() }
        playing.toggle()
        changed()
    }

    func step(_ delta: Int) {
        guard !tracks.isEmpty else { return }
        index = ((index + delta) % tracks.count + tracks.count) % tracks.count
        start()
    }

    // Seconds in past which previous starts the track over, as most players do.
    static let restartAfter = 3.0

    func previous() {
        guard !tracks.isEmpty else { return }
        if !stopped, (engine.platform.audioPosition ?? 0) > Self.restartAfter { return start() }
        step(-1)
    }

    func media(_ key: MediaKey) {
        guard current != nil else { return }
        switch key {
        case .toggle: toggle(under: nil)
        case .play: if !playing { toggle(under: nil) }
        case .pause: if playing { toggle(under: nil) }
        case .next: step(1)
        case .previous: previous()
        }
    }

    func ended() {
        guard !tracks.isEmpty else { return }
        if index + 1 < tracks.count { return step(1) }
        index = 0
        playing = false
        stopped = true
        changed()
    }

    // The current track keeps playing; only what comes after it changes.
    func toggleShuffle() {
        shuffle.toggle()
        if current != nil {
            let now = positions[index]
            if shuffle {
                var rest = positions
                rest.remove(at: index)
                arrange([now] + rest.shuffled())
                index = 0
            } else {
                arrange(Array(order.indices))
                index = now
            }
        }
        changed()
    }

    private func loadTags(_ url: URL) {
        guard tags[url] == nil else { return }
        engine.platform.audioTags(url) { [weak self] found in
            guard let self else { return }
            self.tags[url] = found
            if self.current == url { self.changed() }
        }
    }

    private func changed() {
        publish()
        relist()
        engine.stateChanged()
    }

    // To Now Playing, which is what routes the media keys here. They're held
    // while a folder loads too, or a key pressed then would open Apple Music;
    // a folder with nothing playable lets them go.
    func publish() {
        guard let folder, loading || !tracks.isEmpty else { return engine.platform.showNowPlaying(nil) }
        let found = current.flatMap { tags[$0] }
        engine.platform.showNowPlaying(NowPlayingState(
            title: title ?? label(of: folder), artist: found?.artist,
            album: found?.album ?? (current ?? folder).deletingLastPathComponent().lastPathComponent,
            track: current, playing: playing, stopped: stopped))
    }

    // A reload makes a new Music; the sound carries on, so the queue must too.
    struct Carry {
        let folder: URL?
        let order: [URL]
        let positions: [Int]
        let index: Int
        let playing: Bool
        let stopped: Bool
        let shuffle: Bool
        let tags: [URL: AudioTags]
    }

    var carry: Carry {
        Carry(folder: folder, order: order, positions: positions, index: index, playing: playing, stopped: stopped, shuffle: shuffle, tags: tags)
    }

    // With nothing queued there's nothing to keep, and the config's `shuffle` stands.
    func adopt(_ c: Carry) {
        guard !c.positions.isEmpty else { return }
        folder = c.folder
        order = c.order
        arrange(c.positions)
        index = c.index
        playing = c.playing
        stopped = c.stopped
        shuffle = c.shuffle
        tags = c.tags
    }
}
