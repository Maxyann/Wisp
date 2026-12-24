import AppKit
import Carbon.HIToolbox

// Only the CLI companion owns a receiver. The input source just sends signals.
extension Signal {
    static var enabledSource: TISInputSource? {
        let query = [kTISPropertyInputSourceID: bundle] as CFDictionary
        guard let list = TISCreateInputSourceList(query, false)?.takeRetainedValue() else { return nil }
        return (list as! [TISInputSource]).first
    }

    // Exactly one assistant per user. No payload is accepted from any process.
    static var receive: ((Signal) -> Void)?
    static func listen(_ action: @escaping (Signal) -> Void) -> CFMessagePort? {
        guard let port = CFMessagePortCreateLocal(nil, name, { _, id, data, _ in
            guard data == nil || CFDataGetLength(data) == 0 else { return nil }
            if let signal = Signal(rawValue: id) { Signal.receive?(signal) }
            return nil
        }, nil, nil) else { return nil }
        receive = action
        CFMessagePortSetDispatchQueue(port, .main)
        return port
    }
}

protocol Inference: EngineStatus {
    func prepare()
    func request(_ data: Data, instructions: String, timeout: Double, done: @escaping (Data?) -> Void)
    func cancel()
}
extension Pi: Inference {}

struct Card: Equatable {
    enum Check: Equatable { case closed, busy, results([Edit]), failed, noEnglish }
    var check = Check.closed
    var words: [String] = []
    var waiting = false
    var canTogglePinyin = false
    var pinyin = false
}

/// All editor reads and UI updates happen on the companion's main queue.
/// A keyboard signal carries no draft. Only a verified focused field can provide one.
final class Assistant {
    static func start(reader: FocusReader, engine: Pi, enabled: Bool, activity: Activity? = nil) -> (() -> Void)? {
        let panel = HintPanel()
        panel.recording = activity?.save != nil
        let assistant = Assistant(read: { includeText in
            guard enabled, Signal.selected, AXIsProcessTrusted() else {
                reader.releaseBrowser()
                return nil
            }
            let capture = reader.capture(includeText: includeText)
            return !includeText || Signal.selected ? capture : nil
        }, engine: engine, activity: activity, display: panel.show)
        panel.check = { [weak assistant] in assistant?.toggleCheck() }
        panel.pinyin = { [weak assistant] in assistant?.togglePinyin() }
        guard let port = Signal.listen({ signal in
            if signal == .dismiss { reader.releaseBrowser() }
            assistant.handle(signal)
        }) else { return nil }
        return {
            CFMessagePortInvalidate(port)
            Signal.receive = nil
            assistant.stop()
        }
    }

    private let read: (Bool) -> Capture?
    private let engine: Inference
    private let activity: Activity?
    private let options: RunOptions
    private let display: (Card?, CGRect) -> Void
    private var pending: DispatchWorkItem?
    private var poll: Timer?
    private var sourceChange: NSObjectProtocol?
    private var generation = 0
    private lazy var observation = FieldObservation { [weak self] value in
        if value { self?.tick() }
    }
    private var baseline: Capture? {
        didSet {
            if baseline?.field != oldValue?.field || baseline?.count == 0 || baseline?.composing == true {
                lastDraft = nil
            }
            observation.watch(baseline?.field)
        }
    }
    private var lastDraft: String?
    private var snapshot: Capture?
    private var hiddenUntil: TimeInterval?
    private var card = Card()

