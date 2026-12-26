import InputMethodKit

// Only consume a plain Tab accepted by the companion. Never inspect characters
// or maintain a key buffer. All text, AX and model work stays in the companion.
@objc(WordHintController)
final class WordHintController: IMKInputController {
    private static let queue = DispatchQueue(label: "WordHint.signals")
    private static var port: CFMessagePort?
    private var consumedTab = false

    private static func connection() -> CFMessagePort? {
        if port.map(CFMessagePortIsValid) != true {
            port = CFMessagePortCreateRemote(nil, Signal.name)
        }
        return port
    }

    private static func send(_ event: Signal) -> Bool {
        guard let target = connection() else { return false }
        return CFMessagePortSendRequest(target, event.rawValue, nil, event == .tab ? 0.005 : 0,
                                        0, nil, nil) == kCFMessagePortSuccess
    }

    private func handleTab(_ sender: Any?) -> Bool {
        let route = Self.queue.sync { Self.connection().map(Signal.probe) ?? .pass }
        switch route {
        case .pass: return false
        case .ready: return Self.queue.sync { Self.send(.tab) }
        case .locate:
            // Only query the active IMK client when the helper verified the
            // field and its bounded range, but AX could not locate the caret.
            guard let client = sender as? IMKTextInput,
                  let app = NSWorkspace.shared.frontmostApplication, app.isActive,
                  let bundle = app.bundleIdentifier, client.bundleIdentifier() == bundle,
                  let top = NSScreen.screens.first?.frame.maxY,
                  let caret = InputCaret.locate(pid: app.processIdentifier, selection: client.selectedRange(),
                                               marked: client.markedRange(), screenTop: top, firstRect: {
                      client.firstRect(forCharacterRange: $0, actualRange: &$1)
                  }), app.isActive, !IsSecureEventInputEnabled() else { return false }
            return Self.queue.sync {
                guard let target = Self.port, CFMessagePortIsValid(target) else { return false }
                return CFMessagePortSendRequest(target, Signal.locatedTab, caret.packet as CFData,
                                                0.005, 0, nil, nil) == kCFMessagePortSuccess
            }
        }
    }
    private func signal(_ event: Signal) {
        Self.queue.async { _ = Self.send(event) }
    }
    override func activateServer(_ sender: Any!) {
        super.activateServer(sender)
        signal(.activate)
    }
    override func deactivateServer(_ sender: Any!) {
        consumedTab = false
        signal(.dismiss)
        super.deactivateServer(sender)
    }
    override func handle(_ event: NSEvent!, client sender: Any!) -> Bool {
        guard let event, event.type == .keyDown else { return false }
        let key = Signal.keyDown(event.keyCode, flags: event.modifierFlags,
                                 repeated: false, secure: IsSecureEventInputEnabled())
        if key == .tab {
            if !event.isARepeat { consumedTab = handleTab(sender) }
            return consumedTab
        }
        consumedTab = false
        signal(event.isARepeat && key == .enter ? .dismiss : key)
        return false
    }
}

@main enum InputMethod {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        guard let name = Bundle.main.object(forInfoDictionaryKey: "InputMethodConnectionName") as? String,
              let server = IMKServer(name: name, bundleIdentifier: Signal.bundle) else { exit(1) }
        withExtendedLifetime(server) { app.run() }
    }
}
