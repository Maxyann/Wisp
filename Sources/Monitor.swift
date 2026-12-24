import AppKit

protocol Suggesting: EngineStatus {
    func prepare()
    func ask(_ hint: Hint, done: @escaping ([String]) -> Void)
    func cancel()
}
extension Suggesting { func prepare() {} }
extension Pi: Suggesting {}

/// All state changes, including the final focus check, are serialized on main.
final class Monitor {
    static let pause = 0.36
    let read: (_ includeText: Bool) -> Capture?
    private let engine: Suggesting
    private let activity: Activity?
    private let display: Displaying
    private var last: Capture?
    private var version = 0
    private var pending: DispatchWorkItem?
    private var poll: Timer?
    private lazy var observation = FieldObservation { [weak self] in self?.changed(value: $0) }
    private var activation: NSObjectProtocol?
    private var suggestions: [String] = []
    private var dirty = false
    private var requesting = false
    private var caretDeadline: TimeInterval?
    private var beforeComposition: (count: Int, cursor: Int)?

    init(read: @escaping (Bool) -> Capture?, engine: Suggesting, display: Displaying, activity: Activity? = nil) {
        self.read = read
        self.engine = engine
        self.display = display
        self.activity = activity
    }

    func start() {
        activation = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in
            self?.reset()
            self?.tick()
        }
        tick()
        poll = Timer.scheduledTimer(withTimeInterval: 0.095, repeats: true) { [weak self] _ in self?.tick() }
    }

    func stop() {
        poll?.invalidate()
        poll = nil
        if let activation { NSWorkspace.shared.notificationCenter.removeObserver(activation) }
        activation = nil
        reset()
    }

    func changed(value: Bool) {
        // A duplicate notification alone is not proof of an edit. Verify
        // against the field before interrupting a live request or subtitle.
        // During an observed edit, a replacement can keep the same length.
        let waiting = pending != nil || (caretDeadline != nil && !requesting && suggestions.isEmpty)
        guard value && waiting else { tick(); return }
        dirty = true
        invalidate()
    }

    private func invalidate() {
        version &+= 1
        caretDeadline = nil
        pending?.cancel()
        pending = nil
        requesting = false
        activity?.finish(.cancelled)
        engine.cancel()
        suggestions.removeAll()
        display.hide()
    }

    private func reset() {
        if last != nil || observation.watched != nil { invalidate() }
        last = nil
        beforeComposition = nil
        dirty = false
        observation.watch(nil)
    }

    func tick() {
        // At rest and during typing, only query control metadata. Check actual
        // text during a live request or hint to catch equal-length replacements
        // even when a host doesn't publish AXValueChanged.
        update(read(requesting || !suggestions.isEmpty))
    }

    private func waitForCaret() {
        guard caretDeadline == nil else { return }
        caretDeadline = ProcessInfo.processInfo.systemUptime + 3
        if requesting || !suggestions.isEmpty {
            display.hide()
        } else {
            engine.prepare()
        }
    }

    private func update(_ capture: Capture?) {
        guard let now = capture else { reset(); return }
        guard let previous = last, CFEqual(previous.field, now.field) else {
            reset()
            last = now  // Gaining focus alone never triggers a model request.
            observation.watch(now.field)
            return
        }
        let wasDirty = dirty
        dirty = false
        last = now
        if now.composing {
            if !previous.composing {
                beforeComposition = (previous.count,previous.cursor)
                invalidate()
            }
            return
        }
        if previous.composing {
            let base = beforeComposition
            beforeComposition = nil
            guard let base, base.count != now.count || base.cursor != now.cursor else { return }
        }
        if !wasDirty && previous.sameTextPosition(now) {
            if now.waitingForCaret && (requesting || !suggestions.isEmpty) {
                // Keep the verified snapshot for comparison on recovery. A
                // matching length alone must never restore a hidden subtitle.
                last = previous
                waitForCaret()
            }
            if let deadline = caretDeadline {
                if ProcessInfo.processInfo.systemUptime >= deadline {
                    invalidate()
                    last = now
                } else if !now.waitingForCaret {
                    caretDeadline = nil
                    if !suggestions.isEmpty {
                        display.show(suggestions, above: now.caret)
                    } else if !requesting {
                        request(now, token: version)
                    }
                }
                return
            }
            if previous.caret != now.caret && !suggestions.isEmpty {
                display.show(suggestions, above: now.caret)
            }
            return
        }
        invalidate()
        // A selection/caret move invalidates results, but does not imply typing.
        guard previous.count != now.count || previous.cursor == now.cursor else { return }
        guard now.cursor > 0 else { return }
        activity?.edit()
        let token = version
        let work = DispatchWorkItem { [weak self] in
            guard let self, token == self.version else { return }
            self.pending = nil
            if self.last?.waitingForCaret == true {
                // A Chromium renderer can need ~2 s to start returning bounds.
                // Keep just this completed pause, never a focus-only baseline.
                self.waitForCaret()
                return
            }
            self.request(now, token: token)
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.pause, execute: work)
    }

    private func request(_ expected: Capture, token: Int) {
        guard let verified = read(true) else { reset(); return }
        guard expected.sameTextPosition(verified) else {
            // Polls during the pause may have replaced last with metadata.
            // Compare with the edit that scheduled this request.
            last = expected
            update(verified)
            return
        }
        if verified.waitingForCaret {
            last = verified
            waitForCaret()
            return
        }
        guard !verified.metadataOnly, verified.caret.height > 0 else {
            engine.cancel()
            update(verified); return
        }
        guard let hint = Hint(before: verified.before, after: verified.after) else {
            engine.cancel(); return
        }
        last = verified
        requesting = true
        activity?.start(hint.mode.rawValue, timeout: Pi.classicTimeout, warm: engine.ready, classic: true)
        engine.ask(hint) { [weak self] words in
            guard let self, token == self.version else { return }
            self.activity?.received()
            if self.engine.failure != nil { self.activity?.failed(self.engine.failure) }
            guard let current = self.read(true) else { self.reset(); return }
            guard verified.sameTextPosition(current) else {
                self.activity?.finish(.stale)
                self.update(current); return
            }
            self.requesting = false
            self.activity?.finish(words.isEmpty ? .empty : .ok, results: words.count)
            if current.waitingForCaret && !words.isEmpty {
                self.suggestions = words
                self.update(current)
                return
            }
            self.caretDeadline = nil
            guard !current.metadataOnly, current.caret.height > 0 else { return }
            self.last = current
            guard !words.isEmpty else { return }
            self.suggestions = words
            self.display.show(words, above: current.caret)
        }
    }
}

