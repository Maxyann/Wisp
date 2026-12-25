import Foundation

// No editor, clipboard or environment text can enter these requests.
@main enum IMModel {
    static let samples = [
        ("I want to opti", "", "optimize"),
        ("The first opti", "", "option"),
        ("The first opti", " costs less than the other one.", "option"),
        ("I want to youhua'", "", "optimize"),
        ("We spent the day at the zoo watching big cats. I saw a shizi'", "", "lion"),
        ("We walked through an orchard full of orange fruit. I saw a shizi'", "", "persimmon"),
        ("The parcel has arrived. Please qianshou'", " the package.", "sign")
    ]
    static let sentence = "Every day she go to school, he have breakfast, they is late, I listen music, we enjoy to swim, and my sister can sings well."
    static let pi = Pi()
    static var misses = 0
    static func run(_ i: Int) {
        let start = ProcessInfo.processInfo.systemUptime
        func ms() -> Int { Int((ProcessInfo.processInfo.systemUptime - start) * 1000) }
        if i < samples.count {
            let (before, after, expected) = samples[i]
            guard case .word(let hint) = TabRequest(before: before, after: after) else { exit(1) }
            pi.ask(hint) { words in
                let ok = words.contains(expected) && (hint.mode != .prefix || words.allSatisfy { $0.hasPrefix(hint.clue) })
                print(ok ? "hit" : "miss", hint.clue, hint.mode, words, ms(), "ms")
                if !ok { misses += 1 }
                fflush(stdout)
                run(i + 1)
            }
        } else if i < samples.count + 2 {
            let wrong = i == samples.count
            let text = wrong ? sentence : "I tested it myself. Please keep testing it."
            pi.request(Review.payload(text)!, instructions: Review.instructions, timeout: 16) { data in
                let edits = Review.parse(data, in: text)
                print("grammar", edits?.count ?? -1, ms(), "ms")
                for e in edits ?? [] { print(e.from, "→", e.to, e.why) }
                if edits?.count != (wrong ? 6 : 0) { misses += 1 }
                fflush(stdout)
                run(i + 1)
            }
        } else { pi.finish { exit(misses == 0 ? 0 : 1) } }
    }
    static func main() {
        signal(SIGPIPE, SIG_IGN)
        run(0)
        RunLoop.main.run()
    }
}
