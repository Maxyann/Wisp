import AppKit

@main
struct EndToEnd {
    static let cases = Samples.cases
    static func main() throws {
        signal(SIGPIPE, SIG_IGN)
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        TestDisplay.requireDesktop()
        var latencies = [Int](), hits = 0, checks = 0, errors = 0
        _ = Clues.english
        for mode in ["native","webkit"] {
            let client = Client(mode)
            defer { client.stop() }
            try client.start()
            for name in ["search","password"] {
                try client.send(name + "|synthetic|")
                client.wait(0.25)
                let before = client.reader.rangeReads
                for _ in 0..<12 {
                    _ = client.capture()
                    if client.reader.reason != "no-focus" { break }
                    client.wait(0.1)
                }
                let ok = client.reader.rangeReads == before && ["role","inactive/secure","unsafe"].contains(client.reader.reason)
                print("guard", mode, name, client.reader.reason, "textReads", client.reader.rangeReads - before)
                if !ok { errors += 1 }
            }
            for name in (mode == "native" ? ["editor"] : ["editor","rich"]) {
                let indices = mode == "native" ? [0,2,5,6] : (name == "editor" ? [1,3,8] : [4,7,9])
                let overlay = TestDisplay()
                var expected = "initial"
                var right = ""
                let monitor = Monitor(read: { includeText in
                    // No non-fixture process or unexpected input can enter Pi.
                    if !includeText {
                        return client.reader.readFront(pid: client.child.processIdentifier, includeText: false)
                    }
                    guard let sample = client.capture(), sample.before == expected,
                          sample.after == right else { return nil }
                    return sample
                }, engine: Pi(), display: overlay)
                try client.send(name + "|initial|")
                client.wait(0.35)
                for _ in 0..<12 {
                    if client.capture() != nil { break }
                    client.wait(0.1)
                }
                let startReads = client.reader.rangeReads
                monitor.start()
                client.wait(0.45)
                if !overlay.shown.isEmpty || client.reader.rangeReads != startReads {
                    print("unexpected hint or text read on focus"); errors += 1
                }
                for i in indices {
                    let (before, after, word) = cases[i]
                    overlay.shown.removeAll()
                    expected = before
                    right = after
                    let start = ProcessInfo.processInfo.systemUptime
                    try client.send(name + "|" + before + "|" + after)
                    while overlay.shown.isEmpty && ProcessInfo.processInfo.systemUptime - start < 3.6 {
                        client.wait(0.02)
                    }
                    let sameFocus = NSWorkspace.shared.frontmostApplication?.processIdentifier == client.child.processIdentifier
                    if let (time, words, ok) = overlay.shown.first {
                        let ms = Int(1000 * (time - start))
                        let hit = words.contains(word)
                        client.wait(0.10)
                        let valid = ok && overlay.onScreen && sameFocus && client.capture()?.before == before
                        if valid { checks += 1; latencies.append(ms) } else { errors += 1 }
                        if hit { hits += 1 }
                        print("shown", mode, name, i+1, ms, "ms", valid ? "pass" : "BAD_FRAME_OR_FOCUS",
                              hit ? "hit" : "miss", words.joined(separator:" "))
                    } else {
                        errors += 1
                        print("missing", mode, name, i+1, client.reader.reason)
                    }
                    fflush(stdout)
                }
                try client.send("search|synthetic|")
                client.wait(0.24)
                if overlay.real.visible { print("failed to dismiss on blur");errors += 1 }
                monitor.stop()
            }
            print("max bounded read", mode, client.reader.maxRange)
        }
        let sorted = latencies.sorted()
        print("summary valid", checks, "of", cases.count, "hits",hits,"errors",errors,"ms",sorted)
        if errors > 0 { exit(1) }
    }
}
