import AppKit
import ApplicationServices
import Carbon.HIToolbox

struct Capture {
    // Some Electron chat editors replace their accessibility node as the
    // conversation finishes loading. A window handle alone is insufficient.
    struct Composer: Equatable {
        let window: AXUIElement
        let frame: CGRect
        let classes: [String]
        let identifier: String?
    }

    let field: AXUIElement
    let count: Int
    let cursor: Int
    let before: String
    let after: String
    var caret: CGRect // global AX coordinates (origin at top left)
    var metadataOnly = false
    var composing = false
    var composer: Composer?
    var tabFilterPID: pid_t?
    var nativePosition: EditorPosition?

    var waitingForCaret: Bool { !composing && metadataOnly && count > 0 && caret == .zero }

    func sameTextPosition(_ other: Capture) -> Bool {
        CFEqual(field, other.field) && composing == other.composing
            && cursor == other.cursor && count == other.count
            && (metadataOnly || other.metadataOnly || (before == other.before && after == other.after))
    }
}

enum Policy {
    static let notion = "notion.id"
    static let grokBot = "com.anysphere.sand"
    static let grokBuild = "com.todesktop.230313mzl4w4u92"
    static let openCode = "ai.opencode.desktop"
    static let chromiumHosts: Set<String> = [
        "com.google.Chrome", "com.openai.codex", "com.microsoft.edgemac", "com.brave.Browser",
        "com.microsoft.VSCode", grokBuild, grokBot, notion, "com.tinyspeck.slackmacgap"
    ]
    // OpenCode has its own Tab shortcuts but uses native AX geometry.
    static let tabFilterHosts = chromiumHosts.union([openCode])
    // The old pause-triggered command must never expand to new apps. IME
    // discovery is explicit-Tab only and lives in EditorHost.
    static let classicApps = tabFilterHosts.union([
        "com.apple.TextEdit", "com.apple.Safari", "com.openai.chat", "com.apple.Notes",
        "org.mozilla.firefox", "com.earendil.pi-roam",
        "com.apple.mail", "com.apple.MobileSMS"
    ])
    static let singleLineLabels = ["message", "composer", "comment", "reply", "chat-input", "chatinput",
                                   "消息", "发言", "评论", "回复"]
    // A visible label and its DOM/AX identifier often use different separators
    // (Chat input, chat_input, chatInput). Apply the same rule to exclusions.
    private static func joinedLabel(_ name: String) -> String {
        name.filter { !$0.isWhitespace && $0 != "-" && $0 != "_" }
    }
    private static let chatLabels = [
        "chat input", "chat prompt", "message input", "message composer", "type a message",
        "send a message", "ask anything", "chat box", "ask a question", "write a message",
        "输入消息", "輸入訊息", "对话输入", "對話輸入", "输入问题", "提出问题",
        "说点什么", "說點什麼", "傳送訊息", "輸入問題"
    ].map(joinedLabel)
    private static let sensitiveLabels = [
        "private key", "api key", "credit card", "one time code", "pin code", "pin entry",
        "shell input", "shell prompt", "ssh client", "security code", "access key", "auth code",
        "recovery code", "recovery phrase", "recovery key", "seed phrase", "card number",
        "cc-number", "cc-csc", "sign in", "user name", "e-mail", "phone number"
    ].map(joinedLabel)
    // Both Grok apps also host non-chat controls. Only their verified prompt
    // editor qualifies, even when another control reports an editable role.
    static func acceptsEditor(bundle: String?, role: String, classes: [String]) -> Bool {
        guard bundle == grokBuild || bundle == grokBot else { return true }
        let names = classes.map { $0.lowercased() }
        return role == kAXTextAreaRole && names.contains("prosemirror") &&
            names.contains("tiptap") && names.contains { $0.contains("prompt") }
    }

    static func contextRange(count: Int, cursor: Int, line: CFRange?, draft: Bool = false) -> CFRange? {
        guard cursor >= 0, cursor <= count else { return nil }
        let bounds = line ?? CFRange(location: 0, length: count)
        guard bounds.location >= 0, bounds.location <= cursor,
              bounds.length >= cursor - bounds.location, bounds.length <= count - bounds.location else { return nil }
        if draft { return bounds.length <= Draft.limit ? bounds : nil }
        let left = min(144, cursor - bounds.location)
        let right = min(56, bounds.location + bounds.length - cursor)
        return CFRange(location: cursor - left, length: left + right)
    }

