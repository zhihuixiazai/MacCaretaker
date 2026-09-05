import Foundation

public struct EngineManifest: Codable, Sendable {
    public let schemaVersion: Int
    public let protocolVersion: Int
    public let engineVersion: String
    public let state: String
    public let tools: [String: String]
}

public enum EngineError: Error, LocalizedError {
    case invalidManifest, unavailable, unsafePath, failed(Int32, String)
    public var errorDescription: String? {
        switch self {
        case .invalidManifest: "内置引擎清单不兼容或损坏。"
        case .unavailable: "引擎尚未打包；当前版本仅提供应用骨架。"
        case .unsafePath: "引擎路径不在应用 Helpers 目录中。"
        case .failed(let code, let message): "引擎执行失败（\(code)）：\(message)"
        }
    }
}

public struct EngineClient: Sendable {
    public let manifest: EngineManifest
    private let helpers: URL
    public init(manifestURL: URL, helpersURL: URL) throws {
        manifest = try JSONDecoder().decode(EngineManifest.self, from: Data(contentsOf: manifestURL))
        guard manifest.schemaVersion == 1, manifest.protocolVersion == 1 else { throw EngineError.invalidManifest }
        helpers = helpersURL
    }
    public func executable(for tool: String) throws -> URL {
        guard manifest.state == "ready", let relative = manifest.tools[tool] else { throw EngineError.unavailable }
        let root = helpers.resolvingSymlinksInPath().standardizedFileURL
        let url = root.appendingPathComponent(relative).resolvingSymlinksInPath().standardizedFileURL
        guard url.path.hasPrefix(root.path + "/") else { throw EngineError.unsafePath }
        guard FileManager.default.isExecutableFile(atPath: url.path) else { throw EngineError.unavailable }
        return url
    }
    public func query(_ tool: String, arguments: [String], timeout: TimeInterval = 30) async throws -> Data {
        let url = try executable(for: tool)
        let cancellation = CancellationFlag()
        return try await withTaskCancellationHandler {
            try await Task.detached {
                try ProcessRunner.run(executable: url, arguments: arguments, timeout: timeout, cancellation: cancellation)
            }.value
        } onCancel: { cancellation.cancel() }
    }
    public func status() async throws -> Data { try await query("status", arguments: ["--json"]) }
}

public final class CancellationFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    public init() {}
    public func cancel() { lock.lock(); value = true; lock.unlock() }
    public var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return value }
}

// Direct bundled executables only. Files bound output without pipe deadlocks.
public enum ProcessRunner {
    public static func run(executable: URL, arguments: [String], timeout: TimeInterval = 30, cancellation: CancellationFlag = CancellationFlag()) throws -> Data {
        let fm = FileManager.default
        let directory = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: directory) }
        let out = directory.appendingPathComponent("stdout"), err = directory.appendingPathComponent("stderr")
        fm.createFile(atPath: out.path, contents: nil); fm.createFile(atPath: err.path, contents: nil)
        let stdout = try FileHandle(forWritingTo: out), stderr = try FileHandle(forWritingTo: err)
        defer { try? stdout.close(); try? stderr.close() }
        if cancellation.isCancelled { throw CancellationError() }
        let process = Process()
        process.executableURL = executable; process.arguments = arguments
        process.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": fm.homeDirectoryForCurrentUser.path, "LANG": "en_US.UTF-8"]
        process.standardOutput = stdout; process.standardError = stderr
        let completed = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in completed.signal() }
        try process.run()
        let deadline = Date().addingTimeInterval(timeout)
        var failure: Error?
        while completed.wait(timeout: .now() + 0.05) == .timedOut {
            if cancellation.isCancelled { failure = CancellationError() }
            else if Date() > deadline { failure = EngineError.failed(-1, "操作超时，请选择更小范围后重试") }
            else {
                for file in [out, err] {
                    let size = (try? fm.attributesOfItem(atPath: file.path)[.size] as? NSNumber)?.intValue ?? 0
                    if size > 32 * 1024 * 1024 { failure = EngineError.failed(-1, "结果超过限制，请缩小范围") }
                }
            }
            if failure != nil {
                process.terminate()
                if completed.wait(timeout: .now() + 2) == .timedOut { kill(process.processIdentifier, SIGKILL); process.waitUntilExit() }
                break
            }
        }
        if let failure { throw failure }
        if cancellation.isCancelled { throw CancellationError() }
        guard process.terminationStatus == 0 else {
            throw EngineError.failed(process.terminationStatus, String(decoding: try Data(contentsOf: err).prefix(4096), as: UTF8.self))
        }
        let data = try Data(contentsOf: out)
        guard data.count <= 32 * 1024 * 1024 else { throw EngineError.failed(-1, "结果超过限制") }
        return data
    }
}

public struct Snapshot: Decodable, Sendable {
    public struct CPU: Decodable, Sendable { public let usage: Double? }
    public struct Memory: Decodable, Sendable { public let used: Int64?; public let total: Int64?; public let used_percent: Double?; public let pressure: String? }
    public struct Disk: Decodable, Sendable { public let mount: String; public let total: Int64?; public let used: Int64? }
    public struct Network: Decodable, Sendable { public let name: String; public let rx_rate_mbs: Double?; public let tx_rate_mbs: Double? }
    public struct Proc: Decodable, Sendable, Identifiable { public var id: Int { pid }; public let pid: Int; public let name: String; public let cpu: Double? }
    public let collected_at: String
    public let host: String
    public let uptime: String?
    public let cpu: CPU?
    public let memory: Memory?
    public let disks: [Disk]?
    public let network: [Network]?
    public let top_processes: [Proc]?
    public let process_stale: Bool?
}
public struct DiskReport: Decodable, Sendable {
    public struct Entry: Decodable, Sendable, Identifiable {
        public var id: String { path }
        public let name: String; public let path: String; public let size: Int64?; public let is_dir: Bool
    }
    public let path: String; public let entries: [Entry]?; public let total_size: Int64?
}
public struct ApplicationItem: Sendable, Identifiable {
    public var id: String { path }
    public let name: String; public let path: String; public let version: String; public let bundleID: String
}
public enum ApplicationCatalog {
    public static func load() -> [ApplicationItem] {
        let fm = FileManager.default
        let roots = [URL(fileURLWithPath: "/Applications"), fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications"), URL(fileURLWithPath: "/System/Applications")]
        var result: [ApplicationItem] = []
        for root in roots {
            guard let walker = fm.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
            for case let url as URL in walker {
                guard url.pathExtension == "app" else { continue }
                let bundle = Bundle(url: url)
                result.append(ApplicationItem(name: bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? url.deletingPathExtension().lastPathComponent, path: url.path, version: bundle?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "未知", bundleID: bundle?.bundleIdentifier ?? "未知"))
            }
        }
        return result.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}
public struct Activity: Codable, Sendable, Identifiable {
    public let id: UUID; public let date: Date; public let title: String; public let detail: String
    public init(title: String, detail: String) { id = UUID(); date = Date(); self.title = title; self.detail = detail }
}
public enum ActivityStore {
    private static var file: URL { FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/com.terrence.maccaretaker/history.json") }
    public static func load() throws -> [Activity] {
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }
        return try JSONDecoder().decode([Activity].self, from: Data(contentsOf: file))
    }
    public static func save(_ items: [Activity]) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(Array(items.prefix(200))).write(to: file, options: .atomic)
    }
}
