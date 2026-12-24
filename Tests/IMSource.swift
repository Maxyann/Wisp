import Carbon.HIToolbox
import Foundation

// Remember the source before the fixture becomes active. Restore only after
// closing it: macOS can change input sources when the frontmost window changes.
extension Signal {
    static func identifier(_ source: TISInputSource?) -> String? {
        guard let source, let p = TISGetInputSourceProperty(source, kTISPropertyInputSourceID) else { return nil }
        return Unmanaged<CFString>.fromOpaque(p).takeUnretainedValue() as String
    }
}

struct IMSource {
    let previous: TISInputSource
    let previousID: String
    init() throws {
        guard Signal.enabledSource != nil,
              let original = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
              let id = Signal.identifier(original) else { throw CocoaError(.featureUnsupported) }
        previous = original
        previousID = id
    }

    // A background TIS switch can report the right source ID while the editor
    // receives no IMK callbacks. Select from the foreground text client instead.
    func select(in client: Client) throws {
        try client.send("ime-select")
        client.wait(0.35)
        let deadline = Date().addingTimeInterval(1.5)
        while !Signal.selected && Date() < deadline { client.wait(0.05) }
        guard Signal.selected else { throw CocoaError(.featureUnsupported) }
        try client.send("ime-active")
    }

    func prepareBrowser() throws -> Client? {
        guard !Signal.selected else { return nil }
        let client = Client("native", draft: true)
        do {
            try client.start()
            try select(in: client)
            return client  // Keep this blank fixture active until Chrome takes focus.
        } catch {
            if client.child.isRunning { client.stop() }
            throw error
        }
    }
    func restore() {
        RunLoop.main.run(until: Date().addingTimeInterval(0.45))
        for _ in 0..<3 {
            if Signal.identifier(TISCopyCurrentKeyboardInputSource()?.takeRetainedValue()) == previousID { break }
            _ = TISSelectInputSource(previous)
            RunLoop.main.run(until: Date().addingTimeInterval(0.65))
        }
        let restored = Signal.identifier(TISCopyCurrentKeyboardInputSource()?.takeRetainedValue()) == previousID
        print("Original input source restored after exit:", restored)
        if !restored { exit(2) }
    }
}
