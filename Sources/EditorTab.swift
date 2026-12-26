import AppKit
import Carbon.HIToolbox

/// Handle plain Tab before a web editor or a chat shortcut can consume it.
/// Scope the filter to the process owning the verified foreground editor.
/// Never request a session-wide tap or read character data.
final class EditorTab {
    private var port: CFMachPort?
    private var source: CFRunLoopSource?
    private var pid: pid_t?
    private let pressed: () -> Bool

    init(pressed: @escaping () -> Bool) { self.pressed = pressed }
    deinit { stop() }

    static func plainTab(_ key: Int64, flags: CGEventFlags) -> Bool {
        key == kVK_Tab && flags.intersection([.maskCommand, .maskShift, .maskControl, .maskAlternate, .maskSecondaryFn]).isEmpty
    }

    private func stop() {
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let port { CFMachPortInvalidate(port) }
        source = nil
        port = nil
        pid = nil
    }

    func watch(_ target: pid_t?) -> Bool {
        guard target != pid else {
            guard let port, CFMachPortIsValid(port) else { return false }
            return CGEvent.tapIsEnabled(tap: port)
        }
        stop()
        guard let target, target > 0, target != getpid() else { return false }
        // If a host refuses the filter, leave IMK available and avoid
        // retrying every poll until the user leaves this editor.
        pid = target
        let mask = CGEventMask(1) << CGEventType.keyDown.rawValue
        guard let tap = CGEvent.tapCreateForPid(pid: target, place: .headInsertEventTap,
                  options: .defaultTap, eventsOfInterest: mask, callback: { _, type, event, context in
            let pass = Unmanaged.passUnretained(event)
            guard let context else { return pass }
            let filter = Unmanaged<EditorTab>.fromOpaque(context).takeUnretainedValue()
            if type == .tapDisabledByTimeout, let port = filter.port {
                CGEvent.tapEnable(tap: port, enable: true)
            }
            guard type == .keyDown, EditorTab.plainTab(event.getIntegerValueField(.keyboardEventKeycode), flags: event.flags),
                  !IsSecureEventInputEnabled(), Signal.selected,
                  NSWorkspace.shared.frontmostApplication?.processIdentifier == filter.pid else { return pass }
            if event.getIntegerValueField(.keyboardEventAutorepeat) != 0 { return nil }
            return filter.pressed() ? nil : pass
        }, userInfo: Unmanaged.passUnretained(self).toOpaque()),
              let runSource = CFMachPortCreateRunLoopSource(nil, tap, 0) else { return false }
        port = tap
        source = runSource
        CFRunLoopAddSource(CFRunLoopGetMain(), runSource, .commonModes)
        return true
    }
}
