import AudioToolbox
import CoreAudio
import CoreBluetooth
import IOBluetooth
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
        return ids.filter(playsSound).compactMap { id in
            name(id).map { AudioOutput(id: id, name: $0, current: id == now, kind: kind(id), fixedLevel: !settableVolume(id)) }
        }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static var headphones: Headphones? { current.flatMap(headphones) }

    static func kind(_ id: AudioDeviceID) -> OutputKind {
        switch uint32(id, address(kAudioDevicePropertyTransportType)) {
        case kAudioDeviceTransportTypeAggregate, kAudioDeviceTransportTypeAutoAggregate, kAudioDeviceTransportTypeVirtual: return .other
        case kAudioDeviceTransportTypeDisplayPort, kAudioDeviceTransportTypeHDMI: return .display
        default: return headphones(id).map { .headphones($0) } ?? .speakers
        }
    }

    private static func settableVolume(_ id: AudioDeviceID) -> Bool {
        var addr = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioObjectPropertyScopeOutput)
        var settable: DarwinBoolean = false
        return AudioObjectHasProperty(id, &addr) && AudioObjectIsPropertySettable(id, &addr, &settable) == noErr && settable.boolValue
    }

    static func headphones(_ id: AudioDeviceID) -> Headphones? {
        let byName = Headphones(name: name(id) ?? "")
        switch uint32(id, address(kAudioDevicePropertyTransportType)) {
        case kAudioDeviceTransportTypeAggregate, kAudioDeviceTransportTypeAutoAggregate, kAudioDeviceTransportTypeVirtual:
            // A Multi-Output or virtual device's name says nothing about where it plays.
            return nil
        case kAudioDeviceTransportTypeBuiltIn:
            return byName ?? (jack(id) ? .other : nil)
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE:
            return byName ?? (loudspeaker(id) ? nil : .other)
        default:
            return byName
        }
    }

    // Older Macs switch the built-in device's source to the jack; newer ones add
    // a device, named in the Mac's language, whose stream says headphones.
    private static func jack(_ id: AudioDeviceID) -> Bool {
        if uint32(id, address(kAudioDevicePropertyDataSource, kAudioObjectPropertyScopeOutput)) == fourCC("hdpn") { return true }
        var addr = address(kAudioDevicePropertyStreams, kAudioObjectPropertyScopeOutput)
        var size = UInt32(0)
        guard AudioObjectGetPropertyDataSize(id, &addr, 0, nil, &size) == noErr, size > 0 else { return false }
        var streams = [AudioStreamID](repeating: 0, count: Int(size) / MemoryLayout<AudioStreamID>.size)
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &streams) == noErr else { return false }
        return streams.contains { uint32($0, address(kAudioStreamPropertyTerminalType)) == kAudioStreamTerminalTypeHeadphones }
    }

    private static func uint32(_ id: AudioDeviceID, _ addr: AudioObjectPropertyAddress) -> UInt32? {
        var addr = addr
        var value = UInt32(0)
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &value) == noErr ? value : nil
    }

    private static func fourCC(_ s: String) -> UInt32 { s.utf8.reduce(0) { $0 << 8 | UInt32($1) } }

    // CoreAudio can't tell a Bluetooth speaker from headphones; its device class can.
    // Skipped without Bluetooth access, so the volume item never prompts for it.
    private static func loudspeaker(_ id: AudioDeviceID) -> Bool {
        guard CBManager.authorization == .allowedAlways else { return false }
        var addr = address(kAudioDevicePropertyDeviceUID)
        var uid: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &uid) == noErr,
              let uid = uid?.takeRetainedValue() as String?,
              // The UID starts with the device's address, as in "AA-BB-CC-DD-EE-FF:output".
              let device = IOBluetoothDevice(addressString: String(uid.prefix(17)))
        else { return false }
        return device.deviceClassMajor == kBluetoothDeviceClassMajorAudio
            && device.deviceClassMinor == kBluetoothDeviceClassMinorAudioLoudspeaker
    }

    static func setDefault(_ id: UInt32) {
        var value = AudioDeviceID(id)
        var addr = address(kAudioHardwarePropertyDefaultOutputDevice)
        let status = AudioObjectSetPropertyData(system, &addr, 0, nil, UInt32(MemoryLayout<AudioDeviceID>.size), &value)
        if status != noErr { log.error("couldn't switch the output to device \(id): \(status)") }
    }
}
