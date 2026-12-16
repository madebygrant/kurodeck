import AppKit
import KurodeckCore

// Light drawn along the screens' edges, over everything and never in the way:
// it takes no clicks and stays out of screen captures and shares.
@MainActor
enum EdgeLight {
    private static var panels: [UInt32: NSPanel] = [:]
    private static let line: CGFloat = 3

    static func show(_ edges: Edges) {
        guard edges.any else {
            for p in panels.values { p.orderOut(nil) }
            return
        }
        var shown: Set<UInt32> = []
        for screen in NSScreen.screens {
            let id = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
            let builtIn = CGDisplayIsBuiltin(id) != 0
            // The battery is the laptop's, so only its own screen shows it.
            guard edges.onAir || edges.meeting || builtIn else { continue }
            let panel = panels[id] ?? makePanel()
            panels[id] = panel
            panel.setFrame(screen.frame, display: false)
            panel.contentView = content(edges, size: screen.frame.size, battery: builtIn ? edges.battery : nil)
            panel.orderFrontRegardless()
            shown.insert(id)
        }
        for (id, panel) in panels where !shown.contains(id) { panel.orderOut(nil) }
    }

    private static func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.overlayWindow)))
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        // Asks to stay out of captures; ScreenCaptureKit shares may not honour it.
        panel.sharingType = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false
        return panel
    }

    private static func content(_ edges: Edges, size: CGSize, battery: Double?) -> NSView {
        let root = NSView(frame: NSRect(origin: .zero, size: size))
        root.wantsLayer = true
        guard let layer = root.layer else { return root }
        if edges.meeting {
            let frame = CAShapeLayer()
            frame.path = CGPath(rect: root.bounds.insetBy(dx: 1, dy: 1), transform: nil)
            frame.fillColor = nil
            frame.strokeColor = Theme.accent.withAlphaComponent(0.6).cgColor
            frame.lineWidth = 2
            frame.shadowColor = Theme.accent.cgColor
            frame.shadowRadius = 14
            frame.shadowOpacity = 0.8
            frame.shadowOffset = .zero
            layer.addSublayer(frame)
            if Motion.allowed {
                let breathe = CABasicAnimation(keyPath: "opacity")
                breathe.fromValue = 1
                breathe.toValue = 0.3
                breathe.duration = 1.2
                breathe.autoreverses = true
                breathe.repeatCount = .infinity
                breathe.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                frame.add(breathe, forKey: "breathe")
            }
        }
        if edges.onAir { layer.addSublayer(glowing(CGRect(x: 0, y: size.height - line, width: size.width, height: line))) }
        if let battery { layer.addSublayer(glowing(CGRect(x: 0, y: 0, width: (size.width * battery).rounded(), height: line))) }
        return root
    }

    private static func glowing(_ rect: CGRect) -> CALayer {
        let l = CALayer()
        l.frame = rect
        l.backgroundColor = Theme.danger.cgColor
        l.shadowColor = Theme.danger.cgColor
        l.shadowRadius = 8
        l.shadowOpacity = 0.9
        l.shadowOffset = .zero
        return l
    }
}
