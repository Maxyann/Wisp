import Carbon.HIToolbox
import Foundation

// One-way local signals. No key, modifier, text or app name leaves the input method.
enum Signal: Int32 {
    case activate = 1, edit, dismiss
    static let bundle = "org.wordhint.inputmethod.English"
    static let name = (bundle + ".assistant." + String(getuid())) as CFString
    static var selected: Bool {
        guard let source = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
              let p = TISGetInputSourceProperty(source, kTISPropertyInputSourceID) else { return false }
        return Unmanaged<CFString>.fromOpaque(p).takeUnretainedValue() as String == bundle
    }
}
