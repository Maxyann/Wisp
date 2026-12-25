import InputMethodKit

// Only consume a plain Tab accepted by the companion. Never inspect characters
// or maintain a key buffer. All text, AX and model work stays in the companion.
@objc(WordHintController)
final class WordHintController: IMKInputController {
    private static let queue = DispatchQueue(label: "WordHint.signals")
    private static var port: CFMessagePort?
    private var consumedTab = false

    private static func send(_ event: Signal) -> Bool {
        if port.map(CFMessagePortIsValid) != true {
            port = CFMessagePortCreateRemote(nil, Signal.name)
        }
        guard let port else { return false }
        if event == .tab {
            // Fail open if the helper is absent or busy. A delayed probe
            // cannot trigger a hint after the host has handled a native Tab.
            var reply: Unmanaged<CFData>?
            let status = CFMessagePortSendRequest(port, Signal.tabProbe, nil, 0, 0.05,
                                                  CFRunLoopMode.defaultMode.rawValue, &reply)
            let ready = reply?.takeRetainedValue() as Data?
            guard status == kCFMessagePortSuccess, ready == Data([1]) else { return false }
        }
        return CFMessagePortSendRequest(port, event.rawValue, nil, 0, 0, nil, nil) == kCFMessagePortSuccess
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
            if !event.isARepeat { consumedTab = Self.queue.sync { Self.send(.tab) } }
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
