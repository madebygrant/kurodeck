import Foundation
import KurodeckCore

// The CLI and the running app talk over a Mach message port: no socket file
// to clean up, and a reply comes back synchronously.
enum Control {
    static var portName: CFString { "local.kurodeck.control" as CFString }
    // The message id; the payload is the command's words, one per line.
    static let commandID: Int32 = 1

    enum Outcome {
        case reply(String)
        case notRunning
        // The app took the request but didn't answer in time; it still runs it.
        case busy
    }

    static func send(_ words: [String], wait: Bool) -> Outcome {
        guard let remote = CFMessagePortCreateRemote(nil, portName) else { return .notRunning }
        var reply: Unmanaged<CFData>?
        let data = Data(words.joined(separator: "\n").utf8) as CFData
        let status = wait
            ? CFMessagePortSendRequest(remote, commandID, data, 2, 5, CFRunLoopMode.defaultMode.rawValue, &reply)
            : CFMessagePortSendRequest(remote, commandID, data, 2, 0, nil, nil)
        switch status {
        case kCFMessagePortSuccess:
            return .reply(reply.map { String(decoding: $0.takeRetainedValue() as Data, as: UTF8.self) } ?? "")
        case kCFMessagePortSendTimeout, kCFMessagePortReceiveTimeout:
            return .busy
        default:
            return .notRunning
        }
    }

    @MainActor
    final class Server {
        var handler: (([String]) -> String)?
        private var port: CFMessagePort?

        func start() {
            var context = CFMessagePortContext(
                version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                retain: nil, release: nil, copyDescription: nil
            )
            port = CFMessagePortCreateLocal(nil, portName, { _, id, data, info in
                guard let info, id == Control.commandID else { return nil }
                let server = Unmanaged<Server>.fromOpaque(info).takeUnretainedValue()
                let payload = data.map { String(decoding: $0 as Data, as: UTF8.self) } ?? ""
                let words = payload.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
                let reply = MainActor.assumeIsolated { server.handler?(words) ?? "" }
                return Unmanaged.passRetained(Data(reply.utf8) as CFData)
            }, &context, nil)
            guard let port else {
                return log.error("control port taken; is another Kurodeck running?")
            }
            CFRunLoopAddSource(CFRunLoopGetMain(), CFMessagePortCreateRunLoopSource(nil, port, 0), .commonModes)
        }
    }
}

// `kurodeck <command>`: the same commands as kurodeck:// URLs.
enum CLI {
    static func run(_ args: [String]) -> Int32 {
        let command: Command
        do {
            command = try Command(args)
        } catch {
            return fail("\(error)")
        }
        // Sent as parsed, so a value's later lines don't reach the app.
        let words = if case let .set(name, value) = command { ["set", name, value] } else { args }
        switch Control.send(words, wait: command.waitsForReply) {
        case let .reply(text):
            switch ControlReply.read(text) {
            case let .failure(error):
                return fail("\(error)")
            case let .success(text):
                if !text.isEmpty { print(text) }
                return 0
            }
        case .notRunning:
            return fail("Kurodeck isn't running")
        case .busy:
            return fail("Kurodeck is running but didn't answer in 5s; an app it's talking to may be hung")
        }
    }

    private static func fail(_ message: String) -> Int32 {
        FileHandle.standardError.write(Data("kurodeck: \(message)\n".utf8))
        return 1
    }
}
