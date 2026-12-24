import Foundation
import Carbon.HIToolbox

/// Use the system's public API. Never select an input source during installation.
@main enum Register {
    static func main() throws {
        let target = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Input Methods/WordHintIME.app")
        guard Bundle(url: target)?.bundleIdentifier == Signal.bundle else {
            print("Install the Wisp input source first."); exit(1)
        }
        let install = !CommandLine.arguments.contains("--status")
        if install {
            let code = TISRegisterInputSource(target as CFURL)
            guard code == noErr else { print("Input source registration returned \(code)"); exit(1) }
        }
        let query = [kTISPropertyInputSourceID: Signal.bundle] as CFDictionary
        func source() -> TISInputSource? {
            guard let list = TISCreateInputSourceList(query, true)?.takeRetainedValue() else { return nil }
            return (list as! [TISInputSource]).first
        }
        guard let im = source() else { print("Input source not visible yet"); exit(1) }
        if install {
            let code = TISEnableInputSource(im)
            guard code == noErr else { print("Cannot enable Wisp (\(code))"); exit(1) }
            RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        }
        func flag(_ key: CFString) -> Bool {
            guard let current = source(), let value = TISGetInputSourceProperty(current, key) else { return false }
            return CFBooleanGetValue(Unmanaged<CFBoolean>.fromOpaque(value).takeUnretainedValue())
        }
        let enabled = flag(kTISPropertyInputSourceIsEnabled)
        print("Wisp registered. Enabled:", enabled, "Selectable:", flag(kTISPropertyInputSourceIsSelectCapable),
              "Selected:", Signal.selected)
        if !enabled { exit(2) }
    }
}
