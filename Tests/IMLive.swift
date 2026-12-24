import AppKit
import Carbon.HIToolbox

// Exercises only a synthetic editor in a separate process. With --isolated the edit
// signal is simulated so the panel can also be tested before macOS enables the IME.
@main enum LiveIME {
    enum Failure: Error { case unavailable, wrongFocus, typing, missingSignal, noResults, ui, safety }
    static let isolated = CommandLine.arguments.contains("--isolated")
    static let recovery = CommandLine.arguments.contains("--drop-signals")
    static let activityTest = CommandLine.arguments.contains("--activity")
    static let web = CommandLine.arguments.contains("--web")
    static let client = Client(web ? "webkit" : "native", draft: true)
    static let panel = HintPanel()
    static let pi = Pi()
    static var current: Card?
    static var expected = ""
    static var edits = 0
    static var dismissals = 0
    static let versions = ["o", "op", "opt", "opti", "opt", "opti", "opti."]
    static var saved = [String]()
    static var requests = [RequestLog]()
    static var agent: Assistant!
    static let grammar = "Every day she go to school, he have breakfast, they is late, I listen music, we enjoy to swim, and my sister can sings well."

    static func main() {
        signal(SIGPIPE, SIG_IGN)
        NSApplication.shared.setActivationPolicy(.accessory)
        TestDisplay.requireDesktop()
        do { try verify() }
        catch { print("FAIL", error); exit(1) }
    }
    static var focused: Bool {
        NSWorkspace.shared.frontmostApplication?.processIdentifier == client.child.processIdentifier
    }
    static func verify() throws {
        let source = try isolated ? nil : IMSource()
        defer { source?.restore() }
        try client.start()
        defer { client.stop() }
        if recovery {
            guard !isolated else { throw Failure.unavailable }
            // The companion starts with an existing partial word. Send the
            // final key before its first timer tick, with no IMK delivery.
            try client.send((web ? "rich" : "editor") + "|The first opt|")
            try source?.select(in: client)
        }
        let pid = client.child.processIdentifier
        let activity = activityTest ? Activity(options: RunOptions(history: true),
            save: { saved.append($0.text) }, log: { requests.append($0) }) : nil
        panel.recording = activityTest
        var field: AXUIElement?
        let launchedAt = Date()
        agent = Assistant(read: { full in
            guard isolated || Signal.selected, focused else { return nil }
            guard let c = client.reader.readFront(pid: pid, includeText: full, expected: full ? field : nil)
            else { return nil }
            if !full { field = c.field }
            if full && c.before + c.after != expected &&
                !(activityTest && versions.contains(c.before + c.after)) { return nil }
            return c
        }, engine: pi, activity: activity, display: { card, rect in
            current = card
            panel.show(card, at: rect)
        })
        panel.check = agent.toggleCheck
        panel.pinyin = agent.togglePinyin
        let port = isolated ? nil : Signal.listen { s in
            guard focused, !recovery else { return }
            if s == .edit { edits += 1 }
            if s == .dismiss { dismissals += 1 }
            agent.handle(s)
        }
        guard isolated || port != nil else { throw Failure.unavailable }
        defer {
            agent.stop()
            if let port { CFMessagePortInvalidate(port) }
        }
        print(web ? "WebKit" : "AppKit", isolated ? "synthetic trigger" : "installed IME")
        if recovery {
            // Wait for the companion's own metadata check, without probing the
            // field from the test. Fail if only the 160 ms poll can find it.
            while field == nil && Date().timeIntervalSince(launchedAt) < 0.12 { client.wait(0.005) }
            let elapsed = Date().timeIntervalSince(launchedAt)
            guard field != nil, elapsed < 0.16 else { throw Failure.wrongFocus }
            print("Initial field ready in", Int(elapsed * 1000), "ms, text reads", client.reader.rangeReads)
            try testMissedSignals()
            return
        }
        try client.send("editor||")
        client.wait(0.25)
        guard focused else { throw Failure.wrongFocus }
        try source?.select(in: client)
        if activityTest {
            try testActivity()
            return
        }
        try input("I want to opti", word: "optimize")
        guard current!.words.allSatisfy({ $0.hasPrefix("opti") }) else { throw Failure.noResults }
        try image("words")
        if !isolated {
            let previous = edits
            expected = "I want to optim"
            try client.send("type|m")
            client.wait(0.08)
            guard current?.words.isEmpty != false else { throw Failure.ui }
            expected = "I want to opti"
            try client.send("type|~")
            let deadline = Date().addingTimeInterval(4)
            while current?.words.contains("optimize") != true && Date() < deadline { client.wait(0.04) }
            guard client.capture()?.before == expected, edits >= previous + 2,
                  current?.words.contains("optimize") == true else { throw Failure.missingSignal }
            print("PASS immediate invalidation, delete, regenerate")
        }
        try input("I want to youhua", word: "optimize")
        try input("My pet says meow. It is a mao")
        try click("切换拼音解读")
        let deadline = Date().addingTimeInterval(4)
        while current?.waiting == true && Date() < deadline { client.wait(0.03) }
        guard current?.pinyin == true, current?.words.contains("cat") == true else { throw Failure.noResults }
        print("PASS explicit pinyin for ambiguous Latin prefix")
        try input(grammar)
        guard current?.check == .closed else { throw Failure.ui }
        try click("检查语法")
        guard current?.check == .busy else { throw Failure.ui }
        let started = Date()
        while current?.check == .busy && Date().timeIntervalSince(started) < 17 { client.wait(0.03) }
        guard case .results(let issues) = current?.check else { throw Failure.noResults }
        print("Corrections:", issues.count, "latency ms:", Int(Date().timeIntervalSince(started)*1000))
        guard let first = issues.first, issues.count >= 6 else { throw Failure.noResults }
        try click(first.from + " → " + first.to)
        guard children(panel.contentView!).compactMap({ ($0 as? NSTextField)?.stringValue }).contains(first.why),
              client.capture()?.before == grammar else { throw Failure.ui }
        try image("grammar")
        try click("收起")
        guard current?.check == .closed else { throw Failure.ui }
        try client.send("select||")
        client.wait(0.3)
        guard !panel.isVisible else { throw Failure.safety }
        let reads = client.reader.rangeReads
        for key in ["search","password"] {
            try client.send(key + "|synthetic|")
            client.wait(0.15)
            agent.handle(.edit)
            client.wait(0.45)
        }
        guard reads == client.reader.rangeReads, !panel.isVisible else { throw Failure.safety }
        print("PASS passive focus, per-row explanation, collapse, selection, search/password zero reads")
    }

