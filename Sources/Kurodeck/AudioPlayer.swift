import AppKit
import AVFoundation
import KurodeckCore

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

// Title, artist, album and cover from the file's own metadata, whichever it has.
@MainActor
func readAudioTags(_ url: URL) async -> (AudioTags, NSImage?) {
    let items = (try? await AVURLAsset(url: url).load(.commonMetadata)) ?? []
    func text(_ key: AVMetadataKey) async -> String? {
        guard let item = items.first(where: { $0.commonKey == key }), let s = try? await item.load(.stringValue) else { return nil }
        let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
    var image: NSImage?
    if let item = items.first(where: { $0.commonKey == .commonKeyArtwork }), let data = try? await item.load(.dataValue) {
        image = NSImage(data: data)
    }
    return (AudioTags(title: await text(.commonKeyTitle), artist: await text(.commonKeyArtist), album: await text(.commonKeyAlbumName)), image)
}
