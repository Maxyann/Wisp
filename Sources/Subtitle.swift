import AppKit

protocol Displaying: AnyObject {
    func show(_ words: [String], above: CGRect)
    func hide()
}

private final class PassivePanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class Subtitle: Displaying {
    private let panel = PassivePanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                     backing: .buffered, defer: false)
    private let label = NSTextField(labelWithString: "")
    var visible: Bool { panel.isVisible }
    var onScreen: Bool {
        panel.isVisible && panel.screen != nil && panel.occlusionState.contains(.visible)
    }
    var frame: CGRect { panel.frame }
    var passive: Bool {
        !panel.canBecomeMain && !panel.canBecomeKey && panel.ignoresMouseEvents
            && !label.isSelectable && !label.isEditable && !panel.isKeyWindow
    }

    init() {
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.isMovable = false
        panel.ignoresMouseEvents = true
        panel.hasShadow = true
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        let bg = NSView()
        bg.wantsLayer = true
        bg.layer?.backgroundColor = NSColor(srgbRed: 0.075, green: 0.085, blue: 0.105, alpha: 0.93).cgColor
        bg.layer?.cornerRadius = 8
        bg.layer?.cornerCurve = .continuous
        bg.layer?.borderWidth = 0.5
        bg.layer?.borderColor = NSColor.white.withAlphaComponent(0.16).cgColor
        label.textColor = .white
        label.font = .systemFont(ofSize: 16, weight: .medium)
        label.alignment = .center
        label.maximumNumberOfLines = 1
        label.isSelectable = false
        label.isEditable = false
        bg.addSubview(label)
        panel.contentView = bg
    }

    func show(_ words: [String], above caret: CGRect) {
        guard !words.isEmpty, caret.height > 0, let primary = NSScreen.screens.first else { hide(); return }
        let top = primary.frame.maxY - caret.minY
        let point = CGPoint(x: caret.midX, y: top - caret.height / 2)
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }) else { hide(); return }
        let safe = screen.visibleFrame.insetBy(dx: 5, dy: 5)
        var visible = words
        repeat {
            label.stringValue = visible.joined(separator: "    ")
            label.sizeToFit()
            if label.frame.width + 24 <= min(safe.width, 520) { break }
            visible.removeLast()
        } while !visible.isEmpty
        guard !visible.isEmpty else { hide(); return }
        let width = ceil(label.frame.width) + 24
        let height = ceil(label.frame.height) + 12
        let x = max(safe.minX, min(safe.maxX - width, caret.midX - width / 2))
        let frame = CGRect(x: round(x), y: ceil(top + 6), width: width, height: height)
        guard safe.contains(frame) else { hide(); return }
        panel.setFrame(frame, display: false)
        label.frame = NSRect(x: 12, y: 6, width: width - 24, height: height - 12)
        panel.orderFrontRegardless()
        panel.displayIfNeeded()
    }

    func hide() {
        if panel.isVisible { panel.orderOut(nil) }
        label.stringValue = ""
    }
}
