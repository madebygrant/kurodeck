import AppKit
import KurodeckCore
import MediaPlayer

// Control Center's Now Playing entry. macOS sends the media keys to whichever
// app holds it, so the commands are taken only while there's something to play.
@MainActor
final class NowPlaying {
    private let send: @MainActor (MediaKey) -> Void
    private var taking = false

    init(send: @escaping @MainActor (MediaKey) -> Void) {
        self.send = send
    }

    func show(_ state: NowPlayingState?, elapsed: Double?, duration: Double?, artwork: NSImage?) {
        let info = MPNowPlayingInfoCenter.default()
        guard let state else {
            info.nowPlayingInfo = nil
            info.playbackState = .stopped
            return release()
        }
        take()
        var now: [String: Any] = [MPMediaItemPropertyTitle: state.title,
                                  MPNowPlayingInfoPropertyPlaybackRate: state.playing ? 1.0 : 0.0]
        if let artist = state.artist { now[MPMediaItemPropertyArtist] = artist }
        if let album = state.album { now[MPMediaItemPropertyAlbumTitle] = album }
        if let elapsed { now[MPNowPlayingInfoPropertyElapsedPlaybackTime] = elapsed }
        if let duration { now[MPMediaItemPropertyPlaybackDuration] = duration }
        if let artwork {
            now[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: artwork.size) { _ in artwork }
        }
        info.nowPlayingInfo = now
        info.playbackState = state.stopped ? .stopped : state.playing ? .playing : .paused
    }

    private var commands: [(MPRemoteCommand, MediaKey)] {
        let c = MPRemoteCommandCenter.shared()
        return [(c.playCommand, .play), (c.pauseCommand, .pause), (c.togglePlayPauseCommand, .toggle),
                (c.nextTrackCommand, .next), (c.previousTrackCommand, .previous)]
    }

    private func take() {
        guard !taking else { return }
        taking = true
        for (command, key) in commands {
            command.isEnabled = true
            command.addTarget { [weak self] _ in
                // Documented as the main thread, but not promised to the compiler.
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.send(key) } }
                return .success
            }
        }
    }

    private func release() {
        guard taking else { return }
        taking = false
        for (command, _) in commands {
            command.removeTarget(nil)
            command.isEnabled = false
        }
    }
}
