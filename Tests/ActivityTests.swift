import AppKit

extension IMUnit {
    static func testActivity() throws {
        let args = ["--history", "--model", "deepseek-sample", "--pause-ms", "100", "--timeout-ms", "1200"]
        let options = RunOptions.parse(args)!
        check(options.history && options.model == "deepseek-sample", "opt in to history and a model")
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
        let field = AXUIElementCreateApplication(getpid())
        let other = AXUIElementCreateApplication(getppid())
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
        check(versions == ["A", "An", "And", "An", "At", "An unsent draft."], "unsent, rapid, deleted and equal-length edits without duplicates")
        check(engine.calls.isEmpty && attempts.isEmpty, "history does not initiate requests")
        text = ""
        agent.handle(.activate)
        agent.handle(.edit) // before the host commits the change
        text = "A delayed edit."
        wait(0.04)
        check(versions.last == text, "catch a host update that follows the IMK notification")
        agent.handle(.dismiss)
        let safeCount = versions.count
        for unsafe in ["Password is hidden", "mail@example.com", "code 1234", String(repeating: "X", count: 2050)] {
            change(unsafe)
        }
        marked = true; change("Uncommitted"); marked = false
        missing = true; change("No caret"); missing = false
        focused = nil; change("Unverified")
        focused = field; text = "Initial field"
        agent.handle(.activate)
        agent.handle(.edit)
        focused = other; text = "A different field"
        wait(0.04)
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
        check(engine.timeouts == [1.2], "configured timeout and pause")
        time += 0.35
        engine.calls.last!.2(answer)
        check(attempts.count == 1 && attempts[0].prewarmed && attempts[0].results == 1, "one valid response")
        check(attempts[0].totalMS == 450 && attempts[0].requestMS == 350, "separate elapsed and request durations")
        check(attempts[0].config.model == options.model && attempts[0].config.pauseMS == 100 &&
              attempts[0].config.timeoutMS == 1200, "report actual model settings")
        change("The first opt")
        wait(0.15)
        agent.handle(.dismiss)
        engine.calls.last!.2(answer)
        check(attempts.count == 2 && attempts.last?.outcome == .cancelled, "cancel once, ignore late reply")
        change("We need to opti")
        wait(0.15)
        engine.failure = .timeout
        time += 1.2
        engine.calls.last!.2(nil)
        engine.failure = nil
        time += 0.2
        engine.calls.last!.2(Data(#"{"words":[]}"#.utf8))
        check(attempts.suffix(2).map(\.outcome) == [.timeout, .empty] && attempts.last?.attempt == 2 &&
              attempts.last?.totalMS == 1400, "timeout and its retry include both waits")
        agent.toggleCheck()
        engine.calls.last!.2(Data(#"{"edits":[]}"#.utf8))
        check(attempts.last?.config.task == "grammar" && attempts.last?.outcome == .ok &&
              attempts.last?.config.timeoutMS == 16000, "zero errors is valid grammar")
        change("A different opti")
        wait(0.15)
        engine.calls.last!.2(Data("broken JSON".utf8))
        check(attempts.last?.outcome == .invalid, "malformed output is not a valid empty reply")
        change("The first opti")
        wait(0.15)
        text = "The first option"
        engine.calls.last!.2(answer)
        check(attempts.last?.outcome == .stale, "reply races changed text")
        agent.stop()

        off.edit()
        off.start("prefix", timeout: 2.8, warm: false)
        off.finish(.launchFailed)
        let report = try store.report(["stats"])
        check(report.contains("deepseek-flash") && report.contains("deepseek-sample") &&
              report.contains("timeouts=1") && report.contains("retries=1"), "stats grouped by model and config")
        check(report.contains("request=200/350ms total=450/1400ms"), "percentiles exclude failures and cancellations")
        let drafts = try store.rows(DraftVersion.self, in: .history)
        check(drafts.map(\.text) == versions, "all saved versions survive disk round trip")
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
        for index in 1...25 { store.save(DraftVersion(time: Date(), text: "Version \(index)")) }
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
