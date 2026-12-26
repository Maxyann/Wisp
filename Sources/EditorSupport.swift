import AppKit
import ApplicationServices

/// App identity selects workarounds. A new foreground app still has to prove
/// that the focused control is an editable, bounded text input on every read.
struct EditorHost: Equatable {
    let bundle: String
    let automatic: Bool
    let discoverChat: Bool
    let chromium: Bool

    // Terminal buffers can include command output. Credential managers and
    // remote sessions can present ordinary-looking controls for sensitive data.
    private static let excluded: Set<String> = [
        "terminal", "iterm", "iterm2", "ghostty", "warp", "kitty", "alacritty", "wezterm",
        "hyper", "tabby", "termius", "xterm", "rio", "securecrt", "electerm", "royaltsx",
        "ssh", "shellfish", "servercat", "console", "terminalapp", "terminalemulator",
        "1password", "onepassword", "agilebits", "bitwarden", "dashlane", "lastpass",
        "keepass", "keepassxc", "protonpass", "enpass", "passwords", "keychainaccess", "authy",
        "securityagent", "authorizationhost", "loginwindow", "authenticator", "strongbox", "passkeys",
        "screensharing", "remotedesktop", "remotedesktopclient", "teamviewer", "anydesk",
        "rustdesk", "parallels", "vmware", "virtualbox", "utm", "rdc", "remotedesktopconnection",
        "终端", "終端機", "密码", "密碼", "钥匙串访问", "鑰匙圈存取"
    ]

    init?(bundle: String, name: String? = nil, regular: Bool, draft: Bool,
          embeddedChromium: @autoclosure () -> Bool = false) {
        let automatic = !Policy.classicApps.contains(bundle)
        guard !bundle.isEmpty, bundle != Signal.bundle,
              !automatic || (draft && regular) else { return nil }
        let parts = (bundle + " " + (name ?? "")).lowercased()
            .split { !$0.isLetter && !$0.isNumber }
        guard !parts.contains(where: {
            Self.excluded.contains(String($0)) || $0.hasSuffix("terminal") ||
                $0.contains("password") || $0.hasPrefix("sshclient")
        }) else { return nil }
        self.bundle = bundle
        self.automatic = automatic
        self.discoverChat = draft && ![Policy.notion, Policy.grokBot, Policy.grokBuild, Policy.openCode].contains(bundle)
        self.chromium = Policy.chromiumHosts.contains(bundle) || (automatic && embeddedChromium())
    }

    // Inspect only the foreground app's bundle once per activation. No AX tree
    // walk, document inspection, or per-app capabilities database is needed.
    static func embedsChromium(at url: URL) -> Bool {
        let frameworks = url.appendingPathComponent("Contents/Frameworks", isDirectory: true)
        let names = ["Electron Framework", "Chromium Embedded Framework", "Chromium Framework",
                     "Google Chrome Framework"]
        let fileManager = FileManager.default
        if names.contains(where: {
            fileManager.fileExists(atPath: frameworks.appendingPathComponent($0 + ".framework").path)
        }) { return true }
        // Chromium forks can rename their framework to match the app.
        let name = url.deletingPathExtension().lastPathComponent
        let resources = frameworks.appendingPathComponent(name + " Framework.framework/Resources")
        return ["icudtl.dat", "resources.pak"].allSatisfy {
            fileManager.fileExists(atPath: resources.appendingPathComponent($0).path)
        }
    }

    func filtersTab(role: String, classes: [String]) -> Bool {
        chromium || Policy.tabFilterHosts.contains(bundle) || (discoverChat && role == kAXComboBoxRole) ||
            (automatic && classes.contains { ["ProseMirror", "ql-editor", "tiptap", "public-DraftEditor-content"].contains($0) })
    }
}

// Keep all control queries bound to the one element returned by AXFocusedUIElement.
// Offline tests supply these operations without opening a window or sending keys.
struct EditorAccess {
    typealias Lookup = (String) -> (AXError, CFTypeRef?)
    let field: AXUIElement
    let pid: pid_t
    let attribute: Lookup
    let settable: (String) -> Bool
    let textAPI: () -> EditorText?
    let caret: (Int, Int) -> CGRect?
    let parameter: (String, CFRange) -> (AXError, CFTypeRef?)
    let focused: () -> Bool
    var batch: (([String]) -> Lookup)?

