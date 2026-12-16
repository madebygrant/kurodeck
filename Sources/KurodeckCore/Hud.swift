import CoreGraphics
import Foundation

// An app entry's `tag` and `color`, on its switcher tab.
public struct HudTag: Sendable, Equatable {
    public let text: String?
    public let color: RGB?
    public init(_ text: String?, _ color: RGB?) {
        self.text = text
        self.color = color
    }
}

// A stretch of a text value in its own tone; `value` still holds the whole.
public struct HudPart: Sendable, Equatable {
    public let text: String
    public let tone: HudRow.Tone
    public init(_ text: String, _ tone: HudRow.Tone) {
        self.text = text
        self.tone = tone
    }
}

public struct HudRow: Sendable, Equatable {
    // SF Symbols has none of these, so the bar draws them itself; a config's
    // `icon` can name them too.
    public static let bluetoothIcon = "kurodeck.bluetooth"
    public static let airDropIcon = "kurodeck.airdrop"
    public static let slackIcon = "kurodeck.slack"
    // A gauge's ticks.
    public static let ticks = 12

    public enum Tone: String, Sendable, CaseIterable {
        case plain, bright, accent, alert, muted
    }
    // How the bar draws it; the corner panel shows every row as label and value.
    public enum Style: Sendable, Equatable {
        case text
        // Filled in its tone: the profile.
        case pill
        // Outlined in its tone: a state that's on (ICE armed, diving).
        case chip
        // Numbered names, `current` marked: the switcher's apps. `tags` is
        // empty, or one per name.
        case tabs([String], current: Int, tags: [HudTag?] = [])
        // A 0...1 level as segments, the value after it: an item with `meter`.
        case meter(Double)
        // A 0...1 level as twelve ticks under the value; ticks past `warn`
        // (0...1) are red.
        case gauge(Double, warn: Double? = nil)
        // The time with the date as a small label over it: `date` then `time`.
        case clock(date: String)
    }
    public let label: String
    public let value: String
    public let tone: Tone
    // An SF Symbol the bar shows in place of the label.
    public let icon: String?
    public let style: Style
    // The index of the `hud` item it came from, for clicks and scrolls to name;
    // nil if it has no click, scroll or popup.
    public let actionItem: Int?
    // The bar scrambles the value through other glyphs as it changes.
    public let flicker: Bool
    // Level bars after the icon, moving with what's playing.
    public let levels: Bool
    // The value in differently toned stretches, joined by " · ".
    public let parts: [HudPart]
    // How it draws at rest under `quiet`: its gauge's ticks, or a square lit
    // for on and dim for off, without words; nil speaks.
    public enum Rest: Sendable, Equatable {
        case ticks, square(lit: Bool)
    }
    public var rest: Rest?
    // The module it's framed in, on a bar.
    public var module: HudModule?
    public init(_ label: String, _ value: String, _ tone: Tone = .plain, icon: String? = nil, style: Style = .text,
                actionItem: Int? = nil, flicker: Bool = false, levels: Bool = false, parts: [HudPart] = [], rest: Rest? = nil) {
        self.label = label
        self.value = value
        self.tone = tone
        self.icon = icon
        self.style = style
        self.actionItem = actionItem
        self.flicker = flicker
        self.levels = levels
        self.parts = parts
        self.rest = rest
    }

    func resting(_ rest: Rest?) -> HudRow {
        HudRow(label, value, tone, icon: icon, style: style, actionItem: actionItem, flicker: flicker, levels: levels, parts: parts, rest: rest)
    }
}

// Where each of `query`'s words first appears in `name`, ignoring case, for
// lighting up what matched.
public func pickerHighlights(_ name: String, _ query: String) -> [NSRange] {
    let text = name as NSString
    return query.lowercased().split(separator: " ").compactMap { word in
        let r = text.range(of: String(word), options: .caseInsensitive)
        return r.location == NSNotFound ? nil : r
    }
}

// A picker's rows for typed `query`, as indices into `choices`: every word must
// appear, and names starting with the query come first. Order is kept otherwise.
public func pickerMatches(_ choices: [String], _ query: String) -> [Int] {
    let q = query.trimmingCharacters(in: .whitespaces).lowercased()
    let words = q.split(separator: " ")
    let hits = choices.indices.filter { i in
        words.allSatisfy { choices[i].lowercased().contains($0) }
    }
    let starts = hits.filter { choices[$0].lowercased().hasPrefix(q) }
    return starts + hits.filter { !choices[$0].lowercased().hasPrefix(q) }
}

public enum HudCorner: String, Sendable {
    case topLeft, topRight, bottomLeft, bottomRight
}

// A module's frame: green for news inside, red for an alert, else quiet.
public struct HudModule: Sendable, Equatable {
    public enum State: Sendable, Equatable { case quiet, news, alert }
    public let name: String
    public let id: Int
    public let fold: Bool
    public var state: State
}

public struct HudRows: Sendable, Equatable {
    // The bar's mark takes clicks as this item.
    public static let markItem = -1

    public var left: [HudRow] = []
    public var middle: [HudRow] = []
    // With "span": the right end's first `time` (with its date, if stacked),
    // which moves to the right end of the focused screen's bar; at home on
    // the last bar it keeps its place, `clockAt` among the right items.
    public var clock: [HudRow] = []
    public var clockOnLast = false
    public var clockAt = 0
    // The screen holding the focused window, by index; and whether the others dim.
    public var focus: Int?
    public var dim = false

