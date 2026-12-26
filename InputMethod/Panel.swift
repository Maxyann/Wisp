import AppKit

private final class Surface: NSView {
    override var isFlipped: Bool { true }
}

private final class Click: NSButton {
    var perform: (() -> Void)?
    override var isFlipped: Bool { true }
    override var needsPanelToBecomeKey: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ p: NSPoint) -> NSView? { super.hitTest(p) == nil ? nil : self }
    // Don't wait in NSButton's tracking loop while the editor is still key.
    override func mouseDown(with event: NSEvent) { perform?() }
    @objc func clicked() { perform?() }
}

/// The text editor remains key even when an explanation is expanded.
final class HintPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    var dismiss: (() -> Void)?
    private lazy var icon: NSImage? = {
        let resources = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Input Methods/WordHintIME.app/Contents/Resources")
        let local = Bundle.main.executableURL?.resolvingSymlinksInPath().deletingLastPathComponent()
        for folder in [local, local?.appendingPathComponent(".build"), resources].compactMap({ $0 }) {
            if let image = NSImage(contentsOf: folder.appendingPathComponent("WordHintTemplate.tiff")) {
                image.isTemplate = true
                return image
            }
        }
        return NSImage(systemSymbolName: "text.bubble", accessibilityDescription: "Wisp")
    }()
    var recording = false
    private var state: Card?
    private var caret = CGRect.zero
    private var expanded: Int?
    private let stripHeight: CGFloat = 30
    private let mint = NSColor(srgbRed: 0.52, green: 0.91, blue: 0.78, alpha: 1)
    private let soft = NSColor(white: 0.74, alpha: 1)
    private let wash = NSColor(white: 1, alpha: 0.07)

    init() {
        super.init(contentRect: .zero, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        hasShadow = true
        level = .floating
        isMovable = false
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        appearance = NSAppearance(named: .darkAqua)
    }

    private func label(_ text: String, size: CGFloat, color: NSColor, in view: NSView,
                       x: CGFloat, y: CGFloat, width: CGFloat = 0) -> NSTextField {
        let l = NSTextField(labelWithString: text)
        l.font = .systemFont(ofSize: size, weight: size >= 14 ? .medium : .regular)
        l.textColor = color
        l.lineBreakMode = .byWordWrapping
        l.maximumNumberOfLines = 0
        l.preferredMaxLayoutWidth = width
        l.sizeToFit()
        if width > 0 {
            let size = l.cell!.cellSize(forBounds: CGRect(x: 0, y: 0, width: width, height: 1000))
            l.setFrameSize(NSSize(width: width, height: ceil(size.height)))
        }
        l.setFrameOrigin(NSPoint(x: x, y: y))
        view.addSubview(l)
        return l
    }

    private func button(_ name: String, _ frame: CGRect, in view: NSView, tint: NSColor,
                        action: (() -> Void)?) -> Click {
        let b = Click(frame: frame)
        b.title = ""
        b.isBordered = false
        b.focusRingType = .none
        b.setAccessibilityLabel(name)
        b.wantsLayer = true
        b.layer?.cornerRadius = 7
        b.layer?.backgroundColor = tint.cgColor
        b.perform = action
        b.target = b
        b.action = #selector(Click.clicked)
        view.addSubview(b)
        return b
    }

    func show(_ card: Card?, at rect: CGRect) {
        if card == nil && state == nil && !isVisible { return }
        if card?.check == .closed && state == card && rect == caret && isVisible { return }
        if card != state { expanded = nil }
        state = card
        caret = rect
        guard let card else { orderOut(nil); contentView = nil; return }
        ignoresMouseEvents = card.check == .closed
        guard let primary = NSScreen.screens.first else { return }
        let top = primary.frame.maxY - rect.minY
        let point = CGPoint(x: rect.midX, y: top - rect.height / 2)
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }) else {
            orderOut(nil); return
        }
        let safe = screen.visibleFrame.insetBy(dx: 6, dy: 6)
        let above = safe.maxY - top - 7, below = top - rect.height - 7 - safe.minY
        let room = max(above, below)
        guard room >= stripHeight else { orderOut(nil); return }
        let body = Surface()
        body.wantsLayer = true
        body.layer?.backgroundColor = NSColor(srgbRed: 0.101, green: 0.118, blue: 0.153, alpha: 0.985).cgColor
        body.layer?.cornerRadius = 12
        body.layer?.cornerCurve = .continuous
        body.layer?.borderColor = NSColor.white.withAlphaComponent(0.18).cgColor
        body.layer?.borderWidth = 0.75
        let size: CGSize, anchor: CGFloat
        if case .results(let edits) = card.check, !edits.isEmpty {
            size = details(edits, body, min(426, safe.width), min(370, room))
            anchor = 32
        } else {
            (size, anchor) = compact(card, body, min(540, safe.width), right: safe.maxX - point.x)
        }
        let x = min(max(safe.minX, point.x - anchor), safe.maxX - size.width)
        let y = above >= size.height ? top + 7 : top - rect.height - size.height - 7
        let frame = NSRect(origin: NSPoint(x: round(x), y: round(y)), size: size)
        guard safe.insetBy(dx: -1, dy: -1).contains(frame) else { orderOut(nil); return }
        setFrame(frame, display: false)
        body.frame = CGRect(origin: .zero, size: size)
        contentView = body
        orderFrontRegardless()
        displayIfNeeded()
    }

    // Waiting, hints and one-line notices extend the idle strip horizontally.
    private func compact(_ card: Card, _ body: NSView, _ maxWidth: CGFloat, right: CGFloat) -> (CGSize, CGFloat) {
        let height = stripHeight
        let gap: CGFloat = 8
        let mark = NSImageView(frame: CGRect(x: gap, y: height / 2 - 10, width: 20, height: 20))
        mark.image = icon
        mark.imageScaling = .scaleProportionallyUpOrDown
        mark.contentTintColor = mint
        mark.setAccessibilityLabel("Wisp")
        body.addSubview(mark)
        let dot = NSView(frame: CGRect(x: mark.frame.maxX + gap, y: height / 2 - 3, width: 6, height: 6))
        dot.wantsLayer = true
        dot.layer?.cornerRadius = 3
        dot.layer?.backgroundColor = (recording ? NSColor.systemYellow : soft.withAlphaComponent(0.45)).cgColor
        dot.setAccessibilityElement(true)
        dot.setAccessibilityLabel(recording ? "按回车时在本机保存草稿" : "草稿记录已关闭")
        body.addSubview(dot)
        let statusWidth = dot.frame.maxX + gap
        // Keep the status group over the caret as suggestions appear and disappear.
        let anchor = statusWidth / 2
        if card.idle { return (NSSize(width: statusWidth, height: height), anchor) }

        let hints = Surface()
        let divider: CGFloat = 1
        let limit = maxWidth - statusWidth - divider
        var x = gap
        func append(_ text: String, size: CGFloat, color: NSColor) -> Bool {
            let field = label(text, size: size, color: color, in: hints, x: 0, y: 0)
            // Space the visible glyphs, excluding NSTextField padding and font side bearings.
            let glyphs = field.attributedStringValue.boundingRect(with: .zero, options: .usesDeviceMetrics)
            let ink = backingAlignedRect(glyphs, options: .alignAllEdgesOutward)
            let next = x + ink.width + gap
            guard ceil(next) <= limit else { field.removeFromSuperview(); return false }
            let y = text == "…" ? max(0, height / 2 + ink.midY - field.firstBaselineOffsetFromTop)
                                : floor((height - field.frame.height) / 2)
            field.setFrameOrigin(NSPoint(x: x - field.alignmentRectInsets.left - ink.minX, y: y))
            x = next
            return true
        }
        if card.pinyin { _ = append("拼音", size: 12, color: mint) }
        let values: [String]
        switch card.check {
        case .busy: values = ["正在检查语法…"]
        case .noEnglish: values = ["请先输入英文再检查语法"]
        case .failed: values = ["检查未完成，按 Tab 重试"]
        case .results: values = ["未发现明显的语法问题"]
        case .closed:
            switch card.notice {
            case .empty: values = ["暂无候选"]
            case .failed: values = ["提示未完成，按 Tab 重试"]
            case nil: values = card.waiting ? ["…"] : card.words
            }
        }
        for word in values {
            if !append(word, size: 14, color: .white) { break }
        }
        if card.check != .closed {
            let close = button("收起", CGRect(x: x, y: height / 2 - 10, width: 40, height: 20), in: hints, tint: wash, action: dismiss)
            _ = label("收起", size: 12, color: .white, in: close, x: 6, y: 2)
            x = close.frame.maxX + gap
        }
        // At the right screen edge grow to the left instead of moving the icon and dot.
        let width = statusWidth + divider + ceil(x)
        let extendLeft = width - anchor > right
        let ruleX = extendLeft ? ceil(x) : statusWidth
        if extendLeft {
            mark.frame.origin.x += width - statusWidth
            dot.frame.origin.x += width - statusWidth
        }
        let rule = NSView(frame: CGRect(x: ruleX, y: height / 2 - 7, width: divider, height: 14))
        rule.wantsLayer = true
        rule.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.17).cgColor
        body.addSubview(rule)
        hints.frame = CGRect(x: extendLeft ? 0 : rule.frame.maxX, y: 0, width: ceil(x), height: height)
        body.addSubview(hints)
        return (NSSize(width: width, height: height), extendLeft ? width - anchor : anchor)
    }

    private func details(_ edits: [Edit], _ body: NSView, _ w: CGFloat, _ h: CGFloat) -> CGSize {
        let title = "语法检查  ·  \(edits.count) 处"
        _ = label(recording ? title + "  ·  回车时保存" : title, size: 14, color: .white, in: body, x: 13, y: 10)
        let close = button("收起", CGRect(x: w - 56, y: 6, width: 49, height: 26), in: body, tint: wash, action: dismiss)
        _ = label("收起", size: 12, color: .white, in: close, x: 10, y: 5)
        guard h > 105 else { return NSSize(width: w, height: 39) }
        _ = label("原文", size: 12, color: soft, in: body, x: 15, y: 38)
        _ = label("建议", size: 12, color: soft, in: body, x: w / 2 + 14, y: 38)
        _ = label("点开看原因", size: 11, color: soft, in: body, x: w - 76, y: 39)
        let doc = Surface()
        var y: CGFloat = 0
        var selected: CGRect?
        for (i, edit) in edits.enumerated() {
            let open = expanded == i
            let row = button(edit.from + " → " + edit.to, CGRect(x: 0, y: y, width: w - 16, height: 30),
                             in: doc, tint: open ? mint.withAlphaComponent(0.11) : wash) { [weak self] in
                guard let self else { return }
                self.expanded = self.expanded == i ? nil : i
                self.show(self.state, at: self.caret)
            }
            let col = w / 2 - 36
            let a = label(edit.from, size: 14, color: .white, in: row, x: 7, y: 7, width: col)
            let b = label(edit.to, size: 14, color: mint, in: row, x: w / 2 + 6, y: 7, width: col)
            _ = label("→", size: 14, color: soft, in: row, x: w / 2 - 20, y: 7)
            _ = label(open ? "−" : "+", size: 13, color: soft, in: row, x: w - 36, y: 7)
            var bottom = max(a.frame.maxY, b.frame.maxY)
            if open {
                bottom = label(edit.why, size: 13, color: .white, in: row, x: 7, y: bottom + 6, width: w - 34).frame.maxY
            }
            row.setFrameSize(NSSize(width: w - 16, height: bottom + 7))
            if open { selected = row.frame }
            y = row.frame.maxY + 3
        }
        let height = min(h - 70, y)
        let scroll = NSScrollView(frame: CGRect(x: 8, y: 61, width: w - 16, height: height))
        scroll.drawsBackground = false
        scroll.scrollerStyle = .overlay
        scroll.hasVerticalScroller = y > height
        doc.frame = CGRect(x: 0, y: 0, width: w - 16, height: y)
        scroll.documentView = doc
        body.addSubview(scroll)
        if let selected { doc.scrollToVisible(selected) }
        return NSSize(width: w, height: height + 70)
    }
}
