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
        let clue = Hint(before: around, after: " today. It roared.", draft: true)!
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

        let first = AXUIElementCreateApplication(getpid()), second = AXUIElementCreateApplication(getppid())
        func sample(_ text: String, _ e: AXUIElement? = nil) -> Capture {
            let n = text.utf16.count
            return Capture(field:e ?? first, count:n, cursor:n, before:text, after:"", caret:CGRect(x:60,y:60,width:0,height:16))
        }
        // A companion starting with Wisp selected may miss the first edit
        // if the key arrives before the first timer fires. Never infer edits
        // from existing text alone.
        for delayedFocus in [false, true] {
            var ready = !delayedFocus
            var text = "The first opt"
            var reads = 0, metadata = 0
            let engine = Delayed()
            let startup = Assistant(read: { full in
                if full { reads += 1; return sample(text) }
                guard ready else { return nil }
                metadata += 1
                let value = sample(text)
                return Capture(field: first, count: value.count, cursor: value.cursor,
                               before: "", after: "", caret: value.caret, metadataOnly: true)
            }, engine: engine, display: { _,_ in })
            ready = true
            if delayedFocus { wait(0.10) }
            check(metadata > 0, "establish focus before the first timer tick even with delayed AX")
            check(reads == 0 && engine.calls.isEmpty, "no text or request on startup")
            text += "i"
            startup.tick()
            wait()
            check(engine.calls.count == 1 && engine.calls.first?.0 ==
                  Hint(before: text, after: "", draft: true)?.input,
                  "first key before the first poll with no IMK signal")
            startup.stop()
        }
        var probes = 0
        let stopped = Assistant(read: { _ in probes += 1; return nil },
                                engine: Delayed(), display: { _,_ in })
        stopped.stop()
        wait(0.10)
        check(probes == 1, "no focus retry after stop")
        var c: Capture? = sample("I want to op")
        var reads = 0
        var screen: Card?
        let model = Delayed()
        let agent = Assistant(read: { full in
            if full { reads += 1; return c }
            guard let c else { return nil }
            return Capture(field:c.field,count:c.count,cursor:c.cursor,before:"",after:"",caret:c.caret,metadataOnly:true)
        }, engine:model, display:{ card,_ in screen = card })
        agent.handle(.activate)
        check(screen == nil && reads == 0, "activation is not editing")
        for s in ["I want to op","I want to opt","I want to opti"] {
            c = sample(s); agent.handle(.edit)
        }
        check(screen == Card() && reads == 0 && model.calls.isEmpty, "button while typing, no text read or request")
        wait()
        check(model.calls.count == 1 && model.calls[0].1 == Hint.instructions, "one paused edit")
        c = sample("I want to opt")
        agent.handle(.edit)
        model.calls[0].2(good)
        check(screen == Card(), "invalidate immediately on delete")
        wait()
        model.calls[1].2(good)
        check(screen?.words == ["optimize"], "fresh suggestions after delete")
        c = sample(sentence)
        agent.handle(.edit)
        wait()
        check(model.calls.count == 2 && screen == Card(), "punctuation leaves button, no auto check")
        agent.toggleCheck()
        check(model.calls.count == 3 && model.calls.last?.1 == Review.instructions && screen?.check == .busy, "manual grammar")
        agent.toggleCheck()
        model.calls[2].2(fixes)
        check(screen?.check == .closed, "collapse discards reply")
        agent.toggleCheck()
        c = sample("He go home and she have a bus.")
        model.calls[3].2(fixes)
        check(screen == Card(), "same-length edit discards the grammar reply, keeps only the button")
        c = sample(sentence)
        agent.handle(.edit)
        agent.toggleCheck()
        model.calls[4].2(fixes)
        check(screen?.check == .results(Review.parse(fixes, in: sentence)!), "check before debounce cancels suggestions")
        c = sample(sentence, second)
        agent.refresh()
        check(screen == nil, "different editor, same text")
        c = sample("It shi")
        agent.handle(.edit); wait()
        agent.togglePinyin()
        model.calls.last?.2(overlap)
        check(screen?.words == ["is"] && screen?.pinyin == true, "manual pinyin button")
        agent.toggleCheck()
        agent.handle(.dismiss)
        model.calls.last?.2(fixes)
        check(screen == nil, "switch input source discards all results")
        c = sample("He go home.")
        agent.handle(.edit); agent.toggleCheck()
        model.calls.last?.2(nil)
        check(screen?.check == .failed, "failed check distinct from zero issues")
        let n = model.calls.count
        c = sample("Password example. We need to opti")
        agent.handle(.edit); agent.toggleCheck()
        check(screen == nil && model.calls.count == n, "sensitive earlier sentence blocks the complete draft")
        c = nil
        agent.handle(.edit)
        check(screen == nil && model.calls.count == n, "ineligible editor")
        c = sample("I want to op")
        agent.tick()
        c = sample("I want to opti")
        agent.tick()
        wait()
        check(model.calls.count == n + 1, "recover a missed input notification")
        model.calls.last!.2(good)
        c = sample("I want to opt")
        agent.tick()
        wait()
        check(model.calls.count == n + 2, "silent deletion is rescheduled")
        model.calls.last!.2(good)
        agent.tick()
        wait()
        check(model.calls.count == n + 2, "no repeated model calls at rest")
        c = sample("I want to youhua")
        agent.handle(.edit); wait()
        model.calls.last!.2(nil)
        check(model.calls.count == n + 4 && screen?.waiting == true, "retry one transport failure in same editor")
        model.calls.last!.2(nil)
        check(model.calls.count == n + 4 && screen?.waiting == false && screen?.canTogglePinyin == true,
              "bounded retries with explicit pinyin available")
        agent.handle(.edit); wait()
        model.calls.last!.2(Data(#"{"words":[]}"#.utf8))
        check(model.calls.count == n + 5, "no retry for intentional empty answer")
        check(screen?.canTogglePinyin == true && screen?.words == [], "offer explicit pinyin after an ambiguous miss")
        agent.togglePinyin()
        let retry = Hint(before: "I want to youhua", after: "", draft: true, pinyin: true)!
        check(model.calls.count == n + 6 && model.calls.last?.0 == retry.input, "explicit retry uses pinyin and the same draft")
        model.calls.last!.2(Data(#"{"han":"优化","words":["optimize"]}"#.utf8))
        check(screen?.pinyin == true && screen?.words == ["optimize"], "verified pinyin result after an empty response")

        // No IMK notification. The reply for "opt" beats the next metadata poll.
        c = sample("The first opt")
        agent.handle(.edit); wait()
        let beforeLastKey = model.calls.count
        c = sample("The first opti")
        model.calls.last!.2(Data(#"{"words":["opted"]}"#.utf8))
        check(screen?.words.isEmpty != false, "discard response racing the last keystroke")
        wait()
        check(model.calls.count == beforeLastKey + 1 &&
              model.calls.last?.0 == Hint(before:"The first opti",after:"",draft:true)?.input,
              "recover last keystroke when a response arrives before polling")
        let option = Data(#"{"words":["option"]}"#.utf8)
        model.calls.last!.2(option)
        check(screen?.words == ["option"], "show recovered result without requiring retyping")
        let firstDraft = sample("The first opti")
        let missing = Capture(field:first, count:firstDraft.count, cursor:firstDraft.cursor,
                              before:"", after:"", caret:.zero, metadataOnly:true)
        let beforeCold = model.calls.count
        c = missing
        agent.handle(.edit); wait(0.62)
        check(screen == nil && model.calls.count == beforeCold && model.preparations == 1,
              "prepare once during cold caret delay, no payload")
        c = firstDraft
        wait(0.20)
        check(screen?.waiting == true && model.calls.count == beforeCold + 1, "cold caret recovered")
        c = missing
        model.calls.last!.2(option)
        check(screen == nil, "reply during lost geometry stays hidden")
        c = firstDraft
        agent.tick()
        check(screen?.words == ["option"] && model.calls.count == beforeCold + 1,
              "redisplay only after live verification, no second request")
        c = missing
        agent.tick()
        c = sample("The first attr")
        agent.tick()
        check(screen?.words.isEmpty != false, "equal-length replacement cannot resurrect hidden words")
        agent.reset()
        c = sample("opti")
        agent.handle(.edit)
        agent.handle(.activate)
        wait()
        check(model.calls.count == beforeCold + 2, "late activation cannot erase the first edit")
        c = sample("opti",second)
        model.calls.last!.2(option)
        wait()
        check(screen == nil && model.calls.count == beforeCold + 2, "focus change while replying does not schedule a new field")
        c = missing
        agent.handle(.edit); wait()
        c = nil
        agent.tick()
        c = firstDraft
        wait()
        check(screen == nil && model.calls.count == beforeCold + 2, "lost focus cancels cold wait")
        agent.stop()
        do { try testActivity() } catch { print("FAIL activity:", error); exit(1) }
        print("PASS",assertions,"input method checks")
    }
}