    // The bar `index` of `count` that shows the clock.
    public func clockScreen(of count: Int) -> Int {
        if let focus, focus < count { return focus }
        return clockOnLast ? count - 1 : 0
    }
    public var right: [HudRow] = []

    public init(left: [HudRow] = [], middle: [HudRow] = [], right: [HudRow] = []) {
        self.left = left
        self.middle = middle
        self.right = right
    }
}

// The three ends by number, 0 left to 2 right, for building them in one pass.
extension HudRows {
    fileprivate func count(_ side: Int) -> Int { [left, middle, right][side].count }

    fileprivate mutating func append(_ row: HudRow, _ side: Int) {
        switch side {
        case 0: left.append(row)
        case 1: middle.append(row)
        default: right.append(row)
        }
    }

    fileprivate mutating func removeLast(_ side: Int) {
        switch side {
        case 0: left.removeLast()
        case 1: middle.removeLast()
        default: right.removeLast()
        }
    }
}

public enum HudPlacement: Sendable, Equatable {
    // `split`: `screens` run left to right, the first bar taking the left items
    // and the last the right ones.
    case bar(top: Bool, reserve: Bool, split: Bool = false)
    case corner(HudCorner)

    // What bar `index` of `count` shows; only a split bar differs from bar to bar.
    // `middle` is the leftmost screen's when there's another; on one screen it's
    // left off, as that bar already has both ends.
    public func bar(_ index: Int, of count: Int, left: [HudRow], middle: [HudRow] = [], right: [HudRow], clock: [HudRow] = [],
                    clockOn: Int = 0, clockAt: Int = 0) -> (left: [HudRow], right: [HudRow], mark: Bool) {
        guard case .bar(_, _, true) = self else { return (left, middle + right, true) }
        let first = index == 0, last = index == count - 1
        var r = last ? right : []
        if index == clockOn {
            if last { r.insert(contentsOf: clock, at: min(clockAt, r.count)) } else { r += clock }
        }
        return (first ? left : [], (first && !last ? middle : []) + r, first)
    }
}

// A bar (or corner panel) of `hud.items` and `hud.right`, redrawn only when
// something on it changes.
@MainActor
final class Hud {
    private unowned let engine: Engine
    private let block: HudBlock
    private let items: [HudItem]
    // The first this many of `items` go at the bar's left end, the next
    // `middleCount` at the first screen's right end.
    private let leftCount: Int
    private let middleCount: Int
    private(set) var visible = false
    private var tick: Cancellable?
    private var drawn: (rows: HudRows, screens: [CGRect])?
    // Keyed by item index.
    private var shellOutput: [Int: String] = [:]
    private var shellRan: [Int: Double] = [:]
    private var shellBusy: Set<Int> = []
    private var badges: [String: String] = [:]
    private var badgesRan: [Int: Double] = [:]
    static let defaultBadgeEvery = 5.0
    // When a `hideWhen` item last came onto the bar, by item index.
    private var shownSince: [Int: Double] = [:]
    private var formatters: [String: DateFormatter] = [:]

    static let defaultEvery = 10.0
    // An item is redrawn every second, so it mustn't wait long; a click's
    // command or a popup can.
    static let itemTimeout = 5.0
    static let actionTimeout = 15.0

    init(engine: Engine, block: HudBlock) {
        self.engine = engine
        self.block = block
        let left = block.items ?? HudBlock.defaultItems
        // The defaults on the right only come with the defaults on the left.
        let right = block.right ?? (block.items == nil ? HudBlock.defaultRight : [])
        let middle = block.middle ?? []
        items = left + middle + right
        leftCount = left.count
        middleCount = middle.count
    }

    func toggle() { visible ? hide() : show() }

    func show() {
        visible = true
        engine.platform.followMenuBar(block.followMenuBar != false)
        refresh()
    }

    func hide() {
        // A click waiting to be written still counts.
        writeAirDrop()
        setScanning(false)
        tick?.cancel()
        tick = nil
        drawn = nil
        newsSince = [:]
        if shownEdges.any { engine.platform.showEdges(Edges()) }
        shownEdges = Edges()
        shownSince = [:]
        guard visible else { return }
        visible = false
        engine.platform.hideHud()
    }

    func refresh() {
        guard visible else { return }
        runDueShells()
        readDueBadges()
        let rows = self.rows()
        let screens = self.screens
        if drawn.map({ $0.rows != rows || $0.screens != screens }) ?? true {
            drawn = (rows, screens)
            engine.platform.showHud(rows, at: block.placement, screens: screens)
        }
        // Again on a screen change too, so a new or resized screen gets its light.
        let edges = self.edges(), displays = engine.platform.screens.map(\.frame)
        if edges != shownEdges || edges.any && displays != edgeScreens {
            shownEdges = edges
            edgeScreens = displays
            engine.platform.showEdges(edges)
        }
        setScanning(motion && engine.liveAgents(doneFor: engine.agentsDoneFor).contains { $0.state == .running })
        // An open agenda keeps up as events end and the calendar changes.
        for (i, item) in items.enumerated() where showsAgenda(item) {
            engine.platform.updateHudPopup(item: i, lines: agenda())
        }
        tick?.cancel()
        tick = engine.scheduler.after(1) { [weak self] in self?.refresh() }
    }

