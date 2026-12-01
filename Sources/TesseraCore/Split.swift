import CoreGraphics
import Foundation

// The split keys: the line between the anchor and the other slot, moved by hand.
extension Engine {
    static let splitStep = 0.05

    func splitShift(_ profile: String) -> Double { splitShifts[profile] ?? 0 }

    // Profiles gone from the config drop out, so a rename leaves nothing behind.
    func storeSplit(_ shift: Double, for profile: String) {
        splitShifts[profile] = shift == 0 ? nil : shift
        splitShifts = splitShifts.filter { config.profiles[$0.key] != nil || $0.key == profile }
        platform.storeSplits(splitShifts)
    }

    func splitLine(_ profile: String?) -> (SplitLine, SwitcherBlock)? {
        guard let profile, let block = config.profiles[profile]?.switcher,
              let a = config.slots[block.anchorSlot], let o = config.slots[block.otherSlot],
              let line = SplitLine(a, o)
        else { return nil }
        return (line, block)
    }

    // -1 left (or up), 1 right (or down), 0 back to the config's. Windows in
    // either slot follow, whichever app they belong to.
    func split(_ step: Int) {
        guard let name = profile, let (line, block) = splitLine(name) else { return }
        let old = splitShift(name)
        let raw = step == 0 ? 0 : old + Double(step) * Self.splitStep
        let new = (min(max(raw, line.range.lowerBound), line.range.upperBound) * 1000).rounded() / 1000
        guard new != old else { return }
        // Gathered before any moves, while CoreGraphics still has the old frames.
        let moves = [block.anchorSlot, block.otherSlot].map { slot in
            let before = frame(ofSlot: slot)
            return (slot, platform.onScreenWindows(meeting: before).filter { inSlot($0.frame, before) }.map(\.ref))
        }
        storeSplit(new, for: name)
        // Undo would put windows back on the old line while the line stays moved.
        forgetUndo()
        for (slot, refs) in moves {
            let target = frame(ofSlot: slot)
            for ref in refs { place(ref, in: target) }
        }
        stateChanged()
    }

    // Close enough to count as placed there: Ghostty snaps its size to its cell grid.
    func inSlot(_ f: CGRect, _ slot: CGRect) -> Bool {
        abs(f.minX - slot.minX) <= 8 && abs(f.minY - slot.minY) <= 8
            && abs(f.width - slot.width) <= 40 && abs(f.height - slot.height) <= 40
    }
}
