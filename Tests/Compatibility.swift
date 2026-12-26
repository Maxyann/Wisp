import AppKit
import ApplicationServices

// A separate, nonactivating process hosts a real NSTextView without a window.
// Only focus and screen geometry are synthetic. AppKit supplies the text APIs.
private final class MemoryField: NSTextView {
    override func isAccessibilityFocused() -> Bool { true }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityParent() -> Any? { NSApplication.shared }
    override func accessibilityFrame() -> NSRect { NSRect(x: 100, y: 100, width: 400, height: 160) }
    override func accessibilityFrame(for range: NSRange) -> NSRect {
        NSRect(x: 120 + range.location * 7, y: 210, width: range.length * 7, height: 18)
    }
}

private final class MemoryApp: NSApplication {
    var field: MemoryField?
    override var accessibilityFocusedUIElement: Any? { field }
}

@main private enum Compatibility {
    static let sample = "你好🙂 I want to opti"

    static func main() {
        if CommandLine.arguments.dropFirst() == ["--field"] { serve(); return }
        guard AXIsProcessTrusted() else { print("This test needs existing Accessibility access."); exit(2) }
        let child = Process(), input = Pipe(), output = Pipe()
        child.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
        child.arguments = ["--field"]
        child.standardInput = input
        child.standardOutput = output
        do { try child.run() } catch { print("Could not start the isolated editor."); exit(2) }
        let ready = output.fileHandleForReading.availableData == Data("ready\n".utf8)
        let passed = ready && verify(child)
        input.fileHandleForWriting.closeFile()
        child.waitUntilExit()
        guard passed && child.terminationStatus == 0 else { print("FAIL isolated editor or Tab channel"); exit(1) }
        print("PASS headless AppKit editor, bounded AX text, Tab channel and caret fallback")
    }

    static func serve() {
        guard let app = MemoryApp.shared as? MemoryApp, app.activationPolicy() == .prohibited else { exit(2) }
        let view = MemoryField(frame: NSRect(x: 0, y: 0, width: 400, height: 160))
        view.isEditable = true
        view.string = sample
        view.setSelectedRange(NSRange(location: sample.utf16.count, length: 0))
        app.field = view
        app.finishLaunching()
        guard !app.isActive, view.window == nil, !app.windows.contains(where: \.isVisible) else { exit(2) }
        FileHandle.standardOutput.write(Data("ready\n".utf8))
        DispatchQueue.global().async {
            _ = FileHandle.standardInput.readData(ofLength: 1)
            DispatchQueue.main.async { exit(0) }
        }
        let end = Date().addingTimeInterval(10)
        while !app.isActive && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        exit(2)
    }

    static func verify(_ child: Process) -> Bool {
        let pid = child.processIdentifier
        let app = AXUIElementCreateApplication(pid)
        var owner: pid_t = 0
        guard child.isRunning, let field = AX.focused(app),
              AXUIElementGetPid(field, &owner) == .success, owner == pid,
              let host = EditorHost(bundle: "test.local.NewEditor", regular: true, draft: true) else { return false }
        let reader = FocusReader(draft: true)
        var hasRect = true
        let editor = EditorAccess(field: field, pid: pid,
            attribute: { AX.attribute(field, $0) }, settable: { AX.settable(field, $0) },
            textAPI: { AX.textAPI(field) }, caret: { hasRect ? AX.caret(field, cursor: $0, count: $1) : nil },
            parameter: { AX.parameter(field, $0, $1) }, focused: {
                guard child.isRunning, let focused = AX.focused(app) else { return false }
                return CFEqual(focused, field)
            }, batch: { AX.batch(field, $0) })
        func read(_ full: Bool) -> Capture? { reader.readEditor(editor, host: host, includeText: full) }
        guard let initial = read(false), initial.metadataOnly, initial.caret.height == 18,
              reader.rangeReads == 0, read(true)?.before == sample, reader.maxRange == sample.utf16.count else {
            print("Unexpected native editor state", reader.reason)
            return false
        }
        hasRect = false
        guard let pending = read(false), pending.waitingForCaret, pending.nativePosition != nil,
              let caret = InputCaret(pid: pid, cursor: initial.cursor, rect: initial.caret) else { return false }

        // This random endpoint cannot reach the user's installed assistant.
        let endpoint = ("org.wordhint.tests." + UUID().uuidString) as CFString
        let readiness = TabAvailability()
        var tabs = 0, locations = 0
        guard let local = Signal.listen(availability: readiness, endpoint: endpoint, locate: { value in
            if reader.locate(value, in: pending) { locations += 1 }
        }, { if $0 == .tab { tabs += 1 } }) else { return false }
        defer { Signal.stopListening(local) }
        guard let remote = CFMessagePortCreateRemote(nil, endpoint) else { return false }
        func send(_ id: Int32, _ data: Data? = nil) -> Bool {
            CFMessagePortSendRequest(remote, id, data as CFData?, 0.005, 0, nil, nil) == kCFMessagePortSuccess
        }
        guard Signal.probe(remote) == .pass else { return false }
        readiness.update(.ready, sameField: false)
        guard Signal.probe(remote) == .ready, send(Signal.tab.rawValue), send(Signal.tab.rawValue) else { return false }
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        readiness.update(.locate, sameField: true)
        guard tabs == 1, Signal.probe(remote) == .locate,
              send(Signal.locatedTab, Data([0])), send(Signal.locatedTab, caret.packet) else { return false }
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        return locations == 1 && read(true)?.before == sample && read(false)?.caret == initial.caret
    }
}