    // The whole frame, not the usable area: a reserving bar takes itself out of
    // that, and placing by it would walk the bar inward on every redraw.
    private var screens: [CGRect] {
        let list = engine.platform.screens
        if block.screen == HudBlock.allScreens { return list.map(\.frame) }
        // Stacked screens share a left edge; the higher one comes first.
        if block.screen == HudBlock.spanScreens {
            return list.map(\.frame).sorted { ($0.minX, $0.minY) < ($1.minX, $1.minY) }
        }
        let spec = block.screen.flatMap { engine.config.screens[$0] }
        return [(spec.flatMap { s in list.first { $0.name.contains(s) } } ?? list.first)?.frame ?? .zero]
    }

    // A module is red if anything in it is, else green if mail or agents speak in it.
    private static func light(_ rows: inout HudRows, news: Set<Int>) {
        var state: [Int: HudModule.State] = Dictionary(uniqueKeysWithValues: news.map { ($0, .news) })
        for row in rows.left + rows.middle + rows.right + rows.clock {
            guard let id = row.module?.id else { continue }
            let mine: HudModule.State = row.tone == .alert ? .alert : .quiet
            let was = state[id] ?? .quiet
            state[id] = was == .alert || mine == .alert ? .alert : was == .news || mine == .news ? .news : .quiet
        }
        func lit(_ list: inout [HudRow]) {
            for i in list.indices { if let id = list[i].module?.id { list[i].module?.state = state[id] ?? .quiet } }
        }
        lit(&rows.left)
        lit(&rows.middle)
        lit(&rows.right)
        lit(&rows.clock)
    }

    private var shownEdges = Edges()
    private var edgeScreens: [CGRect] = []

    // Each light is on unless `edges` turns it off.
    private func edges() -> Edges {
        let set = block.edges, p = engine.platform
        var out = Edges()
        out.onAir = set?.onAir != false && p.micInUse && p.micMuted != true
        // Only with a meeting on the bar, whose calendar access is already asked for.
        if set?.meeting != false, items.contains(where: { $0.item == "meeting" }), case let .ready(list) = p.meetings() {
            let now = p.wallClock
            out.meeting = list.contains { !$0.allDay && now >= $0.start - 60 && now < $0.start + 120 }
        }
        if set?.battery != false, let b = p.battery, !b.pluggedIn,
           b.percent <= items.first(where: { $0.item == "battery" })?.alertBelow ?? Self.lowBattery {
            out.battery = Double(b.percent) / 100
        }
        return out
    }

    // The last screen found to hold the focused window, kept while the front
    // app has none (the desktop clicked), until the screens change.
    private var lastFocus: (screen: Int, screens: [CGRect])?

    private func focusedScreen() -> Int? {
        let list = screens
        guard list.count > 1 else { return nil }
        if let found = windowScreen(list) {
            lastFocus = (found, list)
            return found
        }
        return lastFocus.flatMap { $0.screens == list ? $0.screen : nil }
    }

    // The span's screen with the focused window's middle, else most of it.
    private func windowScreen(_ list: [CGRect]) -> Int? {
        guard let frame = engine.platform.frontmostWindowSummary()?.frame else { return nil }
        let mid = CGPoint(x: frame.midX, y: frame.midY)
        if let i = list.firstIndex(where: { $0.contains(mid) }) { return i }
        func area(_ r: CGRect) -> CGFloat { let x = r.intersection(frame); return x.isNull ? 0 : x.width * x.height }
        guard let best = list.indices.max(by: { area(list[$0]) < area(list[$1]) }), area(list[best]) > 0 else { return nil }
        return best
    }

    // Split at the bar's ends. A state that's off (ICE, dive) drops out, as a
    // status bar shows only what's happening.
    func rows() -> HudRows {
        var rows = HudRows()
        var lastDate: ((side: Int, count: Int), HudRow, HudGroup?)?
        var news: Set<Int> = []
        for (i, item) in items.enumerated() {
            guard let row = self.row(i, item) else {
                // Gone for its own reason, so its hold starts over when it's back,
                // and it's news again.
                shownSince[i] = nil
                newsSince[i] = nil
                continue
            }
            if hidden(i, item, row.value) {
                newsSince[i] = nil
                continue
            }
            var tone = item.tone.flatMap(HudRow.Tone.init) ?? row.tone
            let acts = item.click != nil || item.scroll != nil || item.popup != nil || Self.clickable.contains(item.item ?? "")
            var style = row.style
            if item.meter == true, case .text = style, let level = Self.meterLevel(row.value) { style = .gauge(level) }
            // Built-ins with a level are gauges already, so the line applies to them too.
            if case let .gauge(level, _) = style, let above = item.alertAbove {
                let warn = Double(above) / 100
                style = .gauge(level, warn: warn)
                if level > warn, item.tone == nil { tone = .alert }
            }
            // A `tone` set in the config colours the whole value.
            var out = HudRow(item.label ?? row.label, row.value, tone, icon: item.icon ?? row.icon, style: style,
                             actionItem: acts ? i : nil, flicker: Self.flickers.contains(item.item ?? ""), levels: row.levels,
                             parts: item.tone == nil ? row.parts : [])
            // `date` straight before `time` on a bar: one clock, the date over the time.
            let side = i < leftCount ? 0 : i < leftCount + middleCount ? 1 : 2
            // A time with its own click or tone keeps them, so stays apart.
            if item.item == "time", out.actionItem == nil, item.tone == nil, case .bar = block.placement,
               let (at, prior, priorGroup) = lastDate, at.side == side, at.count == rows.count(side), priorGroup == item.group,
               case .text = prior.style {
                rows.removeLast(side)
                out = HudRow(out.label, out.value, out.tone, style: .clock(date: prior.value), actionItem: prior.actionItem)
            }
            lastDate = item.item == "date" ? ((side, rows.count(side) + 1), out, item.group) : nil
            if case .bar = block.placement {
                out = out.resting(rest(i, item, out, ownTone: row.tone))
                out.module = item.group.map { HudModule(name: $0.name, id: $0.id, fold: $0.fold, state: .quiet) }
                // Mail and finished agents are news while they speak, whatever their tone.
                if let id = item.group?.id, out.rest == nil, ["badge", "agents"].contains(item.item ?? "") { news.insert(id) }
            }
            if item.item == "time", side == 2, rows.clock.isEmpty, case .bar(_, _, true) = block.placement {
                rows.clock = [out]
                rows.clockOnLast = true
                rows.clockAt = rows.right.count
                continue
            }
            rows.append(out, side)
        }
        // A clock in a module with other items stays with them.
        if let id = rows.clock.first?.module?.id, rows.right.contains(where: { $0.module?.id == id }) {
            rows.right.insert(contentsOf: rows.clock, at: min(rows.clockAt, rows.right.count))
            rows.clock = []
        }
        if case .bar(_, _, true) = block.placement {
            rows.focus = focusedScreen()
            rows.dim = block.dimUnfocused != false
        }
        if case .bar = block.placement { Self.light(&rows, news: news) }
        return rows
    }

