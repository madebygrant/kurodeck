import Foundation

// A list Kurodeck drops from the bar: rows to pick from, with what each says
// beside its name, and the keys that act on it.
public struct Menu: Sendable, Equatable {
    public var title: String
    public var items: [MenuItem]
    // Typing narrows it. For lists that grow with the user's stuff, not short fixed ones.
    public var filters: Bool
    // The item picked on opening; nil leaves Return doing nothing until an
    // arrow or a filter picks one.
    public var preselect: Int?
    // The first `actions` items act rather than choose, so a filter leaves them out.
    public var actions: Int
    public var keys: [MenuKey]

    public init(title: String, items: [MenuItem] = [], filters: Bool = false, preselect: Int? = 0, actions: Int = 0,
                keys: [MenuKey] = []) {
        self.title = title
        self.items = items
        self.filters = filters
        self.preselect = preselect
        self.actions = actions
        self.keys = keys
    }

    // The words a filter matches: a row's name, nothing for a rule or heading.
    public var names: [String] {
        items.map { if case let .row(r) = $0 { r.name } else { "" } }
    }
}

public enum MenuItem: Sendable, Equatable {
    case row(MenuRow)
    case rule
    case heading(String)
}

public struct MenuRow: Sendable, Equatable {
    public enum Marker: Sendable, Equatable {
        case none
        // Lit for the one in use: the current output, network or theme.
        case on
        case off
        // A track or list number.
        case number(String)
    }

    public enum Tone: Sendable, Equatable {
        case plain, current, danger
    }

    public var name: String
    // A second, dimmer line.
    public var sub: String?
    // Readings on the right.
    public var meta: String?
    // An SF Symbol, or one Kurodeck draws.
    public var glyph: String?
    public var marker: Marker
    public var tone: Tone
    // Picked only by holding, as it can't be undone.
    public var hold: Bool

    public init(_ name: String, sub: String? = nil, meta: String? = nil, glyph: String? = nil, marker: Marker = .none,
                tone: Tone = .plain, hold: Bool = false) {
        self.name = name
        self.sub = sub
        self.meta = meta
        self.glyph = glyph
        self.marker = marker
        self.tone = tone
        self.hold = hold
    }
}

// A key that acts on the open menu; `id` comes back in `menuKey`. Shown in the
// footer when it has a name, as `caps` or the keys it's pressed with.
public struct MenuKey: Sendable, Equatable {
    // One key on the keyboard, drawn as a cap of its own.
    public enum Cap: Sendable, Equatable {
        case shift, `return`, tab, left, right
        case char(Character)
    }

    public enum Trigger: Sendable, Equatable {
        // Return picks the row; a key for it only says so in the footer.
        case `return`
        case shiftReturn, tab, shiftTab, left, right
        // A letter, only in a menu that doesn't filter, where it would be typing.
        case char(Character)

        public var caps: [Cap] {
            switch self {
            case .return: [.return]
            case .shiftReturn: [.shift, .return]
            case .tab: [.tab]
            case .shiftTab: [.shift, .tab]
            case .left: [.left]
            case .right: [.right]
            case let .char(c): [.char(c)]
            }
        }
    }

    public let id: String
    public let on: Trigger
    public let name: String?
    // In place of the trigger's own, as for one entry that stands for ← and →.
    private let drawn: [Cap]?

    public init(_ id: String, on: Trigger, name: String?, caps: [Cap]? = nil) {
        self.id = id
        self.on = on
        self.name = name
        drawn = caps
    }

    public var caps: [Cap] { drawn ?? on.caps }
}

extension MenuItem {
    public static func row(_ name: String, meta: String? = nil, marker: MenuRow.Marker = .none) -> MenuItem {
        .row(MenuRow(name, meta: meta, marker: marker))
    }
}
