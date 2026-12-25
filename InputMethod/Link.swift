import Carbon.HIToolbox
import AppKit

// Only send a local event type, with no characters, key codes or draft payload.
enum Signal: Int32 {
    case activate = 1, edit, dismiss, enter, tab
    // A readiness probe carries no key data and cannot start a request.
    static let tabProbe: Int32 = -1

    static func keyDown(_ code: UInt16, flags: NSEvent.ModifierFlags, repeated: Bool, secure: Bool) -> Signal {
        guard !secure, flags.intersection([.command, .control]).isEmpty else { return .dismiss }
        if code == 48 || code == 36 || code == 76 {
            guard !repeated, flags.intersection([.shift, .option, .function]).isEmpty else { return .dismiss }
            return code == 48 ? .tab : .enter
        }
        return [53, 115, 116, 119, 121, 123, 124, 125, 126].contains(code) ? .dismiss : .edit
    }
    static let bundle = "org.wordhint.inputmethod.English"
    static let name = (bundle + ".assistant." + String(getuid())) as CFString
    static var selected: Bool {
        guard let source = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
              let p = TISGetInputSourceProperty(source, kTISPropertyInputSourceID) else { return false }
        return Unmanaged<CFString>.fromOpaque(p).takeUnretainedValue() as String == bundle
    }
}