    // News speaks this long after it changes, then rests lit until it changes again.
    static let newsFor = 60.0
    // When a news item's value last changed, by item index.
    private var newsSince: [Int: (value: String, at: Double)] = [:]
    // When a `quietWhen` item last started speaking, by item index.
    private var speakingSince: [Int: Double] = [:]

    // Nil speaks. `quietWhen` rests an item whatever `quiet` says; `quiet`
    // rests built-ins at their normal reading, judged by their own tone, not
    // one the config sets.
    private func rest(_ i: Int, _ item: HudItem, _ row: HudRow, ownTone: HudRow.Tone) -> HudRow.Rest? {
        let shape: HudRow.Rest
        if case .gauge = row.style { shape = .ticks } else { shape = .square(lit: true) }
        if let rule = item.quietWhen { return quiet(i, Self.hides(row.value, when: rule)) ? shape : nil }
        guard block.quiet == true, item.click == nil, item.popup == nil else { return nil }
        let calm = ownTone == .plain || ownTone == .muted
        switch item.item ?? "" {
        case "volume", "battery", "wifi": return calm && shape == .ticks ? .ticks : nil
        case "mic": return row.value == "ON" ? .square(lit: true) : row.value == "NONE" ? .square(lit: false) : nil
        case "airdrop": return row.value == "CONTACTS" ? .square(lit: true) : row.value == "OFF" ? .square(lit: false) : nil
        case "awake": return row.value == "OFF" ? .square(lit: false) : nil
        case "music":
            guard let m = engine.music, !m.playing else { return nil }
            return .square(lit: m.title != nil)
        case "meeting":
            // Muted is a meeting later on, or no access, which should say so.
            return ownTone == .muted && engine.platform.meetings() != .denied ? .square(lit: true) : nil
        case "badge", "agents":
            // Waiting or running agents always speak; done ones are news.
            if item.item == "agents" && !calm {
                newsSince[i] = nil
                return nil
            }
            let now = engine.scheduler.now
            if newsSince[i]?.value != row.value { newsSince[i] = (row.value, now) }
            return now - (newsSince[i]?.at ?? now) >= Self.newsFor ? .square(lit: true) : nil
        default:
            // Shell meters rest below their line.
            return item.meter == true && calm && shape == .ticks ? .ticks : nil
        }
    }

    // Once speaking, a `quietWhen` item speaks `hideHold` seconds, so a value
    // at its line doesn't make the items beside it jump every refresh.
    private func quiet(_ i: Int, _ matches: Bool) -> Bool {
        let now = engine.scheduler.now
        if matches {
            if let since = speakingSince[i], now - since < Self.hideHold { return false }
            speakingSince[i] = nil
            return true
        }
        if speakingSince[i] == nil { speakingSince[i] = now }
        return false
    }

    // Only a bar has an edge to move along.
    private var motion: Bool {
        guard block.agentMotion != false, case .bar = block.placement else { return false }
        return true
    }
    private var scanning = false

    private func setScanning(_ on: Bool) {
        guard on != scanning else { return }
        scanning = on
        engine.platform.agentScan(on)
    }

    func agentStartedWaiting() {
        if visible && motion { engine.platform.agentPulse() }
    }

    // Once on the bar, an item stays `hideHold` seconds, so a value hovering
    // at the threshold doesn't make the items beside it jump every refresh.
    static let hideHold = 10.0

    private func hidden(_ i: Int, _ item: HudItem, _ value: String) -> Bool {
        guard let rule = item.hideWhen else { return false }
        let now = engine.scheduler.now
        // A shell that hasn't answered yet would only show its placeholder.
        if item.shell != nil && shellOutput[i] == nil || Self.hides(value, when: rule) {
            if let since = shownSince[i], now - since < Self.hideHold { return false }
            shownSince[i] = nil
            return true
        }
        if shownSince[i] == nil { shownSince[i] = now }
        return false
    }

    // `rule` is "< 80", "<= 80", "> 0", ">= 0", or a value matched whole: "0"
    // matches 0 and 0%, "off" matches OFF.
    nonisolated static func hides(_ value: String, when rule: String) -> Bool {
        let r = rule.trimmingCharacters(in: .whitespaces)
        if let (op, limit) = hideComparison(r) {
            guard let n = number(value) else { return false }
            switch op {
            case "<": return n < limit
            case "<=": return n <= limit
            case ">": return n > limit
            default: return n >= limit
            }
        }
        if let a = number(r), let b = number(value) { return a == b }
        return value.trimmingCharacters(in: .whitespaces).caseInsensitiveCompare(r) == .orderedSame
    }

