import Foundation

public enum MusicAction: String, Sendable, CaseIterable {
    case pick, toggle, next, previous, shuffle
}

// From the keyboard's media keys, headphones or Control Center.
public enum MediaKey: Sendable {
    case play, pause, toggle, next, previous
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

    init(engine: Engine, block: MusicBlock?) {
        self.engine = engine
        root = URL(fileURLWithPath: ((block?.root ?? "~/Music") as NSString).expandingTildeInPath, isDirectory: true)
        shuffle = block?.shuffle == true
    }

    var current: URL? { tracks.indices.contains(index) ? tracks[index] : nil }
    var title: String? { current?.deletingPathExtension().lastPathComponent }

    // The root itself first, to play everything under it, then its folders.
    func pick(under item: Int?) {
        let folders = engine.platform.subfolders(of: root).sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        let choices = [root] + folders
        let names = ["All of \(root.lastPathComponent)"] + folders.map(\.lastPathComponent)
        engine.togglePicker(.music(choices), title: "MUSIC", names, under: item)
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

    private func changed() {
        publish()
        engine.stateChanged()
    }

    // To Now Playing, which is what routes the media keys here.
    func publish() {
        engine.platform.showNowPlaying(title: title, album: current?.deletingLastPathComponent().lastPathComponent, playing: playing)
    }

    // A reload makes a new Music; the sound carries on, so the queue must too.
    struct Carry {
        let folder: URL?
        let tracks: [URL]
        let index: Int
        let playing: Bool
        let stopped: Bool
        let shuffle: Bool
    }

    var carry: Carry { Carry(folder: folder, tracks: tracks, index: index, playing: playing, stopped: stopped, shuffle: shuffle) }

    // With nothing queued there's nothing to keep, and the config's `shuffle` stands.
    func adopt(_ c: Carry) {
        guard !c.tracks.isEmpty else { return }
        folder = c.folder
        tracks = c.tracks
        index = c.index
        playing = c.playing
        stopped = c.stopped
        shuffle = c.shuffle
    }
}
