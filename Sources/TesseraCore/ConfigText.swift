import Foundation

// Edits the config's JSON5 text in place, so the comments, order and spacing
// outside the change survive a `save`.
enum ConfigText {
    struct Member {
        let key: String
        let keyStart: Int
        let valueStart: Int
        let valueEnd: Int
    }

    // Replaces the value at `path`, or adds it as the last member. The objects
    // along the way must exist.
    static func set(_ text: String, _ path: [String], to json: String) throws -> String {
        var bytes = Array(text.utf8)
        let scan = Scanner(b: bytes)
        var open = scan.skip(0)
        guard open < bytes.count, bytes[open] == UInt8(ascii: "{") else { throw ConfigError("the config isn't an object") }
        for (depth, key) in path.enumerated() {
            let object = try scan.members(open)
            let last = depth == path.count - 1
            if let m = object.list.first(where: { $0.key == key }) {
                if last {
                    let value = indented(json, scan.indent(m.keyStart))
                    bytes.replaceSubrange(m.valueStart..<m.valueEnd, with: Array(value.utf8))
                    return String(decoding: bytes, as: UTF8.self)
                }
                guard bytes[m.valueStart] == UInt8(ascii: "{") else {
                    throw ConfigError("`\(path.prefix(depth + 1).joined(separator: "."))` isn't an object")
                }
                open = m.valueStart
            } else if last {
                let (at, insert) = insertion(scan, open, object, key: key, json: json)
                bytes.insert(contentsOf: Array(insert.utf8), at: at)
                return String(decoding: bytes, as: UTF8.self)
            } else {
                throw ConfigError("the config has no `\(path.prefix(depth + 1).joined(separator: "."))`")
            }
        }
        return text
    }

    // On its own line before the closing brace, so a comment trailing the
    // previous member stays with it.
    private static func insertion(_ scan: Scanner, _ open: Int, _ object: (list: [Member], close: Int, end: Int),
                                  key: String, json: String) -> (Int, String) {
        let name = quoted(key)
        guard let last = object.list.last else {
            let indent = scan.indent(object.close)
            let inner = indent + "  "
            return (open + 1, "\n\(inner)\(name): \(indented(json, inner)),\n\(indent)")
        }
        let indent = scan.indent(last.keyStart)
        let lineStart = scan.lineStart(object.close)
        guard lineStart > last.valueEnd else { return (last.valueEnd, ", \(name): \(json)") }
        let comma = scan.skip(last.valueEnd)
        if comma < scan.b.count, scan.b[comma] == UInt8(ascii: ",") {
            return (lineStart, "\(indent)\(name): \(indented(json, indent)),\n")
        }
        return (last.valueEnd, ",\n\(indent)\(name): \(indented(json, indent))")
    }

    static func quoted(_ s: String) -> String {
        let data = (try? JSONEncoder().encode(s)) ?? Data("\"\"".utf8)
        return String(decoding: data, as: UTF8.self)
    }

    private static func indented(_ json: String, _ indent: String) -> String {
        json.split(separator: "\n", omittingEmptySubsequences: false).enumerated()
            .map { $0.offset == 0 ? String($0.element) : indent + $0.element }
            .joined(separator: "\n")
    }

    struct Scanner {
        let b: [UInt8]

        private static func isSpace(_ c: UInt8) -> Bool { c == 32 || c == 9 || c == 10 || c == 13 }

        func skip(_ start: Int) -> Int {
            var i = start
            while i < b.count {
                if Self.isSpace(b[i]) {
                    i += 1
                } else if b[i] == UInt8(ascii: "/"), i + 1 < b.count, b[i + 1] == UInt8(ascii: "/") {
                    while i < b.count, b[i] != 10 { i += 1 }
                } else if b[i] == UInt8(ascii: "/"), i + 1 < b.count, b[i + 1] == UInt8(ascii: "*") {
                    i += 2
                    while i + 1 < b.count, !(b[i] == UInt8(ascii: "*") && b[i + 1] == UInt8(ascii: "/")) { i += 1 }
                    i += 2
                } else {
                    break
                }
            }
            return min(i, b.count)
        }

        func lineStart(_ i: Int) -> Int {
            var j = i
            while j > 0, b[j - 1] != 10 { j -= 1 }
            return j
        }

        func indent(_ i: Int) -> String {
            var j = lineStart(i)
            var out = ""
            while j < b.count, b[j] == 32 || b[j] == 9 {
                out.append(Character(UnicodeScalar(b[j])))
                j += 1
            }
            return out
        }

        private func string(_ start: Int) throws -> Int {
            let quote = b[start]
            var i = start + 1
            while i < b.count, b[i] != quote { i += b[i] == UInt8(ascii: "\\") ? 2 : 1 }
            guard i < b.count else { throw ConfigError("the config has an unterminated string") }
            return i + 1
        }

        func value(_ start: Int) throws -> Int {
            guard start < b.count else { throw ConfigError("the config ends early") }
            switch b[start] {
            case UInt8(ascii: "\""), UInt8(ascii: "'"):
                return try string(start)
            case UInt8(ascii: "{"):
                return try members(start).end
            case UInt8(ascii: "["):
                var i = skip(start + 1)
                while i < b.count, b[i] != UInt8(ascii: "]") {
                    i = skip(try value(i))
                    if i < b.count, b[i] == UInt8(ascii: ",") { i = skip(i + 1) }
                }
                guard i < b.count else { throw ConfigError("the config has an unclosed array") }
                return i + 1
            default:
                var i = start
                while i < b.count, !Self.isSpace(b[i]), !",}]/".utf8.contains(b[i]) { i += 1 }
                guard i > start else { throw ConfigError("the config has an unexpected `\(Character(UnicodeScalar(b[start])))`") }
                return i
            }
        }

        func members(_ start: Int) throws -> (list: [Member], close: Int, end: Int) {
            var list: [Member] = []
            var i = skip(start + 1)
            while i < b.count, b[i] != UInt8(ascii: "}") {
                let keyStart = i
                let key: String
                if b[i] == UInt8(ascii: "\"") || b[i] == UInt8(ascii: "'") {
                    let end = try string(i)
                    key = String(decoding: b[(i + 1)..<(end - 1)], as: UTF8.self)
                    i = end
                } else {
                    var end = i
                    while end < b.count, b[end] != UInt8(ascii: ":"), !Self.isSpace(b[end]) { end += 1 }
                    key = String(decoding: b[i..<end], as: UTF8.self)
                    i = end
                }
                i = skip(i)
                guard i < b.count, b[i] == UInt8(ascii: ":") else { throw ConfigError("the config is missing a `:` after `\(key)`") }
                let valueStart = skip(i + 1)
                let valueEnd = try value(valueStart)
                list.append(Member(key: key, keyStart: keyStart, valueStart: valueStart, valueEnd: valueEnd))
                i = skip(valueEnd)
                if i < b.count, b[i] == UInt8(ascii: ",") { i = skip(i + 1) }
            }
            guard i < b.count else { throw ConfigError("the config has an unclosed object") }
            return (list, i, i + 1)
        }
    }
}
