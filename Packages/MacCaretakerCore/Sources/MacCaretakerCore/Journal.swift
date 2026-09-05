import Foundation

public struct JournalEntry: Codable, Sendable, Identifiable {
    public let id: UUID
    public let originalPath: String
    public let kind: CleanupKind
    public let fingerprint: String
    public let bundleID: String?
    public let created: Date
    public var updated: Date
    public var state: String
    public var trashPath: String?
    public var message: String
}
/// One atomic file per operation. A write-ahead entry precedes every move.
public final class OperationJournal: @unchecked Sendable {
    private let lock = NSLock()
    public let directory: URL
    public init(directory: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/com.terrence.maccaretaker/operations")) { self.directory = directory }
    private func write(_ entry: JournalEntry) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(entry).write(to: directory.appendingPathComponent(entry.id.uuidString + ".json"), options: .atomic)
    }
    public func begin(_ item: CleanupCandidate) throws {
        lock.lock(); defer { lock.unlock() }
        let entry = JournalEntry(id: item.id, originalPath: item.path, kind: item.kind, fingerprint: item.fingerprint, bundleID: item.bundleID, created: Date(), updated: Date(), state: "pending", trashPath: nil, message: "操作已开始；如果未收到结果，请核对原路径和废纸篓")
        try write(entry)
    }
    public func finish(id: UUID, state: String, trashPath: String? = nil, message: String) throws {
        lock.lock(); defer { lock.unlock() }
        var entry = try JSONDecoder().decode(JournalEntry.self, from: Data(contentsOf: directory.appendingPathComponent(id.uuidString + ".json")))
        entry.state = state; entry.updated = Date(); entry.message = message
        if let trashPath { entry.trashPath = trashPath }
        try write(entry)
    }
    public func load() throws -> [JournalEntry] {
        lock.lock(); defer { lock.unlock() }
        guard FileManager.default.fileExists(atPath: directory.path) else { return [] }
        let paths = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        // Corruption is surfaced, never silently overwritten as an empty history.
        return try paths.filter { $0.pathExtension == "json" }.map { try JSONDecoder().decode(JournalEntry.self, from: Data(contentsOf: $0)) }.sorted { $0.updated > $1.updated }
    }
}
