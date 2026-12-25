import AppKit
import Darwin

@main
enum Command {
    static let exe = Bundle.main.executableURL!.resolvingSymlinksInPath()
    static let state = exe.deletingLastPathComponent().appendingPathComponent(".wordhint", isDirectory: true)
    static let marker = state.appendingPathComponent("running")
    static let logError = state.appendingPathComponent("log-error")
    static let usage = """
    ./wisp start-ime --send-to-pi [options]  Start Wisp (Tab only, Pi / DeepSeek, up to 2048 UTF-16 units).
        Tab after a word gives hints, after a single quote reads pinyin, after a space checks the sentence.
        --history                 Save the eligible draft only on plain Return or keypad Enter.
        --model deepseek-...      Request a different DeepSeek model in Pi.
        --timeout-ms 2800         Per-attempt hint timeout, 500–30000 ms.
    ./wisp start --send-to-pi      Start hints. Sends limited input to Pi / DeepSeek.
    ./wisp status                  Show running state.
    ./wisp stop                    Stop hints and cancel any request.
    ./wisp history [--all]         Show the last 20 Enter records or all Enter records.
    ./wisp history --legacy        Show older per-edit history separately.
    ./wisp history --clear         Erase all draft history, including older records.
    ./wisp logs [--all|--clear]    Show the last 20 runtime events, show all, or erase them.
    ./wisp stats                   Compare latency and outcomes by model and configuration.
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
        var args = Array(CommandLine.arguments.dropFirst())
        guard !args.isEmpty, args != ["--help"] else { print(usage); return }
        let ime = args.first == "start-ime" || args.first == "_run-ime"
        var options = RunOptions()
        if ime && args.dropFirst().first == "--send-to-pi" {
            guard let parsed = RunOptions.parse(Array(args.dropFirst(2))) else { fail(usage) }
            options = parsed
            args = Array(args.prefix(2))
        } else if !ime {
            options.pauseMS = Int(Monitor.pause * 1000)
        }
        switch args {
        case ["history"], ["history", "--all"], ["history", "--legacy"], ["history", "--clear"],
             ["logs"], ["logs", "--all"], ["logs", "--clear"], ["stats"]:
            do { print(try LocalLogs().report(args)) }
            catch { fail("Could not access private Wisp logs. Check the local folder and file permissions.") }
            return
        default: break
        }
        do {
            try FileManager.default.createDirectory(at: state, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
        } catch { fail("Cannot prepare local runtime folder.") }
        let fd = open(state.appendingPathComponent("lock").path, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { fail("Cannot open Wisp lock.") }
        defer { close(fd) }
        let test = args.last == "--no-input"
        func status() -> String {
            let info = (try? String(contentsOf: marker, encoding: .utf8)) ?? ""
            let mode = info.hasPrefix("ime") ? "Wisp IME" : "Wisp classic"
            let details = info.split(separator: "\n").dropFirst().first.map { " · " + $0 } ?? ""
            let error = FileManager.default.fileExists(atPath: logError.path) ? " · LOG WRITES FAILED" : ""
            let paused = info.hasPrefix("ime") && !Signal.selected ? " · paused (Wisp not selected)" : ""
            return mode + " running" + paused + details + error
        }
        switch args {
        case ["status"]:
            print(running(fd) ? status() : "Wisp stopped")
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
            guard !running(fd) else { print("\(status()). To change settings, run ./wisp stop first."); return }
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
            p.arguments = [ime ? "_run-ime" : "_run"] + CommandLine.arguments.dropFirst(2)
            p.standardInput = FileHandle.nullDevice
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            do { try p.run() } catch { fail("Could not start Wisp.") }
            for _ in 0..<120 {
                if FileManager.default.fileExists(atPath: marker.path) && running(fd) {
                    print("\(status()) · ./wisp stop")
                    if options.history { print("History saves the current draft on plain Enter, including when Enter creates a new line.") }
                    if ime && !test { print("Select Wisp and press Tab for hints. Add ' for pinyin or a space to check the current sentence.") }
                    return
                }
                if !p.isRunning { break }
                usleep(50_000)
            }
            if p.isRunning { p.terminate() }
            fail("Wisp did not start. Check existing Accessibility access and the private Wisp log folder.")
        case ["_run","--send-to-pi"], ["_run","--no-input"], ["_run-ime","--send-to-pi"], ["_run-ime","--no-input"]:
            guard flock(fd, LOCK_EX | LOCK_NB) == 0, AXIsProcessTrusted() else { exit(1) }
            signal(SIGHUP, SIG_IGN)
            let app = NSApplication.shared
            app.setActivationPolicy(.accessory)
            if !ime { _ = Clues.english }
            let reader = FocusReader(draft: ime)
            let engine = Pi(model: options.model)
            try? FileManager.default.removeItem(at: logError)
            let logs: LocalLogs?
            do {
                logs = test ? nil : try LocalLogs(onError: { try? Data().write(to: logError, options: .atomic) })
            } catch { exit(1) }
            let activity = logs.map { Activity(options: options, save: $0.save, log: $0.log) }
            let stop: () -> Void
            if ime {
                guard let end = Assistant.start(reader: reader, engine: engine, enabled: !test,
                                                activity: activity) else { exit(1) }
                stop = end
            } else {
                let monitor = Monitor(read: { test ? nil : reader.capture(includeText: $0) },
                                      engine: engine, display: Subtitle(), activity: activity)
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
                engine.finish { logs?.flush(); exit(0) }
            }
            let signals = [SIGINT, SIGTERM].map { sig -> DispatchSourceSignal in
                signal(sig, SIG_IGN)
                let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
                source.setEventHandler(handler: shutdown)
                source.resume()
                return source
            }
            let timeout = ime ? options.timeoutMS : Int(Pi.classicTimeout * 1000)
            let trigger = ime ? "Tab only" : "pause \(options.pauseMS) ms"
            let info = test ? "input disabled" :
                "Pi / \(options.model) · \(trigger) · timeout \(timeout) ms · history \(options.history ? "Enter only" : "off")"
            let mode = ime ? "ime" : "classic"
            do { try Data("\(mode)\n\(info)".utf8).write(to: marker, options: .atomic) } catch { exit(1) }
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
