import AppKit
import ApplicationServices

// All fields, ranges, callbacks and replies are synthetic. This process owns
// the AX handle, so the assistant never installs a filter on another app.
private final class TestEditor {
    let field = AXUIElementCreateApplication(getpid())
    var text = "I want to opti"
    var cursor: Int?
    var frame = CGRect(x: 10, y: 10, width: 440, height: 120)
    var caret: CGRect? = CGRect(x: 100, y: 26, width: 1, height: 16)
    var attributes: [String: AnyObject] = [
        kAXRoleAttribute: kAXTextAreaRole as NSString,
        kAXEnabledAttribute: kCFBooleanTrue, kAXFocusedAttribute: kCFBooleanTrue
    ]
    var faults: [String: AXError] = [:]
    var writable = [kAXValueAttribute]
    var api: EditorText? = .both
    var plainStatus = AXError.success
    var focused = true
    var reads = [String]()
    var ranges = [NSRange]()
    var willLocate: (() -> Void)?
    var didQuery: (() -> Void)?

    static func range(_ start: Int, _ length: Int) -> AXValue {
        var r = CFRange(location: start, length: length)
        return AXValueCreate(.cfRange, &r)!
    }

    func attribute(_ key: String) -> (AXError, CFTypeRef?) {
        precondition(![kAXValueAttribute, kAXSelectedTextAttribute, kAXParentAttribute,
                       kAXChildrenAttribute, kAXTitleUIElementAttribute].contains(key))
        if let status = faults[key] { return (status, nil) }
        if let value = attributes[key] { return (.success, value) }
        switch key {
        case kAXSelectedTextRangeAttribute: return (.success, Self.range(cursor ?? text.utf16.count, 0))
        case kAXNumberOfCharactersAttribute: return (.success, text.utf16.count as CFNumber)
        case kAXPositionAttribute: return (.success, AXValueCreate(.cgPoint, &frame.origin))
        case kAXSizeAttribute: return (.success, AXValueCreate(.cgSize, &frame.size))
        default: return (.attributeUnsupported, nil)
        }
    }

    func query(_ key: String, _ range: CFRange) -> (AXError, CFTypeRef?) {
        reads.append(key)
        ranges.append(NSRange(location: range.location, length: range.length))
        defer { didQuery?() }
        if key == EditorText.plainKey { return (plainStatus, text as NSString) }
        precondition(key == EditorText.attributedKey)
        return (.success, NSAttributedString(string: text))
    }

    var access: EditorAccess {
        EditorAccess(field: field, pid: getpid(), attribute: attribute, settable: { self.writable.contains($0) },
                     textAPI: { self.api }, caret: { _, _ in self.willLocate?(); return self.caret },
                     parameter: query, focused: { self.focused })
    }
}

