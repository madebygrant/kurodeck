import CoreGraphics
import Foundation

// `find`: any window, by words of its app and title.
extension Engine {
    // "App · title", frontmost first.
    func windowLabels() -> [(label: String, ref: WinID)] {
        platform.allWindows().map { app, w in
            let title = w.title.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
            return (label: title.isEmpty || title == app ? app : "\(app) · \(title)", ref: w.ref)
        }
    }

    // As `windowLabels`, with the window's number where two read the same, so a
    // typed line names one.
    func findables() -> [(label: String, ref: WinID)] {
        if let c = findCache, scheduler.now - c.at < 2 { return c.list }
        let base = windowLabels()
        var counts: [String: Int] = [:]
        for w in base { counts[w.label.lowercased(), default: 0] += 1 }
        let list = base.map { w in counts[w.label.lowercased()]! > 1 ? (label: "\(w.label) \(w.ref)", ref: w.ref) : w }
        findCache = (scheduler.now, list)
        return list
    }

    // A whole line from the list picks that window; otherwise every word must appear.
    func found(_ query: String) -> [(label: String, ref: WinID)] {
        let list = findables()
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        if let exact = list.first(where: { $0.label.lowercased() == q }) { return [exact] }
        let words = q.split(separator: " ").filter { $0 != "·" }
        return list.filter { w in words.allSatisfy { w.label.lowercased().contains($0) } }
    }

    func focusFound(_ query: String) {
        guard let hit = found(query).first else { return }
        findCache = nil
        platform.focus(hit.ref)
    }
}
