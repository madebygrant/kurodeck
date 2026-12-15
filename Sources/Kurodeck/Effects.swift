import AppKit

// Global top-left (AX) rects to AppKit's bottom-left.
@MainActor
func cocoa(_ r: CGRect) -> NSRect {
    let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
    return NSRect(x: r.minX, y: primaryHeight - r.maxY, width: r.width, height: r.height)
}

@MainActor
func clickThroughPanel(level: NSWindow.Level) -> NSPanel {
    let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    panel.level = level
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = false
    panel.ignoresMouseEvents = true
    panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
    panel.isReleasedWhenClosed = false
    // macOS scales panels in and out by default, which smears a 150 ms effect.
    panel.animationBehavior = .none
    return panel
}

let diveLevel = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)

@MainActor private var gold: NSColor { Theme.accent }

// Deep dive: a dim, scanlined sheet over every screen with a cut-out around
// the focused window, and gold brackets on the cut-out's corners.
@MainActor
enum DiveWindows {
    private final class Layers {
        let panel: NSPanel
        let dim = CAShapeLayer()
        let lines = CALayer()
        let linesMask = CAShapeLayer()
        let brackets = CAShapeLayer()
        init(_ panel: NSPanel) { self.panel = panel }
    }

    private static var screens: [UInt32: Layers] = [:]

    // One line in three, so the dimmed screens read as a monitor's raster.
    private static let scanlines: CGColor = {
        let image = NSImage(size: NSSize(width: 1, height: 3), flipped: false) { _ in
            NSColor(white: 1, alpha: 0.045).setFill()
            NSRect(x: 0, y: 0, width: 1, height: 1).fill()
            return true
        }
        return NSColor(patternImage: image).cgColor
    }()

    static func show(hole: CGRect?) {
        var live: Set<UInt32> = []
        for screen in NSScreen.screens {
            let id = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
            live.insert(id)
            let layers = screens[id] ?? make()
            screens[id] = layers
            layers.panel.setFrame(screen.frame, display: false)
            let bounds = CGRect(origin: .zero, size: screen.frame.size)
            // Into this screen's flipped coordinates, with a little air around the window.
            let local = hole.map { cocoa($0) }.map {
                CGRect(x: $0.minX - screen.frame.minX, y: screen.frame.maxY - $0.maxY, width: $0.width, height: $0.height)
                    .insetBy(dx: -6, dy: -6)
            }.flatMap { bounds.intersects($0) ? $0 : nil }
            // Kept on screen: slots sit flush with its edges, and the brackets would be cut off.
            .map { $0.intersection(bounds.insetBy(dx: 2, dy: 2)) }

            let path = CGMutablePath()
            path.addRect(bounds)
            if let local { path.addRoundedRect(in: local, cornerWidth: 12, cornerHeight: 12) }
            let animate = layers.panel.isVisible
            CATransaction.begin()
            CATransaction.setAnimationDuration(animate ? 0.18 : 0)
            CATransaction.setDisableActions(!animate)
            layers.dim.frame = bounds
            layers.lines.frame = bounds
            layers.linesMask.frame = bounds
            layers.brackets.frame = bounds
            layers.dim.path = path
            layers.linesMask.path = path
            layers.brackets.path = local.map(brackets) ?? nil
            // After a theme change the dive is hidden, so actions are off and it doesn't fade.
            layers.brackets.strokeColor = gold.cgColor
            CATransaction.commit()
            // Also mid fade-out: turned back on quickly, it must come back up.
            if !layers.panel.isVisible || layers.panel.alphaValue < 1 {
                if !layers.panel.isVisible {
                    layers.panel.alphaValue = 0
                    layers.panel.orderFrontRegardless()
                }
                let panel = layers.panel
                NSAnimationContext.runAnimationGroup { $0.duration = 0.2; panel.animator().alphaValue = 1 }
            }
        }
        for (id, layers) in screens where !live.contains(id) { layers.panel.orderOut(nil) }
    }

    static func hide() {
        for layers in screens.values where layers.panel.isVisible {
            let panel = layers.panel
            NSAnimationContext.runAnimationGroup({ $0.duration = 0.15; panel.animator().alphaValue = 0 }) {
                MainActor.assumeIsolated { if panel.alphaValue == 0 { panel.orderOut(nil) } }
            }
        }
    }

