import AppKit
import Carbon.HIToolbox

/// A Tab probe must not wait behind an Accessibility call to the same
/// editor that is currently blocked in its input method.
final class TabAvailability {
    private let lock = NSLock()
    private var current = Signal.Route.pass
    private var revision = 0
    private var deadline: TimeInterval?

    var route: Signal.Route { lock.withLock { current } }

    func update(_ route: Signal.Route, sameField: Bool) {
        lock.withLock {
            if !sameField || current != route {
                revision &+= 1
                deadline = nil
            }
            current = route
        }
    }

    // One short-lived, field-bound handoff per probe. No AX on this queue.
    func probe(now: TimeInterval) -> Signal.Route {
        lock.withLock {
            deadline = current == .pass ? nil : now + 0.25
            return current
        }
    }

    func claim(_ route: Signal.Route, now: TimeInterval) -> Int? {
        lock.withLock {
            guard current == route, let deadline, now < deadline else { return nil }
            self.deadline = nil
            return revision
        }
    }

    func valid(_ token: Int) -> Bool {
        lock.withLock { revision == token }
    }
}

// Only the CLI companion owns a receiver. The input source just sends signals.
extension Signal {
    static var enabledSource: TISInputSource? {
        let query = [kTISPropertyInputSourceID: bundle] as CFDictionary
        guard let list = TISCreateInputSourceList(query, false)?.takeRetainedValue() else { return nil }
        return (list as! [TISInputSource]).first
    }

    // Exactly one assistant per user. Only a located Tab accepts geometry.
    static var receive: ((Signal) -> Void)?
    private static var receiveCaret: ((InputCaret) -> Void)?
    private static let inbox = DispatchQueue(label: "Wisp.signals", qos: .userInteractive)
    private static var tabReady: TabAvailability?
    static func listen(availability: TabAvailability, endpoint: CFString = name, locate: ((InputCaret) -> Void)? = nil,
                       _ action: @escaping (Signal) -> Void) -> CFMessagePort? {
        guard let port = CFMessagePortCreateLocal(nil, endpoint, { _, id, data, _ in
            let length = data.map(CFDataGetLength) ?? 0
            guard let ready = Signal.tabReady, length == 0 || id == Signal.locatedTab else { return nil }
            // The host may be waiting for IMK. Only consult cached metadata
            // here. The subsequent one-way signal revalidates the actual field.
            if id == Signal.tabProbe {
                let route = ready.probe(now: ProcessInfo.processInfo.systemUptime)
                return Unmanaged.passRetained(Data([route.rawValue]) as CFData)
            }
            if id == Signal.locatedTab || id == Signal.tab.rawValue {
                let located = id == Signal.locatedTab
                guard length == (located ? InputCaret.packetSize : 0) else { return nil }
                let caret = located ? data.flatMap { InputCaret(packet: $0 as Data) } : nil
                guard !located || caret != nil,
                      let token = ready.claim(located ? .locate : .ready, now: ProcessInfo.processInfo.systemUptime)
                else { return nil }
                DispatchQueue.main.async {
                    guard ready.valid(token) else { return }
                    if let caret { Signal.receiveCaret?(caret) }
                    else { Signal.receive?(.tab) }
                }
            } else if let signal = Signal(rawValue: id) {
                DispatchQueue.main.async { Signal.receive?(signal) }
            }
            return nil
        }, nil, nil) else { return nil }
        inbox.sync { tabReady = availability }
        receive = action
        receiveCaret = locate
        CFMessagePortSetDispatchQueue(port, inbox)
        return port
    }
    static func stopListening(_ port: CFMessagePort) {
        CFMessagePortInvalidate(port)
        receive = nil
        receiveCaret = nil
        inbox.sync {
            tabReady?.update(.pass, sameField: false)
            tabReady = nil
        }
    }
}

protocol Inference: EngineStatus {
    func request(_ data: Data, instructions: String, timeout: Double, done: @escaping (Data?) -> Void)
    func cancel()
}
extension Pi: Inference {}

