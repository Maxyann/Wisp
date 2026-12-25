import Foundation

protocol EngineStatus: AnyObject {
    var failure: Pi.Failure? { get }
    var ready: Bool { get }
}
extension EngineStatus {
    var failure: Pi.Failure? { nil }
    var ready: Bool { false }
}

struct RunOptions {
    var model = Pi.defaultModel
    var pauseMS = 0
    var timeoutMS = 2800
    var history = false

    static func parse(_ arguments: [String]) -> RunOptions? {
        var options = RunOptions(), args = arguments[...], seen = Set<String>()
        while let key = args.popFirst() {
            guard seen.insert(key).inserted else { return nil }
            switch key {
            case "--history": options.history = true
            case "--model":
                guard let name = args.popFirst(), name.utf8.count <= 64,
                      name.range(of: #"\Adeepseek-[a-z0-9][a-z0-9.-]*\z"#, options: .regularExpression) != nil else { return nil }
                options.model = name
            case "--pause-ms":
                guard let raw = args.popFirst(), let ms = Int(raw), (100...2000).contains(ms) else { return nil }
                // Accepted for existing launch scripts. Tab has no typing pause.
            case "--timeout-ms":
                guard let raw = args.popFirst(), let ms = Int(raw), (500...30000).contains(ms) else { return nil }
                options.timeoutMS = ms
            default: return nil
            }
        }
        return options
    }
}

// Only the draft stream can contain prose. No application or editor identifiers
// are stored in either stream.
struct DraftVersion: Codable, Equatable {
    let time: Date
    let text: String
    // Older per-edit records have no trigger. Never infer a submission from them.
    var trigger: String?
}

struct RequestLog: Codable {
    struct Configuration: Codable, Hashable {
        let mode: String
        let provider: String
        let model: String
        let thinking: String
        let task: String
        let history: Bool
        let pauseMS: Int
        let timeoutMS: Int
    }
    enum Outcome: String, Codable {
        case ok, empty, invalid, cancelled, timeout, launchFailed, piError, stale
    }

    let time: Date
    let config: Configuration
    let attempt: Int
    let prewarmed: Bool
    let outcome: Outcome
    let results: Int
    let requestMS: Int
    let totalMS: Int

    static func summary(_ entries: [RequestLog]) -> String {
        guard !entries.isEmpty else { return "No model requests logged." }
        return Dictionary(grouping: entries, by: \.config).map { config, rows in
            let valid = rows.filter { $0.outcome == .ok || $0.outcome == .empty }
            func count(_ state: Outcome) -> Int { rows.filter { $0.outcome == state }.count }
            func latency(_ key: KeyPath<RequestLog, Int>) -> String {
                let values = valid.map { $0[keyPath: key] }.sorted()
                guard !values.isEmpty else { return "—" }
                func p(_ percentile: Int) -> Int { values[(values.count * percentile - 1) / 100] }
                return "\(p(50))/\(p(95))ms"
            }
            let errors = count(.invalid) + count(.launchFailed) + count(.piError)
            return "\(config.provider)/\(config.model) \(config.mode) \(config.task) thinking=\(config.thinking) "
                + "pause=\(config.pauseMS)ms timeout=\(config.timeoutMS)ms history=\(config.history ? "on" : "off")\n"
                + "  attempts=\(rows.count) retries=\(rows.filter { $0.attempt > 1 }.count) "
                + "ok=\(count(.ok)) empty=\(count(.empty)) cancelled=\(count(.cancelled)) "
                + "stale=\(count(.stale)) timeouts=\(count(.timeout)) errors=\(errors)\n"
                + "  p50/p95 request=\(latency(\.requestMS)) total=\(latency(\.totalMS)) "
                + "within2s=\(valid.filter { $0.totalMS <= 2000 }.count)/\(valid.count)"
        }.sorted().joined(separator: "\n")
    }
}

// One request at a time. Cancelling an edit, a retry and a late reply must
// each close at most one attempt. Elapsed times never use the wall clock.
final class Activity {
    private struct Attempt {
        let config: RequestLog.Configuration
        let attempt: Int
        let warm: Bool
        let start: TimeInterval
        let origin: TimeInterval
    }
    let options: RunOptions
    let save: ((DraftVersion) -> Void)?
    private let log: (RequestLog) -> Void
    private let now: () -> TimeInterval
    private var active: Attempt?
    private var editedAt: TimeInterval?
    private var responseAt: TimeInterval?

    init(options: RunOptions, save: ((DraftVersion) -> Void)? = nil, log: @escaping (RequestLog) -> Void,
         clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.options = options
        self.save = options.history ? save : nil
        self.log = log
        self.now = clock
    }

    func edit() { editedAt = now() }
    func received() { responseAt = now() }

    func start(_ task: String, timeout: Double, warm: Bool, retry: Bool = false, classic: Bool = false) {
        let start = now()
        let config = RequestLog.Configuration(mode: classic ? "classic" : "ime", provider: Pi.provider,
            model: options.model, thinking: Pi.thinking, task: task, history: options.history,
            pauseMS: classic ? options.pauseMS : 0, timeoutMS: Int((timeout * 1000).rounded()))
        responseAt = nil
        active = Attempt(config: config, attempt: retry ? 2 : 1, warm: warm,
                         start: start, origin: editedAt ?? start)
    }

    func finish(_ outcome: RequestLog.Outcome, results: Int = 0) {
        guard let a = active else { return }
        active = nil
        let end = now()
        let status = outcome == .cancelled && responseAt != nil ? .stale : outcome
        func ms(_ elapsed: TimeInterval) -> Int { Int((elapsed * 1000).rounded()) }
        log(RequestLog(time: Date(), config: a.config, attempt: a.attempt, prewarmed: a.warm,
                       outcome: status, results: results, requestMS: ms((responseAt ?? end) - a.start),
                       totalMS: ms(end - a.origin)))
    }

    func failed(_ failure: Pi.Failure?) {
        switch failure {
        case .timeout: finish(.timeout)
        case .launchFailed: finish(.launchFailed)
        case .invalid: finish(.invalid)
        default: finish(.piError)
        }
    }
}
