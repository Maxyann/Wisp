import Foundation
import ApplicationServices

private final class FakeEngine: Suggesting {
    var warmups = 0
    func prepare() { warmups += 1 }
    var requests: [Hint] = []
    var completions: [([String])->Void] = []
    func ask(_ hint: Hint, done: @escaping ([String]) -> Void) {
        requests.append(hint)
        completions.append(done)
    }
    // Deliberately ignore cancellation to exercise stale callbacks.
    func cancel() {}
}
private final class FakeDisplay: Displaying {
    var visible = [String]()
    var showCount = 0
    func show(_ words: [String], above: CGRect) { visible = words; showCount += 1 }
    func hide() { visible = [] }
}

@main
struct Tests {
    static var total = 0
    static func check(_ condition: @autoclosure () -> Bool, _ name: String) {
        guard condition() else { print("FAIL", name); exit(1) }
        total += 1
    }
    static func wait() { RunLoop.main.run(until: Date().addingTimeInterval(Monitor.pause + 0.06)) }
    static func main() {
        let opti = Hint(before: "We should Opti", after: " a slow query.")!
        check(opti.mode == .prefix, "opti prefix")
        check(opti.left == "We should" && opti.right == "a slow query", "both sides of the current sentence")
        func result(_ hint: Hint, _ words: [String], _ han: String = "") -> [String] {
            hint.validate(try! JSONSerialization.data(withJSONObject: ["han":han,"words":words]))
        }
        let neutral = Hint(before:"opti",after:"")!
        check(result(neutral, ["opt","opti","options","OPTIMIZE","optimize","optional","improve","优化","optimum","optic"]) ==
              ["options","optimize","optional","optimum"], "strict prefix, no truncation, case, unique top four")
        check(result(opti,["optimized","optimizing","optimize","optimise"]) == ["optimize","optimise"],"base form after modal")
        let verb = Hint(before:"I want to opti",after:"")!
        check(result(verb,["optimize","optimism","optimum","optimistic"]) == ["optimize"],"prefer recognized verbs")
        check(result(Hint(before:"The first opti",after:" is cheaper")!,["option"]) == ["option"],"do not force verbs in noun context")
        check(Clues.preferBaseVerbs(["handle","process","run","improve"]) == ["handle","process","run","improve"],"noun-verb ambiguity")
        check(result(opti, ["opt","improve"], "优化").isEmpty, "model cannot override English")
        check(opti.validate(Data("optimize this!".utf8)).isEmpty, "reject free text")
        check(result(opti, ["opti on","opti!","opt1","optimize the query"]).isEmpty, "single words only")
        let pinyin = Hint(before: "We should youhua", after:"")!
        check(pinyin.mode == .ambiguous, "unaccented pinyin")
        check(result(pinyin, ["optimize","improve"],"优化") == ["optimize","improve"], "verified pinyin")
        check(result(pinyin, ["optimize"],"错误").isEmpty, "unrelated han cannot bypass prefix")
        check(result(Hint(before:"We should you", after:"")!,["improve"],"有").isEmpty, "ambiguous prefixes prefer English")
        check(result(Hint(before:"I feel 生气",after:"")!,["angry","生气","very mad"]) == ["angry"], "committed Chinese")
        let narrow = Hint(before: "Earlier words. This is opti", after: " for you! Unrelated words.")!
        check(narrow.left == "This is" && narrow.right == "for you", "sentence boundary")
        let long = Hint(before:String(repeating:"word ", count:90)+"opti",after:String(repeating:" note",count:40))!
        check(long.left.count <= 120 && long.right.count <= 48, "hard length limit")
        for text in ["", "test ", "I a", "user@place.com", "My password is opti", "https://x.test/test", "token=abc", "code 123456", "验证码 abcd"] {
            check(Hint(before:text,after:"") == nil,"blocked sample")
        }
        check(Hint(before:"an opti",after:"on") == nil, "word split at cursor")
        for name in ["AXSearchField","AXSecureTextField","AXUnknown"] {
            check(!Policy.safe(role:"AXTextArea", subrole:name, labels:[]), "blocked subrole")
        }
        for name in ["Search here","find","搜索","password","xterm-helper-textarea","OTP","filter"] {
            check(!Policy.safe(role:"AXTextArea",subrole:nil,labels:[name]),"blocked label")
        }
        for name in ["AXTextField","AXGroup","AXWebArea","AXStaticText","AXComboBox"] {
            check(!Policy.safe(role:name,subrole:nil,labels:[]),"non-editor")
        }
        // OpenCode Desktop 2.6.4 exposes the chat prompt, its suggestion
        // lists and shell mode as different native accessibility controls.
        let promptHelp = "Ask anything, / for commands, @ for context…"
        func openCodePrompt(_ role: String = "AXComboBox", id: String? = "prompt", expanded: Bool? = false,
                            subrole: String? = nil, placeholder: String? = nil, label: String = "Prompt") -> Bool {
            Policy.safe(role: role, subrole: subrole, labels: [label], bundle: Policy.openCode,
                        identifier: id, placeholder: placeholder, expanded: expanded)
        }
        check(Policy.openCode == "ai.opencode.desktop" && Policy.classicApps.contains(Policy.openCode)
              && Policy.tabFilterHosts.contains(Policy.openCode) && !Policy.chromiumHosts.contains(Policy.openCode),
              "OpenCode uses native geometry and a focused Tab filter")
        check(EditorTab.plainTab(48, flags: []) && !EditorTab.plainTab(36, flags: []), "only Tab goes to the filter")
        for modifier: CGEventFlags in [.maskCommand, .maskControl, .maskShift, .maskAlternate, .maskSecondaryFn] {
            check(!EditorTab.plainTab(48, flags: modifier), "modified Tab stays native")
        }
        check(openCodePrompt(placeholder: promptHelp) && openCodePrompt(), "empty and populated OpenCode prompt")
        for id in [nil, "", "search", "other-prompt", "terminal", "model-picker"] {
            check(!openCodePrompt(id: id), "require exact OpenCode prompt identifier")
        }
        for role in ["AXTextArea", "AXTextField", "AXStaticText", "AXList", "AXGroup"] {
            check(!openCodePrompt(role), "OpenCode shell, unrelated input and completion menu excluded")
        }
        check(!openCodePrompt(expanded: true) && !openCodePrompt(expanded: nil), "require closed completion list")
        check(!openCodePrompt(subrole: "AXSecureTextField"), "OpenCode protected subrole")
        for unsafe in ["Password", "Search", "Shell input", "Command prompt", "终端", "API key"] {
            check(!openCodePrompt(placeholder: promptHelp, label: unsafe), "prompt help never overrides unsafe label")
            check(!openCodePrompt(placeholder: unsafe), "unsafe OpenCode placeholder")
        }
        check(!Policy.safe(role: "AXComboBox", subrole: nil, labels: ["Prompt"], bundle: "com.apple.Safari",
                           identifier: "prompt", expanded: false), "no generic combo box access")
        check(!Policy.safe(role: "AXTextArea", subrole: nil, labels: [], placeholder: promptHelp),
              "slash command placeholder exception confined to OpenCode")
        check(Policy.safe(role: "AXTextField", subrole: nil, labels: [], placeholder: "Message")
              && Policy.safe(role: "AXTextField", subrole: nil, labels: [], identifier: "chat-input"),
              "standard single-line editor metadata still works")
        check(!Policy.classicApps.contains("com.apple.Terminal") && !Policy.classicApps.contains("com.googlecode.iterm2"),"terminal output")
        for bundle in ["com.apple.Terminal","com.googlecode.iterm2","com.mitchellh.ghostty","dev.warp.Warp-Stable",
                       "net.kovidgoyal.kitty","org.alacritty","com.github.wez.wezterm"] {
            check(!Policy.classicApps.contains(bundle) && !Policy.chromiumHosts.contains(bundle),"no terminal host")
        }
        for label in ["xterm-helper-textarea","Command prompt","Web Terminal","Shell input","bash","zsh",
                      "Console","tty-input","shellPrompt","CLI","REPL","命令行","终端","終端機","控制台"] {
            check(!Policy.safe(role:"AXTextArea",subrole:nil,labels:[label]), "embedded terminal")
            check(!Policy.safe(role:"AXTextField",subrole:nil,labels:["Message",label]),"terminal label wins over message")
        }
        check(Policy.safe(role:"AXTextArea", subrole:nil, labels:["client-message", "ProseMirror"]), "normal web editor")
        for status in [AXError.cannotComplete, .invalidUIElement, .failure, .apiDisabled] {
            check(!AX.metadataAvailable(status),"uncertain metadata must suppress reading")
        }
        for status in [AXError.success, .attributeUnsupported, .noValue] {
            check(AX.metadataAvailable(status),"optional attribute status")
        }
        for key in [kAXIdentifierAttribute, kAXDescriptionAttribute] {
            check(AX.metadataAvailable(.failure,key:key,nativeTextView:true),"empty AppKit label")
            check(!AX.metadataAvailable(.failure,key:key),"web labels still fail closed")
            check(!AX.metadataAvailable(.cannotComplete,key:key,nativeTextView:true),"label timeout")
        }
        for key in [kAXSubroleAttribute,"AXSecure","AXProtectedContent","AXDOMClassList","AXReadOnly"] {
            check(!AX.metadataAvailable(.failure,key:key,nativeTextView:true),"required safeguards remain strict")
        }
        check(Policy.chromiumHosts.contains("com.openai.codex") && Policy.chromiumHosts.contains("com.google.Chrome")
              && !Policy.chromiumHosts.contains("com.apple.Terminal"), "Chromium geometry hosts")
        for bundle in ["notion.id", "com.anysphere.sand", "com.todesktop.230313mzl4w4u92"] {
            check(Policy.classicApps.contains(bundle) && Policy.chromiumHosts.contains(bundle), "desktop host registered")
        }
        for bundle in [Policy.grokBot, Policy.grokBuild] {
            let prompt = ["tiptap", "ProseMirror", "prompt-editor"]
            check(Policy.acceptsEditor(bundle:bundle, role:"AXTextArea", classes:prompt), "Grok composer")
            check(!Policy.acceptsEditor(bundle:bundle, role:"AXTextField", classes:prompt), "unverified single line")
            for classes in [[], ["inputarea"], ["ProseMirror"], ["tiptap","ProseMirror"], ["prompt"]] {
                check(!Policy.acceptsEditor(bundle:bundle,role:"AXTextArea",classes:classes), "reject ambiguous editor")
            }
            for excluded in ["search messages","xterm-helper-textarea","monaco","Shell input","password"] {
                check(!Policy.safe(role:"AXTextArea", subrole:nil, labels:prompt + [excluded]), "prompt never overrides exclusions")
            }
        }
        let line = CFRange(location:500,length:32)
        for cursor in [500,510,532] {
            let span = Policy.contextRange(count:1600, cursor:cursor, line:line)
            check(span?.location == 500 && span?.length == 32, "Notion stays within the current line")
        }
        for cursor in [0,499,533,1600] {
            check(Policy.contextRange(count:1600, cursor:cursor, line:line) == nil,"stale Notion line rejected")
        }
        check(Policy.contextRange(count:510,cursor:505,line:line) == nil,"line beyond field")
        check(Policy.contextRange(count:600,cursor:505,line:CFRange(location:500,length:Int.max)) == nil,"invalid line length")
        for scope in [nil,CFRange(location:100,length:800)] {
            let span = Policy.contextRange(count:1000,cursor:400,line:scope)
            check(span?.location == 256 && span?.length == 200, "context limit preserved")
        }
        check(Hint(before:"I want to opti",after:"")?.mode == .prefix, "Codex English repro")
        check(Hint(before:"I want to youhua",after:"")?.mode == .ambiguous, "Codex pinyin repro")
        check(Policy.safe(role:"AXTextArea",subrole:nil,labels:["editor"]),"ordinary textarea")
        check(Policy.safe(role:"AXTextField",subrole:nil,labels:["chat-input"]),"identified single-line composer")
        for label in ["search messages", "login", "type a password", "filter", "xterm", "monaco"] {
            check(!Policy.safe(role:"AXTextField",subrole:nil,labels:["message",label]),"unsafe single-line field")
        }
        check(!Policy.safe(role:"AXTextField",subrole:"AXSecureTextField",labels:["message"]),"password wins over label")
        let engine = FakeEngine(), display = FakeDisplay()
        let a = AXUIElementCreateApplication(getpid())
        let b = AXUIElementCreateApplication(getppid())
        func sample(_ before: String, _ field: AXUIElement? = nil) -> Capture {
            Capture(field:field ?? a,count:before.utf16.count,cursor:before.utf16.count,before:before,after:"",
                    caret:CGRect(x:80,y:90,width:0,height:19))
        }
        var field: Capture? = sample("I need to ")
        var textReads = 0
        let monitor = Monitor(read:{ includeText in
            if includeText { textReads += 1; return field }
            guard let f = field else { return nil }
            return Capture(field:f.field, count:f.count, cursor:f.cursor, before:"", after:"",
                           caret:f.caret, metadataOnly:true)
        },engine:engine,display:display)
        monitor.tick()
        wait()
        check(engine.requests.isEmpty, "no request just for focus")
        field = sample("I need to op"); monitor.tick()
        field = sample("I need to opt"); monitor.tick()
        field = sample("I need to opti"); monitor.tick()
        check(textReads == 0, "no text read on focus or during typing")
        wait()
        check(engine.requests.map(\.clue) == ["opti"],"debounce")
        field = sample("I need to optim"); monitor.tick()
        engine.completions[0](["option"])
        check(display.showCount == 0,"stale after addition")
        wait()
        check(engine.requests.last?.clue == "optim","regenerate on addition")
        engine.completions[1](["optimize"])
        check(display.visible == ["optimize"],"visible")
        field = sample("I need to opti"); monitor.tick()
        check(display.visible.isEmpty,"hide on deletion")
        wait()
        check(engine.requests.map(\.clue) == ["opti","optim","opti"],"regenerate on deletion")
        field = sample("I need to impr")
        engine.completions[2](["option"])
        check(display.visible.isEmpty,"same-length change before next poll")
        wait()
        check(engine.requests.last?.clue == "impr","regenerate on replacement")
        field = sample("I need to impr",b)
        engine.completions[3](["improve"])
        check(display.visible.isEmpty,"identical text in other field")
        field = nil; monitor.tick(); wait()
        check(engine.requests.count == 4 && display.showCount == 1,"loss of focus")
        monitor.stop()
        field = sample(""); monitor.tick()
        field = sample("I need to opti"); monitor.tick(); wait()
        engine.completions.last?(["optimize"])
        field = sample("I need to optim"); monitor.tick(); monitor.tick()
        field = sample("I need to impro"); wait()
        check(display.visible.isEmpty && engine.requests.count == 5,"silent replacement before debounce cancels old edit")
        wait()
        check(engine.requests.last?.clue == "impro" && engine.requests.count == 6,"silent replacement gets its own pause")
        monitor.stop()
        let coldEngine = FakeEngine(), coldDisplay = FakeDisplay()
        var ready = false
        var coldReads = 0
        field = Capture(field:a, count:1, cursor:0, before:"", after:"", caret:.zero, metadataOnly:true)
        let cold = Monitor(read:{ includeText in
            guard let f = field else { return nil }
            if includeText && ready {
                coldReads += 1
                return f
            }
            return Capture(field:f.field, count:f.count, cursor:f.cursor, before:"", after:"",
                           caret:ready ? f.caret : .zero, metadataOnly:true)
        }, engine:coldEngine, display:coldDisplay)
        cold.tick()
        field = sample("I want to youhua"); cold.tick(); wait()
        check(coldReads == 0 && coldEngine.requests.isEmpty, "no text before Chromium geometry")
        check(coldEngine.warmups == 1,"one empty process for a delayed paused edit")
        cold.changed(value:false)
        ready = true; cold.tick(); cold.tick()
        check(coldEngine.requests.map(\.clue) == ["youhua"], "first pause survives delayed geometry exactly once")
        cold.changed(value:false)
        coldEngine.completions[0](["optimize"])
        check(coldDisplay.visible == ["optimize"], "late unchanged selection cannot cancel a reply")
        cold.changed(value:false)
        check(coldDisplay.showCount == 1 && !coldDisplay.visible.isEmpty, "unchanged selection preserves subtitle")
        let readsBeforeLoss = coldReads
        ready = false
        field = sample("I want to opti"); cold.tick(); wait()
        check(coldDisplay.visible.isEmpty, "loss of geometry hides overlay")
        check(coldReads == readsBeforeLoss && coldEngine.requests.count == 1, "no text while bounds are lost")
        ready = true; cold.tick()
        check(coldEngine.requests.map(\.clue) == ["youhua","opti"], "next edit survives missing bounds without another key")
        ready = false; coldEngine.completions[1](["optimize"])
        check(coldDisplay.visible.isEmpty, "hold a reply received without bounds")
        ready = true; cold.tick()
        check(coldDisplay.visible == ["optimize"] && coldEngine.requests.count == 2, "restore verified reply without resending")
        ready = false; cold.tick(); field = sample("I want to impr")
        ready = true; cold.tick()
        check(coldDisplay.visible.isEmpty, "equal-length replacement while hidden invalidates reply")
        ready = false; wait()
        check(coldEngine.requests.count == 2, "bounds lost at the exact debounce deadline")
        ready = true; cold.tick()
        check(coldEngine.requests.map(\.clue) == ["youhua","opti","impr"], "debounce recovers without a keypress")
        ready = false
        cold.tick(); field = sample("I want to opt"); cold.tick(); wait()
        coldEngine.completions[2](["improve"])
        check(coldDisplay.visible.isEmpty,"cannot restore a canceled reply")
        field = sample("I want to opti"); cold.tick(); ready = true; cold.tick()
        check(coldEngine.requests.count == 3, "new edit invalidates delayed request")
        wait()
        check(coldEngine.requests.map(\.clue) == ["youhua","opti","impr","opti"], "newest pause wins after recovery")
        field = Capture(field:a,count:14,cursor:12,before:"I want to op",after:"ti",
                        caret:CGRect(x:60,y:90,width:0,height:19))
        cold.changed(value:false); coldEngine.completions[3](["optimize"]); wait()
        check(coldDisplay.visible.isEmpty && coldEngine.requests.count == 4,"actual cursor movement discards pending reply")
        cold.stop()
        ready = false; cold.tick(); field = sample("I want to youhua"); cold.tick(); wait()
        field = sample("I want to youhua",b); ready = true; cold.tick(); wait()
        check(coldEngine.requests.count == 4, "focus change discards delayed request")
        cold.stop()
        let repeatEngine = FakeEngine(), repeatDisplay = FakeDisplay()
        var repeatField = sample("I want to opti"), repeatReads = 0
        let repeated = Monitor(read: { full in
            if full { repeatReads += 1; return repeatField }
            return Capture(field: a, count: repeatField.count, cursor: repeatField.cursor,
                           before: "", after: "", caret: repeatField.caret, metadataOnly: true)
        }, engine: repeatEngine, display: repeatDisplay)
        repeated.tick()
        for _ in 0..<10 { repeated.changed(value: true); repeated.changed(value: false) }
        wait()
        check(repeatReads == 0 && repeatEngine.requests.isEmpty,"focus and duplicate notifications alone cannot send")
        repeatField = sample("I want to optim")
        repeated.changed(value: true); wait()
        check(repeatEngine.requests.count == 1,"real edit schedules request")
        repeated.changed(value: true)
        repeatEngine.completions[0](["optimize"])
        repeated.changed(value: true); repeated.tick(); wait()
        check(repeatDisplay.visible == ["optimize"] && repeatDisplay.showCount == 1 &&
              repeatEngine.requests.count == 1, "duplicates preserve request and subtitle")
        repeatField = sample("I want to impro")
        repeated.changed(value: true)
        check(repeatDisplay.visible.isEmpty,"equal-length replacement clears immediately")
        wait()
        check(repeatEngine.requests.map(\.clue) == ["optim", "impro"], "equal-length replacement regenerated once")
        repeated.stop()
        let imeEngine = FakeEngine()
        var composing = false, markedReads = 0
        field = sample("I want to ")
        let ime = Monitor(read:{ includeText in
            if composing {
                if includeText { markedReads += 1 }
                return Capture(field:a,count:0,cursor:0,before:"",after:"",caret:.zero,
                               metadataOnly:true,composing:true)
            }
            return field
        },engine:imeEngine,display:FakeDisplay())
        ime.tick()
        composing = true; ime.tick(); wait()
        check(imeEngine.requests.isEmpty && markedReads == 0,"uncommitted text excluded")
        composing = false; ime.tick(); wait()
        check(imeEngine.requests.isEmpty,"cancel composition")
        composing = true; ime.tick()
        composing = false; field = sample("I want to 优化"); ime.tick(); wait()
        check(imeEngine.requests.map(\.clue) == ["优化"],"committed text recognized")
        ime.stop()
        print("PASS", total, "checks")
    }
}
