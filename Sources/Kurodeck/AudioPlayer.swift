import AVFoundation

// One track at a time for `music`; the queue lives in KurodeckCore.
@MainActor
final class AudioPlayer: NSObject, AVAudioPlayerDelegate {
    private var player: AVAudioPlayer?
    private let ended: @MainActor () -> Void

    init(ended: @escaping @MainActor () -> Void) {
        self.ended = ended
    }

    func play(_ url: URL) -> Bool {
        stop()
        guard let p = try? AVAudioPlayer(contentsOf: url), p.play() else { return false }
        p.delegate = self
        player = p
        return true
    }

    var position: Double? { player?.currentTime }
    var duration: Double? { player?.duration }
    func pause() { player?.pause() }
    func resume() { player?.play() }

    func stop() {
        player?.delegate = nil
        player?.stop()
        player = nil
    }

    nonisolated func audioPlayerDidFinishPlaying(_ p: AVAudioPlayer, successfully: Bool) { finish(p) }
    // A file that turns out to be corrupt partway is skipped like one that ended.
    nonisolated func audioPlayerDecodeErrorDidOccur(_ p: AVAudioPlayer, error: Error?) { finish(p) }

    private nonisolated func finish(_ p: AVAudioPlayer) {
        let id = ObjectIdentifier(p)
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                // A late callback from a track already replaced is ignored.
                guard let player = self.player, ObjectIdentifier(player) == id else { return }
                self.player = nil
                self.ended()
            }
        }
    }
}
