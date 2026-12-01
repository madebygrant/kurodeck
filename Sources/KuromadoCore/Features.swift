import Foundation

// Lowered into the blocks the engine reads. peek and overlay take seconds or
// a bool; false or leaving one out is off.
struct FeaturesSpec: Decodable {
    var ice, glitch, slotMove, dragToSlot: Bool?
    var peek, overlay: Timing?

    enum Timing: Decodable {
        case on(Bool), seconds(Double)
        init(from decoder: Decoder) throws {
            let c = try decoder.singleValueContainer()
            if let b = try? c.decode(Bool.self) { self = .on(b); return }
            guard let s = try? c.decode(Double.self) else {
                let at = decoder.codingPath.map(\.stringValue).joined(separator: ".")
                throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "\(at) should be seconds, true or false"))
            }
            self = .seconds(s)
        }
        var isOn: Bool { if case let .on(b) = self { b } else { true } }
        var seconds: Double? { if case let .seconds(s) = self { s } else { nil } }
    }

    static let names = ["ice", "glitch", "peek", "overlay", "slotMove", "dragToSlot"]
    private(set) var given: Set<String> = []

    init(from decoder: Decoder) throws {
        try rejectUnknownKeys(decoder, Set(Self.names))
        let c = try decoder.container(keyedBy: AnyKey.self)
        given = Set(c.allKeys.map(\.stringValue))
        func bool(_ k: String) throws -> Bool? { try c.decodeIfPresent(Bool.self, forKey: AnyKey(stringValue: k)) }
        ice = try bool("ice")
        glitch = try bool("glitch")
        slotMove = try bool("slotMove")
        dragToSlot = try bool("dragToSlot")
        peek = try c.decodeIfPresent(Timing.self, forKey: AnyKey(stringValue: "peek"))
        overlay = try c.decodeIfPresent(Timing.self, forKey: AnyKey(stringValue: "overlay"))
    }
}

extension Config {
    // Off is no block, so a key bound to an off feature is an error.
    mutating func lower(_ f: FeaturesSpec) throws {
        if f.dragToSlot == true && f.slotMove != true {
            throw ConfigError("features.dragToSlot needs slotMove: true; dragging drops into slot move's slots")
        }
        ice = f.ice == true ? Feature() : nil
        glitch = f.glitch == true ? Feature() : nil
        // Drag is on unless false, as in the slotMove block.
        slotMove = f.slotMove == true ? SlotMoveBlock(drag: f.dragToSlot) : nil
        peek = f.peek?.isOn == true ? PeekBlock(after: f.peek?.seconds) : nil
        overlay = f.overlay?.isOn == true ? OverlayBlock(delay: f.overlay?.seconds) : nil
    }
}
