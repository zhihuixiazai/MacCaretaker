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
    public func status() async throws -> Data {
        let url = try executable(for: "status")
        return try await Task.detached { try ProcessRunner.run(executable: url, arguments: ["--json"]) }.value
    }
}

// File-backed output avoids pipe deadlocks. Streaming and cancellation are added
// before enabling long-running scans; this runner is only for bounded snapshots.
public enum ProcessRunner {
    public static func run(executable: URL, arguments: [String], timeout: TimeInterval = 15) throws -> Data {
        let fm = FileManager.default
        let directory = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: directory) }
        let out = directory.appendingPathComponent("stdout")
        let err = directory.appendingPathComponent("stderr")
        fm.createFile(atPath: out.path, contents: nil)
        fm.createFile(atPath: err.path, contents: nil)
        let stdout = try FileHandle(forWritingTo: out), stderr = try FileHandle(forWritingTo: err)
        defer { try? stdout.close(); try? stderr.close() }
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": fm.homeDirectoryForCurrentUser.path, "LANG": "en_US.UTF-8"]
        process.standardOutput = stdout
        process.standardError = stderr
        let completed = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in completed.signal() }
        try process.run()
        if completed.wait(timeout: .now() + timeout) == .timedOut {
            process.terminate()
            if completed.wait(timeout: .now() + 2) == .timedOut {
                kill(process.processIdentifier, SIGKILL)
                process.waitUntilExit()
            }
            throw EngineError.failed(-1, "采集超时")
        }
        guard process.terminationStatus == 0 else {
            let message = String(decoding: try Data(contentsOf: err).prefix(4096), as: UTF8.self)
            throw EngineError.failed(process.terminationStatus, message)
        }
        return try Data(contentsOf: out)
    }
}