    // nil when `rule` doesn't start with an operator; the limit is nil-checked
    // by validation, so a bad one here never hides.
    nonisolated static func hideComparison(_ rule: String) -> (String, Double)? {
        guard let op = ["<=", ">=", "<", ">"].first(where: rule.hasPrefix) else { return nil }
        return (op, number(String(rule.dropFirst(op.count))) ?? .nan)
    }

    // "18%" or " 18" as 18.
    nonisolated static func number(_ s: String) -> Double? {
        let n = s.trimmingCharacters(in: .whitespaces)
        return Double(n.hasSuffix("%") ? String(n.dropLast()) : n).flatMap { $0.isFinite ? $0 : nil }
    }

    // A leading `!` marks the value as an alert, so a command can flag MUTED or OFF.
    private static func flagged(_ label: String, _ text: String) -> HudRow {
        let first = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        let out = String(first.trimmingCharacters(in: .whitespaces).prefix(60))
        return out.hasPrefix("!") ? HudRow(label, String(out.dropFirst()), .alert) : HudRow(label, out)
    }

    private func row(_ i: Int, _ item: HudItem) -> HudRow? {
        if let text = item.text { return HudRow("", text) }
        if item.shell != nil { return Self.flagged("SH", shellOutput[i] ?? "…") }
        if let name = item.push {
            guard let value = engine.pushed[name] else { return nil }
            return Self.flagged(name.uppercased(), value)
        }
        let sw = engine.switcher!
        switch item.item ?? "" {
        case "profile":
            return HudRow("PROFILE", (engine.profile ?? "none").uppercased(), .accent, style: .pill)
        case "app":
            let current = sw.index
            let apps = sw.block?.apps ?? []
            let name = current < apps.count ? prettyName(apps[current]).uppercased() : "—"
            return HudRow("APP", sw.maximized ? name + " [MAX]" : name, icon: "macwindow")
        case "apps":
            let names = (sw.block?.apps ?? []).map { prettyName($0).uppercased() }
            let text = names.enumerated().map { $0 == sw.index ? "[\($1)]" : $1 }.joined(separator: " ")
            let tags = (sw.block?.apps ?? []).map { ref in
                engine.config.apps[ref].flatMap { e in
                    e.tag == nil && e.color == nil ? nil : HudTag(e.tag?.uppercased(), e.color.flatMap { RGB(hex: $0) })
                }
            }
            return HudRow("APPS", names.isEmpty ? "—" : text,
                          style: .tabs(names, current: sw.index, tags: tags.contains { $0 != nil } ? tags : []))
        case "ice":
            guard let ice = engine.ice, ice.on else { return nil }
            return HudRow("ICE", "ARMED · \(ice.count)", .alert, icon: "snowflake", style: .chip)
        case "dive":
            guard engine.diving else { return nil }
            return HudRow("DIVE", "DIVING", .accent, icon: "scope", style: .chip)
        case "volume":
            guard let v = engine.platform.volume else { return HudRow("VOL", "—", .muted, icon: "speaker.slash") }
            if v.muted { return HudRow("VOL", "MUTED", .alert, icon: "speaker.slash.fill", style: .gauge(0)) }
            let icon = engine.platform.headphones.map(Self.headphonesIcon)
                ?? (v.level == 0 ? "speaker.fill" : v.level < 0.34 ? "speaker.wave.1.fill"
                    : v.level < 0.67 ? "speaker.wave.2.fill" : "speaker.wave.3.fill")
            return HudRow("VOL", "\(Int((v.level * 100).rounded()))%", icon: icon, style: .gauge(v.level))
        case "time":
            return HudRow("TIME", format(item.format ?? "HH:mm:ss"), .bright, icon: "clock")
        case "date":
            return HudRow("DATE", format(item.format ?? "EEE dd MMM").uppercased(), icon: "calendar")
        case "uptime":
            return HudRow("UPTIME", Self.duration(engine.platform.systemUptime), icon: "timer")
        case "meeting":
            return meetingRow(item)
        case "launcher":
            return HudRow("LAUNCH", "", icon: "square.grid.2x2")
        case "mic":
            guard let muted = engine.platform.micMuted else { return HudRow("MIC", "NONE", .muted, icon: "mic.slash") }
            return muted ? HudRow("MIC", "MUTED", .alert, icon: "mic.slash.fill") : HudRow("MIC", "ON", icon: "mic.fill")
        case "badge":
            guard let app = item.app, let badge = badges[app], !badge.isEmpty else { return nil }
            return HudRow(app.uppercased(), badge, .accent, icon: "app.badge")
        case "agents":
            let list = engine.liveAgents(doneFor: item.doneFor ?? Engine.defaultDoneFor)
            let count = { (s: AgentState) in list.filter { $0.state == s }.count }
            let parts = [(AgentState.waiting, HudRow.Tone.alert), (.running, .accent), (.done, .plain)].compactMap { state, tone in
                count(state) > 0 ? HudPart("\(count(state)) \(state.rawValue.uppercased())", tone) : nil
            }
            guard let first = parts.first else { return nil }
            return HudRow("AGENTS", parts.map(\.text).joined(separator: " · "), first.tone, icon: "sparkles", parts: parts)
        case "battery":
            // A Mac without one has nothing to show.
            guard let b = engine.platform.battery else { return nil }
            return HudRow("BAT", "\(b.percent)%", b.pluggedIn || b.percent > item.alertBelow ?? Self.lowBattery ? .plain : .alert,
                          icon: Self.batteryIcon(b), style: .gauge(Double(b.percent) / 100))
        case "awake":
            guard let since = engine.platform.awakeSince else { return HudRow("AWAKE", "OFF", .muted, icon: "cup.and.saucer") }
            return HudRow("AWAKE", Self.duration(engine.platform.wallClock.timeIntervalSince(since)), .accent, icon: "cup.and.saucer.fill")
        case "wifi":
            guard let state = engine.platform.wifi else { return HudRow("WIFI", "NONE", .muted, icon: "wifi.slash") }
            if let note = wifiNote { return HudRow("WIFI", note.rawValue, note == .failed ? .alert : .accent, icon: "wifi") }
            switch state {
            case .off: return HudRow("WIFI", "OFF", .alert, icon: "wifi.slash")
            case .disconnected: return HudRow("WIFI", "NONE", .muted, icon: "wifi.exclamationmark")
            case .connected: return HudRow("WIFI", "", icon: "wifi", style: engine.platform.wifiSignal.map { .gauge($0) } ?? .text)
            }
        case "bluetooth":
            let icon = HudRow.bluetoothIcon
            if engine.platform.bluetoothDenied { return HudRow("BT", "NO ACCESS", .alert, icon: icon) }
            if bluetoothConnects > 0 { return HudRow("BT", "CONNECTING", .accent, icon: icon) }
            if bluetoothFailed != nil { return HudRow("BT", "FAILED", .alert, icon: icon) }
            guard let devices = engine.platform.bluetoothDevices else { return HudRow("BT", "OFF", .muted, icon: icon) }
            // A count, as names crowd the bar; the click's list has them.
            let on = devices.filter(\.connected).count
            return HudRow("BT", "\(on)", on == 0 ? .muted : .plain, icon: icon)
        case "airdrop":
            let icon = HudRow.airDropIcon
            switch airDropPending ?? engine.platform.airDropMode {
            case .everyone: return HudRow("AIRDROP", "EVERYONE", .accent, icon: icon)
            case .contacts: return HudRow("AIRDROP", "CONTACTS", icon: icon)
            case .off: return HudRow("AIRDROP", "OFF", .muted, icon: icon)
            case let .other(s): return HudRow("AIRDROP", s.uppercased(), .muted, icon: icon)
            }
        case "music":
            let m = engine.music!
            guard let title = m.title else {
                let value = m.folder == nil ? "PICK A FOLDER" : m.loading ? "LOADING" : "NO AUDIO"
                return HudRow("MUSIC", value, .muted, icon: "music.note")
            }
            let short = title.count > 32 ? title.prefix(31) + "…" : title
            let icon = !m.playing ? "pause.fill" : m.shuffle ? "shuffle" : "music.note"
            return HudRow("MUSIC", short.uppercased(), m.playing ? .plain : .muted, icon: icon, levels: m.playing)
        default:
            return nil
        }
    }

