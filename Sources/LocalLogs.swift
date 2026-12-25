import Foundation
import Darwin

/// Private JSON Lines outside the checkout. Keep one previous segment per
/// stream. The reader, writer and clear command share the same advisory lock.
final class LocalLogs {
    enum Stream: String { case history, runtime }
    static let directory = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Wisp", isDirectory: true)
    private let folder: URL
    private let limit: Int
    private let queue = DispatchQueue(label: "Wisp.logs", qos: .utility)
    private let lock: Int32
    private let onError: () -> Void
    private var failed = Set<Stream>()

    init(folder: URL = LocalLogs.directory, limit: Int = 8 * 1024 * 1024,
         onError: @escaping () -> Void = {}) throws {
        self.folder = folder
        self.limit = limit
        self.onError = onError
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        var info = stat()
        guard lstat(folder.path, &info) == 0, (info.st_mode & S_IFMT) == S_IFDIR,
              info.st_uid == getuid(), info.st_mode & 0o077 == 0 else { throw CocoaError(.fileWriteNoPermission) }
        lock = try Self.openFile(folder.appendingPathComponent(".lock"), O_CREAT | O_RDWR)
    }
    deinit { close(lock) }

    private static func openFile(_ url: URL, _ flags: Int32) throws -> Int32 {
        let fd = open(url.path, flags | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK, 0o600)
        if fd < 0 && errno == ENOENT && flags == O_RDONLY { return -1 }
        var s = stat()
        guard fd >= 0, fstat(fd, &s) == 0, s.st_mode & S_IFMT == S_IFREG, s.st_nlink == 1,
              s.st_uid == getuid(), s.st_mode & 0o077 == 0 else {
            if fd >= 0 { close(fd) }
            throw CocoaError(.fileWriteNoPermission)
        }
        return fd
    }

    private func locked<T>(_ stream: Stream, _ body: (URL, URL) throws -> T) throws -> T {
        guard flock(lock, LOCK_EX) == 0 else { throw CocoaError(.fileLocking) }
        defer { flock(lock, LOCK_UN) }
        return try body(folder.appendingPathComponent(stream.rawValue + ".jsonl"),
                        folder.appendingPathComponent(stream.rawValue + ".1.jsonl"))
    }

    func save(_ draft: DraftVersion) { append(draft, to: .history) }
    func log(_ request: RequestLog) { append(request, to: .runtime) }

    private func append<T: Encodable>(_ entry: T, to stream: Stream) {
        queue.async { [self] in
            guard !failed.contains(stream) else { return }
            do {
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
                encoder.dateEncodingStrategy = .millisecondsSince1970
                var data = try encoder.encode(entry)
                data.append(10)
                try locked(stream) { file, previous in
                    var fd = try Self.openFile(file, O_WRONLY | O_CREAT | O_APPEND)
                    defer { if fd >= 0 { close(fd) } }
                    if lseek(fd, 0, SEEK_END) + Int64(data.count) > limit {
                        guard rename(file.path, previous.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
                        close(fd)
                        fd = -1
                        fd = try Self.openFile(file, O_WRONLY | O_CREAT | O_EXCL)
                    }
                    try FileHandle(fileDescriptor: fd, closeOnDealloc: false).write(contentsOf: data)
                }
            } catch {
                failed.insert(stream)
                onError()
            }
        }
    }

    func flush() { queue.sync {} }

    func rows<T: Decodable>(_ type: T.Type, in stream: Stream, all: Bool = true) throws -> [T] {
        try queue.sync {
            let data = try locked(stream) { file, previous in
                try [previous, file].reduce(into: Data()) { result, url in
                    let fd = try Self.openFile(url, O_RDONLY)
                    guard fd >= 0 else { return }
                    defer { close(fd) }
                    let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
                    if let segment = try handle.readToEnd() { result.append(segment) }
                }
            }
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .millisecondsSince1970
            let lines = data.split(separator: 10)
            return try lines.suffix(all ? lines.count : 20).map { try decoder.decode(T.self, from: Data($0)) }
        }
    }

    func clear(_ stream: Stream) throws {
        try queue.sync {
            try locked(stream) { file, previous in
                for url in [previous, file] {
                    if unlink(url.path) != 0 && errno != ENOENT { throw CocoaError(.fileWriteUnknown) }
                }
            }
        }
    }

    func report(_ args: [String]) throws -> String {
        if args == ["stats"] { return RequestLog.summary(try rows(RequestLog.self, in: .runtime)) }
        let stream: Stream = args.first == "history" ? .history : .runtime
        if args.last == "--clear" {
            try clear(stream)
            return stream == .history ? "Saved drafts erased." : "Runtime logs erased."
        }
        let all = args.last == "--all"
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var time = encoder.singleValueContainer()
            try time.encode(date.ISO8601Format(.iso8601(timeZone: .gmt, includingFractionalSeconds: true)))
        }
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        func show<T: Encodable>(_ records: [T]) throws -> String {
            guard !records.isEmpty else { return "No \(stream.rawValue) entries." }
            return try records.map { String(decoding: try encoder.encode($0), as: UTF8.self) }.joined(separator: "\n")
        }
        switch stream {
        case .history:
            let legacy = args.last == "--legacy"
            let records = try rows(DraftVersion.self, in: stream, all: all || legacy)
            return try show(records.filter { legacy ? $0.trigger == nil : $0.trigger == "enter" })
        case .runtime: return try show(rows(RequestLog.self, in: stream, all: all))
        }
    }
}