    #if DEBUG
    // For `Kurodeck --snapshot-effects`: the dim over a stand-in desktop, cut out at `hole`.
    static func snapshot(size: CGSize, hole: CGRect) -> Data? {
        let layers = make()
        let root = layers.panel.contentView!
        root.frame = NSRect(origin: .zero, size: size)
        root.layer?.backgroundColor = NSColor(srgbRed: 0.35, green: 0.4, blue: 0.48, alpha: 1).cgColor
        let bounds = CGRect(origin: .zero, size: size)
        let local = hole.insetBy(dx: -6, dy: -6).intersection(bounds.insetBy(dx: 2, dy: 2))
        let path = CGMutablePath()
        path.addRect(bounds)
        path.addRoundedRect(in: local, cornerWidth: 12, cornerHeight: 12)
        for layer in [layers.dim, layers.lines, layers.linesMask, layers.brackets] { layer.frame = bounds }
        layers.dim.path = path
        layers.linesMask.path = path
        layers.brackets.path = brackets(local)
        return render(root.layer!, size)
    }
    #endif

    private static func make() -> Layers {
        // Above other apps' floating windows (picture in picture, palettes) so
        // they dim like the rest; below the prompt, toasts and key overlay.
        let layers = Layers(clickThroughPanel(level: diveLevel))
        let root = NSView()
        root.wantsLayer = true
        root.layer?.isGeometryFlipped = true
        layers.panel.contentView = root
        layers.dim.fillRule = .evenOdd
        layers.dim.fillColor = NSColor(srgbRed: 0.02, green: 0.03, blue: 0.05, alpha: 0.66).cgColor
        layers.lines.backgroundColor = scanlines
        layers.linesMask.fillRule = .evenOdd
        layers.lines.mask = layers.linesMask
        layers.brackets.fillColor = nil
        layers.brackets.lineWidth = 2
        root.layer?.addSublayer(layers.dim)
        root.layer?.addSublayer(layers.lines)
        root.layer?.addSublayer(layers.brackets)
        return layers
    }

    private static func brackets(_ r: CGRect) -> CGPath {
        let n: CGFloat = min(22, r.width / 4, r.height / 4)
        let path = CGMutablePath()
        for (corner, dx, dy) in [(CGPoint(x: r.minX, y: r.minY), 1.0, 1.0), (CGPoint(x: r.maxX, y: r.minY), -1.0, 1.0),
                                 (CGPoint(x: r.minX, y: r.maxY), 1.0, -1.0), (CGPoint(x: r.maxX, y: r.maxY), -1.0, -1.0)] {
            path.move(to: CGPoint(x: corner.x + n * dx, y: corner.y))
            path.addLine(to: corner)
            path.addLine(to: CGPoint(x: corner.x, y: corner.y + n * dy))
        }
        return path
    }
}

// A 150 ms signal-corruption flash over a slot when the switcher changes app.
@MainActor
enum Glitch {
    private static var panel: NSPanel?
    private static var generation = 0

    static func flash(_ rect: CGRect) {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, rect.width > 0 else { return }
        // Over deep dive, so a switch while diving still shows.
        let panel = self.panel ?? clickThroughPanel(level: NSWindow.Level(rawValue: diveLevel.rawValue + 1))
        self.panel = panel
        generation += 1
        let mine = generation
        let view = GlitchView(frame: NSRect(origin: .zero, size: rect.size))
        panel.contentView = view
        panel.setFrame(cocoa(rect), display: true)
        panel.alphaValue = 1
        panel.orderFrontRegardless()
        // Three different frames of noise, then a quick fade.
        for step in 1...2 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05 * Double(step)) {
                MainActor.assumeIsolated {
                    guard generation == mine else { return }
                    view.seed = UInt64.random(in: 1...UInt64.max)
                    view.needsDisplay = true
                }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            MainActor.assumeIsolated {
                guard generation == mine else { return }
                NSAnimationContext.runAnimationGroup({ $0.duration = 0.08; panel.animator().alphaValue = 0 }) {
                    MainActor.assumeIsolated { if generation == mine { panel.orderOut(nil) } }
                }
            }
        }
    }
}

// A thin frame in a tagged entry's colour, held briefly then faded.
@MainActor
enum TagBorder {
    private static var panel: NSPanel?
    private static var generation = 0

