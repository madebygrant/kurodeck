import Foundation
import Testing
@testable import KurodeckCore

@MainActor
struct ArcTests {
    private func degrees(_ s: ArcSpan) -> Double { s.to - s.from }

    @Test func aLongerLabelGetsAWiderSegment() {
        let spans = arcLayout(widths: [28, 43], radius: 150)
        #expect(degrees(spans[1]) > degrees(spans[0]))
        // Each holds its label with room either side.
        for (w, s) in zip([28.0, 43], spans) { #expect(degrees(s) * .pi / 180 * 150 >= w + 20) }
    }

    @Test func theRingFillsTheQuarterWithGapsBetween() {
        let spans = arcLayout(widths: [30, 36, 36, 43], radius: 153)
        #expect(spans.first?.from == 0)
        #expect(abs((spans.last?.to ?? 0) - 90) < 0.0001)
        for (a, b) in zip(spans, spans.dropFirst()) { #expect(abs(b.from - a.to - 2) < 0.0001) }
    }

    @Test func tooManyToFitShrinkTogether() {
        let spans = arcLayout(widths: Array(repeating: 200, count: 4), radius: 50)
        #expect(abs((spans.last?.to ?? 0) - 90) < 0.0001)
        #expect(Set(spans.map { (degrees($0) * 1000).rounded() }).count == 1)
    }

    @Test func nothingToLayOut() {
        #expect(arcLayout(widths: [], radius: 100).isEmpty)
    }
}
