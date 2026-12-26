import AppKit

extension IMUnit {
    static func testActivity() throws {
        let args = ["--history", "--model", "deepseek-sample", "--pause-ms", "100", "--timeout-ms", "1200"]
        let options = RunOptions.parse(args)!
        check(options.history && options.model == "deepseek-sample" && options.pauseMS == 0,
              "legacy pause option cannot enable automatic hints")
        for bad in [["--history", "--history"], ["--model", "../private"], ["--model", "deepseek-x\n"],
                    ["--pause-ms", "0"], ["--timeout-ms"], ["--timeout-ms", "90000"], ["--provider"]] {
            check(RunOptions.parse(bad) == nil, "reject invalid runtime settings")
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = try LocalLogs(folder: root)
        defer { try? FileManager.default.removeItem(at: root) }
        var time = 100.0, versions = [String](), attempts = [RequestLog]()
        let activity = Activity(options: options, save: { versions.append($0.text); store.save($0) },
                                log: { attempts.append($0); store.log($0) }, clock: { time })
        let off = Activity(options: RunOptions(), save: store.save, log: store.log)
        check(off.save == nil, "no draft sink by default")
        for code: UInt16 in [36, 76] {
            check(Signal.keyDown(code, flags: code == 36 ? [] : .numericPad, repeated: false, secure: false) == .enter,
                  "plain Return and numeric keypad Enter")
            for flag: NSEvent.ModifierFlags in [.command, .shift, .option, .control, .function] {
                check(Signal.keyDown(code, flags: flag, repeated: false, secure: false) == .dismiss, "modified Return")
            }
            check(Signal.keyDown(code, flags: [], repeated: true, secure: false) == .dismiss, "ignore key repeat")
            check(Signal.keyDown(code, flags: [], repeated: false, secure: true) == .dismiss, "ignore secure Return")
        }
        check(Signal.keyDown(48, flags: [], repeated: false, secure: false) == .tab, "plain Tab")
        check(Signal.keyDown(48, flags: .capsLock, repeated: false, secure: false) == .tab, "Caps Lock is not a shortcut")
        for flag: NSEvent.ModifierFlags in [.command, .shift, .control, .option, .function] {
            check(Signal.keyDown(48, flags: flag, repeated: false, secure: false) == .dismiss, "modified Tab")
        }
        check(Signal.keyDown(48, flags: [], repeated: true, secure: false) == .dismiss, "no Tab auto-repeat")
        check(Signal.keyDown(48, flags: [], repeated: false, secure: true) == .dismiss, "secure Tab")
        for code: UInt16 in [53, 123, 126] {
            check(Signal.keyDown(code, flags: [], repeated: false, secure: false) == .dismiss, "navigation never saves")
        }
        let field = AXUIElementCreateApplication(getpid())
        let other = AXUIElementCreateApplication(getppid())
        do {
            var original = "Earlier. She go home. "
            var saved = [String]()
            let history = Activity(options: RunOptions(history: true), save: { saved.append($0.text) }, log: { _ in })
            let session = Assistant(read: { full in
                Capture(field: field, count: original.utf16.count, cursor: original.utf16.count,
                        before: full ? original : "", after: "", caret: CGRect(x: 2, y: 3, width: 0, height: 18),
                        metadataOnly: !full)
            }, engine: Delayed(), activity: history, display: { _, _ in })
            session.handle(.tab)
            session.handle(.enter)
            check(saved.isEmpty, "Tab in an unedited field never arms history")
            for raw in ["We need to youhua'", "Before. They is late. "] {
                session.handle(.activate)
                original = raw
                session.handle(.edit)
                session.handle(.tab)
                session.closeHint()
                let before = saved.count
                session.handle(.enter)
                check(saved.count == before + 1 && saved.last == raw,
                      "Return preserves original draft, marker, spaces and surrounding sentences")
            }
            // The last key can already be visible to AX while the edit signal
            // is in flight. WebKit then inserts a paragraph before IMK Return.
            for delayedSample in [true, false] {
                original = ""
                session.handle(.activate)
                original = "opti"
                session.tick()
                if delayedSample { session.handle(.edit) }
                original += "\n\n"
                if delayedSample { wait(0.025) } else { session.handle(.edit) }
                let n = saved.count
                session.handle(.enter)
                check(saved.count == n + 1 && saved.last == "opti",
                      delayedSample ? "a pending sample must preserve text before the WebKit paragraph"
                                    : "a late edit signal must preserve text before the WebKit paragraph")
            }
            for suffix in ["\n", "\r\n", "\n\n"] {
                original = ""
                session.handle(.activate)
                original = "Keep this newline.\n"
                session.tick()
                session.handle(.edit)
                original += suffix
                wait(0.025)
                let n = saved.count
                session.handle(.enter)
                check(saved.count == n + 1 && saved.last == "Keep this newline.\n",
                      "preserve prior user newlines when the sample sees Return first")
            }
            original = ""
            session.handle(.activate)
            original = "An explicit deletion."
            session.handle(.edit)
            original = ""
            session.handle(.edit)
            wait(0.025)
            let n = saved.count
            session.handle(.enter)
            check(saved.count == n, "explicitly deleting a draft never arms an empty Enter")
            session.stop()
        }
        let engine = Delayed()
        var text = "Unchanged prose", focused: AXUIElement? = field
        var marked = false, missing = false, reads = 0
        let agent = Assistant(read: { full in
            guard let active = focused else { return nil }
            if full { reads += 1 }
            return Capture(field: active, count: text.utf16.count, cursor: text.utf16.count,
                           before: full && !missing ? text : "", after: "",
                           caret: missing ? .zero : CGRect(x: 42, y: 72, width: 0, height: 20),
                           metadataOnly: !full || missing, composing: marked)
        }, engine: engine, activity: activity, display: { _, _ in })
        agent.handle(.activate)
        agent.tick()
        agent.handle(.enter)
        check(reads == 0 && versions.isEmpty, "activation never saves preexisting text")
        func change(_ value: String) { text = value; agent.handle(.edit) }
        change("A")
        change("An")
        change("And")
        change("An")
        change("At")
        wait(0.04)
        change("At")
        wait(0.04)
        change("An unsent draft.")
        change("")
        agent.handle(.dismiss)
        agent.handle(.enter)
        check(versions.isEmpty, "typing, deleting, clearing and dismissing never persist drafts")
        check(engine.calls.isEmpty && attempts.isEmpty, "history does not initiate requests")
        text = ""
        agent.handle(.activate)
        agent.handle(.edit) // before the host commits the change
        text = "A delayed edit."
        wait(0.04)
        check(versions.isEmpty, "delayed update stays in memory")
        agent.handle(.enter)
        agent.handle(.enter)
        check(versions == ["A delayed edit."], "save once before Return, no duplicate without an edit")
        text = ""; agent.handle(.activate)
        change("I se"); change("I saw."); change("I see.")
        text = ""
        agent.handle(.enter)
        check(versions == ["A delayed edit.", "I see."], "same editor already cleared on Return retains the last edit")
        agent.handle(.activate)
        change("She go home.")
        text += "\n"
        agent.handle(.enter)
        check(versions.last == "She go home.", "keep original grammar, exclude the Return newline")
        agent.handle(.activate)
        change("Test a rich editor.")
        text += "\n\n"
        agent.handle(.enter)
        check(versions.last == "Test a rich editor.", "ignore a WebKit empty paragraph after Return")
        agent.handle(.activate)
        change("First line\nSecond line.")
        wait(0.15)
        agent.tick()
        check(versions.count == 4, "pause and refresh do not save")
        agent.handle(.enter)
        check(versions.count == 5 && versions.last == "First line\nSecond line.", "one multiline entry")
        for suffix in ["", "\n", "\n\n"] {
            let original = "I made an edit."
            text = ""; agent.handle(.activate)
            change(original)
            text = suffix.isEmpty ? "" : original + suffix
            let n = versions.count
            agent.tick() // the editor changed before the Return signal
            wait(0.025)
            check(versions.count == n, "an observed newline or clear alone never saves")
            agent.handle(.enter)
            check(versions.count == n + 1 && versions.last == original, "AX ahead of IMK preserves original")
        }
        text = ""; agent.handle(.activate)
        change("I typed something.")
        text = ""; agent.tick()
        wait(0.25)
        let beforeEmpty = versions.count
        agent.handle(.enter)
        check(versions.count == beforeEmpty, "stale clear followed by empty Return never saves")
        agent.handle(.dismiss)
        let safeCount = versions.count
        agent.handle(.activate)
        change("Old draft.")
        text = "New draft."
        agent.handle(.enter)
        check(versions.count == safeCount, "unknown replacement cannot save stale text")
        text = ""; agent.handle(.activate)
        change("Prior draft.")
        agent.handle(.edit)
        text = "password hidden"
        wait(0.04)
        text = ""
        agent.handle(.enter)
        check(versions.count == safeCount, "failed verification followed by clearing never saves the preceding version")
        for unsafe in ["Password is hidden", "mail@example.com", "code 1234", String(repeating: "X", count: 2050)] {
            text = ""; agent.handle(.activate)
            change(unsafe)
            agent.handle(.enter)
        }
        text = ""; agent.handle(.activate)
        change("Uncommitted"); marked = true; agent.handle(.enter); marked = false
        agent.handle(.activate)
        change("No caret"); missing = true; agent.handle(.enter); missing = false
        agent.handle(.activate)
        change("Unverified"); focused = nil; agent.handle(.enter)
        focused = field; text = "Initial field"
        agent.handle(.activate)
        change("Editor has changed.")
        focused = other; text = "A different field"
        agent.handle(.enter)
        agent.handle(.dismiss)
        check(versions.count == safeCount, "skip unsafe, composing, missing caret, ineligible and changed field")
        focused = field
        text = ""
        agent.handle(.activate)
        let answer = Data(#"{"words":["option"]}"#.utf8)
        engine.ready = true
        change("The first opti")
        time += 0.1
        wait(0.15)
        check(engine.calls.isEmpty, "recording and old pause option never trigger a request")
        agent.handle(.tab)
        check(engine.timeouts == [1.2], "configured timeout on Tab")
        time += 0.35
        engine.calls.last!.2(answer)
        check(attempts.count == 1 && attempts[0].prewarmed && attempts[0].results == 1, "one valid response")
        check(attempts[0].totalMS == 350 && attempts[0].requestMS == 350, "measure latency from Tab")
        check(attempts[0].config.model == options.model && attempts[0].config.pauseMS == 0 &&
              attempts[0].config.timeoutMS == 1200, "report actual model settings")
        change("The first opt")
        agent.handle(.tab)
        agent.handle(.dismiss)
        engine.calls.last!.2(answer)
        check(attempts.count == 2 && attempts.last?.outcome == .cancelled, "cancel once, ignore late reply")
        change("We need to opti")
        agent.handle(.tab)
        engine.failure = .timeout
        time += 1.2
        engine.calls.last!.2(nil)
        engine.failure = nil
        time += 0.2
        engine.calls.last!.2(Data(#"{"words":[]}"#.utf8))
        check(attempts.suffix(2).map(\.outcome) == [.timeout, .empty] && attempts.last?.attempt == 2 &&
              attempts.last?.totalMS == 1400, "timeout and its retry include both waits")
        change("She goes home. ")
        agent.handle(.tab)
        engine.calls.last!.2(Data(#"{"edits":[]}"#.utf8))
        check(attempts.last?.config.task == "grammar" && attempts.last?.outcome == .ok &&
              attempts.last?.config.timeoutMS == 16000, "zero errors is valid grammar")
        change("A different opti")
        agent.handle(.tab)
        engine.calls.last!.2(Data("broken JSON".utf8))
        check(attempts.last?.outcome == .invalid, "malformed output is not a valid empty reply")
        change("The first opti")
        agent.handle(.tab)
        text = "The first option"
        engine.calls.last!.2(answer)
        check(attempts.last?.outcome == .stale, "reply races changed text")
        agent.stop()
        check(versions.count == safeCount, "hints, manual grammar, stale replies and stop never record")

        off.edit()
        off.start("prefix", timeout: 2.8, warm: false)
        off.finish(.launchFailed)
        let report = try store.report(["stats"])
        check(report.contains("deepseek-flash") && report.contains("deepseek-sample") &&
              report.contains("timeouts=1") && report.contains("retries=1"), "stats grouped by model and config")
        check(report.contains("request=200/350ms total=350/1400ms"), "percentiles exclude failures and cancellations")
        let drafts = try store.rows(DraftVersion.self, in: .history)
        check(drafts.map(\.text) == versions && drafts.allSatisfy { $0.trigger == "enter" },
              "disk contains only Enter records")
        store.save(DraftVersion(time: Date(), text: "Old fragment"))
        let modern = try store.report(["history", "--all"]), legacy = try store.report(["history", "--legacy"])
        check(!modern.contains("Old fragment") && modern.contains("I see.") &&
              legacy.contains("Old fragment") && !legacy.contains("I see."), "legacy data is accessible separately")
        let runtime = try store.report(["logs", "--all"])
        check(!runtime.contains("opti") && !runtime.contains("draft") && !runtime.contains("words") &&
              !runtime.contains("broken JSON") && !runtime.contains("Unverified"), "no inputs or outputs in runtime log")
        for (name, mode) in [("", 0o700), ("history.jsonl", 0o600), ("runtime.jsonl", 0o600)] {
            let attrs = try FileManager.default.attributesOfItem(atPath: root.appendingPathComponent(name).path)
            check((attrs[.posixPermissions] as? NSNumber)?.intValue == mode, "private log permissions")
        }
        let second = try LocalLogs(folder: root)
        _ = try second.report(["history", "--clear"])
        let empty = try store.report(["history"]), intact = try store.report(["logs", "--all"])
        check(empty == "No history entries." && intact == runtime, "independent history deletion while running")
        for index in 1...25 { store.save(DraftVersion(time: Date(), text: "Version \(index)", trigger: "enter")) }
        let recent = try store.report(["history"])
        check(recent.split(separator: "\n").count == 20 && recent.contains("Version 25"), "CLI shows recent versions")
        let small = try LocalLogs(folder: root.appendingPathComponent("rotation"), limit: 100)
        for _ in 0..<10 { small.log(attempts[0]) }
        let rotated = try small.rows(RequestLog.self, in: .runtime)
        check(rotated.count == 2, "bounded log rotation retains one previous segment")
        try small.clear(.runtime)
        let cleared = try small.rows(RequestLog.self, in: .runtime)
        check(cleared.isEmpty, "erase both log segments")
        let link = root.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: root)
        check((try? LocalLogs(folder: link)) == nil, "refuse a linked log directory")
    }
}