    // Notion rejects AXLineForIndex at the insertion point after the last
    // character. Use the last character only to corroborate the caret's row.
    static func verifiedEndLine(count: Int, cursor: Int, insertion: Int?, previous: Int?, span: CFRange?) -> CFRange? {
        guard count > 0, cursor == count, let insertion, insertion >= 0, insertion != NSNotFound,
              insertion == previous, let span, span.location >= 0, span.location < count,
              span.length == count - span.location else { return nil }
        return span
    }
    static func editorRole(_ role: String, bundle: String?, discoverChat: Bool) -> Bool {
        // OpenCode exposes its prompt as a combo box and its shell as a text area.
        if bundle == openCode { return role == kAXComboBoxRole }
        return role == kAXTextAreaRole || role == kAXTextFieldRole ||
            (role == kAXComboBoxRole && discoverChat)
    }

    static func openCodePrompt(role: String, identifier: String?, expanded: Bool?) -> Bool {
        role == kAXComboBoxRole && identifier == "prompt" && expanded == false
    }

    static func safe(role: String, subrole: String?, labels: [String], bundle: String? = nil,
                     identifier: String? = nil, placeholder: String? = nil, expanded: Bool? = nil,
                     discoverChat: Bool = false) -> Bool {
        guard editorRole(role, bundle: bundle, discoverChat: discoverChat),
              subrole == nil || subrole == "" || subrole == role else { return false }
        var labels = labels
        if let identifier { labels.append(identifier) }
        if bundle == openCode && !openCodePrompt(role: role, identifier: identifier, expanded: expanded) { return false }
        // The blank prompt advertises slash commands. Exempt only that exact
        // placeholder, keeping the title, description and all other labels checked.
        if let placeholder, bundle != openCode || placeholder != "Ask anything, / for commands, @ for context…" {
            labels.append(placeholder)
        }
        let names = labels.map { $0.lowercased() }
        let joined = names.map(joinedLabel)
        func matches(_ values: [String], _ tags: [String]) -> Bool {
            values.contains { name in tags.contains(where: name.contains) }
        }
        guard !matches(joined, sensitiveLabels) else { return false }
        if discoverChat && bundle != openCode {
            guard expanded != true else { return false }
            // A generic picker, an unlabeled "prompt" or an open completion
            // menu must retain native Tab. Require explicit chat semantics.
            if role == kAXComboBoxRole {
                guard expanded == false, matches(joined, chatLabels) else { return false }
            }
        }
        if role == kAXTextFieldRole && !matches(names, singleLineLabels) {
            guard discoverChat, matches(joined, chatLabels) else { return false }
        }
        let blocked = ["search", "find", "filter", "address", "location", "urlbar", "omnibox", "lookup",
                       "password", "passwd", "secure", "secret", "passcode", "otp", "token", "verification",
                       "credential", "terminal", "xterm", "console", "command", "monaco", "login",
                       "搜索", "搜尋", "查找", "查詢", "查询", "筛选", "終端", "控制台", "主控台",
                       "webshell", "powershell", "keychain", "passphrase",
                       "地址栏", "密码", "密碼", "口令", "密钥", "验证码", "驗證碼", "终端", "命令",
                       "密鑰", "助记词", "助記詞", "登录", "登入", "信用卡", "邮箱", "手機號", "手机号"]
        return !names.contains { text in
            if blocked.contains(where: text.contains) { return true }
            let parts = text.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            return parts.contains {
                ["shell", "tty", "cli", "repl", "bash", "zsh", "ssh", "url", "pin", "cvv", "cvc",
                 "tel", "2fa", "mfa", "totp"].contains($0)
            }
        }
    }
}

