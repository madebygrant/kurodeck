import AppKit
import KurodeckCore

// Takes typing without activating Kurodeck, so the app you were in stays
// frontmost and `move` still finds its window.
private final class PromptPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

// The command prompt: Kurodeck's CLI commands, typed over the screen.
@MainActor
final class Prompt: NSObject, NSTextFieldDelegate, NSWindowDelegate {
    enum Outcome {
        // Close, then run: the command acts on the window you came from.
        case run(@MainActor () -> Void)
        case lines([String])
        case error(String)
    }

    var complete: ((String) -> [String])? {
        didSet { state = PromptState { [weak self] in self?.complete?($0) ?? [] } }
    }
    var submit: ((String) -> Outcome)?
    var title: (() -> String)?
    var hint: (() -> String)?

    private var panel: PromptPanel?
    private var stale = false
    private let field = NSTextField()
    private let header = NSTextField(labelWithString: "")
    private var mark = Theme.mark(14)
    private let footer = NSTextField(labelWithString: "tab complete   ↑↓ pick   ⏎ run   esc close")
    private var rows: [NSView] = []
    private var state = PromptState { _ in [] }
    private var message: (lines: [String], error: Bool)?
    // Picked when it opens, so it stays put as the mouse wanders.
    private var area: NSRect = .zero

