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
    private(set) var folder: URL?
    private(set) var tracks: [URL] = []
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
    var title: String? { current.map { tags[$0]?.title ?? $0.deletingPathExtension().lastPathComponent } }

    static let foldersTitle = "MUSIC"

    // The root itself first, to play everything under it, then its folders.
    func pick(under item: Int?) {
        let folders = engine.platform.subfolders(of: root).sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        let choices = [root] + folders
        let names = ["All of \(root.lastPathComponent)"] + folders.map(\.lastPathComponent)
        engine.togglePicker(.music(choices), title: Self.foldersTitle, names, under: item)
    }

    // The queue to jump in once there is one; the folders until then.
    func browse(under item: Int?) {
        guard !tracks.isEmpty, !engine.platform.pickerShowing(Self.foldersTitle) else { return pick(under: item) }
        listTracks(under: item)
    }

    var tracksTitle: String { "QUEUE · " + (folder ?? root).lastPathComponent.uppercased() }
    // Back to the folders, shuffle, and a rule, above the tracks.
    static let tracksHead = 3
    // Where the list opened, so a shuffle reopens it there.
    private var listedUnder: Int?

    // In play order, so a shuffled queue shows what's coming. File names, as
    // reading every file's tags would be slow and would hold all their covers.
    private func listTracks(under item: Int?) {
        listedUnder = item
        let names = tracks.enumerated().map { i, url in
            let name = url.deletingPathExtension().lastPathComponent
            return i == index ? "● \(name)" : name
        }
        engine.togglePicker(.tracks(tracks), title: tracksTitle, ["◂ Folders", "Shuffle\t\(shuffle ? "ON" : "OFF")", ""] + names,
                            under: item, preselect: Self.tracksHead + index, actions: Self.tracksHead)
    }

    // By file, as a shuffle while the list was open reorders the queue under it.
    func pickedTrackRow(_ row: Int, listed: [URL]) {
        switch row {
        case 0: pick(under: listedUnder)
        case 1:
            toggleShuffle()
            listTracks(under: listedUnder)
        case let r where listed.indices.contains(r - Self.tracksHead):
            guard let i = tracks.firstIndex(of: listed[r - Self.tracksHead]) else { return }
            // The track already playing carries on; a paused one resumes.
            if i == index, !stopped { return playing ? () : toggle(under: nil) }
            index = i
            start()
        default: break
        }
    }

    func play(folder: URL) {
        engine.platform.stopAudio()
        self.folder = folder
        tracks = []
        index = 0
        playing = false
        stopped = true
        loading = true
        listing += 1
        let mine = listing
        changed()
        engine.platform.audioFiles(in: folder) { [weak self] files in
            guard let self, self.listing == mine else { return }
            // By path, so albums keep track order and disc folders follow each other.
            let sorted = files.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
            self.loading = false
            self.tracks = self.shuffle ? sorted.shuffled() : sorted
            self.start()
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
        if let now = current {
            let rest = tracks.filter { $0 != now }
            if shuffle {
                tracks = [now] + rest.shuffled()
                index = 0
            } else {
                tracks = tracks.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
                index = tracks.firstIndex(of: now) ?? 0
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
        engine.stateChanged()
    }

    // To Now Playing, which is what routes the media keys here. They're held
    // while a folder loads too, or a key pressed then would open Apple Music;
    // a folder with nothing playable lets them go.
    func publish() {
        guard let folder, loading || !tracks.isEmpty else { return engine.platform.showNowPlaying(nil) }
        let found = current.flatMap { tags[$0] }
        engine.platform.showNowPlaying(NowPlayingState(
            title: title ?? folder.lastPathComponent, artist: found?.artist,
            album: found?.album ?? (current ?? folder).deletingLastPathComponent().lastPathComponent,
            track: current, playing: playing, stopped: stopped))
    }

    // A reload makes a new Music; the sound carries on, so the queue must too.
    struct Carry {
        let folder: URL?
        let tracks: [URL]
        let index: Int
        let playing: Bool
        let stopped: Bool
        let shuffle: Bool
        let tags: [URL: AudioTags]
    }

    var carry: Carry {
        Carry(folder: folder, tracks: tracks, index: index, playing: playing, stopped: stopped, shuffle: shuffle, tags: tags)
    }

    // With nothing queued there's nothing to keep, and the config's `shuffle` stands.
    func adopt(_ c: Carry) {
        guard !c.tracks.isEmpty else { return }
        folder = c.folder
        tracks = c.tracks
        index = c.index
        playing = c.playing
        stopped = c.stopped
        shuffle = c.shuffle
        tags = c.tags
    }
}
