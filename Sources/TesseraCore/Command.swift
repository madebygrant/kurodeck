import Foundation

// What the CLI and tessera:// URLs can ask for, spelled the same way in both:
// `tessera apply netrunner` and tessera://apply/netrunner.
public enum Command: Equatable, Sendable {
    case status, push, maximize, previous, undo, dive, ice, hud
    case apply(String)
    // Numbers count from 1, as the keys do.
    case show(Int), move(Int)
    // By name: a switcher app's ref, or a slot of the active profile.
    case showApp(String), moveTo(String)
    case cycle(Int)

    public static let usage =
        "status | apply <profile> | switch <n|app> | cycle [step] | maximize | previous | undo | move <n|slot> | dive | ice | hud | push"

    // In the order the prompt offers them. Not push: that's the bar's.
    public static let verbs = [
        "switch", "apply", "move", "maximize", "previous", "undo", "dive", "ice", "hud", "cycle", "status",
    ]


    public init(_ words: [String]) throws {
        guard let name = words.first else { throw CommandError("usage: tessera \(Self.usage)") }
        let args = Array(words.dropFirst())
        func none() throws {
            if !args.isEmpty { throw CommandError("\(name) takes no arguments") }
        }
        switch name {
        case "status": try none(); self = .status
        case "push": try none(); self = .push
        case "maximize": try none(); self = .maximize
        case "previous": try none(); self = .previous
        case "undo": try none(); self = .undo
        case "dive": try none(); self = .dive
        case "ice": try none(); self = .ice
        case "hud": try none(); self = .hud
        case "switch", "move":
            guard args.count == 1 else { throw CommandError("\(name) takes a number from 1 or a name, e.g. `\(name) 2`") }
            if let n = Int(args[0]) {
                guard n >= 1 else { throw CommandError("\(name) counts from 1") }
                self = name == "switch" ? .show(n) : .move(n)
            } else {
                self = name == "switch" ? .showApp(args[0]) : .moveTo(args[0])
            }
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

    // tessera://apply/netrunner: the host is the command, the path its argument.
    public init(url: URL) throws {
        guard url.scheme == "tessera", let host = url.host(percentEncoded: false) else {
            throw CommandError("not a tessera:// URL: \(url.absoluteString)")
        }
        try self.init([host] + url.pathComponents.filter { $0 != "/" })
    }
}

extension Command {
    // The bar's cycle and push fire often and need no answer.
    public var waitsForReply: Bool {
        switch self {
        case .cycle, .push: false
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
            if command == .status {
                let lines = engine?.status ?? ["No config loaded"]
                return (lines + ["Accessibility \(trusted ? "on" : "off")"]).joined(separator: "\n")
            }
            guard let engine else { throw CommandError("no config loaded") }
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
