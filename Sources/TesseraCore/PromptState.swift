import Foundation

// The command prompt's editing: what Tab, the arrows and Return do to the
// line, the picked suggestion and history. Apart from AppKit, so it's tested.
public struct PromptState {
    public static let maxRows = 6
    // Verbs Tab leaves a space after, ready for the argument.
    static let takesArgument: Set<String> = ["switch", "apply", "move", "cycle", "find", "split", "save"]

    private let complete: (String) -> [String]
    public private(set) var text = ""
    public private(set) var suggestions: [String] = []
    public private(set) var selected: Int?
    public private(set) var history: [String] = []
    // Where ↑/↓ are in history; nil while editing.
    private var historyIndex: Int?

    public init(complete: @escaping (String) -> [String]) {
        self.complete = complete
        suggestions = complete("")
    }

    public mutating func reset() { edit("") }

    public mutating func edit(_ line: String) {
        text = line
        selected = nil
        historyIndex = nil
        suggestions = complete(line)
    }

    public mutating func tab() {
        let i = selected ?? 0
        guard suggestions.indices.contains(i) else { return }
        let pick = suggestions[i]
        edit(pick + (Self.takesArgument.contains(pick) ? " " : ""))
    }

    public mutating func down() {
        if let h = historyIndex {
            if h + 1 < history.count {
                recall(h + 1)
            } else {
                edit("")
            }
            return
        }
        guard !suggestions.isEmpty else { return }
        selected = min((selected ?? -1) + 1, min(suggestions.count, Self.maxRows) - 1)
    }

    public mutating func up() {
        if text.isEmpty || historyIndex != nil {
            guard !history.isEmpty else { return }
            recall(historyIndex.map { max($0 - 1, 0) } ?? history.count - 1)
        } else if let s = selected {
            selected = s > 0 ? s - 1 : nil
        }
    }

    // What Return runs: the picked suggestion if there is one, else the line.
    public mutating func submit() -> String? {
        if let s = selected, suggestions.indices.contains(s) { text = suggestions[s] }
        let line = text.trimmingCharacters(in: .whitespaces)
        guard !line.isEmpty else { return nil }
        if history.last != line { history.append(line) }
        if history.count > 30 { history.removeFirst() }
        historyIndex = nil
        selected = nil
        return line
    }

    private mutating func recall(_ i: Int) {
        historyIndex = i
        text = history[i]
        selected = nil
        suggestions = []
    }
}
