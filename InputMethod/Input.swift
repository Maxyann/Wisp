import InputMethodKit

// Leave every key with the client, including space, Return and editing commands.
// The optional assistant is a separate process, so model/AX latency and failures
// never block the input method. Never inspect characters or maintain a key buffer.
@objc(WordHintController)
final class WordHintController: IMKInputController {
    private static let queue = DispatchQueue(label: "WordHint.signals")
    private static var port: CFMessagePort?

    private func signal(_ event: Signal) {
        Self.queue.async {
            if Self.port.map(CFMessagePortIsValid) != true {
                Self.port = CFMessagePortCreateRemote(nil, Signal.name)
            }
            if let port = Self.port {
                CFMessagePortSendRequest(port, event.rawValue, nil, 0, 0, nil, nil)
            }
        }
    }
    override func activateServer(_ sender: Any!) {
        super.activateServer(sender)
        signal(.activate)
    }
    override func deactivateServer(_ sender: Any!) {
        signal(.dismiss)
        super.deactivateServer(sender)
    }
    override func handle(_ event: NSEvent!, client sender: Any!) -> Bool {
        guard let event, event.type == .keyDown else { return false }
        let navigation = [36, 48, 53, 76, 115, 116, 119, 121, 123, 124, 125, 126].contains(event.keyCode)
        let shortcut = !event.modifierFlags.intersection([.command, .control]).isEmpty
        signal(navigation || shortcut || IsSecureEventInputEnabled() ? .dismiss : .edit)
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
