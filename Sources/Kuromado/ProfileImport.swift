import Foundation

// Once: Kuromado was Tessera, whose settings live under its own bundle id.
// The profile per screen setup, the splits and open at login come across;
// anything Kuromado already has wins.
enum ProfileImport {
    static func run() {
        let done = "importedTesseraSettings"
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: done), let old = UserDefaults(suiteName: "local.tessera") else { return }
        for (key, value) in old.dictionaryRepresentation()
        where (key.hasPrefix("profile.") || ["splits", "openAtLogin"].contains(key)) && defaults.object(forKey: key) == nil {
            defaults.set(value, forKey: key)
        }
        defaults.set(true, forKey: done)
    }
}
