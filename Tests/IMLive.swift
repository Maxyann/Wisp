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
    static let discover = CommandLine.arguments.contains("--discover")
    static let nativeCaret = CommandLine.arguments.contains("--imk-caret")
    static var lastLocated: InputCaret?
    static var shownAt = CGRect.zero
    static let client = Client(web ? "webkit" : "native", draft: true)
    static let panel = HintPanel()
    static let engine = FixtureModel.selected()
    static var tabs = 0
    static var current: Card?
    static var expected = ""
    static var edits = 0
    static var enters = 0
    static let versions = ["o", "op", "opt", "opti", "opti.", "opti\n", "opti\n\n", "\n"]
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
    static func normalized(_ text: String) -> String {
        text.replacingOccurrences(of: "’", with: "'").replacingOccurrences(of: "‘", with: "'")
            .replacingOccurrences(of: "\u{a0}", with: " ")
    }
    static func verify() throws {
        if engine is FixtureModel { try verifyStrip() }
        let source = try isolated ? nil : IMSource()
        defer { source?.restore() }
        if discover {
            guard !isolated, engine is FixtureModel, !nativeCaret || !web else { throw Failure.safety }
            let bin = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
            client.child.executableURL = bin.appendingPathComponent("WispTestEditor.app/Contents/MacOS/WispTestEditor")
            if nativeCaret { client.child.arguments = ["native", "--imk-caret"] }
        } else if nativeCaret { throw Failure.safety }
        try client.start()
        defer { client.stop() }
        if discover {
            guard focused, let app = NSWorkspace.shared.frontmostApplication,
                  let id = app.bundleIdentifier, id == "org.example.WispTestEditor",
                  !Policy.classicApps.contains(id), app.activationPolicy == .regular else { throw Failure.wrongFocus }
            print("Testing automatic detection in an unlisted foreground app")
        }
        if recovery {
            guard !isolated else { throw Failure.unavailable }
            // The companion starts with an existing partial word. Send the
            // final key before its first timer tick, with no IMK delivery.
            try client.send((web ? "rich" : "editor") + "|The first opt|")
            try source?.select(in: client)
        }
        let pid = client.child.processIdentifier
        let activity = Activity(options: RunOptions(history: activityTest),
            save: { saved.append($0.text) }, log: { requests.append($0) })
        panel.recording = activityTest
        var field: AXUIElement?
        let launchedAt = Date()
        let trace = CommandLine.arguments.contains("--trace")
        func report(_ message: String) {
            if trace { print(Int(Date().timeIntervalSince(launchedAt) * 1000), message); fflush(stdout) }
        }
        agent = Assistant(read: { full in
            guard isolated || Signal.selected, focused else { return nil }
            let sample = discover ? client.reader.capture(only: pid, includeText: full)
                                  : client.reader.readFront(pid: pid, includeText: full, expected: full ? field : nil)
            guard let c = sample
            else { report("no capture \(client.reader.reason)"); return nil }
            report("read full=\(full) cursor=\(c.cursor) count=\(c.count) metadata=\(c.metadataOnly) \(client.reader.reason)")
            if !full { field = c.field }
            if full && normalized(c.before + c.after) != expected &&
                !(activityTest && (c.count == 0 || versions.contains(c.before + c.after))) { return nil }
            return c
        }, engine: engine, activity: activity, display: { card, rect in
            current = card
            shownAt = rect
            panel.show(card, at: rect)
        })
        panel.dismiss = agent.closeHint
        let port = isolated ? nil : Signal.listen(availability: agent.availability, locate: { caret in
            guard focused, caret.pid == pid else { return }
            lastLocated = caret
            tabs += 1
            agent.handleLocatedTab(caret, reader: client.reader)
        }) { s in
            guard focused, !recovery || s == .tab else { return }
            if s != .activate { client.reader.clearCaret() }
            report("signal \(s)")
            if s == .tab { tabs += 1 }
            if s == .edit { edits += 1 }
            if s == .enter { enters += 1 }
            agent.handle(s)
        }
        guard isolated || port != nil else { throw Failure.unavailable }
        defer {
            agent.stop()
            if let port { Signal.stopListening(port) }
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
        if nativeCaret { try testNativeCaret(); return }
        if activityTest {
            try testActivity()
            return
        }
        if engine is FixtureModel && !isolated { try quickTab() }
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
            try pressTab()
            let deadline = Date().addingTimeInterval(4)
            while current?.words.contains("optimize") != true && Date() < deadline { client.wait(0.04) }
            guard client.capture()?.before == expected, edits >= previous + 2,
                  current?.words.contains("optimize") == true else { throw Failure.missingSignal }
            print("PASS immediate invalidation, delete, regenerate")
        }
        try input("I want to youhua'", word: "optimize")
        guard current?.pinyin == true else { throw Failure.noResults }
        try image("pinyin")
        try input("My pet says meow. It is a mao'", word: "cat")
        guard current?.pinyin == true else { throw Failure.noResults }
        print("PASS explicit pinyin for ambiguous Latin prefix")
        try input(grammar + " ")
        guard current?.check != .closed else { throw Failure.ui }
        let started = Date()
        while current?.check == .busy && Date().timeIntervalSince(started) < 17 { client.wait(0.03) }
        guard case .results(let issues) = current?.check else { throw Failure.noResults }
        print("Corrections:", issues.count, "latency ms:", Int(Date().timeIntervalSince(started)*1000))
        guard let first = issues.first, issues.count >= 6 else { throw Failure.noResults }
        try click(first.from + " → " + first.to)
        guard children(panel.contentView!).compactMap({ ($0 as? NSTextField)?.stringValue }).contains(first.why),
              client.capture().map({ normalized($0.before) }) == grammar + " " else { throw Failure.ui }
        try image("grammar")
        try click("收起")
        guard current == Card() && panel.isVisible && panel.ignoresMouseEvents else { throw Failure.ui }
        try client.send("select||")
        client.wait(0.3)
        guard !panel.isVisible else { throw Failure.safety }
        let reads = client.reader.rangeReads
        for key in ["search","password"] {
            try client.send(key + "|synthetic|")
            client.wait(0.15)
            agent.handle(.edit)
            agent.handle(.tab)
            client.wait(0.45)
        }
        guard reads == client.reader.rangeReads, !panel.isVisible else { throw Failure.safety }
        print("PASS passive focus, per-row explanation, collapse, selection, search/password zero reads")
    }

    // An empty selection in the first row catches a one-line coordinate
    // error. A second row also has to follow the caret rather than the field.
    static func testNativeCaret() throws {
        var first: CGRect?
        for (index, keys) in ["opti", "I want to youhua'", "First.↵She go home. "].enumerated() {
            try client.send("editor||")
            client.wait(0.25)
            lastLocated = nil
            let reads = client.reader.rangeReads
            expected = keys.replacingOccurrences(of: "↵", with: "\n")
            try client.send("type|" + keys)
            client.wait(0.45)
            guard Signal.selected, focused, agent.availability.route == .locate, current == nil,
                  requests.count == index, client.reader.rangeReads == reads else { throw Failure.safety }
            try client.tab()
            client.wait(0.35)
            guard let point = lastLocated, point.rect == shownAt, point.cursor == expected.utf16.count,
                  focused, !panel.isKeyWindow, panel.isVisible, tabs == index + 1,
                  requests.count == index + 1, requests.last?.outcome == .ok else { throw Failure.missingSignal }
            if index < 2 {
                guard current?.words.contains("optimize") == true, current?.pinyin == (index == 1),
                      panel.frame.height == 30 else { throw Failure.ui }
                first = point.rect
            } else {
                guard let first, point.rect.minY >= first.maxY - 1,
                      case .results(let rows) = current?.check, rows.first?.to == "She goes" else { throw Failure.ui }
            }
        }
        try client.send("select||")
        client.wait(0.25)
        guard agent.availability.route == .pass, !panel.isVisible else { throw Failure.safety }
        print("PASS native IMK geometry on two rows without AX rectangles, one request per Tab")
    }

    // Use the same panel for each transition, including a caret with just
    // enough room above it for the idle strip and one at the right edge.
    static func verifyStrip() throws {
        guard let screen = NSScreen.screens.first else { throw Failure.unavailable }
        let safe = screen.visibleFrame.insetBy(dx: 6, dy: 6)
        let strip = HintPanel()
        strip.alphaValue = 0
        defer { strip.show(nil, at: .zero) }
        let states = [Card(), Card(waiting: true), Card(words: ["optimize", "optimise"]),
                      Card(waiting: true, pinyin: true), Card(words: ["cat"], pinyin: true),
                      Card(notice: .empty), Card(notice: .failed), Card(check: .busy),
                      Card(check: .noEnglish), Card(check: .failed), Card(check: .results([])), Card()]
        let expectedHeight: CGFloat = 30
        let threshold = safe.maxY - expectedHeight - 7
        for point in [CGPoint(x: safe.midX, y: safe.midY), CGPoint(x: safe.maxX - 5, y: threshold),
                      CGPoint(x: safe.minX + 5, y: threshold + 1)] {
            let rect = CGRect(x: point.x, y: screen.frame.maxY - point.y, width: 1, height: 18)
            var idle: [CGRect]?
            for card in states {
                strip.show(card, at: rect)
                guard strip.isVisible, !strip.isKeyWindow, strip.frame.height == expectedHeight,
                      (strip.frame.minY >= point.y) == (point.y <= threshold),
                      safe.insetBy(dx: -1, dy: -1).contains(strip.frame),
                      let view = strip.contentView, view.subviews.first is NSImageView,
                      view.subviews.count >= 2 else { throw Failure.ui }
                let badge = view.subviews.prefix(2).map { strip.convertToScreen($0.convert($0.bounds, to: nil)) }
                if idle == nil { idle = badge }
                let elements = children(view)
                let buttons = elements.compactMap { $0 as? NSButton }
                guard badge == idle, badge.allSatisfy({ $0.midY == strip.frame.midY }),
                      elements.allSatisfy({ view.bounds.contains($0.convert($0.bounds, to: view)) }),
                      buttons.allSatisfy({ $0.convert($0.bounds, to: view).midY == view.bounds.midY }),
                      card.idle || elements.contains(where: { $0 is NSTextField }) else { throw Failure.ui }
            }
        }
        print("PASS fixed 30 pt strip, stable icon and dot through Tab, notices and collapse at screen edges")
    }

    static func quickTab() throws {
        let editor = web ? "rich" : "editor"
        try client.send(editor + "||")
        client.wait(0.3)
        guard !agent.canTab else { throw Failure.safety }
        try client.tab()
        guard tabs == 0 && requests.isEmpty else { throw Failure.safety }
        try client.send(editor + "||")
        client.wait(0.3)
        expected = "opti"
        // The final letter and Tab are separated by a single 24 ms key interval.
        try client.requests.fileHandleForWriting.write(contentsOf: Data("type|opti⇥\n".utf8))
        client.wait(0.85)
        try client.receive("ok")
        guard tabs == 1, requests.count == 1, current?.words.contains("optimize") == true,
              client.capture()?.before == expected else { throw Failure.typing }
        try client.send("type|⇤")
        client.wait(0.3)
        guard tabs == 1 && requests.count == 1 else { throw Failure.safety }
        print("PASS empty field uses native Tab, immediate Tab triggers once, Shift+Tab stays native")
    }

    static func testActivity() throws {
        func clear() throws {
            try client.send((web ? "rich" : "editor") + "||")
            client.wait(0.25)
        }
        func burst(_ keys: String) throws {
            // Keep the assistant's event loop running while the fixture types.
            try client.requests.fileHandleForWriting.write(contentsOf: Data("type|\(keys)\n".utf8))
            client.wait(0.8)
            try client.receive("ok")
        }
        try clear()
        guard Signal.selected, focused, saved.isEmpty else { throw Failure.safety }
        try burst("opti~i.")
        print("Edit signals", edits, "history count", saved.count, "model requests", requests.count)
        guard saved.isEmpty, requests.isEmpty, current == Card(), panel.isVisible,
              panel.ignoresMouseEvents, !panel.isKeyWindow else { throw Failure.typing }
        try image("status-recording")
        try clear()
        try burst("opti↩")
        guard saved.isEmpty, enters == 0 else { throw Failure.safety }
        try clear()
        for clearOnReturn in [false, true] {
            if clearOnReturn { try client.send("clear-on-return") }
            for _ in 0..<3 {
                let previous = enters, count = saved.count
                try burst("opti~i↵")
                let after = client.capture()
                print("Return after 24 ms, clear", clearOnReturn, "signals", enters - previous,
                      "saved lengths", saved.dropFirst(count).map(\.count), "field length", after?.count ?? -1,
                      "trailing newlines", after.map { ($0.before + $0.after).reversed().prefix(while: \.isNewline).count } ?? -1)
                guard enters == previous + 1, saved.count == count + 1, saved.last == "opti", requests.isEmpty,
                      let after, clearOnReturn ? after.count == 0 : after.count > 4 else { throw Failure.typing }
                try clear()
            }
        }
        expected = "She go home."
        try client.send("type|" + expected)
        client.wait(0.55)
        guard saved.count == 6, requests.isEmpty else { throw Failure.safety }
        try client.send("type|↵")
        client.wait(0.25)
        guard saved.count == 7, saved.last == expected else { throw Failure.typing }
        print("PASS exact original grammar after a pause and Return")
        try clear()
        expected = "I want to opti"
        try client.send("type|" + expected)
        client.wait(0.55)
        try pressTab()
        let deadline = Date().addingTimeInterval(7)
        repeat { client.wait(0.04) } while requests.last?.outcome != .ok && Date() < deadline
        print(RequestLog.summary(requests))
        guard saved.count == 7, requests.last?.outcome == .ok,
              current?.words.contains("optimize") == true else { throw Failure.noResults }
        let count = saved.count, reads = client.reader.rangeReads
        for key in ["search", "password"] {
            try client.send(key + "|synthetic|")
            client.wait(0.2)
            agent.handle(.edit)
            agent.handle(.enter)
            client.wait(0.45)
        }
        guard saved.count == count, client.reader.rangeReads == reads, !panel.isVisible else { throw Failure.safety }
        print("PASS Enter only, no history on edit, Shift+Return, model result or protected fields")
    }

    // Suppress unsolicited IMK signals. AX must keep the status current
    // without requesting anything until an actual Tab is delivered.
    static func testMissedSignals() throws {
        guard focused, Signal.selected, current == Card(), client.reader.rangeReads == 0 else { throw Failure.safety }
        func pause(_ text: String, keys: String) throws {
            expected = text
            let reads = client.reader.rangeReads
            try client.send("type|" + keys)
            client.wait(0.55)
            guard current == Card(), client.reader.rangeReads == reads else { throw Failure.safety }
            let start = Date()
            try pressTab()
            repeat { client.wait(0.04) }
            while current?.words.isEmpty != false && Date().timeIntervalSince(start) < 6
            guard let words = current?.words, !words.isEmpty,
                  words.allSatisfy({ $0.hasPrefix("opti") && $0.count > 4 }),
                  panel.isVisible, !panel.isKeyWindow, focused, Signal.selected,
                  client.capture()?.before == text else {
                print("Recovery failed. Focus", focused, "selected", Signal.selected, "AX", client.reader.reason,
                      "range reads", client.reader.rangeReads - reads, "panel", panel.isVisible,
                      "words", current?.words.count ?? -1, "waiting", current?.waiting == true)
                throw Failure.noResults
            }
            print("Dropped edits:", keys.count, "keys,", words, Int(Date().timeIntervalSince(start)*1000), "ms after Tab")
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
        guard current == nil || current == Card() else { throw Failure.ui }
        try pause("The first opti", keys: "The first opti")
    }
    static func pressTab() throws {
        guard focused, agent.canTab else { print("Tab unavailable:", client.reader.reason); throw Failure.wrongFocus }
        let before = tabs
        if isolated { agent.handle(.tab) }
        else {
            try client.tab()
            guard tabs == before + 1 else {
                print("Tab signals", tabs - before, "focus intact", focused, "source selected", Signal.selected)
                throw Failure.missingSignal
            }
        }
        guard focused, let c = client.capture(), normalized(c.before) == expected else {
            print("Tab changed the fixture or moved the caret")
            throw Failure.typing
        }
    }
    static func input(_ text: String, word: String? = nil) throws {
        guard focused else { throw Failure.wrongFocus }
        let field = web ? "rich" : "editor"
        let previous = edits, previousRequests = requests.count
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
        while c.map({ normalized($0.before) }) != text && Date().timeIntervalSince(started) < 1.7 {
            client.wait(0.1)
            c = client.capture()
        }
        print("Typed:", c.map({ normalized($0.before) }) == text, client.reader.reason, "IMK signals:", edits - previous)
        guard c.map({ normalized($0.before) }) == text else { throw Failure.typing }
        guard isolated || edits > previous else { throw Failure.missingSignal }
        client.wait(0.32)
        guard current == Card(), panel.isVisible, panel.ignoresMouseEvents, requests.count == previousRequests,
              let body = panel.contentView, children(body).allSatisfy({ !($0 is NSButton) && !($0 is NSTextField) }),
              children(body).contains(where: { $0 is NSImageView }) else { throw Failure.safety }
        if text == "I want to opti" { try image("status") }
        try pressTab()
        while (current == nil || current?.waiting == true || (word != nil && current?.words.isEmpty == true))
            && Date().timeIntervalSince(started) < 7.5 { client.wait(0.03) }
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
