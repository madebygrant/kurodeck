import Foundation

// Actions that fan out from the bar's mark in rings, the first ring nearest it.
public struct Arc: Sendable, Equatable {
    public var rings: [[ArcSegment]]

    public init(rings: [[ArcSegment]]) { self.rings = rings }
}

public struct ArcSegment: Sendable, Equatable {
    public var label: String
    // Done only once held, as it can't be undone.
    public var hold: Bool
    // Said while it's held: what it's about to do.
    public var note: String?

    public init(_ label: String, hold: Bool = false, note: String? = nil) {
        self.label = label
        self.hold = hold
        self.note = note
    }
}

// Degrees from the bar's edge (0) round to square to it (`span`).
public struct ArcSpan: Sendable, Equatable {
    public let from: Double
    public let to: Double
}

// One ring's segments, each as wide as its label plus `pad` either side at
// `radius`, the rest of the quarter shared out evenly. Too many to fit, and
// each gives up width in proportion.
public func arcLayout(widths: [Double], radius: Double, span: Double = 90, gap: Double = 2, pad: Double = 10) -> [ArcSpan] {
    guard !widths.isEmpty, radius > 0 else { return [] }
    let room = span - gap * Double(widths.count - 1)
    var need = widths.map { ($0 + pad * 2) / radius * 180 / .pi }
    let total = need.reduce(0, +)
    if total > room { need = need.map { $0 * room / total } }
    let slack = max(0, room - need.reduce(0, +)) / Double(widths.count)
    var at = 0.0
    return need.map { n in
        defer { at += n + slack + gap }
        return ArcSpan(from: at, to: at + n + slack)
    }
}
