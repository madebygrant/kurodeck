import KurodeckCore
import MediaPlayer

// Control Center's Now Playing entry. macOS sends the media keys to whichever
// app holds it, so the commands are taken only while there's a track.
@MainActor
final class NowPlaying {
    private let send: @MainActor (MediaKey) -> Void
    private var taking = false

    init(send: @escaping @MainActor (MediaKey) -> Void) {
        self.send = send
    }

    func show(title: String?, album: String?, playing: Bool, elapsed: Double?, duration: Double?) {
        let info = MPNowPlayingInfoCenter.default()
        guard let title else {
            info.nowPlayingInfo = nil
            info.playbackState = .stopped
            return release()
        }
        take()
        var now: [String: Any] = [MPMediaItemPropertyTitle: title, MPNowPlayingInfoPropertyPlaybackRate: playing ? 1.0 : 0.0]
        if let album { now[MPMediaItemPropertyAlbumTitle] = album }
        if let elapsed { now[MPNowPlayingInfoPropertyElapsedPlaybackTime] = elapsed }
        if let duration { now[MPMediaItemPropertyPlaybackDuration] = duration }
        info.nowPlayingInfo = now
        info.playbackState = playing ? .playing : .paused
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
