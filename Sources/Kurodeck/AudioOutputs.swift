import CoreAudio
import KurodeckCore

// Devices that play sound, as Sound settings lists them, and the default.
@MainActor
enum AudioOutputs {
    private static let system = AudioObjectID(kAudioObjectSystemObject)

    private static func address(_ selector: AudioObjectPropertySelector,
                                _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    private static var current: AudioDeviceID? {
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var addr = address(kAudioHardwarePropertyDefaultOutputDevice)
        return AudioObjectGetPropertyData(system, &addr, 0, nil, &size, &id) == noErr && id != 0 ? id : nil
    }

    private static func name(_ id: AudioDeviceID) -> String? {
        var addr = address(kAudioObjectPropertyName)
        var name: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &name) == noErr else { return nil }
        return name?.takeRetainedValue() as String?
    }

    private static func playsSound(_ id: AudioDeviceID) -> Bool {
        var streams = address(kAudioDevicePropertyStreams, kAudioObjectPropertyScopeOutput)
        var size = UInt32(0)
        guard AudioObjectGetPropertyDataSize(id, &streams, 0, nil, &size) == noErr, size > 0 else { return false }
        var hidden = UInt32(0)
        var hiddenSize = UInt32(MemoryLayout<UInt32>.size)
        var addr = address(kAudioDevicePropertyIsHidden)
        return AudioObjectGetPropertyData(id, &addr, 0, nil, &hiddenSize, &hidden) != noErr || hidden == 0
    }

    static var list: [AudioOutput] {
        var addr = address(kAudioHardwarePropertyDevices)
        var size = UInt32(0)
        guard AudioObjectGetPropertyDataSize(system, &addr, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(system, &addr, 0, nil, &size, &ids) == noErr else { return [] }
        let now = current
        // By name, so the list keeps its order as devices come and go.
        return ids.filter(playsSound).compactMap { id in name(id).map { AudioOutput(id: id, name: $0, current: id == now) } }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static func setDefault(_ id: UInt32) {
        var value = AudioDeviceID(id)
        var addr = address(kAudioHardwarePropertyDefaultOutputDevice)
        let status = AudioObjectSetPropertyData(system, &addr, 0, nil, UInt32(MemoryLayout<AudioDeviceID>.size), &value)
        if status != noErr { log.error("couldn't switch the output to device \(id): \(status)") }
    }
}