    static func testActivity() throws {
        try client.send((web ? "rich" : "editor") + "||")
        client.wait(0.3)
        guard Signal.selected, focused, saved.isEmpty else { throw Failure.safety }
        // Keep the assistant's event loop running during this fast typing burst.
        try client.requests.fileHandleForWriting.write(contentsOf: Data("type|opti~i.\n".utf8))
        client.wait(0.7)
        try client.receive("ok")
        print("Edit signals", edits, "saved lengths", saved.map(\.count), "model requests", requests.count)
        guard saved == versions, requests.isEmpty,
              panel.isVisible, !panel.isKeyWindow else { throw Failure.typing }
        let previous = saved
        try client.send((web ? "rich" : "editor") + "||")
        client.wait(0.2)
        guard saved == previous else { throw Failure.safety }
        for _ in 0..<3 {
            let dismissed = dismissals, count = saved.count
            try client.requests.fileHandleForWriting.write(contentsOf: Data("type|opti↵\n".utf8))
            client.wait(0.7)
            try client.receive("ok")
            print("Return after 24 ms, saved lengths", saved.dropFirst(count).map(\.count),
                  "dismissals", dismissals - dismissed)
            guard dismissals > dismissed, saved.dropFirst(count).elementsEqual(versions.prefix(4)), requests.isEmpty
            else { throw Failure.typing }
            try client.send((web ? "rich" : "editor") + "||")
            client.wait(0.2)
        }
        expected = "I want to opti"
        try client.send("type|" + expected)
        let deadline = Date().addingTimeInterval(7)
        repeat { client.wait(0.04) } while requests.last?.outcome != .ok && Date() < deadline
        print(RequestLog.summary(requests))
        guard saved.last == expected, requests.last?.outcome == .ok,
              current?.words.contains("optimize") == true else { throw Failure.noResults }
        let count = saved.count, reads = client.reader.rangeReads
        for key in ["search", "password"] {
            try client.send(key + "|synthetic|")
            client.wait(0.2)
            agent.handle(.edit)
            client.wait(0.45)
        }
        guard saved.count == count, client.reader.rangeReads == reads, !panel.isVisible else { throw Failure.safety }
        print("PASS unsent versions, clear, live model timing, search and password zero reads")
    }

