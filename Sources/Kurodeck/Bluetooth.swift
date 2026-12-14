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
    // Kept until its connect ends; IOBluetooth holds the target weakly.
    private var pending: [Connect] = []

    init(onChange: @escaping () -> Void) { self.onChange = onChange }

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
        let connect = Connect { [weak self] in
            guard let self else { return }
            pending.removeAll { $0.done }
            read = nil
            onChange()
        }
        pending.append(connect)
        // With a target the open is async and ends in `connectionComplete`.
        if device.openConnection(connect) != kIOReturnSuccess {
            connect.done = true
            connect.finish()
        }
    }
}

// IOBluetooth calls back on the main run loop, but not as MainActor code.
private final class Connect: NSObject, @unchecked Sendable {
    nonisolated(unsafe) var done = false
    private let act: @MainActor () -> Void

    init(_ act: @escaping @MainActor () -> Void) { self.act = act }

    @objc func connectionComplete(_ device: IOBluetoothDevice!, status: IOReturn) {
        done = true
        finish()
    }

    nonisolated func finish() {
        let act = self.act
        DispatchQueue.main.async { MainActor.assumeIsolated { act() } }
    }
}