struct Card: Equatable {
    enum Check: Equatable { case closed, busy, results([Edit]), failed, noEnglish }
    var check = Check.closed
    var words: [String] = []
    var waiting = false
    var pinyin = false
    enum Notice { case empty, failed }
    var notice: Notice?
    var idle: Bool { self == Card() }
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
            guard !includeText || (Signal.selected && !IsSecureEventInputEnabled()) else { return nil }
            return capture
        }, engine: engine, activity: activity, display: panel.show)
        panel.dismiss = { [weak assistant] in assistant?.closeHint() }
        // Keep the active app's accessibility bridge warm across navigation.
        // The reader releases it on app/source change and when we stop.
        guard let port = Signal.listen(availability: assistant.availability, locate: { caret in
            assistant.handleLocatedTab(caret, reader: reader)
        }, { signal in
            if signal != .activate { reader.clearCaret() }
            assistant.handle(signal)
        }) else { return nil }
        // Refresh the cached Tab route immediately on an app switch. The
        // regular poll still handles clients that omit focus notifications.
        let workspace = NSWorkspace.shared.notificationCenter
        let activation = workspace.addObserver(forName: NSWorkspace.didActivateApplicationNotification,
                                               object: nil, queue: .main) { [weak assistant] _ in
            assistant?.prime()
        }
        return {
            workspace.removeObserver(activation)
            Signal.stopListening(port)
            assistant.stop()
            reader.releaseBrowser()
        }
    }

    private let read: (Bool) -> Capture?
    private let engine: Inference
    private let activity: Activity?
    private let options: RunOptions
    private let display: (Card?, CGRect) -> Void
    private var poll: Timer?
    private var sourceChange: NSObjectProtocol?
    private var generation = 0
    private lazy var observation = FieldObservation { [weak self] value in
        if value { self?.tick() }
    }
    private lazy var editorTab = EditorTab { [weak self] in self?.handleEditorTab() ?? false }
    let availability = TabAvailability()
    private var baseline: Capture? {
        didSet {
            observation.watch(baseline?.field)
            let filtered = editorTab.watch(canTab ? baseline?.tabFilterPID : nil)
            let usable = canTab && !filtered
            let route: Signal.Route = baseline?.nativePosition == nil ? .ready : .locate
            let same = oldValue?.field == baseline?.field && oldValue?.nativePosition == baseline?.nativePosition
            availability.update(usable ? route : .pass, sameField: same)
        }
    }
    // A Tab may inspect a pre-existing field. It must never count as a
    // recorded edit, or replace what Return would save.
    private var snapshot: Capture?
    private var historyDraft: Capture?
    private var awaitingCaret = false
    private var reconnectUntil: TimeInterval = 0
    // AX can report Return's effect before IMK delivers the corresponding signal.
    private var beforeReturn: (draft: Capture, until: TimeInterval)?
    private var entryDraft: Capture? {
        if let beforeReturn, ProcessInfo.processInfo.systemUptime < beforeReturn.until { return beforeReturn.draft }
        return historyDraft
    }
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

    // IMK checks this without an AX round trip while handling the key.
    var canTab: Bool {
        guard let baseline else { return false }
        return !baseline.composing && baseline.cursor > 0 && baseline.count > 0
    }

    func handleLocatedTab(_ caret: InputCaret, reader: FocusReader) {
        guard availability.route == .locate, reader.locate(caret, in: baseline) else { return }
        handle(.tab)
    }

    // Recheck the live control on Tab. An OpenCode completion list or shell
    // can have taken focus since the last poll, even within the same process.
    func handleEditorTab() -> Bool {
        guard let prior = baseline, let pid = prior.tabFilterPID,
              let current = read(false), current.tabFilterPID == pid,
              CFEqual(prior.field, current.field), current.cursor > 0, !current.composing else { return false }
        // Release the host's event stream before reading text or starting Pi.
        let token = generation
        DispatchQueue.main.async { [weak self] in
            guard let self, self.generation == token else { return }
            self.handle(.tab)
        }
        return true
    }

    private func status(_ c: Capture?) {
        guard let c, !c.composing, c.caret.height > 0 else { display(nil, .zero); return }
        display(Card(), c.caret)
    }

    // A source change or editor activation can show the status icon, never
    // candidates. Duplicate activation must not cancel a live Tab request.
    private func prime() {
        let current = read(false)
        if let current, let baseline, CFEqual(current.field, baseline.field) { return }
        if baseline != nil { clear() }
        baseline = current
        status(current)
        if current == nil { retryFocus() }
    }

    private func retryFocus() {
        let token = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.035) { [weak self] in
            guard let self, self.generation == token, self.baseline == nil else { return }
            self.baseline = self.read(false)
            self.status(self.baseline)
        }
    }

    private func cancel() {
        generation &+= 1
        activity?.finish(.cancelled)
        engine.cancel()
        snapshot = nil
        awaitingCaret = false
        reconnectUntil = 0
        hiddenUntil = nil
        card = Card()
    }

    func closeHint() {
        cancel()
        status(baseline)
    }

    func reset() {
        clear()
        baseline = nil
        display(nil, .zero)
    }

    private func clear() {
        cancel()
        historyDraft = nil
        beforeReturn = nil
    }

    func handle(_ signal: Signal) {
        switch signal {
        case .activate: prime()
        case .enter:
            saveOnEnter()
            reset()
            retryFocus()
        case .dismiss:
            reset()
            retryFocus()
        case .tab: requestAtCursor()
        case .edit:
            // For opt-in history, read the verified current draft as soon as
            // possible in case Return immediately clears the host editor.
            let draft = activity?.save != nil && baseline != nil ? read(true) : nil
            let initial = draft ?? read(false)
            beginEdit(initial)
            if initial == nil { retryFocus() }
        }
    }

    private func beginEdit(_ initial: Capture?, observed: Bool = false) {
        let previous = entryDraft
        let changed = initial.map { baseline?.sameTextPosition($0) == false } ?? false
        clear()
        baseline = initial
        status(initial)
        guard activity?.save != nil, let initial, !initial.composing else { return }
        // Only an observed clear can precede a pending Return. A directly
        // reported deletion must still disarm the old draft.
        if observed && initial.count == 0 {
            rememberReturn(initial, after: previous)
            return
        }
        if !initial.metadataOnly, initial.caret.height > 0, Draft.allowed(initial.before + initial.after) {
            historyDraft = initial
        }
        if initial.metadataOnly || !changed || initial.count == 0 {
            prepareEntry(initial, changed: changed)
        }
        // A late edit signal can already see the paragraph added by Return.
        if let historyDraft { rememberReturn(historyDraft, after: previous) }
    }

    private func prepareEntry(_ initial: Capture, changed: Bool) {
        if initial.count > 0 && changed {
            sample(initial.field)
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
        // An unverified edit must never fall back to the preceding draft when
        // the host subsequently clears its input on Return.
        let previous = entryDraft
        historyDraft = nil
        beforeReturn = nil
        guard let c = read(true), CFEqual(c.field, field), !c.composing, !c.metadataOnly,
              c.caret.height > 0, Draft.allowed(c.before + c.after) else { return }
        historyDraft = c
        rememberReturn(c, after: previous)
    }

    private func returnEffect(_ live: Capture, on draft: Capture) -> Bool {
        if live.count == 0 { return live.before.isEmpty && live.after.isEmpty }
        guard !live.metadataOnly, live.caret.height > 0 else { return false }
        let text = draft.before + draft.after
        let current = live.before + live.after
        // WebKit can expose an extra empty paragraph at the end of a rich editor.
        return ["\n", "\r", "\r\n"].contains { current == draft.before + $0 + draft.after }
            || (draft.after.isEmpty && current == text + "\n\n")
    }

    // A delayed resample can race the same Return as an AX notification.
    // Keep the exact verified draft, never strip newlines from arbitrary text.
    private func rememberReturn(_ change: Capture, after previous: Capture?) {
        guard let previous, CFEqual(previous.field, change.field),
              returnEffect(change, on: previous) else { return }
        beforeReturn = (previous, ProcessInfo.processInfo.systemUptime + 0.2)
    }

    private func saveOnEnter() {
        guard let save = activity?.save, let draft = entryDraft,
              !draft.metadataOnly, !draft.composing, draft.caret.height > 0, let baseline,
              CFEqual(baseline.field, draft.field), Draft.allowed(draft.before + draft.after),
              let live = read(true), CFEqual(live.field, draft.field),
              !live.composing, !live.metadataOnly else { return }
        let text = draft.before + draft.after
        let unchanged = live.caret.height > 0 && live.before + live.after == text
        guard unchanged || returnEffect(live, on: draft) else { return }
        save(DraftVersion(time: Date(), text: text, trigger: "enter"))
    }

    // At most once per Tab, follow a remounted ProseMirror control in the
    // same window. Do not compare text until the new, focused control has
    // independently passed policy, geometry, selection and length checks.
    private func reconnect(_ current: Capture) -> Capture? {
        guard ProcessInfo.processInfo.systemUptime < reconnectUntil,
              let old = snapshot, let anchor = old.composer, !old.metadataOnly,
              !CFEqual(old.field, current.field), current.composer == anchor,
              current.count == old.count, current.cursor == old.cursor, !current.composing,
              Draft.allowed(old.before + old.after),
              let live = read(true), CFEqual(live.field, current.field), live.composer == anchor,
              !live.composing, !live.metadataOnly, live.caret.height > 0,
              live.count == old.count, live.cursor == old.cursor,
              live.before == old.before, live.after == old.after else { return nil }
        reconnectUntil = 0
        beforeReturn = nil
        if let draft = historyDraft, draft.sameTextPosition(old) { historyDraft = live }
        baseline = live
        snapshot = live
        return live
    }

    // A failed range read drops the reader's field binding. Rebind using
    // metadata and retry only if the original control is still focused.
    private func verifiedDraft(in field: AXUIElement) -> Capture? {
        if let c = read(true), CFEqual(c.field, field), !c.composing { return c }
        let current = read(false)
        if let current, CFEqual(current.field, field), !current.composing,
           let c = read(true), CFEqual(c.field, field), !c.composing { return c }
        if let current, let live = reconnect(current) { return live }
        clear()
        baseline = current
        status(current)
        if current == nil { retryFocus() }
        return nil
    }

    // This is the only way to start a hint. There is no edit debounce.
    private func requestAtCursor() {
        cancel()
        activity?.edit()
        let previous = baseline
        guard let c = read(false), !c.composing, c.cursor > 0,
              previous.map({ CFEqual($0.field, c.field) }) ?? true,
              previous?.nativePosition == nil || (previous?.sameTextPosition(c) == true && c.caret.height > 0)
        else { reset(); return }
        baseline = c
        snapshot = c
        awaitingCaret = true
        resolveTab()
    }

    private func resolveTab() {
        guard let c = refresh() else { return }
        awaitingCaret = false
        guard let request = TabRequest(before: c.before, after: c.after) else { closeHint(); return }
        if c.composer != nil { reconnectUntil = ProcessInfo.processInfo.systemUptime + 0.8 }
        switch request {
        case .word(let hint): suggest(hint, at: c)
        case .grammar(let text): check(text, at: c)
        }
    }

    func tick() {
        if let beforeReturn, ProcessInfo.processInfo.systemUptime >= beforeReturn.until { self.beforeReturn = nil }
        if awaitingCaret { resolveTab(); return }
        if snapshot != nil { refresh(); return }
        // Polling keeps the icon aligned and recovers missed edits for local
        // history. A change is never permission to ask the model.
        let previous = baseline
        let now = read(false)
        if let previous, let now, CFEqual(previous.field, now.field), !previous.composing && !now.composing {
            if now.count != previous.count { beginEdit(now, observed: true); return }
            if now.cursor != previous.cursor {
                clear()
            }
        } else if previous != nil {
            clear()
        }
        baseline = now
        status(now)
    }

    @discardableResult func refresh() -> Capture? {
        guard let field = snapshot?.field, let c = verifiedDraft(in: field),
              let old = snapshot else { return nil }
        let now = ProcessInfo.processInfo.systemUptime
        if let hiddenUntil, now >= hiddenUntil { closeHint(); return nil }
        guard old.sameTextPosition(c) else {
            if old.count != c.count ||
                (!old.metadataOnly && !c.metadataOnly && old.before + old.after != c.before + c.after) {
                beginEdit(c, observed: true)
            } else {
                clear()
                baseline = c
                status(c)
            }
            return nil
        }
        if c.waitingForCaret {
            if hiddenUntil == nil {
                hiddenUntil = now + 3
                display(nil, .zero)
            }
            return nil
        }
        guard !c.metadataOnly, c.caret.height > 0 else { reset(); return nil }
        baseline = c
        snapshot = c
        if !awaitingCaret && (hiddenUntil != nil || old.caret != c.caret) { display(card, c.caret) }
        hiddenUntil = nil
        return c
    }

    private func suggest(_ hint: Hint, at c: Capture, retry: Bool = true) {
        card = Card(waiting: true, pinyin: hint.mode == .pinyin)
        display(card, c.caret)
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
            if self.card.words.isEmpty { self.card.notice = words == nil ? .failed : .empty }
            guard let current = self.refresh() else { self.activity?.finish(.stale); return }
            // Retry a transport failure only, never pressure the model to guess
            // when it returned no suitable candidates.
            if data == nil && retry {
                self.suggest(hint, at: current, retry: false)
                return
            }
            self.display(self.card, current.caret)
            self.activity?.finish(words == nil ? .invalid : self.card.words.isEmpty ? .empty : .ok,
                                  results: self.card.words.count)
        }
    }

    private func check(_ text: String, at c: Capture) {
        guard let payload = Review.payload(text) else {
            card.check = .noEnglish
            display(card, c.caret)
            return
        }
        card.check = .busy
        display(card, c.caret)
        let token = generation
        let timeout = 16.0
        activity?.start("grammar", timeout: timeout, warm: false)
        engine.request(payload, instructions: Review.instructions, timeout: timeout) { [weak self] data in
            guard let self, token == self.generation else { return }
            self.activity?.received()
            if data == nil { self.activity?.failed(self.engine.failure) }
            let edits = Review.parse(data, in: text)
            self.card.check = edits.map(Card.Check.results) ?? .failed
            guard let current = self.refresh() else { self.activity?.finish(.stale); return }
            self.display(self.card, current.caret)
            self.activity?.finish(edits == nil ? .invalid : .ok, results: edits?.count ?? 0)
        }
    }
}
