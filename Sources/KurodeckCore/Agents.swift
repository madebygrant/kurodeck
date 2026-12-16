import Foundation

public enum AgentState: String, Sendable, CaseIterable {
    case running, waiting, done
    // The session closed: off the list at once.
    case end
}

// A coding agent's session as its hooks report it.
public struct AgentSession: Sendable, Equatable {
    public let id: String
    public var folder: String
    // The agent's own process, so a crash that never says `done` still ends it.
    public var pid: Int32?
    // The process's start, so a crash whose pid is reused still ends it.
    public var started: Double?
    public var state: AgentState
    // Scheduler time of the last report.
    public var changed: Double

    public var name: String { URL(fileURLWithPath: folder).lastPathComponent }
}

extension Engine {
    // A session with no process to watch and no word for this long is taken
    // as gone.
    static let agentSilence = 6 * 3600.0
    static let defaultDoneFor = 60.0
    static let agentsTitle = "AGENTS"

    func report(_ state: AgentState, session id: String, folder: String, pid: Int32?) {
        // Once per session as it starts waiting, not on every repeat report.
        if state == .waiting, agents.first(where: { $0.id == id })?.state != .waiting { hud?.agentStartedWaiting() }
        if state == .end {
            agents.removeAll { $0.id == id }
        } else if let i = agents.firstIndex(where: { $0.id == id }) {
            agents[i].state = state
            agents[i].folder = folder
            if let pid, pid != agents[i].pid {
                agents[i].pid = pid
                agents[i].started = platform.processStart(pid: pid)
            }
            agents[i].changed = scheduler.now
        } else {
            agents.append(AgentSession(id: id, folder: folder, pid: pid, started: pid.flatMap { platform.processStart(pid: $0) },
                                       state: state, changed: scheduler.now))
        }
        hud?.refresh()
    }

    // The longest any agents item keeps a finished session, so one item's
    // short `doneFor` doesn't take it off another's.
    var agentsDoneFor: Double {
        let items = [config.hud?.items, config.hud?.middle, config.hud?.right].compactMap { $0 }.joined()
        return items.filter { $0.item == "agents" }.map { $0.doneFor ?? Self.defaultDoneFor }.max() ?? Self.defaultDoneFor
    }

    // Waiting first, then running, then done within `doneFor`. Dead, silent
    // and long-finished ones are dropped as they're read.
    func liveAgents(doneFor: Double) -> [AgentSession] {
        let now = scheduler.now
        let keepDone = agentsDoneFor
        agents.removeAll { a in
            if let pid = a.pid {
                guard let start = platform.processStart(pid: pid), a.started.map({ $0 == start }) ?? true else { return true }
            }
            if a.state == .done { return now - a.changed >= keepDone }
            return a.pid == nil && now - a.changed >= Self.agentSilence
        }
        let rank: [AgentState: Int] = [.waiting: 0, .running: 1, .done: 2]
        return agents.enumerated()
            .filter { $0.1.state != .done || now - $0.1.changed < doneFor }
            .sorted { (rank[$0.1.state]!, $0.0) < (rank[$1.1.state]!, $1.0) }.map(\.1)
    }

    // "app" is a word of "app — zsh" but only part of "webapp".
    static func titleNames(_ title: String, _ name: String) -> Bool {
        title.split { !($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" || $0 == ".") }
            .contains { $0.localizedCaseInsensitiveCompare(name) == .orderedSame }
    }

    func toggleAgents(under item: Int?, doneFor: Double, app: String?) {
        if platform.pickerShowing(Self.agentsTitle) { return platform.closeMenu(Self.agentsTitle, under: item) }
        let list = liveAgents(doneFor: doneFor)
        let rows: [MenuItem] = list.isEmpty ? [.row("No agents")] : list.map { .row($0.name, meta: $0.state.rawValue.uppercased()) }
        toggleMenu(.agents(list.map(\.id), app: app), Menu(title: Self.agentsTitle, items: rows, filters: true), under: item)
    }

    // Up from the agent's process to the first with windows: the terminal,
    // editor or app it runs in. Of those, the one titled with its folder.
    // Under a detached server no ancestor has one, so `app` comes forward.
    func focusAgent(_ id: String, app: String?) {
        guard let a = agents.first(where: { $0.id == id }) else { return }
        var pid = a.pid
        for _ in 0..<32 {
            guard let p = pid, p > 1 else { break }
            let wins = platform.windows(pid: p).filter(\.isStandard)
            if !wins.isEmpty {
                let pick = wins.first { Self.titleNames($0.title, a.name) }
                    ?? wins.first { $0.title.localizedCaseInsensitiveContains(a.name) }
                    ?? platform.focusedWindow(pid: p) ?? platform.mainWindow(pid: p) ?? wins[0]
                return platform.focus(pick.ref)
            }
            pid = platform.parentPid(p)
        }
        if let app { return platform.open(app) }
        platform.showAlert(Notice("No window for \(a.name)", "Couldn't find the app this agent runs in."))
    }
}
