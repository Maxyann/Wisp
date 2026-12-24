import AppKit
import Darwin

@main
enum Command {
    static let exe = Bundle.main.executableURL!.resolvingSymlinksInPath()
    static let state = exe.deletingLastPathComponent().appendingPathComponent(".wordhint", isDirectory: true)
    static let marker = state.appendingPathComponent("running")
    static let usage = """
    ./wisp start-ime --send-to-pi  Start the Wisp input source assistant (Pi / DeepSeek, up to 2048 UTF-16 units).
    ./wisp start --send-to-pi      Start hints. Sends limited input to Pi / DeepSeek.
    ./wisp status                  Show running state.
    ./wisp stop                    Stop hints and cancel any request.
    """
    static func fail(_ reason: String) -> Never {
        FileHandle.standardError.write(Data((reason + "\n").utf8))
        exit(1)
    }
    static func running(_ fd: Int32) -> Bool {
        if flock(fd, LOCK_EX | LOCK_NB) == 0 {
            flock(fd, LOCK_UN)
            return false
        }
        if errno != EWOULDBLOCK { fail("Cannot check Wisp lock.") }
        return true
    }
    static func main() {
        umask(0o077)
        signal(SIGPIPE, SIG_IGN)
        let args = Array(CommandLine.arguments.dropFirst())
        guard !args.isEmpty, args != ["--help"] else { print(usage); return }
        do {
            try FileManager.default.createDirectory(at: state, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
        } catch { fail("Cannot prepare local runtime folder.") }
        let fd = open(state.appendingPathComponent("lock").path, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { fail("Cannot open Wisp lock.") }
        defer { close(fd) }
        let test = args.last == "--no-input"
        let ime = args.first == "start-ime" || args.first == "_run-ime"
        let status = {
            (try? String(contentsOf: marker, encoding: .utf8)) == "ime" ? "Wisp IME" : "Wisp classic"
        }
        switch args {
        case ["status"]:
            print(running(fd) ? "\(status()) running" : "Wisp stopped")
        case ["stop"]:
            guard running(fd) else { print("Wisp stopped"); return }
            // Removing a private marker signals just our lock holder. No PID-based kills.
            try? FileManager.default.removeItem(at: marker)
            for _ in 0..<80 {
                if !running(fd) { print("Wisp stopped"); return }
                usleep(50_000)
            }
            fail("Wisp has not stopped yet.")
        case ["start","--send-to-pi"], ["start","--no-input"], ["start-ime","--send-to-pi"], ["start-ime","--no-input"]:
            guard !running(fd) else { print("\(status()) is running. To switch modes, run ./wisp stop first."); return }
            if ime && Signal.enabledSource == nil {
                fail("Enable Wisp in System Settings → Keyboard → Input Sources before starting.")
            }
            guard AXIsProcessTrusted() else {
                fail("No Accessibility access for this launcher. No permission was requested or changed.")
            }
            guard FileManager.default.isExecutableFile(atPath: Pi.path),
                  FileManager.default.isExecutableFile(atPath: "/opt/homebrew/bin/node")
            else { fail("Installed Pi CLI or Node not found.") }
            try? FileManager.default.removeItem(at: marker)
            let p = Process()
            p.executableURL = exe
            p.arguments = [ime ? "_run-ime" : "_run", args[1]]
            p.standardInput = FileHandle.nullDevice
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            do { try p.run() } catch { fail("Could not start Wisp.") }
            for _ in 0..<120 {
                if FileManager.default.fileExists(atPath: marker.path) && running(fd) {
                    print(test ? "Wisp running (input disabled)" : "\(status()) running · Pi / DeepSeek · ./wisp stop")
                    if ime && !test { print("Select Wisp to send eligible drafts (up to 2048 UTF-16 units) for hints. Grammar runs on click.") }
                    return
                }
                if !p.isRunning { break }
                usleep(50_000)
            }
            if p.isRunning { p.terminate() }
            fail("Wisp did not start. Check existing Accessibility access.")
        case ["_run","--send-to-pi"], ["_run","--no-input"], ["_run-ime","--send-to-pi"], ["_run-ime","--no-input"]:
            guard flock(fd, LOCK_EX | LOCK_NB) == 0, AXIsProcessTrusted() else { exit(1) }
            signal(SIGHUP, SIG_IGN)
            let app = NSApplication.shared
            app.setActivationPolicy(.accessory)
            _ = Clues.english
            let reader = FocusReader(draft: ime)
            let engine = Pi()
            let stop: () -> Void
            if ime {
                guard let end = Assistant.start(reader: reader, engine: engine, enabled: !test) else { exit(1) }
                stop = end
            } else {
                let monitor = Monitor(read: { test ? nil : reader.capture(includeText: $0) }, engine: engine, display: Subtitle())
                monitor.start()
                stop = monitor.stop
            }
            var stopping = false
            func shutdown() {
                guard !stopping else { return }
                stopping = true
                stop()
                reader.releaseBrowser()
                try? FileManager.default.removeItem(at: marker)
                // A passive agent may never receive another AppKit event.
                // End the child here so releasing its file lock cannot wait on one.
                engine.finish { exit(0) }
            }
            let signals = [SIGINT, SIGTERM].map { sig -> DispatchSourceSignal in
                signal(sig, SIG_IGN)
                let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
                source.setEventHandler(handler: shutdown)
                source.resume()
                return source
            }
            do { try Data((ime ? "ime" : "classic").utf8).write(to: marker, options: .atomic) } catch { exit(1) }
            let timer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { _ in
                if !FileManager.default.fileExists(atPath: marker.path) || !AXIsProcessTrusted() {
                    MainActor.assumeIsolated { shutdown() }
                }
            }
            withExtendedLifetime((timer, signals, stop)) { app.run() }
        default: fail(usage)
        }
    }
}