    // Keep the regular suite strict about IMK delivery. Here all signals are
    // deliberately discarded and only changes to the focused fixture count.
    static func testMissedSignals() throws {
        guard focused, Signal.selected, current == nil, client.reader.rangeReads == 0 else { throw Failure.safety }
        func pause(_ text: String, keys: String) throws {
            expected = text
            let start = Date()
            try client.send("type|" + keys)
            repeat { client.wait(0.04) }
            while current?.words.isEmpty != false && Date().timeIntervalSince(start) < 6
            guard let words = current?.words, !words.isEmpty,
                  words.allSatisfy({ $0.hasPrefix("opti") && $0.count > 4 }),
                  panel.isVisible, !panel.isKeyWindow, focused, Signal.selected,
                  client.capture()?.before == text else { throw Failure.noResults }
            print("No IMK delivery:", keys.count, "keys,", words, Int(Date().timeIntervalSince(start)*1000), "ms including typing")
        }
        try pause("The first opti", keys: "i")
        expected = "The first opt"
        try client.send("type|~")
        client.wait(0.20)
        guard current?.words.isEmpty != false else { throw Failure.ui }
        try pause("The first opti", keys: "i")
        expected = ""
        try client.send((web ? "rich" : "editor") + "||")
        client.wait(0.55)
        guard current == nil else { throw Failure.ui }
        try pause("The first opti", keys: "The first opti")
    }
    static func input(_ text: String, word: String? = nil) throws {
        guard focused else { throw Failure.wrongFocus }
        let field = web ? "rich" : "editor"
        let previous = edits
        expected = text
        try client.send(field + "||")
        client.wait(0.25)
        if isolated {
            try client.send(field + "|" + text + "|")
            agent.handle(.edit)
        } else {
            try client.send("type|" + text)
        }
        let started = Date()
        client.wait(0.24)
        if !isolated && edits == previous {
            client.wait(0.8)
            print("Selected after typing:", Signal.selected, "server alive:",
                  !NSRunningApplication.runningApplications(withBundleIdentifier: Signal.bundle).isEmpty)
        }
        var c = client.capture()
        while c?.before != text && Date().timeIntervalSince(started) < 1.7 {
            client.wait(0.1)
            c = client.capture()
        }
        print("Typed:", c?.before == text, client.reader.reason, "IMK signals:", edits - previous)
        guard c?.before == text else { throw Failure.typing }
        guard isolated || edits > previous else { throw Failure.missingSignal }
        while (current == nil || current?.waiting == true || (word != nil && current?.words.isEmpty == true)
               || edits > previous && edits - previous < text.count && Date().timeIntervalSince(started) < 0.85
               || Date().timeIntervalSince(started) < 0.38)
            && Date().timeIntervalSince(started) < 6.6 { client.wait(0.03) }
        print("Card:", current?.words ?? [], "ms:", Int(Date().timeIntervalSince(started)*1000),
              "visible",panel.isVisible, "state",client.reader.reason)
        guard let card = current, word.map(card.words.contains) ?? true else { throw Failure.noResults }
        guard let c, panel.isVisible, !panel.isKeyWindow, focused else { throw Failure.ui }
        let top = NSScreen.screens.first!.frame.maxY - c.caret.minY
        guard panel.frame.minY >= top || panel.frame.maxY <= top - c.caret.height else { throw Failure.ui }
        fflush(stdout)
    }

    static func children(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(children) }
    static func click(_ name: String) throws {
        guard let root = panel.contentView, let button = children(root).compactMap({ $0 as? NSButton })
            .first(where: { $0.accessibilityLabel() == name }) else { throw Failure.ui }
        let point = button.convert(NSPoint(x: 12, y: 12), to: root.superview)
        guard root.superview?.hitTest(point) === button else { print("hit test failed",name); throw Failure.ui }
        // Send a down/up pair only to our own panel, never to the system.
        let location = button.convert(NSPoint(x: 12, y: 12), to: nil)
        func event(_ type: NSEvent.EventType) -> NSEvent {
            NSEvent.mouseEvent(with:type,location:location,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,
                windowNumber:panel.windowNumber,context:nil,eventNumber:1,clickCount:1,pressure:1)!
        }
        panel.sendEvent(event(.leftMouseDown))
        panel.sendEvent(event(.leftMouseUp))
        client.wait(0.08)
        guard focused && !panel.isKeyWindow else { throw Failure.wrongFocus }
    }
    static func image(_ name: String) throws {
        // Render just our synthetic view. Never capture the screen or a client window.
        guard let view = panel.contentView, let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { throw Failure.ui }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: ".build/\(name).png"))
    }
}
