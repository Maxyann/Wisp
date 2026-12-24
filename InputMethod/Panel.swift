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

    var check: (() -> Void)?
    var pinyin: (() -> Void)?
    var recording = false
    private var state: Card?
    private var caret = CGRect.zero
    private var expanded: Int?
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
        if card?.check == .closed && state == card && rect == caret && isVisible { return }
        if card != state { expanded = nil }
        state = card
        caret = rect
        guard let card else { orderOut(nil); contentView = nil; return }
        guard let primary = NSScreen.screens.first else { return }
        let top = primary.frame.maxY - rect.minY
        let point = CGPoint(x: rect.midX, y: top - rect.height / 2)
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }) else {
            orderOut(nil); return
        }
        let safe = screen.visibleFrame.insetBy(dx: 6, dy: 6)
        let above = safe.maxY - top - 7, below = top - rect.height - 7 - safe.minY
        let room = max(above, below)
        guard room >= 36 else { orderOut(nil); return }
        let body = Surface()
        body.wantsLayer = true
        body.layer?.backgroundColor = NSColor(srgbRed: 0.101, green: 0.118, blue: 0.153, alpha: 0.985).cgColor
        body.layer?.cornerRadius = 12
        body.layer?.cornerCurve = .continuous
        body.layer?.borderColor = NSColor.white.withAlphaComponent(0.18).cgColor
        body.layer?.borderWidth = 0.75
        let size = card.check == .closed
            ? compact(card, body, min(540, safe.width))
            : details(card, body, min(426, safe.width), min(370, room))
        let x = min(max(safe.minX, point.x - 32), safe.maxX - size.width)
        let y = above >= size.height ? top + 7 : top - rect.height - size.height - 7
        let frame = NSRect(origin: NSPoint(x: round(x), y: round(y)), size: size)
        guard safe.insetBy(dx: -1, dy: -1).contains(frame) else { orderOut(nil); return }
        setFrame(frame, display: false)
        body.frame = CGRect(origin: .zero, size: size)
        contentView = body
        orderFrontRegardless()
        displayIfNeeded()
    }

    private func compact(_ card: Card, _ body: NSView, _ maxWidth: CGFloat) -> CGSize {
        let grammar = button("检查语法", CGRect(x: 5, y: 5, width: 59, height: 26),
                             in: body, tint: mint.withAlphaComponent(0.14), action: check)
        _ = label("✓ 语法", size: 13, color: mint, in: grammar, x: 8, y: 4)
        var x: CGFloat = 64
        if card.canTogglePinyin {
            let mode = button("切换拼音解读", CGRect(x: x + 4, y: 5, width: 27, height: 26),
                              in: body, tint: card.pinyin ? mint : wash, action: pinyin)
            _ = label("拼", size: 13, color: card.pinyin ? .black : soft, in: mode, x: 5, y: 4)
            x += 31
        }
        for word in card.waiting ? ["…"] : card.words {
            let l = label(word, size: 15, color: .white, in: body, x: x + 11, y: 8)
            guard l.frame.maxX + 10 <= maxWidth else { l.removeFromSuperview(); break }
            x = l.frame.maxX + 4
        }
        if recording {
            let dot = label("●", size: 10, color: .systemOrange, in: body, x: x + 6, y: 11)
            dot.toolTip = "正在本机记录草稿"
            dot.setAccessibilityLabel("正在本机记录草稿")
            x = dot.frame.maxX + 4
        }
        return NSSize(width: ceil(x) + 5, height: 36)
    }

    private func details(_ card: Card, _ body: NSView, _ w: CGFloat, _ h: CGFloat) -> CGSize {
        let title: String
        var edits = [Edit]()
        switch card.check {
        case .busy: title = "正在检查语法…"
        case .noEnglish: title = "请先输入英文再检查语法"
        case .failed: title = "检查未完成，请收起后重试"
        case .results(let items):
            edits = items
            title = items.isEmpty ? "未发现明显的语法问题" : "语法检查  ·  \(items.count) 处"
        case .closed: return .zero
        }
        _ = label(recording ? title + "  ·  本机记录中" : title, size: 14, color: .white, in: body, x: 13, y: 10)
        let close = button("收起", CGRect(x: w - 56, y: 6, width: 49, height: 26), in: body, tint: wash, action: check)
        _ = label("收起", size: 12, color: .white, in: close, x: 10, y: 5)
        guard !edits.isEmpty, h > 105 else { return NSSize(width: w, height: 39) }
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
