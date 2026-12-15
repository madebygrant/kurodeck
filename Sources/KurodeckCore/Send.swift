import Foundation

extension Engine {
    static let sendTimeout = 10.0

    // The browser process whose front window has the page: the window in
    // front must be that app's, in a profile other than `ref`'s.
    func sendSource(to ref: String) throws -> AppProcess {
        let entry = config.apps[ref]!
        guard let front = platform.frontmostWindow(),
              let source = platform.processes(named: entry.app).first(where: { $0.pid == front.ref.pid }) else {
            throw CommandError("send takes the page from the \(entry.app) window in front; switch to one first")
        }
        if let suffix = entry.titleSuffix, front.title.hasSuffix(suffix) { throw CommandError("this window is already \(ref)") }
        return source
    }

    // By AppleScript; the first time, macOS asks whether Kurodeck may control it.
    func sendPage(to ref: String) {
        guard let entry = config.apps[ref], let source = try? sendSource(to: ref) else { return }
        // By bundle id, which a name with quotes or a config's bundle id can't trip.
        let target = source.bundleID.map { "application id \"\($0)\"" } ?? "application \"\(entry.app)\""
        let script = "tell \(target) to get URL of active tab of front window"
        let command = "/usr/bin/osascript -e '" + script.replacingOccurrences(of: "'", with: "'\\''") + "'"
        platform.runShell(command, timeout: Self.sendTimeout) { [weak self] output in
            guard let self else { return }
            let url = output.trimmingCharacters(in: .whitespacesAndNewlines)
            // A failed run reads ERR or TIMEOUT, not a URL.
            guard let parsed = URL(string: url), parsed.scheme != nil else {
                return platform.showAlert(Notice("Couldn't read \(entry.app)'s page",
                                                 "Allow Kurodeck to control \(entry.app) in System Settings > Privacy & Security > Automation."))
            }
            platform.openInProfile(entry, url: url)
        }
    }
}
