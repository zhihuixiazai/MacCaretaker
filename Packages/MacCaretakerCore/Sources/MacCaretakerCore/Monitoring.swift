import Foundation

/// Chunk-safe NDJSON framing, shared by the collector and deterministic tests.
public struct LineDecoder: Sendable {
    private var buffer = Data()
    public init() {}
    public mutating func append(_ data: Data) throws -> [Data] {
        buffer.append(data)
        var lines: [Data] = []
        while let end = buffer.firstIndex(of: 10) {
            guard end - buffer.startIndex <= 2 * 1024 * 1024 else { throw EngineError.failed(-1, "状态数据行超过限制") }
            let line = Data(buffer[..<end]); buffer.removeSubrange(...end)
            if !line.isEmpty { lines.append(line) }
        }
        guard buffer.count <= 2 * 1024 * 1024 else { throw EngineError.failed(-1, "状态数据行超过限制") }
        return lines
    }
    public mutating func finish() throws {
        guard buffer.allSatisfy({ $0 == 10 || $0 == 13 || $0 == 32 }) else { throw EngineError.failed(-1, "状态数据不完整") }
        buffer.removeAll()
    }
}
private final class StreamState: @unchecked Sendable {
    private let lock = NSLock()
    private var failure: Error?
    private var stderr = Data()
    private var lastLine = Date()
    func fail(_ error: Error) { lock.lock(); defer { lock.unlock() }; failure = error }
    func addError(_ data: Data) { lock.lock(); defer { lock.unlock() }; stderr.append(data); stderr = Data(stderr.suffix(4096)) }
    func received() { lock.lock(); defer { lock.unlock() }; lastLine = Date() }
    func read() -> (Error?, String, Date) { lock.lock(); defer { lock.unlock() }; return (failure, String(decoding: stderr, as: UTF8.self), lastLine) }
}
public enum MonitorRunner {
    public static func run(executable: URL, arguments: [String], cancellation: CancellationFlag, onLine: @escaping @Sendable (Data) -> Void) throws {
        if cancellation.isCancelled { throw CancellationError() }
        let process = Process(), output = Pipe(), errors = Pipe()
        process.executableURL = executable; process.arguments = arguments
        process.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": FileManager.default.homeDirectoryForCurrentUser.path, "LANG": "en_US.UTF-8"]
        process.standardOutput = output; process.standardError = errors
        let ended = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in ended.signal() }
        try process.run()
        try? output.fileHandleForWriting.close(); try? errors.fileHandleForWriting.close()
        let state = StreamState(), readers = DispatchGroup()
        readers.enter()
        DispatchQueue.global(qos: .utility).async {
            defer { try? output.fileHandleForReading.close(); readers.leave() }
            var decoder = LineDecoder()
            do {
                while true {
                    let data = output.fileHandleForReading.availableData
                    if data.isEmpty { break }
                    for line in try decoder.append(data) { state.received(); onLine(line) }
                }
                try decoder.finish()
            } catch { state.fail(error) }
        }
        readers.enter()
        DispatchQueue.global(qos: .utility).async {
            defer { try? errors.fileHandleForReading.close(); readers.leave() }
            while true {
                let data = errors.fileHandleForReading.availableData
                if data.isEmpty { break }; state.addError(data)
            }
        }
        var stopped = false
        while ended.wait(timeout: .now() + 0.1) == .timedOut {
            let (failure, _, received) = state.read()
            if cancellation.isCancelled || failure != nil || Date().timeIntervalSince(received) > 90 {
                stopped = true
                process.terminate()
                if ended.wait(timeout: .now() + 2) == .timedOut { kill(process.processIdentifier, SIGKILL); process.waitUntilExit() }
                break
            }
        }
        _ = readers.wait(timeout: .now() + 3)
        if cancellation.isCancelled { throw CancellationError() }
        let (failure, message, _) = state.read()
        if let failure { throw failure }
        guard !stopped else { throw EngineError.failed(-1, "持续采集超时") }
        guard process.terminationStatus == 0 else { throw EngineError.failed(process.terminationStatus, message) }
    }
}
extension EngineClient {
    public func watch(interval: Int) throws -> AsyncThrowingStream<Snapshot, Error> {
        let executable = try executable(for: "status")
        return AsyncThrowingStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let cancellation = CancellationFlag()
            continuation.onTermination = { _ in cancellation.cancel() }
            Task.detached(priority: .utility) {
                do {
                    try MonitorRunner.run(executable: executable, arguments: ["--watch", "--interval", "\(max(2, min(30, interval)))s"], cancellation: cancellation) { line in
                        do { continuation.yield(try JSONDecoder().decode(Snapshot.self, from: line)) }
                        catch { continuation.finish(throwing: error); cancellation.cancel() }
                    }
                    continuation.finish()
                } catch { continuation.finish(throwing: error) }
            }
        }
    }
}