    init(read: @escaping (Bool) -> Capture?, engine: Inference, activity: Activity? = nil,
         display: @escaping (Card?, CGRect) -> Void) {
        self.read = read
        self.engine = engine
        self.activity = activity
        self.options = activity?.options ?? RunOptions()
        self.display = display
        // Register the focused field before the first timer tick. InputMethodKit
        // may deliver neither activation nor edits just after a source switch.
        let name = Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String)
        sourceChange = DistributedNotificationCenter.default().addObserver(
            forName: name, object: nil, queue: .main
        ) { [weak self] _ in self?.prime() }
        prime()
        poll = Timer.scheduledTimer(withTimeInterval: 0.16, repeats: true) { [weak self] _ in self?.tick() }
    }
    deinit { stopObserving() }
    func stop() { stopObserving(); reset() }

    private func stopObserving() {
        poll?.invalidate()
        if let sourceChange { DistributedNotificationCenter.default().removeObserver(sourceChange) }
        sourceChange = nil
    }

    // A source notification is not evidence of typing. Only establish metadata,
    // without overwriting an observed edit on a duplicate notification.
    private func prime() {
        let current = read(false)
        if let current, let baseline, CFEqual(current.field, baseline.field) { return }
        if baseline != nil { reset() }
        baseline = current
        if current == nil { retryFocus() }
    }

    // WebKit may publish its focused element just after activation. Only
    // establish a baseline here, never treat delayed focus as a new edit.
    private func retryFocus() {
        let token = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.035) { [weak self] in
            guard let self, self.generation == token, self.baseline == nil else { return }
            self.baseline = self.read(false)
        }
    }

    private func cancel() {
        generation &+= 1
        pending?.cancel()
        pending = nil
        activity?.finish(.cancelled)
        engine.cancel()
        card.waiting = false
    }

    func reset() {
        clear()
        baseline = nil
        display(nil, .zero)
    }

    private func clear() {
        cancel()
        snapshot = nil
        hiddenUntil = nil
        card = Card()
    }

    func handle(_ signal: Signal) {
        // For an edit in a known field, the verified read already contains
        // the metadata. Avoid two AX round trips while rapid edits are pending.
        let recordingEdit = signal == .edit && activity?.save != nil && baseline != nil
        let draft = recordingEdit ? read(true) : nil
        let initial = signal == .dismiss ? nil : draft ?? read(false)
        // An activation can arrive after the poll already saw the first edit.
        if signal == .activate, pending != nil, let initial, baseline?.sameTextPosition(initial) == true { return }
        begin(initial, edited: signal == .edit)
        if initial == nil { retryFocus() }
    }

    private func begin(_ initial: Capture?, edited: Bool) {
        let changed = initial.map { baseline?.sameTextPosition($0) == false } ?? false
        clear()
        baseline = initial
        guard let initial, !initial.composing, edited else {
            display(nil, .zero)
            return
        }
        activity?.edit()
        if activity?.save != nil { recordEdit(initial, changed: changed) }
        // The button needs only metadata. Local history never starts a request.
        if initial.count > 0 && initial.count <= Draft.limit && initial.caret.height > 0 {
            snapshot = initial
            display(card, initial.caret)
        } else {
            display(nil, .zero)
        }
        settle(initial.field)
    }

    private func recordEdit(_ initial: Capture, changed: Bool) {
        if initial.count > 0 && changed {
            if initial.metadataOnly { sample(initial.field) } else { remember(initial) }
            return
        }
        // IMK can arrive just before the host applies an edit. Recheck only
        // the same field, unless dismissed or superseded in the meantime.
        let token = generation, field = initial.field
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.005) { [weak self] in
            guard let self, self.generation == token else { return }
            self.sample(field)
        }
    }

    private func sample(_ field: AXUIElement) {
        guard let c = read(true), CFEqual(c.field, field) else { return }
        remember(c)
    }

    private func remember(_ c: Capture) {
        guard let save = activity?.save, let baseline, CFEqual(c.field, baseline.field),
              !c.composing, !c.metadataOnly, c.caret.height > 0 else { return }
        let text = c.before + c.after
        guard text != lastDraft else { return }
        guard Draft.allowed(text) else { lastDraft = nil; return }
        lastDraft = text
        save(DraftVersion(time: Date(), text: text))
    }

    private func settle(_ field: AXUIElement, deadline: TimeInterval? = nil) {
        let token = generation
        let job = DispatchWorkItem { [weak self] in
            guard let self, token == self.generation else { return }
            self.pending = nil
            guard let c = self.read(true), CFEqual(c.field, field), !c.composing else { self.reset(); return }
            if c.waitingForCaret {
                let now = ProcessInfo.processInfo.systemUptime
                if let deadline, now >= deadline { self.reset(); return }
                // Warm only an empty Pi process. No payload until a valid caret,
                // safe bounded text and the original field have all been verified.
                if deadline == nil && c.count <= Draft.limit { self.engine.prepare() }
                self.settle(field, deadline: deadline ?? now + 3)
                return
            }
            guard !c.metadataOnly, c.caret.height > 0, Draft.allowed(c.before + c.after) else { self.reset(); return }
            self.remember(c)
            self.snapshot = c
            self.suggest(c, pinyin: false)
        }
        pending = job
        let delay = deadline == nil ? Double(options.pauseMS) / 1000 : 0.10
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: job)
    }

    // Reconnecting after a companion restart can lose the first IMK signal.
    // Only a length change in the same verified field can recover an idle session.
    func tick() {
        if snapshot != nil && pending == nil { refresh(recover: true); return }
        let previous = baseline
        let now = read(false)
        if let previous, let now, CFEqual(previous.field, now.field), !previous.composing && !now.composing {
            if now.count != previous.count { begin(now, edited: true); return }
        } else if pending != nil { reset() }
        baseline = now
    }

    // A reply or a click is valid only for the same field, insertion point and text.
    @discardableResult func refresh(recover: Bool = false) -> Capture? {
        guard let old = snapshot, let c = read(true), !c.composing, CFEqual(old.field, c.field)
        else { reset(); return nil }
        let now = ProcessInfo.processInfo.systemUptime
        if let hiddenUntil, now >= hiddenUntil { reset(); return nil }
        guard old.sameTextPosition(c) else {
            // A late reply can observe the last edit before the polling timer.
            // Schedule that edit instead of losing both it and the obsolete reply.
            if recover && (old.count != c.count ||
                (!old.metadataOnly && !c.metadataOnly && old.before + old.after != c.before + c.after)) {
                begin(c, edited: true)
            }
            else { reset() }
            return nil
        }
        if recover && c.waitingForCaret && !old.metadataOnly {
            if hiddenUntil == nil {
                hiddenUntil = now + 3
                display(nil, .zero)
            }
            return nil
        }
        guard !c.metadataOnly, c.caret.height > 0 else { reset(); return nil }
        remember(c)
        snapshot = c
        if hiddenUntil != nil || old.caret != c.caret { display(card, c.caret) }
        hiddenUntil = nil
        return c
    }

    private func suggest(_ c: Capture, pinyin: Bool, retry: Bool = true) {
        let hint = Hint(before: c.before, after: c.after, draft: true, pinyin: pinyin)
        card = Card(waiting: hint != nil, canTogglePinyin: hint?.mode == .prefix || pinyin, pinyin: pinyin)
        display(card, c.caret)
        guard let hint else { engine.cancel(); return } // Keep the grammar button after a period or space.
        let token = generation
        let timeout = Double(options.timeoutMS) / 1000
        activity?.start(hint.mode.rawValue, timeout: timeout, warm: engine.ready, retry: !retry)
        engine.request(hint.input, instructions: Hint.instructions, timeout: timeout) { [weak self] data in
            guard let self, token == self.generation else { return }
            self.activity?.received()
            if data == nil { self.activity?.failed(self.engine.failure) }
            self.card.waiting = false
            let words = data.flatMap(hint.parsed)
            self.card.words = words ?? []
            if hint.mode == .ambiguous && self.card.words.isEmpty { self.card.canTogglePinyin = true }
            guard let current = self.refresh(recover: true) else { self.activity?.finish(.stale); return }
            // Retry a transport failure only, never pressure the model to guess
            // when it returned no suitable candidates.
            if data == nil && retry {
                self.suggest(current, pinyin: pinyin, retry: false)
                return
            }
            self.display(self.card, current.caret)
            self.activity?.finish(words == nil ? .invalid : self.card.words.isEmpty ? .empty : .ok,
                                  results: self.card.words.count)
        }
    }

    func togglePinyin() {
        guard card.canTogglePinyin, card.check == .closed, let c = refresh() else { return }
        cancel()
        activity?.edit()
        suggest(c, pinyin: !card.pinyin)
    }

    func toggleCheck() {
        guard let c = refresh() else { return }
        cancel()
        if card.check != .closed {
            card.check = .closed
            display(card, c.caret)
            return
        }
        let text = c.before + c.after
        guard Draft.allowed(text) else { reset(); return }
        guard let payload = Review.payload(text) else {
            card.check = .noEnglish
            display(card, c.caret)
            return
        }
        card.check = .busy
        display(card, c.caret)
        let token = generation
        let timeout = 16.0
        activity?.edit()
        activity?.start("grammar", timeout: timeout, warm: false)
        engine.request(payload, instructions: Review.instructions, timeout: timeout) { [weak self] data in
            guard let self, token == self.generation else { return }
            self.activity?.received()
            if data == nil { self.activity?.failed(self.engine.failure) }
            let edits = Review.parse(data, in: text)
            self.card.check = edits.map(Card.Check.results) ?? .failed
            guard let current = self.refresh(recover: true) else { self.activity?.finish(.stale); return }
            self.display(self.card, current.caret)
            self.activity?.finish(edits == nil ? .invalid : .ok, results: edits?.count ?? 0)
        }
    }
}
