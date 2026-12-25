import AppKit
final class Client {
    let child = Process(), requests = Pipe(), responses = Pipe()
    let reader: FocusReader
    let mode: String
    init(_ mode: String, draft: Bool = false) {
        reader = FocusReader(draft: draft)
        self.mode = mode
        child.executableURL = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().appendingPathComponent("fixture")
        child.arguments = [mode]
        child.standardInput = requests
        child.standardOutput = responses
        child.standardError = FileHandle.nullDevice
    }
    func start() throws {
        try child.run()
        try receive("ready")
        wait(0.5)
    }
    func receive(_ s: String) throws {
        var message = Data()
        while let byte = try responses.fileHandleForReading.read(upToCount: 1), !byte.isEmpty {
            if byte[0] == 10 { break }
            message.append(byte)
            if message.count > 20 { break }
        }
        guard message == Data(s.utf8) else { throw CocoaError(.fileReadUnknown) }
    }
    func send(_ s: String) throws {
        try requests.fileHandleForWriting.write(contentsOf: Data((s+"\n").utf8))
        do { try receive("ok") } catch {
            print("Fixture did not acknowledge", s.prefix { $0 != "|" })
            throw error
        }
    }
    // Keep the companion responsive while IMK asks about Tab readiness.
    func tab() throws {
        try requests.fileHandleForWriting.write(contentsOf: Data("type|⇥\n".utf8))
        wait(0.25)
        try receive("ok")
    }
    func stop() {
        try? requests.fileHandleForWriting.close()
        if child.isRunning { child.terminate() }
        child.waitUntilExit()
    }
    func capture() -> Capture? { reader.readFront(pid: child.processIdentifier) }
    func wait(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
}
