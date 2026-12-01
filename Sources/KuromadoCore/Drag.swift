import CoreGraphics

// Drag a window with slot move's modifiers held and the active profile's slots show;
// release over one and the window fills it. The modifiers can go down mid-drag,
// which also keeps ctrl from turning the click into a right-click.
@MainActor
final class SlotDrag {
    private unowned let engine: Engine
    // The window under the drag and where it started, from the drag's first event.
    private var start: (ref: WinID, origin: CGPoint)?
    // When the last drag event came. A gap means a new drag: the release of
    // the last one may have been lost while the tap was off.
    private var lastEvent: Double?
    static let dragGap = 0.5
    private var hovered: String?
    private var showing = false

    init(engine: Engine) {
        self.engine = engine
    }

    var active: Bool { showing }

    func dragged(to point: CGPoint) {
        let now = engine.scheduler.now
        if lastEvent.map({ now - $0 > Self.dragGap }) ?? true {
            // Once per drag. A pause over a slot looks like a gap too, so the same
            // window keeps the origin it started from.
            let front = engine.platform.frontmostWindowSummary()
            if front?.ref != start?.ref { start = front.map { ($0.ref, $0.frame.origin) } }
        }
        lastEvent = now
        // No start: not a window's drag, such as a rubber band on the desktop.
        guard start != nil, held else { return hide() }
        let slot = slot(at: point)
        guard !showing || slot != hovered else { return }
        hovered = slot
        showing = true
        engine.platform.showOverlay(elements())
    }

    func released(at point: CGPoint) {
        defer {
            start = nil
            lastEvent = nil
            hide()
        }
        guard held, let start, let slot = slot(at: point),
              // Text selection drags too; only a window that moved was dragged.
              let win = engine.platform.window(start.ref), win.frame.origin != start.origin,
              win.isStandard, !engine.platform.isFullScreen(start.ref)
        else { return }
        let frame = engine.frame(ofSlot: slot)
        engine.undoable { engine.place(start.ref, in: frame) }
    }

    func modifiersChanged() {
        if showing && !held { hide() }
    }

    func stop() {
        start = nil
        lastEvent = nil
        hide()
    }

    private var held: Bool {
        guard let mods = engine.config.moveModifiers else { return false }
        return engine.platform.heldModifiers == (try? KeyNames.modifiers(mods))
    }

    private var order: [String] {
        engine.profile.flatMap { engine.config.profiles[$0]?.slotOrder } ?? []
    }

    // Slots can nest (a half inside the full screen): the smallest one under
    // the pointer is the one meant.
    private func slot(at point: CGPoint) -> String? {
        order.map { ($0, engine.frame(ofSlot: $0)) }
            .filter { $0.1.contains(point) }
            .min { $0.1.width * $0.1.height < $1.1.width * $1.1.height }?.0
    }

    private func elements() -> [OverlayElement] {
        var out: [OverlayElement] = engine.platform.screens.map { .scrim($0.frame) }
        for (i, slot) in order.enumerated() {
            let frame = engine.frame(ofSlot: slot)
            let name = prettyName(engine.slotLabel(slot))
            let key = engine.config.binding(for: .move(i + 1)).map { KeyNames.label($0.key) } ?? ""
            out.append(slot == hovered ? .dropTarget(frame, name: name) : .slot(frame, key: key, name: name))
        }
        return out
    }

    private func hide() {
        hovered = nil
        guard showing else { return }
        showing = false
        engine.platform.hideOverlay()
    }
}
