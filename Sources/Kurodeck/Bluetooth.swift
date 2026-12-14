import CoreBluetooth
import Foundation
import IOBluetooth
import KurodeckCore

// Paired devices through IOBluetooth. Reads are cached, as the bar asks every
// second; a connect made elsewhere shows within `fresh` seconds.
@MainActor
final class Bluetooth {
    private static let fresh = 3.0
    private var read: (devices: [BluetoothDevice]?, at: Date)?
    private let onChange: () -> Void
    private let onConnectEnded: (Bool) -> Void
    // Kept until its connect ends; IOBluetooth holds the target weakly.
    private var pending: [Connect] = []

    init(onChange: @escaping () -> Void, onConnectEnded: @escaping (Bool) -> Void) {
        self.onChange = onChange
        self.onConnectEnded = onConnectEnded
    }

    // IOBluetooth shares CoreBluetooth's permission, and only this can tell it was refused.
    var denied: Bool { [.denied, .restricted].contains(CBManager.authorization) }

    var devices: [BluetoothDevice]? {
        if let read, Date().timeIntervalSince(read.at) < Self.fresh { return read.devices }
        let on = IOBluetoothHostController.default()?.powerState == kBluetoothHCIPowerStateON
        let devices = on ? (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] ?? []).map {
            BluetoothDevice(name: $0.name ?? $0.addressString ?? "?", address: $0.addressString ?? "", connected: $0.isConnected())
        } : nil
        read = (devices, Date())
        return devices
    }

    func set(_ address: String, connected: Bool) {
        guard let device = IOBluetoothDevice(addressString: address) else { return }
        read = nil
        guard connected else {
            device.closeConnection()
            return onChange()
        }
        let connect = Connect { [weak self] ok in
            guard let self else { return }
            pending.removeAll { $0.done }
            read = nil
            onConnectEnded(ok)
        }
        pending.append(connect)
        // With a target the open is async and ends in `connectionComplete`.
        let started = device.openConnection(connect)
        if started != kIOReturnSuccess { connect.finish(started) }
    }
}

// IOBluetooth calls back on the main run loop, but not as MainActor code.
private final class Connect: NSObject, @unchecked Sendable {
    nonisolated(unsafe) var done = false
    private let act: @MainActor (Bool) -> Void

    init(_ act: @escaping @MainActor (Bool) -> Void) { self.act = act }

    @objc func connectionComplete(_ device: IOBluetoothDevice!, status: IOReturn) { finish(status) }

    nonisolated func finish(_ status: IOReturn) {
        done = true
        let act = self.act
        DispatchQueue.main.async { MainActor.assumeIsolated { act(status == kIOReturnSuccess) } }
    }
}
