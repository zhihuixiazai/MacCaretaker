import Foundation
import MacCaretakerCore

final class Lines: @unchecked Sendable {
    private let lock = NSLock(); private var values: [Data] = []
    func add(_ data: Data) { lock.lock(); values.append(data); lock.unlock() }
    var count: Int { lock.lock(); defer { lock.unlock() }; return values.count }
}
@main struct LifecycleSmoke {
    static func main() throws {
        var parser = LineDecoder()
        let partial = try parser.append(Data("{\"a\":".utf8)); precondition(partial.isEmpty)
        let split = try parser.append(Data("1}\n{\"b\":2}\n".utf8))
        precondition(split.count == 2); try parser.finish()
        do { _ = try parser.append(Data(repeating: 97, count: 2 * 1024 * 1024 + 1)); fatalError("Accepted oversized line") } catch is EngineError { }
        let frames = Lines()
        try MonitorRunner.run(executable: URL(fileURLWithPath: "/bin/bash"), arguments: ["-c", "printf 'one\\n'; printf 'warning' >&2; printf 'two\\n'"], cancellation: CancellationFlag()) { frames.add($0) }
        precondition(frames.count == 2)
        let streaming = CancellationFlag(), started = Date()
        do {
            try MonitorRunner.run(executable: URL(fileURLWithPath: "/bin/bash"), arguments: ["-c", "printf 'live\\n'; exec /bin/sleep 5"], cancellation: streaming) { _ in streaming.cancel() }
        } catch is CancellationError { }
        precondition(streaming.isCancelled && Date().timeIntervalSince(started) < 4, "Live data was buffered until process exit")
        let cancellation = CancellationFlag()
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.2) { cancellation.cancel() }
        do { try MonitorRunner.run(executable: URL(fileURLWithPath: "/bin/sleep"), arguments: ["10"], cancellation: cancellation) { _ in }; fatalError("Monitor ignored cancellation") } catch is CancellationError { }
        let fm = FileManager.default
        let root = URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent("build/journal-test-" + UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let downloads = root.appendingPathComponent("Downloads"), trash = root.appendingPathComponent(".Trash")
        try fm.createDirectory(at: downloads, withIntermediateDirectories: true); try fm.createDirectory(at: trash, withIntermediateDirectories: true)
        let file = downloads.appendingPathComponent("sample.dmg")
        try Data("test".utf8).write(to: file)
        let service = CleanupService(home: root, selfPath: "/unrelated.app")
        let journal = OperationJournal(directory: root.appendingPathComponent("journal"))
        let plan = try service.plan(root: downloads, kind: .installers, protections: [], running: [])
        let results = try service.execute(plan: plan, selected: Set(plan.items.map(\.id)), protections: [], running: [], journal: journal, trash: { source in
            let destination = trash.appendingPathComponent(source.lastPathComponent)
            try FileManager.default.moveItem(at: source, to: destination); return destination
        })
        precondition(results.first?.success == true)
        let entry = try journal.load()[0]
        precondition(entry.state == "moved" && entry.trashPath != nil)
        try Data("must preserve".utf8).write(to: file)
        do { try service.restore(entry, journal: journal, protections: []); fatalError("Restore overwrote destination") } catch is CleanupError { }
        try fm.removeItem(at: file) // Self-created collision fixture only.
        try service.restore(entry, journal: journal, protections: [])
        precondition(fm.fileExists(atPath: file.path))
        let restored = try journal.load(); precondition(restored[0].state == "restored")
        let next = try service.plan(root: downloads, kind: .installers, protections: [], running: [])
        try journal.begin(next.items[0])
        let pending = try journal.load(); precondition(pending.contains { $0.state == "pending" })
        let badPath = root.appendingPathComponent("not-a-directory")
        try Data().write(to: badPath)
        let badJournal = OperationJournal(directory: badPath)
        let blocked = try service.execute(plan: next, selected: Set(next.items.map(\.id)), protections: [], running: [], journal: badJournal, trash: { _ in fatalError("Moved without write-ahead journal") })
        precondition(blocked.first?.success == false)
        precondition(MaintenanceTask.allCases.allSatisfy { !$0.arguments.contains("sudo") && $0.executable.path.hasPrefix("/usr/") })
        print("PASS: NDJSON chunks and limits, live pipe framing, monitor cancellation, journal write-ahead, restore, no overwrite, interrupted records, journal failure blocks move, maintenance allowlist")
    }
}