enum AX {
    static func metadataAvailable(_ status: AXError, key: String = "", nativeTextView: Bool = false) -> Bool {
        switch status {
        case .success, .attributeUnsupported, .noValue: return true
        // AppKit advertises these two attributes on NSTextView but returns
        // .failure for unset strings. Never extend this to security flags.
        case .failure: return nativeTextView && (key == kAXIdentifierAttribute || key == kAXDescriptionAttribute)
        default: return false
        }
    }
    static func attribute(_ e: AXUIElement, _ key: String) -> (AXError, CFTypeRef?) {
        var v: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(e, key as CFString, &v)
        return (status, status == .success ? v : nil)
    }
    static func attr(_ e: AXUIElement, _ key: String) -> CFTypeRef? {
        attribute(e, key).1
    }
    // Batch only within one control check. Preserve each attribute's AX
    // error code, including the difference between unsupported and timeout.
    static func batch(_ field: AXUIElement, _ keys: [String]) -> EditorAccess.Lookup {
        var result: CFArray?
        let status = AXUIElementCopyMultipleAttributeValues(field, keys as CFArray, [], &result)
        if status == .notImplemented || status == .attributeUnsupported {
            return { attribute(field, $0) }
        }
        guard status == .success, let values = result as? [AnyObject], values.count == keys.count
        else { return { _ in (.cannotComplete, nil) } }
        let items = Dictionary(uniqueKeysWithValues: zip(keys, values))
        return { key in
            guard let item = items[key], !(item is NSNull) else { return attribute(field, key) }
            if let error = unpack(item, .axError, AXError.failure) { return (error, nil) }
            return (.success, item)
        }
    }
    static func focused(_ app: AXUIElement) -> AXUIElement? {
        guard let ref = attr(app, kAXFocusedUIElementAttribute),
              CFGetTypeID(ref) == AXUIElementGetTypeID() else { return nil }
        return (ref as! AXUIElement)
    }
    static func unpack<T>(_ value: CFTypeRef?, _ type: AXValueType, _ start: T) -> T? {
        var result = start
        guard let value, CFGetTypeID(value) == AXValueGetTypeID(),
              withUnsafeMutablePointer(to: &result, { AXValueGetValue(value as! AXValue, type, $0) }) else { return nil }
        return result
    }
    static func parameter(_ e: AXUIElement, _ key: String, _ range: CFRange) -> (AXError, CFTypeRef?) {
        var r = range, result: CFTypeRef?
        guard let v = AXValueCreate(.cfRange, &r) else { return (.illegalArgument, nil) }
        let status = AXUIElementCopyParameterizedAttributeValue(e, key as CFString, v, &result)
        return (status, status == .success ? result : nil)
    }
    static func textAPI(_ field: AXUIElement) -> EditorText? {
        var names: CFArray?
        guard AXUIElementCopyParameterizedAttributeNames(field, &names) == .success,
              let operations = names as? [String] else { return nil }
        return EditorText(operations: operations)
    }
    static func settable(_ e: AXUIElement, _ key: String) -> Bool {
        var flag = DarwinBoolean(false)
        return AXUIElementIsAttributeSettable(e, key as CFString, &flag) == .success && flag.boolValue
    }
    static func line(_ field: AXUIElement, at cursor: Int, count: Int) -> CFRange? {
        func row(_ offset: Int) -> Int? {
            var index: CFTypeRef?
            guard AXUIElementCopyParameterizedAttributeValue(field, kAXLineForIndexParameterizedAttribute as CFString,
                                                              offset as CFNumber, &index) == .success,
                  let n = index as? Int, n >= 0, n != NSNotFound else { return nil }
            return n
        }
        func range(_ n: Int) -> CFRange? {
            var span: CFTypeRef?
            guard AXUIElementCopyParameterizedAttributeValue(field, kAXRangeForLineParameterizedAttribute as CFString,
                                                              n as CFNumber, &span) == .success else { return nil }
            return unpack(span, .cfRange, CFRange())
        }
        if let n = row(cursor), let span = range(n) { return span }
        guard cursor == count, cursor > 0, let previous = row(cursor - 1) else { return nil }
        return Policy.verifiedEndLine(count: count, cursor: cursor,
            insertion: attr(field, kAXInsertionPointLineNumberAttribute) as? Int,
            previous: previous, span: range(previous))
    }
    static func caret(_ e: AXUIElement, cursor: Int, count: Int) -> CGRect? {
        func box(_ start: Int, _ length: Int) -> CGRect? {
            let r = CFRange(location: start, length: length)
            guard let b = unpack(parameter(e, kAXBoundsForRangeParameterizedAttribute, r).1, .cgRect, CGRect.zero),
                  b.height >= 4, b.height <= 128, b.width >= 0, b.width <= (length == 0 ? 8 : 128),
                  b.minX.isFinite, b.minY.isFinite else { return nil }
            return b
        }
        let point = box(cursor, 0)
        // AppKit can report the empty range exactly one line too high.
        // Check that against the adjacent glyph instead of adding a fixed offset.
        if count > 0, let glyph = box(max(0, cursor - 1), 1), glyph.width > 0 {
            let x = cursor == 0 ? glyph.minX : glyph.maxX
            if let point, abs(point.minX - x) > 2 || abs(point.minY - glyph.minY) < 1 {
                return point
            }
            return CGRect(x: x, y: glyph.minY, width: 0, height: glyph.height)
        }
        if let point { return point }
        // Chromium rich editors may only expose geometry via text markers.
        // Use the focused field's collapsed selection, never a document marker.
        if let marker = attr(e, "AXSelectedTextMarkerRange") {
            var rect: CFTypeRef?
            if AXUIElementCopyParameterizedAttributeValue(e, "AXBoundsForTextMarkerRange" as CFString,
                                                         marker, &rect) == .success,
               let b = unpack(rect, .cgRect, CGRect.zero),
               b.height >= 4, b.height <= 128, b.width >= 0, b.width <= 8,
               b.minX.isFinite, b.minY.isFinite { return b }
        }
        return nil
    }
}

