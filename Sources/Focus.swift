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
    let caret: CGRect // global AX coordinates (origin at top left)
    var metadataOnly = false
    var composing = false
    var composer: Composer?
    var tabFilterPID: pid_t?

    var waitingForCaret: Bool { !composing && metadataOnly && count > 0 && caret == .zero }

    func sameTextPosition(_ other: Capture) -> Bool {
        CFEqual(field, other.field) && composing == other.composing
            && cursor == other.cursor && count == other.count
            && (metadataOnly || other.metadataOnly || (before == other.before && after == other.after))
    }
}

enum Policy {
    // Terminal text areas include output. Never route them through the
    // ordinary editor reader, even if the host reports an editable AXValue.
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
    static let apps = tabFilterHosts.union([
        "com.apple.TextEdit", "com.apple.Safari", "com.openai.chat", "com.apple.Notes",
        "org.mozilla.firefox", "com.earendil.pi-roam",
        "com.apple.mail", "com.apple.MobileSMS"
    ])
    static let singleLineLabels = ["message", "composer", "comment", "reply", "chat-input", "chatinput",
                                   "消息", "发言", "评论", "回复"]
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
    static func editorRole(_ role: String, bundle: String?) -> Bool {
        // OpenCode exposes its prompt as a combo box and its shell as a text area.
        if bundle == openCode { return role == kAXComboBoxRole }
        return role == kAXTextAreaRole || role == kAXTextFieldRole
    }

    static func openCodePrompt(role: String, identifier: String?, expanded: Bool?) -> Bool {
        role == kAXComboBoxRole && identifier == "prompt" && expanded == false
    }