// Observe only the verified editor. No values or key codes travel with these notifications.
final class FieldObservation {
    private var observer: AXObserver?
    private(set) var watched: AXUIElement?
    private let changed: (Bool) -> Void

    init(_ changed: @escaping (Bool) -> Void) { self.changed = changed }
    deinit { watch(nil) }

    // Watch only the current approved field. Polling covers apps that omit AX events.
    func watch(_ field: AXUIElement?) {
        if let field, let watched, CFEqual(field, watched) { return }
        if let observer {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        }
        observer = nil
        watched = field
        guard let field else { return }
        var pid: pid_t = 0
        guard AXUIElementGetPid(field, &pid) == .success, pid != getpid(),
              AXObserverCreate(pid, { _, element, notification, ctx in
                  guard let ctx else { return }
                  let m = Unmanaged<FieldObservation>.fromOpaque(ctx).takeUnretainedValue()
                  guard let target = m.watched, CFEqual(target, element) else { return }
                  m.changed(notification as String == kAXValueChangedNotification)
              }, &observer) == .success, let observer else { return }
        let context = Unmanaged.passUnretained(self).toOpaque()
        for name in [kAXValueChangedNotification, kAXSelectedTextChangedNotification] {
            AXObserverAddNotification(observer, field, name as CFString, context)
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
    }
}
