import AppKit
import Carbon.HIToolbox

/// Chromium dispatches Tab to the page even when IMK returns true. Filter
/// only in the single process owning a verified Wisp editor, before the page
/// changes focus. Never request a session-wide tap or read character data.
final class ChromiumTab {
    private var port: CFMachPort?
    private var source: CFRunLoopSource?
    private var pid: pid_t?
    private let pressed: () -> Bool

    init(pressed: @escaping () -> Bool) { self.pressed = pressed }
    deinit { stop() }

    private func stop() {
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let port { CFMachPortInvalidate(port) }
        source = nil
        port = nil
        pid = nil
    }

    func watch(_ target: pid_t?) {
        guard target != pid else { return }
        stop()
        guard let target, target > 0 else { return }
        let mask = CGEventMask(1) << CGEventType.keyDown.rawValue
        guard let tap = CGEvent.tapCreateForPid(pid: target, place: .headInsertEventTap,
                  options: .defaultTap, eventsOfInterest: mask, callback: { _, type, event, context in
            let pass = Unmanaged.passUnretained(event)
            guard let context else { return pass }
            let filter = Unmanaged<ChromiumTab>.fromOpaque(context).takeUnretainedValue()
            if type == .tapDisabledByTimeout, let port = filter.port {
                CGEvent.tapEnable(tap: port, enable: true)
            }
            guard type == .keyDown, event.getIntegerValueField(.keyboardEventKeycode) == kVK_Tab,
                  event.flags.intersection([.maskCommand, .maskShift, .maskControl, .maskAlternate, .maskSecondaryFn]).isEmpty,
                  !IsSecureEventInputEnabled(), Signal.selected,
                  NSWorkspace.shared.frontmostApplication?.processIdentifier == filter.pid else { return pass }
            if event.getIntegerValueField(.keyboardEventAutorepeat) != 0 { return nil }
            return filter.pressed() ? nil : pass
        }, userInfo: Unmanaged.passUnretained(self).toOpaque()),
              let runSource = CFMachPortCreateRunLoopSource(nil, tap, 0) else { return }
        pid = target
        port = tap
        source = runSource
        CFRunLoopAddSource(CFRunLoopGetMain(), runSource, .commonModes)
    }
}
