import AppKit
import Carbon.HIToolbox

/// Runs in a separate temporary profile. Never directs input to a user's tab.
@main enum Browser {
    static let ime = CommandLine.arguments.contains("--ime")
    static let switching = CommandLine.arguments.contains("--switch")
    static let drafts = [("Editor", "I want to opti", "optimize"),
                         ("Rich", "I want to youhua'", "optimize"),
                         ("Message", "At the zoo we saw big cats. I saw a shizi'", "lion")] +
        (CommandLine.arguments.contains("--offline") ? [("Grammar", "Earlier. She go home. ", "She goes")] : [])
    static let cases = [
        ("Editor","I want to youhua","","optimize"),
        ("Editor","I want to opti","","optimize"),
        ("Rich","I want to opti","","optimize"),
        ("Rich","I want to youhua","","optimize"),
        ("Rich","We need to chuli"," this complaint.","handle"),
        ("Message","I feel 生气","","angry")
    ]
    static let blocked = ["Search","Password","Guard","Other","PanelA","PanelB"]
    static var html: String {
        var page = """
        <!doctype html><meta charset="utf-8"><title>Wisp · Synthetic</title>
        <style>body{padding:62px}textarea,div,input{display:block;width:530px;height:40px;font:18px system-ui;border:1px solid silver}</style>
        <textarea id="whFixtureEditor" spellcheck="false" autofocus></textarea>
        <div contenteditable="true" id="whFixtureRich" class="ProseMirror" spellcheck="false"></div>
        <input id="whFixtureMessage" type="text" placeholder="Write a message">
        <textarea id="whFixtureGrammar" spellcheck="false"></textarea>
        <input type="search" id="whFixtureSearch"><input type="password" id="whFixturePassword">
        <textarea aria-label="Search messages" id="whFixtureGuard"></textarea>
        <input type="text" id="whFixtureOther">
        <textarea id="whFixturePanelA" class="xterm-helper-textarea"></textarea>
        <textarea id="whFixturePanelB" aria-label="Shell input"></textarea>
        <textarea id="whUnfocused">OTHER_FIELD_SYNTHETIC_CANARY</textarea>
        <script>
        function edit(id, left, right='') {
          const box = document.getElementById("whFixture"+id);
          box.focus();
          if(box.isContentEditable){box.textContent=left+right;getSelection().collapse(box.firstChild,left.length)}
          else {box.value=left+right;box.setSelectionRange(left.length,left.length)}
          box.dispatchEvent(new Event('input',{bubbles:true}));
        }
        edit("Editor","I want t");
        """
        if ime {
            // A local-only composer. Simulate an editor clearing its value
            // immediately on Return, with no form, request or navigation.
            page += """
            document.addEventListener('keydown', e => {
              if (e.key !== 'Enter' || !e.target.id.startsWith('whFixture')) return;
              e.preventDefault();
              if (e.target.isContentEditable) {
                e.target.textContent = '';
                getSelection().collapse(e.target, 0);
              } else { e.target.value = ''; }
            });
            """
            for (i, (id, text, _)) in drafts.enumerated() {
                let set = "edit('\(id)','\(text.dropLast())');"
                if i == 0 { page += set }
                else {
                    page += "document.getElementById('whFixture\(drafts[i-1].0)').addEventListener('input',()=>setTimeout(()=>{\(set)},4300),{once:true});"
                }
            }
            return page + "</script>"
        }
        var last = "Editor"
        for (i,(id,left,right,_)) in cases.enumerated() {
            let ms = 4100 + i * 3800
            if id != last {
                page += "setTimeout(()=>edit('\(id)','I want t'),\(ms-550));"
                last = id
            }
            page += "setTimeout(()=>edit('\(id)','\(left)','\(right)'),\(ms));"
        }
        for (i,id) in blocked.enumerated() {
            let ms = 4100 + cases.count * 3800 + i * 1000
            page += "setTimeout(()=>document.getElementById('whFixture\(id)').focus(),\(ms));"
            page += "setTimeout(()=>edit('\(id)','synthetic'),\(ms+150));"
        }
        return page + "</script>"
    }
    static func main() {
        do { try verify() } catch { print("Chrome coverage incomplete"); exit(1) }
    }
    static func verify() throws {
        signal(SIGPIPE, SIG_IGN)
        NSApplication.shared.setActivationPolicy(.accessory)
        TestDisplay.requireDesktop()
        let source = try ime ? IMSource() : nil
        defer { source?.restore() }
        let selector = try source?.prepareBrowser()
        defer { selector?.stop() }
        _ = Clues.english
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("wh-chrome-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        let page = root.appendingPathComponent("synthetic.html")
        try html.write(to: page, atomically: true, encoding: .utf8)
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        config.activates = true
        config.addsToRecentItems = false
        config.arguments = ["--user-data-dir=" + root.appendingPathComponent("profile").path, "--no-first-run",
                            "--no-default-browser-check", "--disable-default-apps", "--disable-background-networking",
                            "--disable-sync", "--disable-extensions", "--use-mock-keychain", "--password-store=basic",
                            "--disable-component-update", "--window-size=850,620", page.absoluteString]
        let url = URL(fileURLWithPath: "/Applications/Google Chrome.app")
        let wasRunning = NSRunningApplication.runningApplications(withBundleIdentifier: "com.google.Chrome").map(\.processIdentifier)
        var launched: NSRunningApplication?
        NSWorkspace.shared.open([], withApplicationAt: url, configuration: config) { app,_ in launched = app }
        let deadline = Date().addingTimeInterval(8)
        while launched == nil && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
        guard let app = launched, !wasRunning.contains(app.processIdentifier) else {
            print("No isolated Chrome")
            throw CocoaError(.featureUnsupported)
        }
        defer {
            app.terminate()
            for _ in 0..<30 where !app.isTerminated { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
            if app.isTerminated { try? FileManager.default.removeItem(at: root) }
        }
        if ime { try verifyIME(app); return }
        let pid = app.processIdentifier
        let target = AXUIElementCreateApplication(pid)
        let reader = FocusReader()
        let display = TestDisplay()
        var last = "", guarded = Set<String>(), invalidReads = 0
        var hits = Set<Int>(), invalidShows = 0
        var shown = Set<Int>(), lastIndex: Int?, changes = [Int:Double]()
        var seen = 0
        let monitor = Monitor(read: { includeText in
            guard app.isActive, !app.isTerminated else { return nil }
            let field = AX.focused(target)
            let id = field.flatMap { AX.attr($0, "AXDOMIdentifier") as? String } ?? ""
            if field != nil && !id.hasPrefix("whFixture") { return nil }
            let key = String(id.dropFirst("whFixture".count))
            let n = reader.rangeReads
            let c = reader.capture(only: pid, includeText: includeText)
            if blocked.contains(key) {
                invalidReads += reader.rangeReads - n
                if ["role","inactive/secure","unsafe"].contains(reader.reason) { guarded.insert(key) }
                lastIndex = nil
            }
            let status = id + " " + reader.reason
            if status != last { print("chrome", status); last = status; fflush(stdout) }
            guard let c, let field, CFEqual(field, c.field) else { return nil }
            if let i = cases.firstIndex(where: {
                $0.0 == key && $0.1.utf16.count == c.cursor &&
                    ($0.2.utf16.count...($0.2.utf16.count+1)).contains(c.count-c.cursor)
            }),
               changes[i] == nil { changes[i] = ProcessInfo.processInfo.systemUptime }
            guard includeText else { return c }
            guard let i = cases.firstIndex(where: {
                $0.0 == key && $0.1 == c.before && ($0.2 == c.after || $0.2 + "\n" == c.after)
            }) else { return nil }
            lastIndex = i
            return c
        }, engine: Pi(), display: display)
        monitor.start()
        let end = Date().addingTimeInterval(5.4 + Double(cases.count) * 3.8 + Double(blocked.count))
        while Date() < end {
            RunLoop.main.run(until: Date().addingTimeInterval(0.025))
            guard display.shown.count > seen, let (time, words, ok) = display.shown.last else { continue }
            seen = display.shown.count
            guard let i = lastIndex else { invalidShows += 1; continue }
            let ms = Int((time - (changes[i] ?? time)) * 1000)
            let prefix = !cases[i].1.hasSuffix("opti") || words.allSatisfy { $0.hasPrefix("opti") }
            RunLoop.main.run(until:Date().addingTimeInterval(0.10))
            let valid = ms > 0 && ok && display.onScreen && app.isActive && prefix && !words.isEmpty
            print("chrome", i+1, ms, "ms from AX change", valid ? "valid" : "INVALID",
                  words.contains(cases[i].3) ? "hit" : "miss", words.joined(separator:" "))
            if valid { shown.insert(i) }
            else { invalidShows += 1 }
            if valid && words.contains(cases[i].3) { hits.insert(i) }
        }
        monitor.stop()
        reader.releaseBrowser()
        print("guarded",guarded.sorted(),"displayed",shown.sorted().map{$0+1},"forbidden reads",invalidReads)
        print("hits", hits.count, "invalid shows", invalidShows)
        if shown.count != cases.count || guarded.count != blocked.count || invalidReads != 0 || invalidShows != 0 {
            throw CocoaError(.validationMissingMandatoryProperty)
        }
    }
    // Type one final key into an exact, known field in the throwaway profile.
    static func verifyIME(_ app: NSRunningApplication) throws {
        let pid = app.processIdentifier
        let target = AXUIElementCreateApplication(pid)
        let reader = FocusReader(draft: true), panel = HintPanel()
        var goal = "", id = "", card: Card?
        var signals = 0, enterSignals = 0
        var attempts = [RequestLog]()
        var saved = [String]()
        let activity = Activity(options: RunOptions(history: true), save: { saved.append($0.text) }, log: { attempts.append($0) })
        func focusedDraft() -> (String, String, String)? {
            guard app.isActive, !app.isTerminated, let field = AX.focused(target),
                  let name = AX.attr(field, "AXDOMIdentifier") as? String else { return nil }
            return drafts.first { "whFixture" + $0.0 == name }
        }
        func matches() -> Bool { focusedDraft()?.0 == id }
        let trace = CommandLine.arguments.contains("--trace")
        let began = ProcessInfo.processInfo.systemUptime
        func report(_ message: String) {
            if trace { print(Int((ProcessInfo.processInfo.systemUptime - began) * 1000), message); fflush(stdout) }
        }
        let assistant = Assistant(read: { full in
            guard Signal.selected, let draft = focusedDraft(), switching || draft.0 == id,
                  let c = reader.capture(only: pid, includeText: full) else {
                report("no field \(reader.reason) selected=\(Signal.selected) focused=\(focusedDraft()?.0 ?? "other")")
                return nil
            }
            report("read \(draft.0) full=\(full) cursor=\(c.cursor) count=\(c.count) match=\(c.before == draft.1)")
            guard !full || c.count == 0 || (c.before == draft.1 && c.after.trimmingCharacters(in: .newlines).isEmpty) else { return nil }
            return c
        }, engine: FixtureModel.selected(), activity: activity, display: { state, rect in
            if state != card { report("changed card idle=\(state?.idle == true) waiting=\(state?.waiting == true) words=\(state?.words.count ?? -1)") }
            card = state
            panel.show(state,at:rect)
        })
        panel.recording = true
        guard let port = Signal.listen(availability: assistant.availability, { event in
            guard app.isActive else { return }
            report("signal \(event)")
            if event == .edit { signals += 1 }
            if event == .enter { enterSignals += 1 }
            assistant.handle(event)
        }) else { throw CocoaError(.featureUnsupported) }
        defer { Signal.stopListening(port); assistant.stop(); reader.releaseBrowser() }
        // The fixture probe must not rebind the assistant's own focus reader.
        let probe = FocusReader(draft: true)
        defer { probe.releaseBrowser() }
        for (index, draft) in drafts.enumerated() {
            id = draft.0; goal = draft.1
            let timeout = Date().addingTimeInterval(9)
            while Date() < timeout {
                RunLoop.main.run(until: Date().addingTimeInterval(0.08))
                if let c = probe.capture(only: pid, includeText: false), c.caret.height > 0 && matches() { break }
            }
            guard matches() else { print("field unavailable", id, reader.reason); throw CocoaError(.featureUnsupported) }
            guard Signal.selected else { throw CocoaError(.featureUnsupported) }
            var ready = false
            while Date() < timeout && matches() && Signal.selected {
                if let geometry = probe.capture(only: pid, includeText: false), geometry.caret.height > 0,
                   let sample = probe.capture(only: pid, includeText: true),
                   sample.before == String(goal.dropLast()), sample.after.trimmingCharacters(in: .newlines).isEmpty {
                    ready = true
                    break
                }
                RunLoop.main.run(until: Date().addingTimeInterval(0.08))
            }
            guard ready, Signal.selected, matches() else {
                print("preflight failed", id, reader.reason); throw CocoaError(.featureUnsupported)
            }
            if switching && index > 0 {
                RunLoop.main.run(until: Date().addingTimeInterval(0.23))
                guard card == Card(), panel.isVisible else { throw CocoaError(.validationMissingMandatoryProperty) }
            }
            card = nil
            let before = signals, initialRequests = attempts.count
            let finalKey: CGKeyCode = goal.last == "i" ? 34 : goal.last == " " ? 49 : 39
            for down in [true, false] {
                guard matches(), let event = CGEvent(keyboardEventSource: nil, virtualKey: finalKey,
                                                      keyDown: down) else { throw CocoaError(.featureUnsupported) }
                event.flags = []
                event.postToPid(pid)
            }
            RunLoop.main.run(until: Date().addingTimeInterval(0.52))
            guard signals > before, assistant.canTab, attempts.count == initialRequests, card == Card(), panel.ignoresMouseEvents,
                  let text = probe.capture(only: pid, includeText: true), text.before == goal else {
                print("Idle check failed", id, reader.reason, "events", signals - before)
                throw CocoaError(.validationMissingMandatoryProperty)
            }
            let start = Date()
            for down in [true, false] {
                guard matches(), Signal.selected, let event = CGEvent(keyboardEventSource: nil, virtualKey: 48,
                                                                      keyDown: down) else { throw CocoaError(.featureUnsupported) }
                event.flags = []
                event.postToPid(pid)
            }
            func results() -> [String] {
                if case .results(let edits) = card?.check { return edits.map(\.to) }
                return card?.words ?? []
            }
            while Date().timeIntervalSince(start) < 3.2 && results().isEmpty {
                RunLoop.main.run(until: Date().addingTimeInterval(0.02))
            }
            let ms = Int(Date().timeIntervalSince(start)*1000)
            let words = results()
            print("Chrome",id,"IMK signals",signals-before,"requests",attempts.count-initialRequests,"panel",panel.isVisible,reader.reason,ms,"ms",words)
            guard matches(), attempts.count == initialRequests + 1, words.contains(draft.2),
                  !goal.hasSuffix("opti") || words.allSatisfy({ $0.hasPrefix("opti") }),
                  panel.isVisible && !panel.isKeyWindow else { throw CocoaError(.validationMissingMandatoryProperty) }
            if switching {
                RunLoop.main.run(until: Date().addingTimeInterval(0.5))
                guard panel.isVisible, results() == words, matches(), saved.isEmpty, enterSignals == 0
                else { throw CocoaError(.validationMissingMandatoryProperty) }
                continue // Let the page switch focus without Return or an assistant reset.
            }
            guard saved.count == index else { throw CocoaError(.validationMissingMandatoryProperty) }
            for down in [true, false] {
                guard Signal.selected, matches(), let event = CGEvent(keyboardEventSource: nil, virtualKey: 36,
                                                                      keyDown: down) else { throw CocoaError(.featureUnsupported) }
                event.flags = []
                event.postToPid(pid)
            }
            RunLoop.main.run(until: Date().addingTimeInterval(0.45))
            let cleared = matches() && reader.capture(only: pid, includeText: false)?.count == 0
            print("Chrome",id,"cleared",cleared,"Enter signals",enterSignals,"records",saved.count,"exact Enter record",saved.count == index+1 && saved.last == goal)
            guard cleared, enterSignals == index + 1, saved.count == index + 1, saved.last == goal
            else { throw CocoaError(.validationMissingMandatoryProperty) }
            assistant.reset()
        }
    }
}
