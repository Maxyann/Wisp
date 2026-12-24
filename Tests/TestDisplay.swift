import AppKit
import Carbon.HIToolbox

final class TestDisplay: Displaying {
    static func requireDesktop() {
        guard AXIsProcessTrusted() else { print("No existing AX access"); exit(2) }
        guard CGDisplayIsAsleep(CGMainDisplayID()) == 0, !IsSecureEventInputEnabled() else {
            print("GUI tests need an awake, unlocked desktop with secure input off.")
            exit(2)
        }
    }

    let real = Subtitle()
    var onScreen: Bool {
        // Test programs drive RunLoop manually instead of NSApplication.run.
        // Deliver the WindowServer's pending occlusion notifications too.
        let deadline = Date().addingTimeInterval(0.35)
        repeat {
            if let event = NSApp.nextEvent(matching:.any,until:Date().addingTimeInterval(0.01),
                                           inMode:.default,dequeue:true) {
                NSApp.sendEvent(event)
            }
            NSApp.updateWindows()
        } while !real.onScreen && real.visible && Date() < deadline
        return real.onScreen
    }
    var shown: [(Double, [String], Bool)] = []
    func hide() { real.hide() }
    func show(_ words: [String], above caret: CGRect) {
        real.show(words, above: caret)
        let top = NSScreen.screens.first!.frame.maxY - caret.minY
        let ok = real.visible && real.passive && real.frame.minY >= top && real.frame.minY <= top + 8 &&
                 real.frame.minX <= caret.midX && real.frame.maxX >= caret.midX
        shown.append((ProcessInfo.processInfo.systemUptime, words, ok))
    }
}
