import EventKit
import KurodeckCore

// Today's and tomorrow's events from the accounts in the Calendar app,
// refetched each minute and whenever the calendar store changes.
@MainActor
final class Meetings {
    private let store = EKEventStore()
    private var cached: [Meeting]?
    private var fetchedAt = Date.distantPast
    private var asked = false
    private var observer: NSObjectProtocol?

    static let callHosts = ["zoom.us", "meet.google.com", "teams.microsoft.com", "teams.live.com", "webex.com", "whereby.com"]

    // As `feed` sees it: anything short of full access reads nothing.
    var denied: Bool { ![.fullAccess, .notDetermined].contains(EKEventStore.authorizationStatus(for: .event)) }

    var feed: MeetingFeed {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess: break
        case .notDetermined:
            ask()
            return .waiting
        default: return .denied
        }
        // A new day moves what "tomorrow" means, so it refetches at midnight too.
        let now = Date()
        if cached == nil || now.timeIntervalSince(fetchedAt) > 60 || !Calendar.current.isDate(fetchedAt, inSameDayAs: now) { fetch() }
        return .ready(cached ?? [])
    }

    // The next read after the answer sees it.
    private func ask() {
        guard !asked else { return }
        asked = true
        store.requestFullAccessToEvents { _, _ in }
    }

    private func fetch() {
        if observer == nil {
            observer = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.cached = nil }
            }
        }
        let now = Date()
        let end = Calendar.current.startOfDay(for: now).addingTimeInterval(2 * 86400)
        let events = store.events(matching: store.predicateForEvents(withStart: now.addingTimeInterval(-86400), end: end, calendars: nil))
        cached = events
            .filter { e in
                e.endDate > now && e.status != .canceled
                    && e.attendees?.first(where: \.isCurrentUser)?.participantStatus != .declined
            }
            .sorted { $0.startDate < $1.startDate }
            .map { Meeting(title: $0.title ?? "Untitled", start: $0.startDate, end: $0.endDate, link: Self.link($0), allDay: $0.isAllDay) }
        fetchedAt = now
    }

    // The event's URL, or the first call address in its location or notes.
    // Web links only: whoever sent the invite chose them, and a click opens them.
    private static func link(_ e: EKEvent) -> URL? {
        func isWeb(_ url: URL) -> Bool { ["https", "http"].contains(url.scheme?.lowercased() ?? "") }
        func isCall(_ url: URL) -> Bool {
            guard isWeb(url), let host = url.host()?.lowercased() else { return false }
            return callHosts.contains { host == $0 || host.hasSuffix("." + $0) }
        }
        if let url = e.url, isCall(url) { return url }
        let text = [e.location, e.notes].compactMap { $0 }.joined(separator: "\n")
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        let found = detector?.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap(\.url) ?? []
        return found.first(where: isCall) ?? e.url.flatMap { isWeb($0) ? $0 : nil }
    }
}