    func value(_ key: String) -> CFTypeRef? { attribute(key).1 }
    var insertion: (cursor: Int, count: Int)? {
        // Return can clear a web editor between two AX requests. Ask for
        // both values together when the host supports batched reads.
        let get = batch?([kAXSelectedTextRangeAttribute, kAXNumberOfCharactersAttribute]) ?? attribute
        guard let selection = AX.unpack(get(kAXSelectedTextRangeAttribute).1, .cfRange, CFRange()),
              selection.length == 0, selection.location >= 0, selection.location != NSNotFound,
              let count = get(kAXNumberOfCharactersAttribute).1 as? Int,
              count >= 0, count != NSNotFound else { return nil }
        return (selection.location, count)
    }
    var frame: CGRect? {
        guard let origin = AX.unpack(value(kAXPositionAttribute), .cgPoint, CGPoint.zero),
              let size = AX.unpack(value(kAXSizeAttribute), .cgSize, CGSize.zero),
              origin.x.isFinite, origin.y.isFinite, size.width.isFinite, size.height.isFinite,
              size.width > 0, size.height > 0 else { return nil }
        return CGRect(origin: origin, size: size)
    }
}

/// Re-evaluate all security flags and labels if a control changes mode in
/// place. Capability detection never relaxes a negative or timed-out flag.
struct EditorControl: Equatable {
    let role: String
    let domID: String?
    let identifier: String?
    let classes: [String]
    let composing: Bool
    private let subrole: String?
    private let labels: [String]
    private let placeholder: String?
    private let expanded: Bool?

    init?(_ editor: EditorAccess, host: EditorHost?) {
        let automatic = host?.automatic == true, bundle = host?.bundle
        let discoverChat = host?.discoverChat == true
        guard let role = editor.value(kAXRoleAttribute) as? String,
              Policy.editorRole(role, bundle: bundle, discoverChat: discoverChat) else { return nil }
        self.role = role
        // Fetch the safety flags first. Only ask for labels once the field
        // qualifies. Neither batch contains a text value or selected text.
        let flags = [kAXSubroleAttribute, "AXProtectedContent", "AXSecure", "AXReadOnly",
                     kAXEnabledAttribute, kAXFocusedAttribute, "AXEditable"]
        var lookup = editor.batch?(flags) ?? editor.attribute
        var reliable = true, nativeTextView = false
        func metadata(_ key: String) -> CFTypeRef? {
            guard reliable else { return nil }
            let (status, value) = lookup(key)
            if key == kAXEnabledAttribute && status == .attributeUnsupported &&
               role == kAXTextAreaRole && host?.chromium != true {
                nativeTextView = true
            }
            reliable = AX.metadataAvailable(status, key: key, nativeTextView: nativeTextView)
            return status == .success ? value : nil
        }
        func flag(_ key: String) -> Bool? {
            guard let raw = metadata(key) else { return nil }
            guard let valid = raw as? Bool else { reliable = false; return nil }
            return valid
        }
        let rawSubrole = metadata(kAXSubroleAttribute)
        subrole = rawSubrole as? String
        guard rawSubrole == nil || subrole != nil else { return nil }
        guard subrole == nil || subrole == "" || subrole == role,
              flag("AXProtectedContent") != true, flag("AXSecure") != true, flag("AXReadOnly") != true,
              flag(kAXEnabledAttribute) != false, flag(kAXFocusedAttribute) == true, reliable else { return nil }
        // Some rich editors allow replacing a selection but not setting the
        // whole value. Require an explicit editable flag for that alternative.
        let editable = automatic ? flag("AXEditable") : nil
        guard reliable, editable != false, editor.settable(kAXValueAttribute) ||
              (editable == true && editor.settable(kAXSelectedTextAttribute)) else { return nil }

        // Stay on this control. Never follow AXTitleUIElement or a parent.
        let details = ["AXARIARole", "AXRoleDescription", "AXDOMInputType", "AXAutocomplete",
                       kAXTitleAttribute, kAXDescriptionAttribute]
        lookup = editor.batch?(details + ["AXDOMIdentifier", kAXIdentifierAttribute, kAXPlaceholderValueAttribute,
                                         kAXExpandedAttribute, "AXDOMClassList", "AXMarkedTextRange"]) ?? editor.attribute
        domID = metadata("AXDOMIdentifier") as? String
        identifier = metadata(kAXIdentifierAttribute) as? String
        placeholder = metadata(kAXPlaceholderValueAttribute) as? String
        let checkMenu = automatic || role == kAXComboBoxRole || (discoverChat && role == kAXTextFieldRole)
        expanded = checkMenu ? flag(kAXExpandedAttribute) : nil
        let names = details.compactMap { metadata($0) as? String }
        classes = (metadata("AXDOMClassList") as? [String] ?? []).filter {
            // Design token CSS utilities are not indications of a secret field.
            !$0.hasPrefix("text-token-") && !$0.hasPrefix("bg-token-") && !$0.hasPrefix("border-token-")
        }
        labels = names + classes + [domID].compactMap { $0 }
        guard reliable, Policy.safe(role: role, subrole: subrole, labels: labels, bundle: bundle,
                                    identifier: identifier, placeholder: placeholder, expanded: expanded,
                                    discoverChat: discoverChat),
              Policy.acceptsEditor(bundle: bundle, role: role, classes: classes) else { return nil }
        if let raw = metadata("AXMarkedTextRange") {
            guard let marked = AX.unpack(raw, .cfRange, CFRange()) else { return nil }
            composing = marked.length > 0
        } else {
            composing = false
        }
        guard reliable else { return nil }
    }
}