    static func flash(_ rect: CGRect, color: NSColor) {
        guard rect.width > 0 else { return }
        let panel = self.panel ?? clickThroughPanel(level: NSWindow.Level(rawValue: diveLevel.rawValue + 1))
        self.panel = panel
        generation += 1
        let mine = generation
        let view = NSView(frame: NSRect(origin: .zero, size: rect.size))
        view.wantsLayer = true
        view.layer?.borderColor = color.cgColor
        view.layer?.borderWidth = 2
        view.layer?.shadowColor = color.cgColor
        view.layer?.shadowRadius = 6
        view.layer?.shadowOpacity = 0.9
        panel.contentView = view
        panel.setFrame(cocoa(rect), display: true)
        // Through the animator, so the last flash's fade stops instead of
        // running on over this one.
        NSAnimationContext.runAnimationGroup { $0.duration = 0; panel.animator().alphaValue = 1 }
        panel.orderFrontRegardless()
        // Reduce Motion gets it without the fade.
        let fade = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.35
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
            MainActor.assumeIsolated {
                guard generation == mine else { return }
                NSAnimationContext.runAnimationGroup({ $0.duration = fade; panel.animator().alphaValue = 0 }) {
                    MainActor.assumeIsolated { if generation == mine { panel.orderOut(nil) } }
                }
            }
        }
    }
}

private final class GlitchView: NSView {
    var seed = UInt64.random(in: 1...UInt64.max)

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        var rng = SplitMix(seed: seed)
        let cyan = NSColor(srgbRed: 0, green: 0.94, blue: 1, alpha: 1)
        let magenta = NSColor(srgbRed: 1, green: 0.16, blue: 0.43, alpha: 1)
        let palette: [(NSColor, CGFloat)] = [(cyan, 0.32), (magenta, 0.32), (gold, 0.22), (.white, 0.1)]
        let b = bounds
        // Torn horizontal slices, each knocked sideways.
        for _ in 0..<Int.random(in: 7...12, using: &rng) {
            let (color, alpha) = palette.randomElement(using: &rng)!
            color.withAlphaComponent(alpha).setFill()
            // Capped by the slot: a backwards range would trap on a short one.
            let h = CGFloat.random(in: 2...max(2, min(28, b.height)), using: &rng)
            let y = CGFloat.random(in: 0...max(0, b.height - h), using: &rng)
            let w = b.width * CGFloat.random(in: 0.25...1, using: &rng)
            let x = CGFloat.random(in: -16...max(-15, b.width - w + 16), using: &rng)
            NSRect(x: x, y: y, width: w, height: h).fill(using: .plusLighter)
        }
        // A split signal down the edges.
        cyan.withAlphaComponent(0.5).setFill()
        NSRect(x: 2, y: 0, width: 2, height: b.height).fill()
        magenta.withAlphaComponent(0.5).setFill()
        NSRect(x: b.width - 4, y: 0, width: 2, height: b.height).fill()
        NSColor(white: 1, alpha: 0.05).setFill()
        var y: CGFloat = 0
        while y < b.height {
            NSRect(x: 0, y: y, width: b.width, height: 1).fill()
            y += 3
        }
    }
}

#if DEBUG
@MainActor
func renderGlitch(size: CGSize) -> Data? {
    let view = GlitchView(frame: NSRect(origin: .zero, size: size))
    view.wantsLayer = true
    view.layer?.backgroundColor = NSColor(srgbRed: 0.12, green: 0.13, blue: 0.16, alpha: 1).cgColor
    guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
    view.cacheDisplay(in: view.bounds, to: rep)
    return rep.representation(using: .png, properties: [:])
}

@MainActor
func snapshot(_ view: NSView) -> Data? {
    guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
    view.cacheDisplay(in: view.bounds, to: rep)
    return rep.representation(using: .png, properties: [:])
}

@MainActor
func render(_ layer: CALayer, _ size: CGSize) -> Data? {
    guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height),
                                     bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                     colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
          let ctx = NSGraphicsContext(bitmapImageRep: rep)?.cgContext
    else { return nil }
    ctx.translateBy(x: 0, y: size.height)
    ctx.scaleBy(x: 1, y: -1)
    layer.render(in: ctx)
    return rep.representation(using: .png, properties: [:])
}
#endif

// Seeded, so a redraw of the same frame draws the same noise.
private struct SplitMix: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