    private static var accent: NSColor { Theme.accent }
    private static var danger: NSColor { Theme.danger }
    private static var muted: NSColor { Theme.muted }
    private static var soft: NSColor { Theme.soft }
    private static var bright: NSColor { Theme.bright }
    private static func mono(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont { Theme.mono(size, weight) }

    private let width: CGFloat = 640
    private let rowHeight: CGFloat = 30
    private let maxMessageLines = 12

    var isOpen: Bool { panel?.isVisible == true }

    // Pressed again while open, it comes forward with what you'd typed.
    func show() {
        if stale, self.panel?.isVisible != true {
            stale = false
            panel = nil
            mark.removeFromSuperview()
            mark = Theme.mark(14)
        }
        let panel = self.panel ?? makePanel()
        self.panel = panel
        if !panel.isVisible {
            let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
            area = screen?.visibleFrame ?? .zero
            message = nil
            state.reset()
            sync()
        }
        header.stringValue = title?() ?? "UPLINK"
        field.placeholderAttributedString = NSAttributedString(
            string: hint?() ?? "",
            attributes: [.font: Self.mono(22), .foregroundColor: Self.muted.withAlphaComponent(0.6)]
        )
        layout()
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(field)
        (field.currentEditor() as? NSTextView)?.insertionPointColor = Self.accent
        field.currentEditor()?.selectedRange = NSRange(location: field.stringValue.utf16.count, length: 0)
    }

    // The field follows the state after Tab and the arrows change the line.
    private func sync() {
        if field.stringValue != state.text { field.stringValue = state.text }
        field.currentEditor()?.selectedRange = NSRange(location: field.stringValue.utf16.count, length: 0)
    }

    func close() { panel?.orderOut(nil) }

    // The panel sets its colours once, so a new theme means a new panel,
    // made the next time it opens rather than out from under your typing.
    func themeChanged() { stale = true }

    #if DEBUG
    // For `Kurodeck --snapshot-effects`: the panel as it looks with `text` typed.
    func snapshot(text: String, error: String? = nil) -> Data? {
        let panel = self.panel ?? makePanel()
        self.panel = panel
        area = NSRect(x: 0, y: 0, width: 1440, height: 900)
        state.edit(text)
        state.down()
        field.stringValue = text
        message = error.map { ([$0], true) }
        header.stringValue = title?() ?? "UPLINK"
        layout()
        guard let root = panel.contentView, let rep = root.bitmapImageRepForCachingDisplay(in: root.bounds) else { return nil }
        root.cacheDisplay(in: root.bounds, to: rep)
        return rep.representation(using: .png, properties: [:])
    }
    #endif

    private func makePanel() -> PromptPanel {
        let panel = PromptPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .modalPanel
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.isReleasedWhenClosed = false
        panel.delegate = self

        let root = NSView()
        root.wantsLayer = true
        root.layer?.backgroundColor = Theme.panel.cgColor
        root.layer?.cornerRadius = Theme.radius
        root.layer?.borderColor = Theme.border.cgColor
        root.layer?.borderWidth = 1
        panel.contentView = root

        header.font = Self.mono(11, .medium)
        header.textColor = Self.muted
        root.addSubview(header)
        root.addSubview(mark)

        let caret = NSTextField(labelWithString: ">")
        caret.font = Self.mono(22, .bold)
        caret.textColor = Self.accent
        caret.frame = NSRect(x: 18, y: 0, width: 20, height: 30)
        caret.identifier = .init("caret")
        root.addSubview(caret)

        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = Self.mono(22)
        field.textColor = Self.bright
        field.cell?.isScrollable = true
        field.delegate = self
        root.addSubview(field)

        footer.font = Self.mono(11)
        footer.textColor = Self.muted
        root.addSubview(footer)
        return panel
    }

    // MARK: Layout

    private func layout() {
        guard let panel, let root = panel.contentView else { return }
        rows.forEach { $0.removeFromSuperview() }
        rows = []

        var lines: [(String, NSColor, Bool)] = []
        if let message {
            for line in message.lines.prefix(maxMessageLines) {
                lines.append((message.error ? "✕ \(line)" : line, message.error ? Self.danger : Self.soft, false))
            }
            if message.lines.count > maxMessageLines {
                lines.append(("… \(message.lines.count - maxMessageLines) more; run `kurodeck status`", Self.muted, false))
            }
        } else {
            for (i, s) in state.suggestions.prefix(PromptState.maxRows).enumerated() {
                lines.append((s, i == state.selected ? Self.bright : Self.soft, i == state.selected))
            }
        }

        let headerH: CGFloat = 34, inputH: CGFloat = 46, footerH: CGFloat = 30
        let listH = CGFloat(lines.count) * rowHeight + (lines.isEmpty ? 0 : 10)
        let height = headerH + inputH + listH + footerH

        // Top-down positions, flipped into AppKit's bottom-up as they're placed.
        func y(_ top: CGFloat, _ h: CGFloat) -> CGFloat { height - top - h }
        mark.frame = NSRect(x: 20, y: y(12, 14) - 1, width: 14, height: 14)
        header.frame = NSRect(x: 44, y: y(12, 16), width: width - 64, height: 16)
        if let caret = root.subviews.first(where: { $0.identifier?.rawValue == "caret" }) {
            caret.frame = NSRect(x: 18, y: y(headerH + 6, 30), width: 22, height: 30)
        }
        field.frame = NSRect(x: 44, y: y(headerH + 6, 30), width: width - 64, height: 30)

        let divider = NSView(frame: NSRect(x: 0, y: y(headerH + inputH, 1), width: width, height: 1))
        divider.wantsLayer = true
        divider.layer?.backgroundColor = Self.accent.withAlphaComponent(0.25).cgColor
        root.addSubview(divider)
        rows.append(divider)

        for (i, line) in lines.enumerated() {
            let top = headerH + inputH + 5 + CGFloat(i) * rowHeight
            let row = NSView(frame: NSRect(x: 8, y: y(top, rowHeight), width: width - 16, height: rowHeight))
            row.wantsLayer = true
            if line.2 {
                row.layer?.backgroundColor = Self.accent.withAlphaComponent(0.16).cgColor
                row.layer?.cornerRadius = 6
                let bar = NSView(frame: NSRect(x: 0, y: 6, width: 2, height: rowHeight - 12))
                bar.wantsLayer = true
                bar.layer?.backgroundColor = Self.accent.cgColor
                row.addSubview(bar)
            }
            let text = NSTextField(labelWithString: line.0)
            text.font = Self.mono(15)
            text.textColor = line.1
            text.lineBreakMode = .byTruncatingTail
            text.frame = NSRect(x: 28, y: 6, width: row.frame.width - 40, height: 20)
            row.addSubview(text)
            root.addSubview(row)
            rows.append(row)
        }
        footer.frame = NSRect(x: 20, y: 9, width: width - 40, height: 14)

        // Grows downward from a fixed top, so suggestions don't shift the input.
        let top = area.maxY - area.height * 0.22
        panel.setFrame(NSRect(x: area.midX - width / 2, y: top - height, width: width, height: height), display: true)
    }

    // MARK: Input

    func controlTextDidChange(_ obj: Notification) {
        message = nil
        state.edit(field.stringValue)
        layout()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertTab(_:)): state.tab()
        case #selector(NSResponder.moveDown(_:)): state.down()
        case #selector(NSResponder.moveUp(_:)): state.up()
        case #selector(NSResponder.insertNewline(_:)): return run()
        case #selector(NSResponder.cancelOperation(_:)):
            close()
            return true
        default:
            return false
        }
        message = nil
        sync()
        layout()
        return true
    }

    private func run() -> Bool {
        guard let line = state.submit(), let outcome = submit?(line) else { return true }
        sync()
        switch outcome {
        case let .run(action):
            close()
            // The app you came from takes focus back first.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { MainActor.assumeIsolated { action() } }
        case let .lines(lines):
            message = (lines, false)
            layout()
        case let .error(text):
            message = ([text], true)
            layout()
        }
        return true
    }

    // Clicking anywhere else dismisses it, as Spotlight does.
    func windowDidResignKey(_ notification: Notification) { close() }
}
