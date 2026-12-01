import Testing
@testable import KuromadoCore

@MainActor
struct CycleTests {
    private func scene() throws -> (Scene, Engine) {
        let s = Scene()
        s.platform.addWindow("Zed")
        s.platform.addWindow("Helium", title: "x - Development")
        s.platform.addWindow("Herdr")
        return (s, try s.start())
    }

    @Test func cyclingIsThrottled() throws {
        let (s, engine) = try scene()
        engine.cycle(1)
        engine.cycle(1)
        #expect(engine.switcher.index == 1)
        s.clock.advance(0.4)
        engine.cycle(1)
        #expect(engine.switcher.index == 0)
    }

    @Test func extremeStepsWrapInsteadOfTrapping() throws {
        let (s, engine) = try scene()
        engine.switcher.press(1)
        engine.switcher.step(Int.max)
        s.clock.advance(1)
        engine.cycle(Int.min)
        #expect((0..<2).contains(engine.switcher.index))
    }
}
