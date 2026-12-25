import Foundation

/// A fresh print-mode invocation per request. Nothing typed goes in argv,
/// a shell, a previous prompt, the runtime log, or a Pi session file.
final class Pi {
    static let path = "/opt/homebrew/bin/pi"
    static let provider = "deepseek"
    static let defaultModel = "deepseek-flash"
    static let thinking = "off"
    static let classicTimeout = 2.6
    let model: String
    enum Failure { case launchFailed, timeout, piError, invalid }
    private(set) var failure: Failure?
    var ready: Bool { prepared?.process.isRunning == true }
    init(model: String = Pi.defaultModel) { self.model = model }
    private struct Invocation {
        let process: Process
        let input: Pipe
        let output: Pipe
        let working: URL
    }
    private var current: Process?
    private var prepared: Invocation?
    private var timeout: DispatchWorkItem?
    private let cleanup = DispatchGroup()

    func finish(_ done: @escaping () -> Void) {
        cancel()
        // Keep the main queue running for the cancellation deadline while the
        // pipe reader reaps the child and removes its private working directory.
        cleanup.notify(queue: .main, execute: done)
    }

    func cancel() {
        timeout?.cancel()
        timeout = nil
        guard let p = current else { return }
        current = nil
        if p.isRunning {
            p.terminate()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                if p.isRunning { kill(p.processIdentifier, SIGKILL) }
            }
        }
        if let unused = prepared {
            prepared = nil
            DispatchQueue.global().async(group:cleanup) {
                unused.process.waitUntilExit()
                try? unused.input.fileHandleForWriting.close()
                try? FileManager.default.removeItem(at:unused.working)
            }
        }
    }

    private func launch(instructions: String = Hint.instructions) -> Invocation? {
        let p = Process(), input = Pipe(), output = Pipe()
        let working = FileManager.default.temporaryDirectory.appendingPathComponent("wordhint-" + UUID().uuidString)
        do {
            try FileManager.default.createDirectory(at: working, withIntermediateDirectories: false,
                                                    attributes: [.posixPermissions: 0o700])
        } catch { return nil }
        p.currentDirectoryURL = working
        // Run the installed CLI with its Node interpreter; Pi alone handles login.
        p.executableURL = URL(fileURLWithPath: "/opt/homebrew/bin/node")
        p.arguments = [Self.path, "--print", "--provider", Self.provider, "--model", model,
                       "--offline", "--no-approve", "--no-session", "--no-tools", "--no-mcp",
                       "--no-extensions", "--no-skills", "--no-themes", "--no-prompt-templates",
                       "--no-context-files", "--thinking", Self.thinking, "--system-prompt", instructions]
        p.standardInput = input
        p.standardOutput = output
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch {
            try? FileManager.default.removeItem(at: working)
            return nil
        }
        return Invocation(process:p,input:input,output:output,working:working)
    }

    // During Chromium's cold geometry delay we can start an empty CLI. Keep
    // stdin open and untouched until the final field, cursor and text checks.
    func prepare() {
        guard current == nil, let run = launch() else { return }
        prepared = run
        current = run.process
        let timer = DispatchWorkItem { [weak self] in
            if self?.prepared?.process === run.process { self?.cancel() }
        }
        timeout = timer
        DispatchQueue.main.asyncAfter(deadline:.now()+3.1,execute:timer)
    }

    func ask(_ hint: Hint, done: @escaping ([String]) -> Void) {
        request(hint.input, instructions: Hint.instructions, timeout: Self.classicTimeout) { [weak self] data in
            let words = data.flatMap(hint.parsed)
            if data != nil && words == nil { self?.failure = .invalid }
            done(words ?? [])
        }
    }

    func request(_ payload: Data, instructions: String, timeout seconds: Double, done: @escaping (Data?) -> Void) {
        failure = nil
        let run: Invocation
        if let ready = prepared, ready.process.isRunning, instructions == Hint.instructions {
            timeout?.cancel()
            prepared = nil
            run = ready
        } else {
            cancel()
            guard let fresh = launch(instructions: instructions) else { failure = .launchFailed; done(nil); return }
            run = fresh
        }
        let p = run.process, input = run.input, output = run.output, working = run.working
        current = p
        let timer = DispatchWorkItem { [weak self] in
            guard let self, self.current === p else { return }
            self.cancel()
            self.failure = .timeout
            done(nil)
        }
        timeout = timer
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: timer)
        DispatchQueue.global(qos: .userInitiated).async(group: cleanup) { [weak self] in
            try? input.fileHandleForWriting.write(contentsOf: payload)
            try? input.fileHandleForWriting.close()
            let data = output.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            try? FileManager.default.removeItem(at: working)
            let reply = p.terminationStatus == 0 ? data : nil
            DispatchQueue.main.async { [weak self] in
                guard let self, self.current === p else { return }
                self.timeout?.cancel()
                self.timeout = nil
                self.current = nil
                if reply == nil { self.failure = .piError }
                done(reply)
            }
        }
    }
}
