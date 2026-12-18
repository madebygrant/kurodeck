import Foundation

// What the CLI and kurodeck:// URLs can ask for, spelled the same way in both:
// `kurodeck apply netrunner` and kurodeck://apply/netrunner.
public enum Command: Equatable, Sendable {
    case status, ping, maximize, previous, undo, dive, ice, hud, keys, prompt, launcher, windows, mic
    case apply(String)
    // Any window, by words of its app name and title.
    case find(String)
    // Moves the line between the anchor and the other slot: -1 left or up,
    // 1 right or down, 0 back to the config's.
    case split(Int)
    // Where the windows are now, written to the config as a profile.
    case save(String)
    // Numbers count from 1, as the keys do.
    case show(Int), move(Int)
    // By name: a switcher app's ref, or a slot of the active profile.
    case showApp(String), moveTo(String)
    case cycle(Int)
    case music(MusicAction)
    // A folder or an .m3u8 by its name under the music root, or a full path.
    case playMusic(String)
    // The front browser window's page, opened in an `apps` entry's profile.
    case send(String)
    // A `push` item's value, from scripts and hooks; clear takes it off the bar.
    case set(String, String), clear(String)
    // From a coding agent's hooks; `pid` is the agent's process.
    case agent(AgentState, session: String, folder: String, pid: Int32?)

    public static let usage =
        "status | ping | apply <profile> | switch <n|app> | cycle [step] | maximize | previous | undo | move <n|slot> | find <words> | send <app> | split left|right|reset | save <profile> | dive | ice | hud | keys | prompt | launcher | windows | mic | music [tracks|toggle|next|previous|shuffle|play <folder|playlist>] | set <name> <value> | clear <name> | agent running|waiting|done|end [session folder [pid]]"

    // In the order the prompt offers them; set and clear are for scripts.
    public static let verbs = [
        "switch", "find", "send", "apply", "move", "maximize", "previous", "undo", "split", "save", "dive", "ice", "hud", "keys",
        "cycle", "prompt", "launcher", "windows", "mic", "music", "status",
    ]


    public init(_ words: [String]) throws {
        guard let name = words.first else { throw CommandError("usage: kurodeck \(Self.usage)") }
        let args = Array(words.dropFirst())
        func none() throws {
            if !args.isEmpty { throw CommandError("\(name) takes no arguments") }
        }
        switch name {
        case "status": try none(); self = .status
        case "ping": try none(); self = .ping
        case "maximize": try none(); self = .maximize
        case "previous": try none(); self = .previous
        case "undo": try none(); self = .undo
        case "dive": try none(); self = .dive
        case "ice": try none(); self = .ice
        case "hud": try none(); self = .hud
        case "keys": try none(); self = .keys
        case "prompt": try none(); self = .prompt
        case "launcher": try none(); self = .launcher
        case "windows": try none(); self = .windows
        case "mic": try none(); self = .mic
        case "music" where args.first?.lowercased() == "play":
            // Joined by spaces, so a key or the prompt can name `Liked Songs`.
            let folder = args.dropFirst().joined(separator: " ")
            guard !folder.isEmpty else { throw CommandError("music play takes a folder or playlist under the music root, e.g. `music play Liked Songs`") }
            self = .playMusic(folder)
        case "music":
            // Bare `music` picks a folder; `pick` is only its name inside.
            guard args.count <= 1, let action = args.first.map({ MusicAction(rawValue: $0.lowercased()) }) ?? .pick,
                  args.first?.lowercased() != "pick" else {
                throw CommandError("music takes nothing (pick a folder), tracks, toggle, next, previous, shuffle or play <folder|playlist>")
            }
            self = .music(action)
        case "find":
            guard !args.isEmpty else { throw CommandError("find takes words of a window's app or title, e.g. `find slack`") }
            self = .find(args.joined(separator: " "))
        case "split":
            let steps = ["left": -1, "up": -1, "right": 1, "down": 1, "reset": 0]
            guard args.count == 1, let step = steps[args[0].lowercased()] else {
                throw CommandError("split takes left, right or reset (up and down for a stacked split)")
            }
            self = .split(step)
        case "save":
            guard args.count == 1 else { throw CommandError("save takes a profile name, e.g. `save research`") }
            guard args[0].allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }) else {
                throw CommandError("a profile name is letters, digits, - and _")
            }
            self = .save(args[0])
        case "switch", "move":
            guard args.count == 1 else { throw CommandError("\(name) takes a number from 1 or a name, e.g. `\(name) 2`") }
            if let n = Int(args[0]) {
                guard n >= 1 else { throw CommandError("\(name) counts from 1") }
                self = name == "switch" ? .show(n) : .move(n)
            } else {
                self = name == "switch" ? .showApp(args[0]) : .moveTo(args[0])
            }
        case "set", "clear":
            guard let push = args.first, !push.isEmpty,
                  push.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }) else {
                throw CommandError("\(name) takes a push item's name (letters, digits, - and _), e.g. `\(name) deploy`")
            }
            if name == "clear" {
                guard args.count == 1 else { throw CommandError("clear takes only a name, e.g. `clear deploy`") }
                self = .clear(push)
            } else {
                guard args.count > 1 else { throw CommandError("set takes a name and a value, e.g. `set deploy 3`") }
                // The first line only, as a shell item shows: the control port
                // splits on newlines, so the rest would arrive as extra words.
                let value = args.dropFirst().joined(separator: " ")
                self = .set(push, value.split(whereSeparator: \.isNewline).first.map(String.init) ?? "")
            }
        case "agent":
            let states = AgentState.allCases.map(\.rawValue).joined(separator: ", ")
            guard let state = args.first.flatMap({ AgentState(rawValue: $0.lowercased()) }) else {
                throw CommandError("agent takes \(states), then the session and its folder (or a hook's JSON on stdin)")
            }
            guard args.count == 3 || args.count == 4, !args[1].isEmpty, !args[2].isEmpty else {
                throw CommandError("agent \(args[0]) takes a session id and its folder, e.g. `agent running 1f2e ~/code/site`, or a hook's JSON on stdin")
            }
            var pid: Int32?
            if args.count == 4 {
                guard let p = Int32(args[3]), p > 0 else { throw CommandError("agent's pid should be a process id, e.g. 4121") }
                pid = p
            }
            self = .agent(state, session: args[1], folder: args[2], pid: pid)
        case "send":
            guard args.count == 1 else { throw CommandError("send takes an apps entry with a profileDir, e.g. `send heliumWork`") }
            self = .send(args[0])
        case "apply":
            guard args.count == 1 else { throw CommandError("apply takes a profile name, e.g. `apply netrunner`") }
            self = .apply(args[0])
        case "cycle":
            guard args.count <= 1, let step = args.first.map({ Int($0) }) ?? 1 else {
                throw CommandError("cycle takes a whole number, e.g. `cycle -1`")
            }
            self = .cycle(step)
        default:
            throw CommandError("unknown command `\(name)`; try \(Self.usage)")
        }
    }

    // kurodeck://apply/netrunner: the host is the command, the path its argument.
    public init(url: URL) throws {
        guard url.scheme == "kurodeck", let host = url.host(percentEncoded: false) else {
            throw CommandError("not a kurodeck:// URL: \(url.absoluteString)")
        }
        let parts = url.pathComponents.filter { $0 != "/" }
        // A URL's path is the folder's own, so kurodeck://music/play/Artist/Album nests.
        let nested = host == "music" && parts.first?.lowercased() == "play" && parts.count > 1
        try self.init(nested ? [host, "play", parts.dropFirst().joined(separator: "/")] : [host] + parts)
    }
}

