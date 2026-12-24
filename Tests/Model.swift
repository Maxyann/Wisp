import Foundation
@main
struct ModelTest {
    static let cases = [
        ("I want to youhua", "", "optimize"),
        ("I want to opti", "", "optimize"),
        ("I want to 优化", "", "optimize")
    ] + Samples.cases
    static let engine = Pi()
    static var elapsed = [Int]()
    static var hits = 0
    static func run(_ i: Int) {
        guard i < cases.count else {
            print("summary hits",hits,"of",cases.count,"valid",elapsed.count,"ms",elapsed.sorted())
            engine.finish { exit(elapsed.count == cases.count ? 0 : 1) }
            return
        }
        let (before, after, expected) = cases[i]
        guard let hint = Hint(before: before, after: after) else { fatalError("sample rejected") }
        let start = ProcessInfo.processInfo.systemUptime
        engine.ask(hint) { words in
            let ms = Int(1000 * (ProcessInfo.processInfo.systemUptime - start))
            if !words.isEmpty && (hint.mode != .prefix || words.allSatisfy({$0.hasPrefix(hint.clue)})) {
                elapsed.append(ms)
            }
            if words.contains(expected) { hits += 1 }
            print("pi", i+1, hint.clue, ms, words.contains(expected) ? "hit" : "miss", words.joined(separator: " "))
            fflush(stdout)
            run(i+1)
        }
    }
    static func main() {
        signal(SIGPIPE, SIG_IGN)
        run(0)
        RunLoop.main.run()
    }
}
