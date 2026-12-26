import AppKit

final class Delayed: Inference {
    var calls: [(Data, String, (Data?) -> Void)] = []
    var timeouts = [Double]()
    var failure: Pi.Failure?
    var ready = false
    var preparations = 0
    func prepare() { preparations += 1 }
    func request(_ data: Data, instructions: String, timeout: Double, done: @escaping (Data?) -> Void) {
        calls.append((data, instructions, done))
        timeouts.append(timeout)
    }
    func cancel() {} // Intentionally deliver obsolete callbacks.
}

@main enum IMUnit {
    static var assertions = 0
    static func check(_ condition: @autoclosure () -> Bool, _ description: String) {
        guard condition() else { print("FAIL:", description); exit(1) }
        assertions += 1
    }
    static func wait(_ seconds: Double = 0.41) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }
    static func main() {
        let around = "We went to the zoo. I saw a shizi"
        let clue = Hint(before: around, after: " today. It roared.", draft: true, pinyin: true)!
        check(clue.left == "We went to the zoo. I saw a" && clue.right == "today. It roared.", "whole context")
        let answer = Data(#"{"han":"狮子","words":["lion","lion","big cat","狮子"]}"#.utf8)
        check(clue.validate(answer) == ["lion"], "verified pinyin, English only")
        let prefix = Hint(before: "I want to opti", after: "", draft: true)!
        let good = Data(#"{"words":["opt","options","optimize","optional","improve"]}"#.utf8)
        check(prefix.validate(good) == ["optimize"], "strict prefix and base verb")
        let overlap = Data(#"{"han":"是","words":["is"]}"#.utf8)
        check(Hint(before:"It shi",after:"",draft:true)!.validate(overlap).isEmpty, "English wins by default")
        let forced = Hint(before:"It shi",after:"",draft:true,pinyin:true)!
        check(forced.validate(overlap) == ["is"] && forced.validate(answer).isEmpty, "explicit verified pinyin")
        for s in ["somebody@example.com", "https://example.com", "reset token", "code 8031", "123-456-789",
                  "信用卡", "密码", "API key", "call +123", "some text\u{0}here", ""] {
            check(!Draft.allowed(s), "privacy filter")
            check(Review.payload(s) == nil, "grammar filter")
        }
        check(!Draft.allowed(String(repeating: "word ", count: 410)), "too long")
        check(Policy.contextRange(count: 2049, cursor: 1, line: nil, draft: true) == nil, "limit before read")
        let full = Policy.contextRange(count: 2048, cursor: 1700, line: nil, draft: true)
        check(full?.location == 0 && full?.length == 2048, "full permitted draft")
        let line = Policy.contextRange(count: 8000, cursor: 134, line: CFRange(location: 100, length: 50), draft: true)
        check(line?.location == 100 && line?.length == 50, "stay on verified line")
        func endLine(_ caret: Int? = 1, _ previous: Int? = 1, _ start: Int = 10,
                     _ length: Int = 4, cursor: Int = 14) -> CFRange? {
            Policy.verifiedEndLine(count: 14, cursor: cursor, insertion: caret,
                                   previous: previous, span: CFRange(location: start, length: length))
        }
        check(endLine()?.location == 10 && endLine()?.length == 4, "Notion final opti in second line")
        check(Policy.verifiedEndLine(count: 4, cursor: 4, insertion: 0, previous: 0,
              span: CFRange(location: 0, length: 4))?.length == 4, "Notion single block at end")
        check(endLine(nil) == nil && endLine(1, nil) == nil, "both rows required")
        check(endLine(2) == nil && endLine(-1,-1) == nil, "do not take a previous line")
        check(endLine(1,1,10,3) == nil && endLine(1,1,10,5) == nil, "line must end at insertion point")
        check(endLine(1,1,14,0) == nil && endLine(1,1,0,Int.max) == nil, "empty or overflowing row")
        check(endLine(cursor: 13) == nil, "no last-character fallback in the middle")
        let sentence = "He go home and she have a job."
        let fixes = Data(#"{"edits":[{"from":"she have","to":"she has","why":"第三人称单数用 has。"},{"from":"He go","to":"He goes","why":"主语是单数。"},{"from":"go home","to":"goes home","why":"重复。"},{"from":"he","to":"they","why":"单词的一部分。"},{"from":"fictitious","to":"fiction","why":"虚构。"}]}"#.utf8)
        check(Review.parse(fixes, in: sentence)?.map(\.from) == ["He go","she have"],"only grounded non-overlapping edits, in reading order")
        check(Review.parse(fixes, in: "Not relevant.") == nil, "reject invented fragments")
        check(Review.parse(Data(#"{"edits":[]}"#.utf8), in: sentence) == [],"clean")
        check(Review.parse(nil, in: sentence) == nil && Review.parse(good, in: sentence) == nil,"failure is not success")
        check(Review.parse(Data(#"{"edits":[{"from":"He go home now.","to":"He goes home now.","why":"整句。"}]}"#.utf8),
                           in: "He go home now.") == nil, "no full sentence rewrites")

        check(TabRequest(before: "I want to opti", after: "") == .word(prefix), "plain prefix")
        for mark in ["'", "‘", "’", "＇"] {
            check(TabRequest(before: "It shi" + mark, after: "") == .word(forced), "only remove a single quote")
            check(TabRequest(before: around + mark, after: " today. It roared.") == .word(clue),
                  "keep both sides of a marked clue")
        }
        if case .word(let word) = TabRequest(before: "We need to youhua", after: "") {
            check(word.mode == .prefix && word.validate(Data(#"{"han":"优化","words":["optimize"]}"#.utf8)).isEmpty,
                  "unmarked Latin never silently becomes pinyin")
        } else { check(false, "unmarked Latin is an English clue") }
        if case .word(let word) = TabRequest(before: "I feel 生气", after: "") {
            check(word.mode == .chinese, "committed Chinese still gives word hints")
        } else { check(false, "committed Chinese") }
        for text in ["", " ", "  ", "youhua;", "youhua；", "youhua.", "'", "youhua''", "youhua '", "生气'",
                     "a", "He go home.\n", "He go home.\t", "password hint. It shi'", "opti\n ", "hello@example.com "] {
            check(TabRequest(before: text, after: "") == nil, "no eligible request for " + text.debugDescription)
        }
        check(TabRequest(before: "We need to youhua'", after: "thing") == nil, "reject a split word")
        check(TabRequest(before: "I want to opti", after: " password") == nil, "full field filter applies on both sides")
        check(TabRequest(before: "He go home. ", after: "Password here.") == nil, "filter before narrowing to sentence")
        let long = String(repeating: "word ", count: 409) + "shi'"
        check(TabRequest(before: long, after: "") == nil, "check length before removing pinyin marker")
        for (left, right, expected) in [
            ("He go home ", "", "He go home"),
            ("First. He go home. ", "Next.", "He go home."),
            ("First. He go ", "home. Next.", "He go home."),
            ("first. he go ", "home. next.", "he go home."),
            ("first. he go home. ", "next.", "he go home."),
            ("we spoke. mr. smith go ", "home. next.", "mr. smith go home."),
            ("He went to the U.S. ", "last year. He works.", "He went to the U.S. last year."),
            ("It means fruit, e.g. ", "apples. next.", "It means fruit, e.g. apples."),
            ("First. He go home.   ", "", "He go home."),
            ("First. She go ", "home, and I stay. Next.", "She go home, and I stay."),
            ("First. They pay 3.50 ", "each. Next.", "They pay 3.50 each."),
            ("Before. Dr. Smith go ", "home! Next.", "Dr. Smith go home!"),
            ("Before. “She go home.” ", "Next.", "“She go home.”"),
            ("First. I go; she ", "stay. Next.", "I go; she stay."),
            ("上一句。She go home。 ", "下一句。", "She go home。"),
            ("Earlier line\nShe go ", "home\nLater line", "She go home"),
            ("Earlier. She go home.\u{a0}", "", "She go home."),
            ("She go home.　", "", "She go home."),
            ("🙂 I go. They go ", "home. I stay.", "They go home.")
        ] {
            let request = TabRequest(before: left, after: right)
            check(request == .grammar(expected), "current sentence for " + left + "|" + right + " got " + String(describing: request))
        }

        let first = AXUIElementCreateApplication(getpid()), second = AXUIElementCreateApplication(getppid())
        func sample(_ text: String, _ e: AXUIElement? = nil, after: String = "") -> Capture {
            Capture(field: e ?? first, count: (text + after).utf16.count, cursor: text.utf16.count,
                    before: text, after: after, caret: CGRect(x: 60, y: 60, width: 0, height: 16))
        }
        func metadata(_ value: Capture) -> Capture {
            Capture(field: value.field, count: value.count, cursor: value.cursor, before: "", after: "",
                    caret: value.caret, metadataOnly: true, composing: value.composing, composer: value.composer,
                    tabFilterPID: value.tabFilterPID)
        }

        // Replay a native OpenCode prompt without attaching a keyboard filter
        // to another process. Menu and shell controls fail the reader's policy.
        do {
            func prompt(_ text: String, _ field: AXUIElement? = nil) -> Capture {
                var c = sample(text, field)
                c.tabFilterPID = getpid()
                return c
            }
            var current: Capture? = prompt("")
            var visible: Card?
            var reads = 0
            let engine = Delayed()
            let chat = Assistant(read: { full in
                if full { reads += 1; return current }
                return current.map(metadata)
            }, engine: engine, display: { state, _ in visible = state })
            check(visible == Card() && !chat.canTab && !chat.handleEditorTab(), "empty prompt keeps native Tab")
            for (index, text) in ["你好🙂\nI want to opti", "We need to youhua'", "First. She go home. "].enumerated() {
                current = prompt(text)
                chat.handle(.edit)
                let before = reads
                check(visible == Card() && chat.canTab && chat.availability.route == .ready,
                      "an unavailable process filter leaves IMK available for this synthetic editor")
                check(chat.handleEditorTab() && reads == before && engine.calls.count == index,
                      "the foreground Tab callback only checks metadata")
                wait(0.04)
                check(engine.calls.count == index + 1, "one request per OpenCode Tab")
                let call = engine.calls[index]
                if index == 2 {
                    check(call.0 == Review.payload("She go home.") && call.1 == Review.instructions,
                          "OpenCode reviews only the current sentence")
                    call.2(Data(#"{"edits":[{"from":"She go","to":"She goes","why":"第三人称单数。"}]}"#.utf8))
                    if case .results(let edits) = visible?.check {
                        check(edits.first?.to == "She goes", "OpenCode review result")
                    } else { check(false, "OpenCode review missing") }
                } else {
                    check(call.1 == Hint.instructions && visible?.pinyin == (index == 1), "OpenCode word mode")
                    call.2(Data(#"{"han":"优化","words":["optimize"]}"#.utf8))
                    check(visible?.words == ["optimize"], "OpenCode word result")
                }
            }
            current = prompt("opti")
            chat.handle(.edit)
            let before = reads
            current = prompt("opti", second)
            check(!chat.handleEditorTab(), "different editor keeps Tab")
            current = nil
            check(!chat.handleEditorTab() && reads == before, "native menu or shell keeps Tab without draft reads")
            chat.tick()
            check(visible == nil && !chat.canTab, "hide when leaving the OpenCode prompt")
            current = prompt("opti")
            chat.tick()
            check(chat.handleEditorTab(), "prompt recovers after menu closes")
            current = nil
            wait(0.06)
            check(reads == before && engine.calls.count == 3 && visible == nil, "focus loss cancels queued Tab")
            chat.stop()
        }

        // Mirror the reader's same-field binding, including temporary AX failures.
        do {
            var field = sample("opti")
            var bound: AXUIElement?
            var misses = 0, reads = 0, hides = 0
            var visible: Card?
            let delayed = Delayed()
            let chat = Assistant(read: { full in
                if full {
                    guard let expected = bound, CFEqual(field.field, expected), misses == 0 else {
                        misses = max(0, misses - 1)
                        bound = nil
                        return nil
                    }
                    reads += 1
                    return field
                }
                bound = field.field
                return metadata(field)
            }, engine: delayed, display: { state, _ in
                if state == nil && visible != nil { hides += 1 }
                visible = state
            })
            let answer = Data(#"{"words":["option"]}"#.utf8)
            chat.handle(.edit)
            wait()
            check(delayed.calls.isEmpty && reads == 0 && visible == Card(), "typing and pause show only status")
            chat.handle(.tab)
            check(delayed.calls.count == 1, "Tab starts immediately")
            chat.handle(.activate)
            delayed.calls.last?.2(answer)
            chat.handle(.activate)
            check(hides == 0 && visible?.words == ["option"], "late activations preserve reply")
            field = sample("She go home. ")
            chat.handle(.edit)
            chat.handle(.tab)
            chat.handle(.activate)
            check(visible?.check == .busy, "activation preserves grammar review")
            let oldReply = delayed.calls.last!.2
            let prior = reads
            field = sample("opt", second)
            chat.tick()
            check(visible == Card() && reads == prior, "new editor shows status without reading text")
            oldReply(nil)
            field = sample("opti", second)
            chat.tick()
            wait()
            check(delayed.calls.count == 2 && visible == Card(), "silent edit after focus switch cannot trigger")
            chat.handle(.tab)
            misses = 1
            delayed.calls.last?.2(answer)
            check(visible?.words == ["option"], "retry a transient AX failure")
            let stable = hides
            misses = 1
            chat.tick()
            check(visible?.words == ["option"] && hides == stable, "one missed read cannot flash the panel")
            field = sample("The first opti", second)
            chat.handle(.edit)
            misses = 1
            chat.handle(.tab)
            check(delayed.calls.count == 4 && visible?.waiting == true, "retry a transient range failure on Tab")
            field = sample("opti", first)
            delayed.calls.last?.2(answer)
            wait(0.2)
            check(visible == Card() && delayed.calls.count == 4, "late reply cannot trigger in another field")
            chat.stop()
        }
        // A remount may retain a pending result only with a verified match.
        for scenario in ["poll", "reply", "window", "frame", "id", "text", "dismiss"] {
            let frame = CGRect(x: 35, y: 44, width: 320, height: 58)
            var field = sample("opti")
            field.composer = .init(window: first, frame: frame, classes: ["ProseMirror"], identifier: nil)
            var bound: AXUIElement?
            var comparisons = 0
            var visible: Card?
            let model = Delayed()
            let chat = Assistant(read: { full in
                if full {
                    guard let bound, CFEqual(field.field, bound) else { return nil }
                    if CFEqual(field.field, second) { comparisons += 1 }
                    return field
                }
                bound = field.field
                return metadata(field)
            }, engine: model, display: { state, _ in visible = state })
            chat.handle(.tab)
            if scenario == "dismiss" { chat.handle(.dismiss) }
            field = sample(scenario == "text" ? "attr" : "opti", second)
            field.composer = .init(window: scenario == "window" ? second : first,
                                   frame: scenario == "frame" ? frame.offsetBy(dx: 0, dy: 90) : frame,
                                   classes: ["ProseMirror"], identifier: scenario == "id" ? "other" : nil)
            if scenario != "reply" { chat.tick() }
            model.calls.last?.2(Data(#"{"words":["option"]}"#.utf8))
            if ["poll", "reply"].contains(scenario) {
                check(model.calls.count == 1 && visible?.words == ["option"], "remount during " + scenario)
            } else {
                check(model.calls.count == 1 && visible == Card(), "reject remount with different " + scenario)
                check(comparisons == (scenario == "text" ? 1 : 0), "metadata fence for " + scenario)
            }
            chat.stop()
        }
        for delayedFocus in [false, true] {
            var ready = !delayedFocus
            var text = "The first opt"
            var reads = 0, bindings = 0
            let engine = Delayed()
            let startup = Assistant(read: { full in
                if full { reads += 1; return sample(text) }
                guard ready else { return nil }
                bindings += 1
                return metadata(sample(text))
            }, engine: engine, display: { _, _ in })
            ready = true
            if delayedFocus { wait(0.10) }
            check(bindings > 0 && startup.canTab, "establish focus even with delayed AX")
            text += "i"
            startup.tick()
            wait()
            check(reads == 0 && engine.calls.isEmpty, "no text or requests for missed IMK signal")
            startup.handle(.tab)
            check(engine.calls.count == 1 && engine.calls.first?.0 == Hint(before: text, after: "", draft: true)?.input,
                  "Tab works after a missed signal")
            startup.stop()
        }
        var probes = 0
        let stopped = Assistant(read: { _ in probes += 1; return nil }, engine: Delayed(), display: { _,_ in })
        stopped.stop()
        wait(0.10)
        check(probes == 1, "no focus retry after stop")

        var c: Capture? = sample("I want to op")
        var reads = 0
        var screen: Card?
        var rect = CGRect.zero
        let model = Delayed()
        let agent = Assistant(read: { full in
            if full { reads += 1; return c }
            return c.map(metadata)
        }, engine: model, display: { card, position in screen = card; rect = position })
        agent.handle(.activate)
        check(screen == Card() && reads == 0 && agent.canTab, "focus shows only the idle icon")
        for s in ["I want to op","I want to opt","I want to opti"] {
            c = sample(s); agent.handle(.edit)
        }
        wait(0.55)
        check(screen == Card() && reads == 0 && model.calls.isEmpty && model.preparations == 0,
              "no automatic text reads, model work or buttons")
        agent.handle(.tab)
        check(model.calls.count == 1 && model.calls[0].1 == Hint.instructions && screen?.waiting == true,
              "one direct Tab")
        c = sample("I want to opt")
        agent.handle(.edit)
        model.calls[0].2(good)
        wait()
        check(screen == Card() && model.calls.count == 1, "delete cancels and never regenerates by itself")
        agent.handle(.tab)
        model.calls[1].2(good)
        check(screen?.words == ["optimize"], "fresh suggestions after next Tab")
        c = sample(sentence)
        agent.handle(.edit)
        agent.handle(.tab)
        check(model.calls.count == 2 && screen == Card(), "punctuation alone is not a grammar trigger")
        c = sample("First. He go home and ", after: "she have a job. Next.")
        agent.handle(.edit)
        wait()
        check(model.calls.count == 2 && screen == Card(), "space alone is idle")
        agent.handle(.tab)
        check(model.calls.count == 3 && model.calls.last?.1 == Review.instructions && screen?.check == .busy &&
              model.calls.last?.0 == Review.payload(sentence), "only the current sentence is sent")
        agent.closeHint()
        model.calls[2].2(fixes)
        check(screen == Card(), "close discards reply, returns to status")
        agent.handle(.tab)
        c = sample("First. He go home and ", after: "she have a bus. Next.")
        model.calls[3].2(fixes)
        check(screen == Card(), "same-length replacement on right discards grammar")
        c = sample(sentence + " ")
        agent.handle(.edit)
        agent.handle(.tab)
        model.calls[4].2(fixes)
        check(screen?.check == .results(Review.parse(fixes, in: sentence)!), "grammar explanations after final space")
        c = sample(sentence + " ", second)
        agent.refresh()
        check(screen == Card(), "same text in different editor")
        c = sample("It shi'")
        agent.handle(.edit)
        wait()
        check(model.calls.count == 5, "single quote alone is idle")
        agent.handle(.tab)
        check(model.calls.last?.0 == forced.input, "strip the marker only from the model clue")
        model.calls.last?.2(overlap)
        check(screen?.words == ["is"] && screen?.pinyin == true, "explicit pinyin for an English-looking prefix")
        agent.handle(.tab)
        agent.handle(.dismiss)
        model.calls.last?.2(overlap)
        check(screen == nil && !agent.canTab, "switch input source discards all results")
        c = sample("He go home. ")
        agent.handle(.edit); agent.handle(.tab)
        model.calls.last?.2(nil)
        check(screen?.check == .failed, "failed check distinct from zero issues")
        let n = model.calls.count
        for blocked in ["Password example. We need to opti", "token here. He go home. ", "Password. It shi'"] {
            c = sample(blocked)
            agent.handle(.edit); agent.handle(.tab)
            check(screen == Card() && model.calls.count == n, "filter sensitive text before any mode")
        }
        c = nil
        agent.handle(.edit)
        agent.handle(.tab)
        check(screen == nil && !agent.canTab && model.calls.count == n, "ineligible editor")
        c = sample("")
        agent.tick()
        check(!agent.canTab && screen == Card(), "empty editor keeps native Tab and status")
        c = sample("opti")
        c?.composing = true
        agent.tick()
        check(!agent.canTab && screen == nil, "composition keeps native Tab")
        c = sample("I want to op")
        agent.tick()
        c = sample("I want to opti")
        agent.tick()
        wait()
        check(model.calls.count == n, "no requests on missed edits")
        agent.handle(.tab)
        model.calls.last!.2(good)
        c = sample("I want to opt")
        agent.tick()
        wait()
        check(model.calls.count == n + 1 && screen == Card(), "silent deletion collapses result")
        c = sample("I want to youhua'")
        agent.handle(.edit); agent.handle(.tab)
        model.calls.last!.2(nil)
        check(model.calls.count == n + 3 && screen?.waiting == true, "retry a transport failure within one Tab")
        model.calls.last!.2(nil)
        check(model.calls.count == n + 3 && screen?.notice == .failed, "transport retries are bounded")
        agent.handle(.tab)
        model.calls.last!.2(Data(#"{"words":[]}"#.utf8))
        check(model.calls.count == n + 4 && screen?.notice == .empty, "no retry for intentional empty answer")
        agent.handle(.tab)
        let retry = Hint(before: "I want to youhua", after: "", draft: true, pinyin: true)!
        check(model.calls.count == n + 5 && model.calls.last?.0 == retry.input, "fresh Tab retains explicit pinyin")
        model.calls.last!.2(Data(#"{"han":"优化","words":["optimize"]}"#.utf8))
        check(screen?.pinyin == true && screen?.words == ["optimize"], "verified pinyin result")
        c = sample("The first opt")
        agent.handle(.edit); agent.handle(.tab)
        let beforeLastKey = model.calls.count
        c = sample("The first opti")
        model.calls.last!.2(Data(#"{"words":["opted"]}"#.utf8))
        wait()
        check(screen == Card() && model.calls.count == beforeLastKey, "late response cannot start a new request")
        let option = Data(#"{"words":["option"]}"#.utf8)
        agent.handle(.tab)
        let late = model.calls.last!.2
        agent.handle(.tab)
        late(Data(#"{"words":["options"]}"#.utf8))
        check(screen?.waiting == true, "only newest Tab can display results")
        model.calls.last!.2(option)
        check(screen?.words == ["option"], "show newest result")

        let firstDraft = sample("The first opti")
        let missing = Capture(field: first, count: firstDraft.count, cursor: firstDraft.cursor,
                              before: "", after: "", caret: .zero, metadataOnly: true)
        let beforeCold = model.calls.count
        c = missing
        agent.handle(.edit); wait()
        check(screen == nil && model.calls.count == beforeCold && model.preparations == 0,
              "no automatic model preparation on missing caret")
        agent.handle(.tab)
        wait(0.2)
        check(model.calls.count == beforeCold, "explicit Tab waits for geometry")
        c = firstDraft
        wait(0.20)
        check(screen?.waiting == true && model.calls.count == beforeCold + 1, "explicit Tab recovers its own caret")
        c = missing
        model.calls.last!.2(option)
        check(screen == nil, "reply during lost geometry stays hidden")
        c = firstDraft
        agent.tick()
        check(screen?.words == ["option"] && model.calls.count == beforeCold + 1 && rect == firstDraft.caret,
              "redisplay only after live verification, no second request")
        c = missing
        agent.tick()
        c = sample("The first attr")
        agent.tick()
        check(screen == Card(), "equal-length replacement cannot resurrect hidden words")
        agent.reset()
        c = sample("opti")
        agent.handle(.edit)
        agent.handle(.activate)
        wait()
        check(model.calls.count == beforeCold + 1, "late activation cannot request a hint")
        agent.handle(.tab)
        c = sample("opti", second)
        model.calls.last!.2(option)
        wait()
        check(screen == Card() && model.calls.count == beforeCold + 2, "focus change while replying")
        c = missing
        agent.handle(.edit); agent.handle(.tab)
        c = nil
        agent.tick()
        c = firstDraft
        wait()
        check(screen == Card() && model.calls.count == beforeCold + 2, "lost focus cancels cold wait")
        c = missing
        agent.handle(.edit); agent.handle(.tab)
        c = sample("The first optio")
        agent.tick()
        check(screen == Card() && model.calls.count == beforeCold + 2, "edit while waiting for geometry cancels Tab")
        agent.stop()
        do { try testActivity(); try testEditors() } catch { print("FAIL:", error); exit(1) }
        print("PASS", assertions, "input method checks")
    }
}