    private func format(_ pattern: String, _ date: Date? = nil) -> String {
        let f = formatters[pattern] ?? {
            let f = DateFormatter()
            f.dateFormat = pattern
            return f
        }()
        formatters[pattern] = f
        return f.string(from: date ?? engine.platform.wallClock)
    }

    // The meeting on now, or the next one once it's `alertBefore` minutes
    // off. Gone when there's nothing left today.
    static let defaultAlertBefore = 5.0

    private func meetingRow(_ item: HudItem) -> HudRow? {
        if engine.platform.meetings() == .denied {
            return HudRow("MTG", "NO CALENDAR ACCESS", .muted, icon: "calendar.badge.exclamationmark")
        }
        let soon = item.alertBefore ?? Self.defaultAlertBefore
        guard let m = shownMeeting(soon: soon) else { return nil }
        let now = engine.platform.wallClock
        let title = (m.title.count > 28 ? m.title.prefix(27) + "…" : m.title).uppercased()
        let icon = m.link != nil ? "video.fill" : "calendar"
        if m.start <= now {
            let left = Int((m.end.timeIntervalSince(now) / 60).rounded(.up))
            return HudRow("MTG", "\(title) · \(left)M LEFT", .accent, icon: icon)
        }
        let mins = Int((m.start.timeIntervalSince(now) / 60).rounded(.up))
        if Double(mins) <= soon { return HudRow("MTG", "\(title) IN \(mins)M", .alert, icon: icon) }
        if mins < 60 { return HudRow("MTG", "\(title) IN \(mins)M", icon: icon) }
        return HudRow("MTG", "\(title) \(format(item.format ?? "HH:mm", m.start))", .muted, icon: icon)
    }

    private func shownMeeting(soon: Double) -> Meeting? {
        guard case let .ready(list) = engine.platform.meetings() else { return nil }
        let now = engine.platform.wallClock
        // The bar is for today's timed events; the agenda has the rest.
        let midnight = Calendar.current.startOfDay(for: now).addingTimeInterval(86400)
        let today = list.filter { !$0.allDay && $0.start < midnight }
        let next = today.first { $0.start > now }
        if let next, next.start.timeIntervalSince(now) <= soon * 60 { return next }
        return today.first { $0.start <= now && $0.end > now } ?? next
    }