final class FocusReader {
    private let draft: Bool
    init(draft: Bool = false) { self.draft = draft }
    private var baselineField: AXUIElement?
    private var cachedHost: (pid: pid_t, host: EditorHost)?
    private var located: LocatedCaret?
    private var chromium: (pid: pid_t, app: AXUIElement)?
    private(set) var reason = "idle"
    private(set) var rangeReads = 0
    private(set) var maxRange = 0
    private func skip(_ why: String) -> Capture? { reason = why; return nil }

    private func identify(_ app: NSRunningApplication) -> EditorHost? {
        guard let bundle = app.bundleIdentifier else { return nil }
        if let cachedHost, cachedHost.pid == app.processIdentifier, cachedHost.host.bundle == bundle {
            return cachedHost.host
        }
        let url = app.bundleURL
        guard let host = EditorHost(bundle: bundle, name: app.localizedName,
                                    regular: app.activationPolicy == .regular && url?.pathExtension == "app",
                                    draft: draft, embeddedChromium: url.map(EditorHost.embedsChromium) == true)
        else { return nil }
        cachedHost = (app.processIdentifier, host)
        return host
    }

    func locate(_ caret: InputCaret, in baseline: Capture?) -> Bool {
        guard let position = baseline?.nativePosition else { return false }
        located = LocatedCaret(caret, at: position, now: ProcessInfo.processInfo.systemUptime)
        return located != nil
    }
    func clearCaret() { located = nil }