extension Command {
    // As the CLI would spell it, for the key sheet's rows.
    public var text: String {
        switch self {
        case .status: "status"
        case .ping: "ping"
        case .maximize: "maximize"
        case .previous: "previous"
        case .undo: "undo"
        case .dive: "dive"
        case .ice: "ice"
        case .hud: "hud"
        case .keys: "keys"
        case .prompt: "prompt"
        case .launcher: "launcher"
        case .windows: "windows"
        case .mic: "mic"
        case let .apply(p): "apply \(p)"
        case let .find(q): "find \(q)"
        case let .send(a): "send \(a)"
        case let .split(s): "split " + (s < 0 ? "left" : s > 0 ? "right" : "reset")
        case let .save(p): "save \(p)"
        case let .show(n): "switch \(n)"
        case let .move(n): "move \(n)"
        case let .showApp(a): "switch \(a)"
        case let .moveTo(s): "move \(s)"
        case let .cycle(n): "cycle \(n)"
        case let .music(a): a == .pick ? "music" : "music \(a.rawValue)"
        case let .playMusic(f): "music play \(f)"
        case let .set(n, v): "set \(n) \(v)"
        case let .clear(n): "clear \(n)"
        case let .agent(s, id, folder, pid): "agent \(s.rawValue) \(id) \(folder)" + (pid.map { " \($0)" } ?? "")
        }
    }

    // Any app or web page can open a kurodeck:// URL, so one mustn't write the
    // config or put words on the bar. A URL's `%2F` decodes inside one path
    // component, so `music play` there could start with a slash and leave the root.
    public var allowedFromURL: Bool {
        switch self {
        case .save, .set, .clear, .agent, .send: false
        case let .playMusic(name): !name.hasPrefix("/")
        default: true
        }
    }

    // Cycle can fire in bursts from a scroll and needs no answer; an agent's
    // hook mustn't wait on a busy app.
    public var waitsForReply: Bool {
        switch self {
        case .cycle, .agent: false
        default: true
        }
    }
}

// What travels back over the control port. Errors carry a prefix so the CLI
// can exit non-zero.
@MainActor
public enum ControlReply {
    nonisolated static let errorPrefix = "error: "

    // Status works without a config: it's what you run to find out why.
    public static func respond(to words: [String], engine: Engine?, trusted: Bool) -> String {
        do {
            let command = try Command(words)
            // For scripts asking whether the app is up: it touches nothing, so a hung app it talks to can't slow it.
            if command == .ping { return "" }
            if command == .status {
                let lines = engine?.status ?? ["No config loaded"]
                return (lines + ["Accessibility \(trusted ? "on" : "off")"]).joined(separator: "\n")
            }
            guard let engine else { throw CommandError("no config loaded") }
            // A terminal gets the sheet as text; the prompt and URLs show it.
            if command == .keys { return engine.keySheetText }
            return try engine.run(command)
        } catch {
            return errorPrefix + "\(error)"
        }
    }

    public nonisolated static func read(_ reply: String) -> Result<String, CommandError> {
        reply.hasPrefix(errorPrefix) ? .failure(CommandError(String(reply.dropFirst(errorPrefix.count)))) : .success(reply)
    }
}

public struct CommandError: Error, CustomStringConvertible, Equatable {
    public let description: String
    public init(_ description: String) { self.description = description }
}