    private func showsAgenda(_ item: HudItem) -> Bool { isBuiltIn("date", item) }

    // What a click on the date shows: what's left of today, then tomorrow.
    func agenda() -> [String] {
        let list: [Meeting]
        switch engine.platform.meetings() {
        case .waiting: return ["…"]
        case .denied: return ["No calendar access", "Allow Kurodeck in System Settings > Privacy & Security > Calendars"]
        case let .ready(l): list = l
        }
        let now = engine.platform.wallClock
        let today = Calendar.current.startOfDay(for: now)
        var lines: [String] = []
        for (day, name) in [(today, "TODAY"), (today.addingTimeInterval(86400), "TOMORROW")] {
            let end = day.addingTimeInterval(86400)
            let events = list.filter { $0.start < end && $0.end > max(day, now) }
            lines.append("# \(name) · \(format("EEE dd MMM", day).uppercased())")
            if events.isEmpty { lines.append("Nothing on") }
            for e in events {
                let when = e.allDay ? "ALL DAY" : e.start <= now ? "NOW" : format("HH:mm", e.start)
                lines.append("\(when): \(e.title)")
            }
        }
        return lines
    }

    static func duration(_ seconds: Double) -> String {
        let s = Int(seconds)
        let (d, h, m) = (s / 86400, s % 86400 / 3600, s % 3600 / 60)
        return d > 0 ? String(format: "%dd %02dh %02dm", d, h, m) : String(format: "%02dh %02dm", h, m)
    }

    // A slow command never stacks up: the next run waits for the last.
    // Connects asked for here and not yet ended; one that fails shows FAILED
    // for `bluetoothFailedFor` seconds.
    private var bluetoothConnects = 0
    private var bluetoothFailed: Cancellable?
    static let bluetoothFailedFor = 3.0

    // Scanning or joining while the platform works; failed clears itself.
    enum WiFiNote: String { case scanning = "SCANNING", joining = "JOINING", failed = "FAILED" }
    private(set) var wifiNote: WiFiNote?
    private var wifiNoteClear: Cancellable?
    static let wifiFailedFor = 3.0

    func wifiNote(_ note: WiFiNote?, for seconds: Double? = nil) {
        wifiNoteClear?.cancel()
        wifiNoteClear = nil
        wifiNote = note
        if let seconds, note != nil {
            wifiNoteClear = engine.scheduler.after(seconds) { [weak self] in self?.wifiNote(nil) }
        }
        refresh()
    }

    func bluetoothConnecting() {
        bluetoothConnects += 1
        bluetoothFailed?.cancel()
        bluetoothFailed = nil
    }

    func bluetoothConnectEnded(ok: Bool) {
        bluetoothConnects = max(0, bluetoothConnects - 1)
        if !ok {
            bluetoothFailed?.cancel()
            bluetoothFailed = engine.scheduler.after(Self.bluetoothFailedFor) { [weak self] in
                self?.bluetoothFailed = nil
                self?.refresh()
            }
        }
        refresh()
    }

    // Per scroll step; small, since a trackpad sends many.
    static let volumeStep = 0.02

    func clicked(_ i: Int) {
        guard items.indices.contains(i) else { return }
        let item = items[i]
        // Volume is native, so it changes as fast as you scroll; a `click` or
        // `scroll` in the config still wins.
        if isBuiltIn("volume", item), let v = engine.platform.volume {
            engine.platform.setMuted(!v.muted)
            refresh()
        }
        if showsAgenda(item) {
            engine.platform.toggleHudPopup(item: i, title: "AGENDA", lines: agenda())
        }
        // A meeting joins its call, or opens Calendar without one.
        if isBuiltIn("meeting", item) {
            if let link = shownMeeting(soon: item.alertBefore ?? Self.defaultAlertBefore)?.link { engine.platform.open(url: link) } else { engine.platform.open("Calendar") }
        }
        if isBuiltIn("launcher", item) { engine.toggleLauncher(under: i) }
        if isBuiltIn("badge", item), let app = item.app { engine.platform.open(app) }
        if isBuiltIn("agents", item) { engine.toggleAgents(under: i, doneFor: item.doneFor ?? Engine.defaultDoneFor, app: item.app) }
        if isBuiltIn("music", item) { engine.music.toggle(under: i) }
        if isBuiltIn("bluetooth", item) { engine.toggleBluetooth(under: i) }
        if isBuiltIn("mic", item) { engine.toggleMic() }
        if isBuiltIn("wifi", item) { engine.toggleWiFi(under: i) }
        if isBuiltIn("awake", item) {
            engine.platform.setAwake(engine.platform.awakeSince == nil)
            refresh()
        }
        // Everyone and back to Contacts Only; from Off it goes straight to Everyone.
        if isBuiltIn("airdrop", item) {
            airDropPending = (airDropPending ?? engine.platform.airDropMode) == .everyone ? .contacts : .everyone
            airDropWrite?.cancel()
            airDropWrite = engine.scheduler.after(Self.airDropDelay) { [weak self] in self?.writeAirDrop() }
            refresh()
        }
        if let popup = item.popup {
            engine.platform.toggleHudPopup(item: i, title: (item.label ?? item.item ?? "").uppercased(), command: popup,
                                           timeout: Self.actionTimeout)
        }
        if let click = item.click { act(i, click) }
    }

    // Each write restarts sharingd, dropping AirDrop and Handoff for a moment, so
    // clicks in quick succession are written once, as where they ended up.
    private var airDropPending: AirDropMode?
    private var airDropWrite: Cancellable?
    static let airDropDelay = 0.5

