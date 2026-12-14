import CoreLocation
import CoreWLAN
import Foundation
import KurodeckCore

// Wi-Fi through CoreWLAN. macOS hides network names from apps without
// Location access, so a scan asks for it first. The state is cached, as the
// bar asks every second.
@MainActor
final class WiFi: NSObject, CLLocationManagerDelegate {
    private static let fresh = 2.0
    private let location = CLLocationManager()
    private var read: (state: WiFiState?, at: Date)?
    // A scan asked for before Location was answered, run once it is.
    private var waiting: (@MainActor ([WiFiNetwork]?) -> Void)?
    private var waitGen = 0
    private static let promptWait = 10.0

    override init() {
        super.init()
        location.delegate = self
    }

    var state: WiFiState? {
        if let read, Date().timeIntervalSince(read.at) < Self.fresh { return read.state }
        let state: WiFiState? = CWWiFiClient.shared().interface().map {
            // The RSSI reads without Location, where the network's name doesn't.
            !$0.powerOn() ? .off : $0.rssiValue() != 0 ? .connected : .disconnected
        }
        read = (state, Date())
        return state
    }

    var denied: Bool { [.denied, .restricted].contains(location.authorizationStatus) }

    func scan(_ done: @escaping @MainActor ([WiFiNetwork]?) -> Void) {
        if denied { return done(nil) }
        if location.authorizationStatus == .notDetermined {
            waiting = done
            waitGen += 1
            let gen = waitGen
            // Left unanswered, the bar stops saying SCANNING.
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.promptWait) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.waitGen == gen, let done = self.waiting else { return }
                    self.waiting = nil
                    done(nil)
                }
            }
            return location.requestWhenInUseAuthorization()
        }
        DispatchQueue.global(qos: .userInitiated).async {
            let wifi = CWWiFiClient.shared().interface()
            let current = wifi?.ssid()
            let found = ((try? wifi?.scanForNetworks(withName: nil)) ?? []).sorted { $0.rssiValue > $1.rssiValue }
            var seen = Set<String>()
            let list = found.compactMap { n -> WiFiNetwork? in
                guard let name = n.ssid, !name.isEmpty, seen.insert(name).inserted else { return nil }
                return WiFiNetwork(name: name, secure: !n.supportsSecurity(.none), current: name == current)
            }
            DispatchQueue.main.async { MainActor.assumeIsolated { done(list) } }
        }
    }

    // A known network's password comes from the system, so none is passed.
    func join(_ name: String, _ done: @escaping @MainActor (Bool) -> Void) {
        read = nil
        DispatchQueue.global(qos: .userInitiated).async {
            var ok = false
            if let wifi = CWWiFiClient.shared().interface(),
               let network = (try? wifi.scanForNetworks(withName: name))?.first {
                ok = (try? wifi.associate(to: network, password: nil)) != nil
            }
            DispatchQueue.main.async { MainActor.assumeIsolated { done(ok) } }
        }
    }

    func setPower(_ on: Bool) {
        try? CWWiFiClient.shared().interface()?.setPower(on)
        read = nil
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        MainActor.assumeIsolated {
            guard let done = waiting, location.authorizationStatus != .notDetermined else { return }
            waiting = nil
            scan(done)
        }
    }
}