    func capture(only testPID: pid_t? = nil, includeText: Bool) -> Capture? {
        let active = NSWorkspace.shared.frontmostApplication
        if cachedHost?.pid != active?.processIdentifier { releaseBrowser() }
        guard !IsSecureEventInputEnabled(), CGDisplayIsAsleep(CGMainDisplayID()) == 0,
              active?.isActive == true else {
            releaseBrowser()
            return skip("inactive/secure")
        }
        guard let front = active, testPID == nil || testPID == front.processIdentifier,
              let host = identify(front) else {
            releaseBrowser()
            return skip("app")
        }
        let pid = front.processIdentifier
        if includeText && baselineField == nil { return skip("no-baseline") }
        let expected = includeText ? baselineField : nil
        var result = readFront(pid: pid, includeText: includeText, host: host, expected: expected)
        // Web editors can clear a composer as IMK delivers Return. Revalidate
        // a changed insertion point once, bound to the same focused element.
        if draft, includeText, let expected, result == nil, reason == "changed" || reason == "no-bounded-text",
           front.isActive, !IsSecureEventInputEnabled() {
            result = readFront(pid: pid, includeText: true, host: host, expected: expected)
        }
        if result?.nativePosition != located?.position { clearCaret() }
        baselineField = result?.field
        if host.chromium, (reason == "no-focus" || reason == "caret" || reason == "empty"),
           front.isActive, !IsSecureEventInputEnabled() {
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, 0.08)
            if reason == "no-focus" {
                // Request the focused window handle to wake the accessibility bridge.
                // Do not read any properties from the window.
                _ = AX.attr(app, kAXFocusedWindowAttribute)
                _ = AX.attr(app, kAXRoleAttribute)
            }
            if chromium == nil, AX.attr(app, "AXEnhancedUserInterface") as? Bool != true {
                // Chromium can return .notImplemented even while honoring the
                // process-level request asynchronously. Pair it on exit/blur.
                let status = AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
                if status == .success || status == .notImplemented { chromium = (pid, app) }
            }
        }
        return result
    }
    func releaseBrowser() {
        baselineField = nil
        cachedHost = nil
        clearCaret()
        if let chromium {
            AXUIElementSetAttributeValue(chromium.app, "AXEnhancedUserInterface" as CFString, kCFBooleanFalse)
            self.chromium = nil
        }
    }
    deinit { releaseBrowser() }

    /// Tests only call this with the PID of a dedicated synthetic editor.
    func readFront(pid: pid_t, includeText: Bool = true, host: EditorHost? = nil,
                   expected: AXUIElement? = nil) -> Capture? {
        guard !IsSecureEventInputEnabled(), NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
        else { return skip("inactive/secure") }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.08)
        guard let field = AX.focused(app) else { return skip("no-focus") }
        if let expected, !CFEqual(expected,field) { return skip("focus-changed") }
        AXUIElementSetMessagingTimeout(field, 0.08)
        // An Electron app with a sleeping accessibility bridge may initially
        // report only a container. Let capture() warm the bridge and retry on
        // the next poll. Never descend through the container looking for text.
        if let host, host.automatic, host.chromium,
           let role = AX.attr(field, kAXRoleAttribute) as? String,
           [kAXWindowRole, kAXGroupRole, "AXWebArea", kAXApplicationRole].contains(role) {
            return skip("no-focus")
        }
        var access = EditorAccess(field: field, pid: pid,
            attribute: { AX.attribute(field, $0) }, settable: { AX.settable(field, $0) },
            textAPI: { AX.textAPI(field) }, caret: { AX.caret(field, cursor: $0, count: $1) },
            parameter: { AX.parameter(field, $0, $1) }, focused: {
                guard !IsSecureEventInputEnabled(), CGDisplayIsAsleep(CGMainDisplayID()) == 0,
                      NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
                      let current = AX.focused(app) else { return false }
                return CFEqual(field, current)
            })
        if host?.automatic == true { access.batch = { AX.batch(field, $0) } }
        return readEditor(access, host: host, includeText: includeText)
    }

    func readEditor(_ editor: EditorAccess, host: EditorHost?, includeText: Bool) -> Capture? {
        let field = editor.field, pid = editor.pid
        let bundle = host?.bundle
        guard let control = EditorControl(editor, host: host) else { return skip("unsafe") }
        let role = control.role, classes = control.classes
        let automatic = host?.automatic == true || (host?.discoverChat == true && role == kAXComboBoxRole)
        if control.composing {
            reason = "composition"
            return Capture(field:field,count:0,cursor:0,before:"",after:"",caret:.zero,
                           metadataOnly:true,composing:true)
        }
        guard let (cursor, count) = editor.insertion else { return skip("selection") }
        guard cursor <= count else { return skip("changed") }
        guard !draft || bundle == Policy.notion || count <= Draft.limit else { return skip("oversized") }
        let api = automatic ? editor.textAPI() : (draft ? EditorText.both : .plain)
        guard let api else { return skip("no-range-api") }
        // The input source can show its idle status in an empty editor if
        // the host exposes a verified caret. It never requests an empty draft.
        if count == 0 && (!draft || includeText) {
            guard editor.focused() else { return skip("focus-changed") }
            reason = "empty"
            return Capture(field: field, count: 0, cursor: 0, before: "", after: "", caret: .zero)
        }
        let axCaret = editor.caret(cursor, count)
        // If a newly discovered web editor lacks AX geometry, let IMK try
        // locating the insertion point instead of filtering its Tab first.
        let filter = draft && (!automatic || axCaret != nil) && host?.filtersTab(role: role, classes: classes) == true
        var result = Capture(field: field, count: count, cursor: cursor, before: "", after: "",
                             caret: .zero, metadataOnly: true, tabFilterPID: filter ? pid : nil)
        if count == 0 && axCaret == nil {
            reason = "empty"
            return result
        }
        guard let frame = editor.frame else { return skip("no-frame") }
        let position = EditorPosition(field: field, pid: pid, count: count, cursor: cursor, frame: frame)
        var invalidation = "focus-changed"
        func sameInsertion() -> Bool {
            guard editor.focused(), editor.value(kAXFocusedAttribute) as? Bool == true,
                  let current = editor.insertion else { return false }
            guard current.cursor == cursor, current.count == count else {
                invalidation = "changed"
                return false
            }
            return true
        }
        func pending(_ why: String) -> Capture? {
            // A web editor may clear between the length and geometry calls.
            // Never return the old position as a pending caret in that case.
            guard !includeText || sameInsertion() else { return skip(invalidation) }
            reason = why
            return result
        }
        if let axCaret {
            guard position.contains(axCaret) else {
                // An off-screen insertion point is not a missing rectangle.
                // Never override it with a client-supplied or estimated one.
                guard !automatic, bundle == Policy.notion || draft else { return skip("off-field") }
                return pending("off-field")
            }
            result.caret = axCaret
        } else {
            guard draft || host?.chromium == true else { return skip("caret") }
            if draft, host != nil, !filter, cursor > 0, automatic || editor.textAPI() != nil {
                result.nativePosition = position
            }
            guard result.nativePosition != nil, let located,
                  located.valid(at: position, now: ProcessInfo.processInfo.systemUptime) else {
                // Chromium can expose a placeholder line break during startup.
                // Keep metadata only while waiting for a verified rectangle.
                if automatic && result.nativePosition == nil { return skip("caret") }
                return pending("caret")
            }
            result.caret = located.rect
        }
        if draft, role == kAXTextAreaRole, let bundle,
           automatic || ["com.openai.codex", Policy.grokBot, Policy.grokBuild].contains(bundle),
           classes.contains("ProseMirror"),
           let window = editor.value(kAXWindowAttribute), CFGetTypeID(window) == AXUIElementGetTypeID() {
            result.composer = .init(window: window as! AXUIElement, frame: frame, classes: classes, identifier: control.domID)
        }
        if !includeText {
            guard !automatic || editor.focused() else { return skip("focus-changed") }
            reason = "ok"
            return result
        }
        // Notion may expose one large editable region for multiple blocks.
        // Require a bounded line in the same field, with no document fallback.
        let line = bundle == Policy.notion ? AX.line(field, at: cursor, count: count) : nil
        guard bundle != Policy.notion || line != nil,
              let request = Policy.contextRange(count: count, cursor: cursor, line: line, draft: draft) else {
            return skip("unverified-line")
        }
        let left = cursor - request.location
        var text = ""
        // An application can change modes in place. Confirm the original
        // focused control before each range operation, including the fallback.
        func stillFocused() -> Bool {
            guard sameInsertion() else { return false }
            if bundle == Policy.openCode {
                return Policy.openCodePrompt(role: editor.value(kAXRoleAttribute) as? String ?? "",
                                             identifier: editor.value(kAXIdentifierAttribute) as? String,
                                             expanded: editor.value(kAXExpandedAttribute) as? Bool)
            }
            guard automatic || result.nativePosition != nil else { return true }
            return EditorControl(editor, host: host) == control && editor.frame == frame
        }
        if request.length > 0 {
            var lostFocus = false
            let bounded = api.read(request) { key, range in
                guard stillFocused() else { lostFocus = true; return (.invalidUIElement, nil) }
                rangeReads += 1
                maxRange = max(maxRange, range.length)
                return editor.parameter(key, range)
            }
            guard let bounded else { return skip(lostFocus ? invalidation : "no-bounded-text") }
            text = bounded
        }
        guard stillFocused() else { return skip(invalidation) }
        if let line {
            guard let current = AX.line(field, at: cursor, count: count), current.location == line.location,
                  current.length == line.length, !text.dropLast().contains(where: \.isNewline),
                  left < text.utf16.count || text.last?.isNewline != true else { return skip("changed-line") }
        }
        // A zero-length NSRange can still sit between two UTF-16 surrogates.
        let offset = text.utf16.index(text.utf16.startIndex, offsetBy: left)
        guard let split = String.Index(offset, within: text) else { return skip("invalid-cursor") }
        reason = "ok"
        return Capture(field: field, count: count, cursor: cursor,
                       before: String(text[..<split]), after: String(text[split...]),
                       caret: result.caret, composer: result.composer, tabFilterPID: result.tabFilterPID,
                       nativePosition: result.nativePosition)
    }
}