    private func writeAirDrop() {
        airDropWrite?.cancel()
        airDropWrite = nil
        guard let mode = airDropPending else { return }
        airDropPending = nil
        if mode != engine.platform.airDropMode { engine.platform.setAirDropMode(mode) }
        refresh()
    }

    // One of these with its own `click` or `popup` does that instead.
    // Values that change seldom enough for a scramble to read as news, not noise.
    static let flickers: Set<String> = ["music", "airdrop", "meeting"]

    // "18%" or "18" as 0.18; nil for anything else, which then shows as text.
    // Red at this and under, off the adapter, unless `alertBelow` says.
    static let lowBattery = 20

    // The step at or under the charge, so the icon never shows more than
    // there is; full from 95%, which rounding down would never reach. A bolt
    // while charging, a plug while held on the adapter.
    static func batteryIcon(_ b: Battery) -> String {
        if b.charging { return "battery.100percent.bolt" }
        if b.pluggedIn { return "powerplug" }
        let step = b.percent >= 95 ? 100 : max(b.percent, 0) / 25 * 25
        return "battery.\(step)percent"
    }

    static func headphonesIcon(_ h: Headphones) -> String {
        switch h {
        case .airPods: "airpods"
        case .airPodsPro: "airpods.pro"
        case .airPodsMax: "airpods.max"
        case .other: "headphones"
        }
    }

    static func meterLevel(_ value: String) -> Double? {
        number(value).map { min(max($0, 0), 100) / 100 }
    }

    // Built-ins the bar sends clicks or scrolls for; `clicked` handles only these.
    static let clickable: Set<String> = ["volume", "apps", "meeting", "date", "launcher", "music", "airdrop", "bluetooth", "mic", "awake", "wifi", "badge", "agents"]

    private func isBuiltIn(_ name: String, _ item: HudItem) -> Bool {
        assert(Self.clickable.contains(name), "\(name) takes clicks but isn't in Hud.clickable")
        return item.item == name && item.click == nil && item.popup == nil
    }

    // That built-in's index while the bar shows it; a corner panel's items don't take clicks.
    func barItem(_ name: String) -> Int? {
        guard visible, case .bar = block.placement else { return nil }
        return items.firstIndex { isBuiltIn(name, $0) }
    }

    func rightClicked(_ i: Int) {
        guard items.indices.contains(i) else { return }
        if isBuiltIn("music", items[i]) { engine.music.browse(under: i) }
        if isBuiltIn("volume", items[i]) { engine.toggleOutputs(under: i) }
    }

    // A trackpad sends a burst of steps per swipe; one track per swipe.
    private var lastTrackStep = -Double.infinity
    static let trackStepGap = 0.4

    // A tab on `apps` switches to that app.
    func tabClicked(_ i: Int, tab: Int) {
        guard items.indices.contains(i), items[i].item == "apps" else { return }
        engine.switcher.press(tab)
    }

    func scrolled(_ i: Int, _ delta: Int) {
        guard items.indices.contains(i) else { return }
        // Down for the next app, as a list reads.
        if items[i].item == "apps", items[i].scroll == nil { return engine.cycle(-delta) }
        if items[i].item == "music", items[i].scroll == nil {
            let now = engine.scheduler.now
            guard now - lastTrackStep >= Self.trackStepGap else { return }
            lastTrackStep = now
            // Down for the next track, as a list reads.
            return delta > 0 ? engine.music.previous() : engine.music.step(1)
        }
        if items[i].item == "volume", items[i].scroll == nil, let v = engine.platform.volume {
            // Unmuted first: a device without a mute unmutes by restoring its level.
            if v.muted { engine.platform.setMuted(false) }
            engine.platform.setVolume(min(1, max(0, v.level + Double(delta) * Self.volumeStep)))
            return refresh()
        }
        guard let scroll = items[i].scroll, !acting.contains(i) else { return }
        act(i, "export DELTA=\(delta); " + scroll)
    }

    // One at a time per item: a trackpad's burst of scroll steps would
    // otherwise queue up behind a slow command.
    private var acting: Set<Int> = []

    // Then the item's own value runs again, so a mute shows straight away.
    private func act(_ i: Int, _ command: String) {
        acting.insert(i)
        engine.platform.runShell(command, timeout: Self.actionTimeout) { [weak self] _ in
            guard let self else { return }
            self.acting.remove(i)
            self.shellRan[i] = nil
            self.refresh()
        }
    }

    // One walk of the Dock covers every badge item that's due.
    private func readDueBadges() {
        let now = engine.scheduler.now
        let due = items.indices.filter { i in
            items[i].item == "badge" && badgesRan[i].map { now - $0 >= items[i].every ?? Self.defaultBadgeEvery } ?? true
        }
        guard !due.isEmpty else { return }
        let read = engine.platform.dockBadges()
        for i in due {
            badgesRan[i] = now
            if let app = items[i].app { badges[app] = read[app] }
        }
    }

    private func runDueShells() {
        let now = engine.scheduler.now
        for (i, item) in items.enumerated() {
            guard let command = item.shell, !shellBusy.contains(i),
                  shellRan[i].map({ now - $0 >= item.every ?? Self.defaultEvery }) ?? true
            else { continue }
            shellBusy.insert(i)
            shellRan[i] = now
            engine.platform.runShell(command, timeout: Self.itemTimeout) { [weak self] output in
                guard let self else { return }
                self.shellBusy.remove(i)
                self.shellOutput[i] = output
                self.refresh()
            }
        }
    }
}