/// Never fetch AXValue, selected text, an entire document, or the clipboard.
/// Some clients expose the bounded attributed-string operation only.
enum EditorText {
    case plain, attributed, both
    static let plainKey = kAXStringForRangeParameterizedAttribute
    static let attributedKey = kAXAttributedStringForRangeParameterizedAttribute

    init?(operations: [String]) {
        switch (operations.contains(Self.plainKey), operations.contains(Self.attributedKey)) {
        case (true, true): self = .both
        case (true, false): self = .plain
        case (false, true): self = .attributed
        case (false, false): return nil
        }
    }

    func read(_ range: CFRange, using query: (String, CFRange) -> (AXError, CFTypeRef?)) -> String? {
        guard range.location >= 0, range.length > 0, range.length <= Draft.limit,
              range.location <= Int.max - range.length else { return nil }
        if self != .attributed {
            let (status, value) = query(Self.plainKey, range)
            switch status {
            case .success:
                guard let text = value as? String, text.utf16.count == range.length else { return nil }
                return text
            case .parameterizedAttributeUnsupported, .attributeUnsupported, .noValue, .notImplemented:
                guard self == .both else { return nil }
            default:
                return nil
            }
        }
        let (status, value) = query(Self.attributedKey, range)
        guard status == .success, let rich = value as? NSAttributedString,
              rich.length == range.length, rich.string.utf16.count == range.length else { return nil }
        return rich.string
    }
}

/// A client rectangle may supply missing geometry, never field identity or
/// permission to read. AX must independently confirm the same position.
struct EditorPosition: Equatable {
    let field: AXUIElement
    let pid: pid_t
    let count: Int
    let cursor: Int
    let frame: CGRect

    func contains(_ caret: CGRect) -> Bool {
        guard frame.width > 0, frame.height > 0, !frame.isInfinite else { return false }
        return frame.insetBy(dx: -3, dy: -3).contains(CGPoint(x: caret.midX, y: caret.midY))
    }
}

struct LocatedCaret {
    let position: EditorPosition
    let rect: CGRect
    private let deadline: TimeInterval

    init?(_ caret: InputCaret, at position: EditorPosition, now: TimeInterval) {
        guard caret.pid == position.pid, caret.cursor == position.cursor,
              position.cursor <= position.count, position.count <= Draft.limit,
              position.contains(caret.rect) else { return nil }
        self.position = position
        self.rect = caret.rect
        // Cover one grammar request, including its final verification.
        deadline = now + 20
    }
    func valid(at current: EditorPosition, now: TimeInterval) -> Bool {
        now < deadline && current == position
    }
}
