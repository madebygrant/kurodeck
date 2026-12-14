import CoreAudio
import Foundation

// The default input's mute. Many mics have none, so muting there sets the
// input volume to zero, and the level before it is kept to come back to.
@MainActor
final class Mic {
    private static let levelKey = "micLevel"

    private func device() -> AudioDeviceID? {
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
                                              mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &id) == noErr,
              id != 0 else { return nil }
        return id
    }

    private func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeInput, mElement: kAudioObjectPropertyElementMain)
    }

    private func settable(_ id: AudioDeviceID, _ selector: AudioObjectPropertySelector) -> Bool {
        var addr = address(selector)
        var ok: DarwinBoolean = false
        return AudioObjectHasProperty(id, &addr) && AudioObjectIsPropertySettable(id, &addr, &ok) == noErr && ok.boolValue
    }

    private func get<T>(_ id: AudioDeviceID, _ selector: AudioObjectPropertySelector, _ zero: T) -> T? {
        var addr = address(selector)
        var value = zero
        var size = UInt32(MemoryLayout<T>.size)
        return AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &value) == noErr ? value : nil
    }

    private func set<T>(_ id: AudioDeviceID, _ selector: AudioObjectPropertySelector, _ value: T) {
        var addr = address(selector)
        var value = value
        AudioObjectSetPropertyData(id, &addr, 0, nil, UInt32(MemoryLayout<T>.size), &value)
    }

    var muted: Bool? {
        guard let id = device() else { return nil }
        if settable(id, kAudioDevicePropertyMute) { return get(id, kAudioDevicePropertyMute, UInt32(0)).map { $0 != 0 } }
        if settable(id, kAudioDevicePropertyVolumeScalar) { return get(id, kAudioDevicePropertyVolumeScalar, Float32(0)).map { $0 == 0 } }
        return nil
    }

    func set(muted: Bool) {
        guard let id = device() else { return }
        if settable(id, kAudioDevicePropertyMute) { return set(id, kAudioDevicePropertyMute, UInt32(muted ? 1 : 0)) }
        guard settable(id, kAudioDevicePropertyVolumeScalar) else { return }
        // Kept in defaults, so a relaunch while muted still knows the level.
        if muted {
            let level = get(id, kAudioDevicePropertyVolumeScalar, Float32(0)) ?? 0
            if level > 0 { UserDefaults.standard.set(level, forKey: Self.levelKey) }
            set(id, kAudioDevicePropertyVolumeScalar, Float32(0))
        } else {
            let saved = UserDefaults.standard.float(forKey: Self.levelKey)
            set(id, kAudioDevicePropertyVolumeScalar, saved > 0 ? saved : Float32(0.75))
        }
    }
}