extension IMUnit {
    static func testEditors() throws {
        let app = "org.example.NewWriter"
        let native = EditorHost(bundle: app, regular: true, draft: true)!
        let web = EditorHost(bundle: "net.example.NewChat", regular: true, draft: true, embeddedChromium: true)!
        check(native.automatic && !native.chromium && web.automatic && web.chromium, "detect new hosts")
        check(EditorHost(bundle: app, regular: true, draft: false) == nil, "classic does not discover hosts")
        check(EditorHost(bundle: app, regular: false, draft: true) == nil, "skip background helpers")
        for known in Policy.classicApps {
            check(EditorHost(bundle: known, regular: true, draft: false)?.automatic == false,
                  "classic host retained")
        }
        for host in ["", Signal.bundle, "com.apple.Terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty",
                     "dev.warp.Warp-Stable", "net.kovidgoyal.kitty", "org.alacritty", "com.github.wez.wezterm",
                     "co.zeit.hyper", "org.tabby", "com.termius.mac", "com.apple.Passwords", "com.apple.keychainaccess",
                     "com.1Password.1Password", "com.agilebits.onepassword7", "com.bitwarden.desktop",
                     "org.keepassxc.keepassxc", "com.apple.SecurityAgent", "com.apple.loginwindow",
                     "com.apple.ScreenSharing", "com.microsoft.rdc.macos", "com.vmware.fusion",
                     "org.example.LocalTerminal", "com.example.PasswordManager", "org.example.SSHClientPro"] {
            check(EditorHost(bundle: host, regular: true, draft: true, embeddedChromium: true) == nil,
                  "reject unsafe host before detecting frameworks")
        }
        check(EditorHost(bundle: app, name: "Example Terminal", regular: true, draft: true) == nil,
              "terminal name with opaque bundle")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let framework = root.appendingPathComponent("Contents/Frameworks/Electron Framework.framework")
        try FileManager.default.createDirectory(at: framework, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        check(EditorHost.embedsChromium(at: root) && !EditorHost.embedsChromium(at: framework),
              "detect bundled Electron without launching the app")
        let fork = root.appendingPathComponent("Example.app")
        let resources = fork.appendingPathComponent("Contents/Frameworks/Example Framework.framework/Resources")
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        try Data().write(to: resources.appendingPathComponent("icudtl.dat"))
        check(!EditorHost.embedsChromium(at: fork), "ICU data alone does not identify Chromium")
        try Data().write(to: resources.appendingPathComponent("resources.pak"))
        check(EditorHost.embedsChromium(at: fork), "detect renamed Chromium framework")
        for name in ["Chat input", "Type a message", "消息", "Ask anything", "输入问题", "Reply"] {
            check(Policy.safe(role: kAXTextFieldRole, subrole: nil, labels: [name], bundle: app, discoverChat: true),
                  "single-line composer semantics")
        }
        for name in ["", "Street", "Name", "Prompt", "Account", "Title"] {
            check(!Policy.safe(role: kAXTextFieldRole, subrole: nil, labels: [name], bundle: app, discoverChat: true),
                  "ordinary form fields keep Tab")
        }
        for name in ["Chat input", "chat_input", "chatInput", "chat-prompt", "chatPrompt", "message_composer"] {
            for role in [kAXComboBoxRole, kAXTextFieldRole] {
                check(Policy.safe(role: role, subrole: nil, labels: [], bundle: app, identifier: name,
                                  expanded: false, discoverChat: true), "recognize common chat identifier formats")
            }
        }
        for name in ["Password", "terminal", "username", "login", "验证码", "ssh", "搜索", "URL", "pin",
                     "e-mail", "credit card", "cc-number", "2fa", "one-time-code", "API key", "xterm", "bash",
                     "seed_phrase", "private-key", "recovery-code", "api_key", "SSHClient",
                     "privateKey", "cardNumber", "oneTimeCode", "PINEntry", "recoveryKey", "auth_code",
                     "securityCode", "phoneNumber", "seedPhrase", "ccNumber"] {
            for role in [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole] {
                check(!Policy.safe(role: role, subrole: nil, labels: ["Chat input", name], bundle: app,
                                   expanded: false, discoverChat: true), "sensitive metadata wins over chat label")
            }
        }
        for expanded in [true, false, nil] as [Bool?] {
            check(Policy.safe(role: kAXComboBoxRole, subrole: nil, labels: ["Chat input"], bundle: app,
                              expanded: expanded, discoverChat: true) == (expanded == false), "require closed chat combo")
            check(!Policy.safe(role: kAXComboBoxRole, subrole: nil, labels: ["Prompt"], bundle: app,
                               expanded: expanded, discoverChat: true), "no arbitrary combo boxes")
        }
        check(EditorText(operations: [EditorText.plainKey]) == .plain &&
              EditorText(operations: [EditorText.attributedKey]) == .attributed &&
              EditorText(operations: [EditorText.attributedKey, EditorText.plainKey]) == .both &&
              EditorText(operations: [kAXValueAttribute]) == nil, "only bounded text operations qualify")

        let reader = FocusReader(draft: true)
        func read(_ field: TestEditor, _ full: Bool = true, _ host: EditorHost? = nil) -> Capture? {
            reader.readEditor(field.access, host: host ?? native, includeText: full)
        }
        func refused(_ edit: (TestEditor) -> Void) {
            let field = TestEditor()
            edit(field)
            let c = read(field)
            check((c == nil || c!.composing) && field.reads.isEmpty, "unsafe editor has no text access")
        }
        for name in ["AXProtectedContent", "AXSecure", "AXReadOnly", "AXExpanded"] {
            refused { $0.attributes[name] = kCFBooleanTrue }
            refused { $0.attributes[name] = "malformed" as NSString }
            refused { $0.faults[name] = .cannotComplete }
        }
        for name in [kAXEnabledAttribute, kAXFocusedAttribute, "AXEditable"] {
            refused { $0.attributes[name] = kCFBooleanFalse }
        }
        for name in [kAXDescriptionAttribute, "AXDOMClassList", "AXMarkedTextRange", kAXIdentifierAttribute] {
            refused { $0.faults[name] = .cannotComplete }
        }
        for role in [kAXStaticTextRole, kAXGroupRole, kAXWindowRole, kAXComboBoxRole, kAXTextFieldRole] {
            refused { $0.attributes[kAXRoleAttribute] = role as NSString }
        }
        refused { $0.attributes[kAXSubroleAttribute] = "AXSecureTextField" as NSString }
        refused { $0.attributes[kAXSubroleAttribute] = kCFBooleanTrue }
        refused { $0.attributes[kAXSelectedTextRangeAttribute] = TestEditor.range(0, 1) }
        refused { $0.attributes["AXMarkedTextRange"] = TestEditor.range(0, 1) }
        refused { $0.attributes["AXDOMClassList"] = ["xterm-helper-textarea"] as NSArray }
        refused { $0.writable = [] }
        refused { $0.writable = [kAXSelectedTextAttribute] }
        refused { $0.api = nil }
        refused { $0.cursor = 100 }
        refused { $0.cursor = -1 }
        refused { $0.faults[kAXNumberOfCharactersAttribute] = .noValue }
        refused { $0.text = String(repeating: "x", count: Draft.limit + 1) }
        refused { $0.frame = .zero }
        refused { $0.caret = CGRect(x: 900, y: 400, width: 1, height: 16) }
        refused { $0.focused = false }
        let cleared = TestEditor()
        var access = cleared.access
        var samples = 0
        access.batch = { keys in
            if keys.contains(kAXSelectedTextRangeAttribute) {
                check(keys == [kAXSelectedTextRangeAttribute, kAXNumberOfCharactersAttribute],
                      "read cursor and character count together")
                samples += 1
                if samples == 2 { cleared.text = "" }
            }
            return cleared.attribute
        }
        check(reader.readEditor(access, host: web, includeText: true) == nil &&
              reader.reason == "changed" && samples == 2 && cleared.reads.isEmpty,
              "a clear during preflight permits a fresh check without reading the stale range")
        check(reader.readEditor(access, host: web, includeText: true)?.count == 0 &&
              reader.reason == "empty" && cleared.reads.isEmpty, "confirm the clear without a text request")
        cleared.focused = false
        check(read(cleared) == nil && reader.reason == "focus-changed", "ignore a clear in a previous field")
        let interrupted = TestEditor()
        interrupted.didQuery = { [weak interrupted] in interrupted?.focused = false }
        check(read(interrupted) == nil && reader.reason == "focus-changed" && interrupted.reads.count == 1,
              "an actual focus change must not retry")
        let inconsistent = TestEditor()
        inconsistent.cursor = inconsistent.text.utf16.count + 1
        check(read(inconsistent) == nil && reader.reason == "changed" && inconsistent.reads.isEmpty,
              "an inconsistent cursor and length must not request text")
        let disappearing = TestEditor()
        disappearing.willLocate = { [weak disappearing] in
            disappearing?.text = ""
            disappearing?.caret = nil
        }
        check(read(disappearing, true, web) == nil && reader.reason == "changed" && disappearing.reads.isEmpty,
              "a clear during the caret query must not return a stale pending position")
        check(read(disappearing, true, web)?.count == 0 && disappearing.reads.isEmpty,
              "revalidate a cleared editor without fetching text")
        let rich = TestEditor()
        rich.text = "你好🙂 I want to opti today"
        rich.cursor = "你好🙂 I want to opti".utf16.count
        rich.api = .attributed
        rich.attributes["AXEditable"] = kCFBooleanTrue
        rich.writable = [kAXSelectedTextAttribute]
        check(read(rich, false)?.metadataOnly == true && rich.reads.isEmpty, "metadata cannot read a draft")
        let text = read(rich)
        check(text?.before == "你好🙂 I want to opti" && text?.after == " today" &&
              rich.reads == [EditorText.attributedKey], "attributed-only editor with UTF-16 cursor")
        rich.cursor = 3
        check(read(rich) == nil, "reject a caret bisecting a surrogate")
        let dual = TestEditor()
        dual.plainStatus = .parameterizedAttributeUnsupported
        check(read(dual)?.before == dual.text && dual.reads == [EditorText.plainKey, EditorText.attributedKey]
              && dual.ranges[0] == dual.ranges[1], "fallback uses exactly the same bounded range")
        for error in [AXError.failure, .cannotComplete, .invalidUIElement] {
            let field = TestEditor()
            field.plainStatus = error
            check(read(field) == nil && field.reads == [EditorText.plainKey], "no fallback on broken connection")
        }
        for api in [EditorText.plain, .attributed, .both] {
            let field = TestEditor()
            field.api = api
            field.attributes[kAXNumberOfCharactersAttribute] = (field.text.utf16.count + 1) as CFNumber
            check(read(field) == nil && field.reads.count == 1, "reject mismatched text length")
        }
        for fallback in [false, true] {
            let field = TestEditor()
            if fallback { field.plainStatus = .noValue }
            field.didQuery = { [weak field] in field?.attributes[kAXPlaceholderValueAttribute] = "Password" as NSString }
            check(read(field) == nil && field.reads.count == 1, "recheck labels before fallback and after read")
        }
        let filtered = TestEditor()
        check(read(filtered, false)?.tabFilterPID == nil && read(filtered, false, web)?.tabFilterPID == getpid(),
              "automatically target the Electron process only")
        let missing = TestEditor()
        missing.caret = nil
        let geometry = read(missing, false, web)
        check(geometry?.tabFilterPID == nil && geometry?.nativePosition != nil,
              "a web editor without geometry can still use the native caret route")
        filtered.attributes["AXDOMClassList"] = ["ProseMirror"] as NSArray
        filtered.attributes[kAXWindowAttribute] = filtered.field
        check(read(filtered, false)?.composer != nil && read(filtered, false)?.tabFilterPID == getpid(),
              "identify a remountable rich editor")
        filtered.attributes[kAXRoleAttribute] = kAXComboBoxRole as NSString
        filtered.attributes[kAXIdentifierAttribute] = "chat-input" as NSString
        filtered.attributes[kAXExpandedAttribute] = kCFBooleanFalse
        check(read(filtered, false)?.tabFilterPID == getpid(), "closed chat combo uses focused filter")
        let safari = EditorHost(bundle: "com.apple.Safari", regular: true, draft: true)!
        let legacy = EditorHost(bundle: safari.bundle, regular: true, draft: false)!
        check(read(filtered, false, safari)?.tabFilterPID == getpid() && read(filtered, false, legacy) == nil,
              "discover new chat controls inside existing apps in IME mode only")
        for restricted in [Policy.notion, Policy.openCode, Policy.grokBuild, Policy.grokBot] {
            let host = EditorHost(bundle: restricted, regular: true, draft: true)!
            check(read(filtered, false, host) == nil, "special host restrictions take precedence")
        }
        filtered.attributes[kAXExpandedAttribute] = kCFBooleanTrue
        check(read(filtered, false) == nil && read(filtered, false, safari) == nil, "opening a menu restores Tab")
        let historyEditor = TestEditor()
        var saved = [String]()
        let activity = Activity(options: RunOptions(history: true), save: { saved.append($0.text) }, log: { _ in })
        let engine = Delayed()
        let session = Assistant(read: { read(historyEditor, $0) }, engine: engine, activity: activity,
                                display: { _, _ in })
        session.handle(.edit)
        check(saved.isEmpty && engine.calls.isEmpty, "discovery and typing cannot send or save a draft")
        session.handle(.enter)
        check(saved == [historyEditor.text], "opted-in history retains plain Enter in discovered editors")
        session.handle(.activate)
        session.handle(.edit)
        historyEditor.attributes["AXProtectedContent"] = kCFBooleanTrue
        session.handle(.enter)
        check(saved.count == 1 && engine.calls.isEmpty, "protection changes also suppress history")
        session.stop()
        testTabHandoff()
        testNativeCaret(host: native)
    }

    private static func testTabHandoff() {
        let ready = TabAvailability()
        check(ready.probe(now: 0) == .pass && ready.claim(.ready, now: 0.01) == nil, "inactive inputs keep Tab")
        ready.update(.ready, sameField: false)
        check(ready.claim(.ready, now: 0) == nil, "no unsolicited Tab")
        check(ready.probe(now: 0) == .ready && ready.claim(.locate, now: 0.01) == nil, "reject wrong route")
        let ticket = ready.claim(.ready, now: 0.02)!
        ready.update(.ready, sameField: true)
        check(ready.valid(ticket) && ready.claim(.ready, now: 0.03) == nil, "same-field polling and no replays")
        ready.update(.ready, sameField: false)
        check(!ready.valid(ticket), "a field switch invalidates a queued Tab")
        check(ready.probe(now: 1) == .ready && ready.claim(.ready, now: 1.3) == nil, "ignore a late handoff")
        ready.update(.locate, sameField: true)
        check(ready.probe(now: 2) == .locate && ready.claim(.locate, now: 2.05) != nil, "accept a located Tab")
        _ = ready.probe(now: 3)
        ready.update(.pass, sameField: true)
        check(ready.claim(.locate, now: 3.01) == nil, "route change cancels a pending location")
    }
}

private extension IMUnit {
    static func testNativeCaret(host: EditorHost) {
        let reader = FocusReader(draft: true), field = TestEditor(), engine = Delayed()
        field.caret = nil
        func read(_ full: Bool) -> Capture? {
            reader.readEditor(field.access, host: host, includeText: full)
        }
        let cursor = field.text.utf16.count
        let point = NSRange(location: cursor, length: 0), unmarked = NSRange(location: NSNotFound, length: 0)
        func locate(_ selection: NSRange, _ marked: NSRange, mismatched: Bool = false) -> InputCaret? {
            InputCaret.locate(pid: getpid(), selection: selection, marked: marked, screenTop: 1000) { r, actual in
                actual = mismatched ? NSRange(location: 0, length: 0) : r
                return CGRect(x: 100, y: 960, width: 0, height: 16)
            }
        }
        let caret = locate(point, unmarked)!
        check(caret.rect == CGRect(x: 100, y: 40, width: 0, height: 16), "convert IMK top edge to AX once")
        check(locate(unmarked, unmarked) == nil && locate(point, unmarked, mismatched: true) == nil &&
              locate(NSRange(location: 1, length: 2), unmarked) == nil &&
              locate(point, NSRange(location: 1, length: 1)) == nil, "selection and composition do not locate")
        check(InputCaret(packet: caret.packet) == caret && caret.packet.count == 48, "fixed geometry packet")
        for data in [Data(), Data(repeating: 0, count: 48), Data(repeating: 255, count: 48),
                     Data(caret.packet.dropLast()), caret.packet + Data([0]), Data("hello".utf8)] {
            check(InputCaret(packet: data) == nil, "reject malformed geometry")
        }
        let pending = read(false)!
        let position = pending.nativePosition!
        check(pending.waitingForCaret && read(true)?.metadataOnly == true && field.reads.isEmpty,
              "missing AX geometry never authorizes reading")
        let bound = LocatedCaret(caret, at: position, now: 100)!
        check(bound.valid(at: position, now: 119) && !bound.valid(at: position, now: 121), "bounded caret lifetime")
        let other = EditorPosition(field: AXUIElementCreateApplication(getppid()), pid: getpid(),
                                   count: cursor, cursor: cursor, frame: field.frame)
        check(!bound.valid(at: other, now: 101), "geometry cannot transfer to another field")
        var card: Card?, rect: CGRect?
        let assistant = Assistant(read: read, engine: engine, display: { card = $0; rect = $1 })
        defer { assistant.stop() }
        check(assistant.availability.route == .locate && card == nil,
              "ask IMK only for a verified field missing geometry")
        for invalid in [InputCaret(pid: getppid(), cursor: cursor, rect: caret.rect)!,
                        InputCaret(pid: getpid(), cursor: cursor - 1, rect: caret.rect)!,
                        InputCaret(pid: getpid(), cursor: cursor, rect: caret.rect.offsetBy(dx: 520, dy: 0))!] {
            assistant.handleLocatedTab(invalid, reader: reader)
            check(field.reads.isEmpty && engine.calls.isEmpty, "wrong pid, cursor or rectangle")
        }
        assistant.handleLocatedTab(caret, reader: reader)
        check(engine.calls.count == 1 && card?.waiting == true && rect == caret.rect, "located Tab issues one hint")
        engine.calls[0].2(Data(#"{"words":["optimize"]}"#.utf8))
        check(card?.words == ["optimize"] && engine.calls.count == 1, "verify again on delayed reply")
        let reads = field.reads.count
        field.frame.origin.y += 1
        assistant.tick()
        check(card == nil && field.reads.count == reads, "moved frame invalidates the original location")
        reader.clearCaret()
        field.caret = caret.rect
        assistant.handle(.edit)
        check(assistant.availability.route == .ready && engine.calls.count == 1, "restore ordinary IMK Tab")
        assistant.handleLocatedTab(caret, reader: reader)
        check(engine.calls.count == 1, "reject unsolicited location")
        field.text = "We need to youhua'"
        assistant.handle(.edit)
        assistant.handle(.tab)
        check(card?.pinyin == true && engine.calls.count == 2, "discovered editor supports explicit pinyin")
        field.text = "First. She go home. "
        assistant.handle(.edit)
        assistant.handle(.tab)
        check(engine.calls.count == 3 && engine.calls[2].0 == Review.payload("She go home."),
              "discovered editor reviews only the sentence")
        field.attributes["AXSecure"] = kCFBooleanTrue
        assistant.tick()
        check(card == nil && assistant.availability.route == .pass, "mode switch drops hint and restores host Tab")
    }
}
