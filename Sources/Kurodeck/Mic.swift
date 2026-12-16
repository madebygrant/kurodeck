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

    private func address(_ selector: AudioObjectPropertySelector, _ element: UInt32) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeInput, mElement: element)
    }

    // The whole device's control, or else each channel's: some USB mics only
    // have them per channel.
    private func elements(_ id: AudioDeviceID, _ selector: AudioObjectPropertySelector) -> [UInt32] {
        let settable = { (element: UInt32) -> Bool in
            var addr = self.address(selector, element)
            var ok: DarwinBoolean = false
            return AudioObjectHasProperty(id, &addr) && AudioObjectIsPropertySettable(id, &addr, &ok) == noErr && ok.boolValue
        }
        if settable(kAudioObjectPropertyElementMain) { return [kAudioObjectPropertyElementMain] }
        return [1, 2].filter(settable)
    }

    private func get<T>(_ id: AudioDeviceID, _ selector: AudioObjectPropertySelector, _ element: UInt32, _ zero: T) -> T? {
        var addr = address(selector, element)
        var value = zero
        var size = UInt32(MemoryLayout<T>.size)
        return AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &value) == noErr ? value : nil
    }

    private func set<T>(_ id: AudioDeviceID, _ selector: AudioObjectPropertySelector, _ elements: [UInt32], _ value: T) {
        for element in elements {
            var addr = address(selector, element)
            var value = value
            AudioObjectSetPropertyData(id, &addr, 0, nil, UInt32(MemoryLayout<T>.size), &value)
        }
    }

    var name: String? {
        guard let id = device() else { return nil }
        var addr = AudioObjectPropertyAddress(mSelector: kAudioObjectPropertyName, mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        var name: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &name) == noErr else { return nil }
        return name?.takeRetainedValue() as String?
    }

    // Some process reads audio in. Asked per process, as a device-wide "running"
    // is also true for a headset that's only playing.
    var inUse: Bool {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList,
                                              mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var size = UInt32(0)
        guard AudioObjectGetPropertyDataSize(system, &addr, 0, nil, &size) == noErr, size > 0 else { return false }
        var processes = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &addr, 0, nil, &size, &processes) == noErr else { return false }
        return processes.contains { process in
            var input = AudioObjectPropertyAddress(mSelector: kAudioProcessPropertyIsRunningInput,
                                                   mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
            var running = UInt32(0)
            var n = UInt32(MemoryLayout<UInt32>.size)
            return AudioObjectGetPropertyData(process, &input, 0, nil, &n, &running) == noErr && running != 0
        }
    }

    var muted: Bool? {
        guard let id = device() else { return nil }
        if let first = elements(id, kAudioDevicePropertyMute).first {
            return get(id, kAudioDevicePropertyMute, first, UInt32(0)).map { $0 != 0 }
        }
        if let first = elements(id, kAudioDevicePropertyVolumeScalar).first {
            return get(id, kAudioDevicePropertyVolumeScalar, first, Float32(0)).map { $0 == 0 }
        }
        return nil
    }

    func set(muted: Bool) {
        guard let id = device() else { return }
        let mutes = elements(id, kAudioDevicePropertyMute)
        if !mutes.isEmpty { return set(id, kAudioDevicePropertyMute, mutes, UInt32(muted ? 1 : 0)) }
        let volumes = elements(id, kAudioDevicePropertyVolumeScalar)
        guard let first = volumes.first else { return }
        // Kept in defaults, so a relaunch while muted still knows the level.
        if muted {
            let level = get(id, kAudioDevicePropertyVolumeScalar, first, Float32(0)) ?? 0
            if level > 0 { UserDefaults.standard.set(level, forKey: Self.levelKey) }
            set(id, kAudioDevicePropertyVolumeScalar, volumes, Float32(0))
        } else {
            let saved = UserDefaults.standard.float(forKey: Self.levelKey)
            set(id, kAudioDevicePropertyVolumeScalar, volumes, saved > 0 ? saved : Float32(0.75))
        }
    }
}
