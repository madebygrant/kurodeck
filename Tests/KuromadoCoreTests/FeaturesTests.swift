import CoreGraphics
import Foundation
import Testing
@testable import KuromadoCore

@MainActor
struct FeaturesTests {
    private func config(_ extra: String) throws -> Config {
        var s = Scene()
        s.extra = extra
        return try s.config()
    }

    @Test func featuresTurnTheBlocksOn() throws {
        let c = try config(#""features": { "ice": true, "glitch": true, "peek": 0.3, "overlay": false, "slotMove": true, "dragToSlot": true },"#)
        #expect(c.isOn(c.ice) && c.isOn(c.glitch) && c.isOn(c.slotMove))
        #expect(c.peek?.after == 0.3)
        #expect(c.overlay == nil)
        #expect(c.dragsToSlots)
    }

    @Test func trueTakesTheDefaultTimingAndLeftOutIsOff() throws {
        let c = try config(#""features": { "peek": true, "overlay": 2, "slotMove": true },"#)
        #expect(c.isOn(c.peek) && c.peek?.after == nil)
        #expect(c.overlay?.delay == 2)
        #expect(c.ice == nil && c.glitch == nil)
        // Drag comes with slot move unless false, as in the slotMove block.
        #expect(c.dragsToSlots)
        #expect(try !config(#""features": { "slotMove": true, "dragToSlot": false },"#).dragsToSlots)
    }

    @Test(arguments: [
        (#""features": { "ice": true }, "ice": {},"#, "ice is set both in features and as its own block; keep the one in features"),
        (#""features": { "iec": true },"#, "features has an unknown key `iec`"),
        (#""features": { "dragToSlot": true },"#, "features.dragToSlot needs slotMove: true; dragging drops into slot move's slots"),
        (#""features": { "peek": -1 },"#, "features.peek should be more than 0 seconds, or false"),
        (#""features": { "peek": 0 },"#, "features.peek should be more than 0 seconds, or false"),
        (#""features": { "overlay": Infinity },"#, "features.overlay can't be negative"),
        (#""features": { "peek": "on" },"#, "features.peek should be seconds, true or false"),
        (#""features": { "ice": true }, "peek": { "after": 0.5 },"#, "peek is its own block, but features is present; move it into features"),
    ])
    func mistakesNameTheFeaturesBlock(extra: String, message: String) {
        #expect(throws: ConfigError(message)) { try config(extra) }
    }

    @Test func aKeyForAnOffFeatureSaysToTurnItOnInFeatures() {
        var s = Scene()
        let start = sceneJSON.range(of: "  \"keys\": {")!.lowerBound
        let end = sceneJSON.range(of: "  \"profiles\": {")!.lowerBound
        s.edits = [(String(sceneJSON[start..<end]), #"  "keys": { "ctrl+alt": { "1-2": "switch", "i": "ice" } },"# + "\n"),
                   (#""key": "j", "#, ""), (#""key": "t", "#, ""), (#""key": "h","#, "")]
        s.extra = #""features": { "glitch": true },"#
        #expect(throws: ConfigError("keys.ctrl+alt.i binds ice, but ICE is off; add ice: true to features")) { try s.config() }
    }
}

@MainActor
struct SnapToleranceTests {
    private func snapped(by extra: CGFloat, screenToTheRight: Bool = false, dock: CGFloat = 0, gap: Double = 0) throws -> CGRect {
        var s = Scene()
        if gap > 0 { s.extra = "\"gap\": \(gap)," }
        if dock > 0 {
            let f = s.platform.screens[0].frame
            s.platform.screens = [ScreenInfo(name: "LF32TU87", frame: f, usable: CGRect(x: 0, y: 0, width: f.width - dock, height: f.height))]
        }
        s.platform.addWindow("Zed")
        let dev = s.platform.addWindow("Helium", title: "x - Development")
        if screenToTheRight {
            let r = CGRect(x: 2000, y: 0, width: 1000, height: 800)
            s.platform.screens.append(ScreenInfo(name: "Built-in", frame: r, usable: r))
        }
        s.platform.afterSetFrame = { _, f in CGRect(x: f.minX, y: f.minY, width: f.width + extra, height: f.height) }
        let engine = try s.start()
        engine.switcher.press(0)
        return s.platform.frame(dev)
    }

    @Test func aSmallOvershootRunsOffTheEdge() throws {
        #expect(try snapped(by: 6).minX == 1000)
    }

    @Test func aScreenBeyondTheEdgeStillPullsItBack() throws {
        #expect(try snapped(by: 6, screenToTheRight: true).maxX == 2000)
    }

    @Test func aRightSideDockStillPullsItBack() throws {
        #expect(try snapped(by: 6, dock: 70).maxX == 1930)
    }

    @Test func theToleranceCountsFromTheSlotNotTheScreen() throws {
        #expect(try snapped(by: 6, gap: 10).minX == 1010)
        #expect(try snapped(by: 30, gap: 10).maxX == 2000)
    }
}