    static func safe(role: String, subrole: String?, labels: [String], bundle: String? = nil,
                     identifier: String? = nil, placeholder: String? = nil, expanded: Bool? = nil) -> Bool {
        guard editorRole(role, bundle: bundle),
              subrole == nil || subrole == "" || subrole == role else { return false }
        var labels = labels
        if let identifier { labels.append(identifier) }
        if bundle == openCode && !openCodePrompt(role: role, identifier: identifier, expanded: expanded) { return false }
        // The blank prompt advertises slash commands. Exempt only that exact
        // placeholder, keeping the title, description and all other labels checked.
        if let placeholder, bundle != openCode || placeholder != "Ask anything, / for commands, @ for context…" {
            labels.append(placeholder)
        }
        if role == kAXTextFieldRole {
            guard labels.contains(where: { label in singleLineLabels.contains { label.lowercased().contains($0) } })
            else { return false }
        }
        let blocked = ["search", "find", "filter", "address", "location", "urlbar", "omnibox", "lookup",
                       "password", "passwd", "secure", "secret", "passcode", "otp", "token", "verification",
                       "credential", "private key", "api key", "apikey", "credit card", "terminal", "xterm",
                       "console", "command", "monaco", "one-time-code", "username", "login", "pin code",
                       "搜索", "搜尋", "查找", "查詢", "查询", "筛选", "終端", "控制台", "主控台",
                       "webshell", "powershell", "shellinput", "shellprompt",
                       "地址栏", "密码", "密碼", "口令", "密钥", "验证码", "驗證碼", "终端", "命令"]
        return !labels.contains { label in
            let text = label.lowercased()
            if blocked.contains(where: { text.contains($0) }) { return true }
            let parts = text.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            return parts.contains { ["shell", "tty", "cli", "repl", "bash", "zsh"].contains($0) }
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
    static func attr(_ e: AXUIElement, _ key: String) -> CFTypeRef? {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(e, key as CFString, &v) == .success else { return nil }
        return v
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
    static func range(_ field: AXUIElement) -> CFRange? {
        unpack(attr(field, kAXSelectedTextRangeAttribute), .cfRange, CFRange())
    }
    static func parameter(_ e: AXUIElement, _ key: String, _ range: CFRange) -> CFTypeRef? {
        var r = range, result: CFTypeRef?
        guard let v = AXValueCreate(.cfRange, &r),
              AXUIElementCopyParameterizedAttributeValue(e, key as CFString, v, &result) == .success else { return nil }
        return result
    }
    static func editable(_ e: AXUIElement) -> Bool {
        var flag = DarwinBoolean(false)
        return AXUIElementIsAttributeSettable(e, kAXValueAttribute as CFString, &flag) == .success && flag.boolValue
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
            guard let b = unpack(parameter(e, kAXBoundsForRangeParameterizedAttribute, r), .cgRect, CGRect.zero),
                  b.height >= 4, b.height <= 128, b.width >= 0, b.width <= (length == 0 ? 8 : 128),
                  b.minX.isFinite, b.minY.isFinite else { return nil }
            return b
        }
        let point = box(cursor, 0)
        guard count > 0 else { return point }
        // AppKit can report the empty range exactly one line too high.
        // Check that against the adjacent glyph instead of adding a fixed offset.
        if let glyph = box(max(0, cursor - 1), 1), glyph.width > 0 {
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
    private var chromium: (pid: pid_t, app: AXUIElement)?
    private(set) var reason = "idle"
    private(set) var rangeReads = 0
    private(set) var maxRange = 0
    private func skip(_ why: String) -> Capture? { reason = why; return nil }

    func capture(only testPID: pid_t? = nil, includeText: Bool) -> Capture? {
        let active = NSWorkspace.shared.frontmostApplication
        if chromium?.pid != active?.processIdentifier { releaseBrowser() }
        guard !IsSecureEventInputEnabled(), CGDisplayIsAsleep(CGMainDisplayID()) == 0,
              active?.isActive == true else {
            baselineField = nil
            releaseBrowser()
            return skip("inactive/secure")
        }
        guard let front = active, testPID == nil || testPID == front.processIdentifier,
              let bundle = front.bundleIdentifier, Policy.apps.contains(bundle) else {
            baselineField = nil
            return skip("app")
        }
        let pid = front.processIdentifier
        let isChromium = Policy.chromiumHosts.contains(bundle)
        if includeText && baselineField == nil { return skip("no-baseline") }
        let expected = includeText ? baselineField : nil
        var result = readFront(pid: pid, includeText: includeText, bundle: bundle, allowPendingCaret: isChromium,
                               expected: expected)
        // Chrome can clear a composer between the range read and final checks,
        // just before IMK delivers Return. Revalidate that same editor once.
        if draft, includeText, let expected, result == nil, reason == "changed" || reason == "no-bounded-text",
           front.isActive, !IsSecureEventInputEnabled() {
            result = readFront(pid: pid, includeText: true, bundle: bundle, allowPendingCaret: isChromium,
                               expected: expected)
        }
        if draft && Policy.tabFilterHosts.contains(bundle) { result?.tabFilterPID = pid }
        baselineField = result?.field
        if isChromium, (reason == "no-focus" || reason == "caret" || reason == "empty"),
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
        if let chromium {
            AXUIElementSetAttributeValue(chromium.app, "AXEnhancedUserInterface" as CFString, kCFBooleanFalse)
            self.chromium = nil
        }
    }
    deinit { releaseBrowser() }

    /// Tests only call this with the PID of a dedicated synthetic editor.
    func readFront(pid: pid_t, includeText: Bool = true, bundle: String? = nil, allowPendingCaret: Bool = false,
                   expected: AXUIElement? = nil) -> Capture? {
        guard !IsSecureEventInputEnabled(), NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
        else { return skip("inactive/secure") }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.08)
        guard let field = AX.focused(app) else { return skip("no-focus") }
        if let expected, !CFEqual(expected,field) { return skip("focus-changed") }
        AXUIElementSetMessagingTimeout(field, 0.08)
        let role = AX.attr(field, kAXRoleAttribute) as? String ?? ""
        guard Policy.editorRole(role, bundle: bundle) else { return skip("role") }
        // A timeout while identifying the field cannot be treated as an
        // absent search, secure or embedded-terminal label.
        var reliable = true
        var nativeTextView = false
        func metadata(_ key: String) -> CFTypeRef? {
            guard reliable else { return nil }
            var value: CFTypeRef?
            let status = AXUIElementCopyAttributeValue(field, key as CFString, &value)
            if key == kAXEnabledAttribute && status == .attributeUnsupported &&
               role == kAXTextAreaRole && !allowPendingCaret {
                nativeTextView = true
            }
            reliable = AX.metadataAvailable(status, key: key, nativeTextView: nativeTextView)
            return status == .success ? value : nil
        }
        let subrole = metadata(kAXSubroleAttribute) as? String
        guard subrole == nil || subrole == "" || subrole == role,
              metadata("AXProtectedContent") as? Bool != true,
              metadata("AXSecure") as? Bool != true,
              metadata("AXReadOnly") as? Bool != true, reliable else { return skip("unsafe") }
        // AppKit NSTextView omits AXEnabled. A positive editability check is
        // still mandatory, and explicit false or a missing focus always fails.
        guard metadata(kAXEnabledAttribute) as? Bool != false, reliable,
              AX.attr(field, kAXFocusedAttribute) as? Bool == true else { return skip("disabled") }
        guard AX.editable(field) else { return skip("read-only") }
        // Accessible name and class metadata of this control only. Do not
        // follow AXTitleUIElement or inspect parents, children or sibling fields.
        let domID = metadata("AXDOMIdentifier") as? String
        let identifier = metadata(kAXIdentifierAttribute) as? String
        let placeholder = metadata(kAXPlaceholderValueAttribute) as? String
        let expanded = bundle == Policy.openCode ? metadata(kAXExpandedAttribute) as? Bool : nil
        let identifiers = ["AXARIARole", "AXRoleDescription", "AXDOMInputType", "AXAutocomplete",
                           kAXTitleAttribute, kAXDescriptionAttribute]
            .compactMap { metadata($0) as? String }
        let classes = (metadata("AXDOMClassList") as? [String] ?? []).filter {
            // Design token CSS utilities are not indications of a secret field.
            !$0.hasPrefix("text-token-") && !$0.hasPrefix("bg-token-") && !$0.hasPrefix("border-token-")
        }
        let labels = identifiers + classes + [domID].compactMap { $0 }
        guard reliable, Policy.safe(role: role, subrole: subrole, labels: labels, bundle: bundle,
                                    identifier: identifier, placeholder: placeholder, expanded: expanded),
              Policy.acceptsEditor(bundle: bundle, role: role, classes: classes) else { return skip("unsafe") }
        if let marked = AX.unpack(metadata("AXMarkedTextRange"), .cfRange, CFRange()),
           marked.length > 0 {
            reason = "composition"
            return Capture(field:field,count:0,cursor:0,before:"",after:"",caret:.zero,
                           metadataOnly:true,composing:true)
        }
        guard reliable, let selection = AX.range(field), selection.length == 0, selection.location >= 0,
              let count = AX.attr(field, kAXNumberOfCharactersAttribute) as? Int,
              selection.location <= count else { return skip("selection") }
        let cursor = selection.location
        // The input source can show its idle status in an empty editor if
        // the host exposes a verified caret. It never requests an empty draft.
        if count == 0 && (!draft || includeText) {
            reason = "empty"
            return Capture(field: field, count: 0, cursor: 0, before: "", after: "", caret: .zero)
        }
        guard let caret = AX.caret(field, cursor: cursor, count: count) else {
            if count == 0 {
                reason = "empty"
                return Capture(field: field, count: 0, cursor: 0, before: "", after: "", caret: .zero)
            }
            // Empty ProseMirror editors can expose a placeholder line break
            // and no insertion rectangle. Keep only an edit baseline while the
            // host initializes. Never read or transmit text in this state.
            guard allowPendingCaret || draft else { return skip("caret") }
            reason = "caret"
            return Capture(field: field, count: count, cursor: cursor, before: "", after: "",
                           caret: .zero, metadataOnly: true)
        }
        guard let origin = AX.unpack(AX.attr(field, kAXPositionAttribute), .cgPoint, CGPoint.zero),
              let size = AX.unpack(AX.attr(field, kAXSizeAttribute), .cgSize, CGSize.zero),
              CGRect(origin: origin, size: size).insetBy(dx: -3, dy: -3).contains(CGPoint(x: caret.midX, y: caret.midY))
        else {
            // Notion can report a document-start caret outside the visible
            // viewport until the first edit. Keep metadata only in this state.
            guard bundle == Policy.notion || draft else { return skip("off-field") }
            reason = "off-field"
            return Capture(field: field, count: count, cursor: cursor, before: "", after: "",
                           caret: .zero, metadataOnly: true)
        }
        var composer: Capture.Composer?
        if draft, role == kAXTextAreaRole, let bundle,
           ["com.openai.codex", Policy.grokBot, Policy.grokBuild].contains(bundle),
           classes.contains("ProseMirror"), size.width > 0, size.height > 0,
           let window = AX.attr(field, kAXWindowAttribute), CFGetTypeID(window) == AXUIElementGetTypeID() {
            composer = .init(window: window as! AXUIElement, frame: CGRect(origin: origin, size: size),
                             classes: classes, identifier: domID)
        }
        if !includeText {
            reason = "ok"
            return Capture(field: field, count: count, cursor: cursor, before: "", after: "",
                           caret: caret, metadataOnly: true, composer: composer)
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
        // Check again around the range read. OpenCode may switch modes in
        // place, so the window and the original element alone are insufficient.
        func stillFocused() -> Bool {
            guard !IsSecureEventInputEnabled(), NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
                  let now = AX.focused(app), CFEqual(now, field) else { return false }
            guard bundle == Policy.openCode else { return true }
            return Policy.openCodePrompt(role: AX.attr(field, kAXRoleAttribute) as? String ?? "",
                                         identifier: AX.attr(field, kAXIdentifierAttribute) as? String,
                                         expanded: AX.attr(field, kAXExpandedAttribute) as? Bool)
        }
        if request.length > 0 {
            guard stillFocused() else { return skip("focus-changed") }
            rangeReads += 1
            maxRange = max(maxRange, request.length)
            guard let s = AX.parameter(field, kAXStringForRangeParameterizedAttribute, request) as? String,
                  s.utf16.count == request.length else { return skip("no-bounded-text") }
            text = s
        }
        guard !IsSecureEventInputEnabled(), let check = AX.range(field), check.location == cursor, check.length == 0,
              AX.attr(field, kAXNumberOfCharactersAttribute) as? Int == count,
              stillFocused(),
              AX.attr(field, kAXFocusedAttribute) as? Bool == true else { return skip("changed") }
        if let line {
            guard let current = AX.line(field, at: cursor, count: count), current.location == line.location,
                  current.length == line.length, !text.dropLast().contains(where: \.isNewline),
                  left < text.utf16.count || text.last?.isNewline != true else { return skip("changed-line") }
        }
        let ns = text as NSString
        reason = "ok"
        return Capture(field: field, count: count, cursor: cursor,
                       before: ns.substring(to: left), after: ns.substring(from: left), caret: caret,
                       composer: composer)
    }
}
