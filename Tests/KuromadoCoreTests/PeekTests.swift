import CoreGraphics
import Testing
@testable import KuromadoCore

@MainActor
struct PeekTests {
    private let herdrStart = CGRect(x: 5, y: 5, width: 300, height: 200)

    private func scene(peek: String? = "true") throws -> (Scene, Engine, WinID) {
        var s = Scene()
        if let peek { s.features = ["peek": peek] }
        s.platform.addWindow("Zed")
        s.platform.addWindow("Helium", title: "x - Development")
        let herdr = s.platform.addWindow("Herdr", frame: herdrStart)
        let engine = try s.start()
        s.clock.advance(3)
        return (s, engine, herdr)
    }

    private func key(_ engine: Engine, _ n: String) -> Binding {
        engine.bindings.first { $0.modifiers == ["ctrl", "alt"] && $0.key == n }!
    }

    @Test func holdingReturnsOnRelease() throws {
        let (s, engine, herdr) = try scene()
        key(engine, "2").action()
        #expect(engine.switcher.index == 1)
        #expect(s.platform.frame(herdr) == right)
        s.clock.advance(0.6)
        key(engine, "2").release?()
        #expect(engine.switcher.index == 0)
        #expect(s.platform.frame(herdr) == herdrStart)
    }

    @Test func aTapStillSwitches() throws {
        let (s, engine, herdr) = try scene()
        key(engine, "2").action()
        s.clock.advance(0.1)
        key(engine, "2").release?()
        #expect(engine.switcher.index == 1)
        #expect(s.platform.frame(herdr) == right)
    }

    @Test func theDelayIsConfigurable() throws {
        let (s, engine, _) = try scene(peek: "1.5")
        key(engine, "2").action()
        s.clock.advance(1)
        key(engine, "2").release?()
        #expect(engine.switcher.index == 1)
    }

    // Key repeat mustn't restart the hold.
    @Test func repeatsWhileHeldAreIgnored() throws {
        let (s, engine, _) = try scene()
        key(engine, "2").action()
        s.clock.advance(0.3)
        key(engine, "2").action()
        s.clock.advance(0.3)
        key(engine, "2").release?()
        #expect(engine.switcher.index == 0)
    }

    // Nothing changed, so there's nothing to go back from.
    @Test func holdingTheShownAppDoesNothing() throws {
        let (s, engine, herdr) = try scene()
        key(engine, "2").action()
        s.clock.advance(0.1)
        key(engine, "2").release?()
        key(engine, "2").action()
        s.clock.advance(1)
        key(engine, "2").release?()
        #expect(engine.switcher.index == 1)
        #expect(s.platform.frame(herdr) == right)
    }

    @Test func anAppStillLaunchingIsNotPeeked() throws {
        var s = Scene()
        s.features = ["peek": "true"]
        s.platform.addWindow("Zed")
        s.platform.addWindow("Helium", title: "x - Development")
        let engine = try s.start()
        s.clock.advance(3)
        key(engine, "2").action()
        s.clock.advance(0.6)
        key(engine, "2").release?()
        #expect(engine.switcher.index == 1)
    }

    @Test func offWithoutItsBlock() throws {
        let (_, engine, _) = try scene(peek: nil)
        #expect(key(engine, "2").release == nil)
    }

    // A key repeat after a long hold mustn't count as a fresh press.
    @Test func aLongHoldStillReturns() throws {
        let (s, engine, herdr) = try scene()
        key(engine, "2").action()
        s.clock.advance(15)
        key(engine, "2").action()
        key(engine, "2").release?()
        #expect(engine.switcher.index == 0)
        #expect(s.platform.frame(herdr) == herdrStart)
    }

    // A rebind mid-hold loses the release; the next press must still work.
    @Test func aRebindForgetsTheHold() throws {
        let (s, engine, _) = try scene()
        key(engine, "2").action()
        engine.keysRebound()
        s.clock.advance(1)
        engine.switcher.press(0)
        key(engine, "2").action()
        #expect(engine.switcher.index == 1)
    }

    // Without peek nothing sees the release, so nothing may wait for one.
    @Test func withPeekOffEveryPressCounts() throws {
        let (s, engine, _) = try scene(peek: nil)
        key(engine, "2").action()
        engine.switcher.press(0)
        s.clock.advance(1)
        key(engine, "2").action()
        #expect(engine.switcher.index == 1)
    }

    @Test func negativeDelayIsAConfigError() {
        var s = Scene()
        s.features = ["peek": "-1"]
        #expect(throws: ConfigError("features.peek should be more than 0 seconds, or false")) { try s.config() }
    }
}
