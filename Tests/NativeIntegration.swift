import Foundation
import MacCaretakerCore
final class SampleCount: @unchecked Sendable {
    private let lock = NSLock(); private var count = 0
    func add() -> Int { lock.lock(); defer { lock.unlock() }; count += 1; return count }
}
@main struct NativeIntegration {
    static func main() throws {
        let fm = FileManager.default
        let base = URL(fileURLWithPath: fm.currentDirectoryPath)
        let cancellation = CancellationFlag(), count = SampleCount()
        do {
            try MonitorRunner.run(executable: base.appendingPathComponent("Engine/Artifacts/status-go"), arguments: ["--watch", "--interval", "2s"], cancellation: cancellation) { data in
                if (try? JSONDecoder().decode(Snapshot.self, from: data)) != nil && count.add() >= 2 { cancellation.cancel() }
            }
        } catch is CancellationError { }
        precondition(count.add() >= 3)
        let root = base.appendingPathComponent("build/native-trash-" + UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let file = root.appendingPathComponent("MacCaretaker-disposable-integration.dmg")
        try Data("Disposable integration test; not a disk image".utf8).write(to: file)
        let service = CleanupService()
        let journal = OperationJournal(directory: root.appendingPathComponent("operations"))
        let plan = try service.plan(root: root, kind: .installers, protections: [], running: [])
        let results = try service.execute(plan: plan, selected: Set(plan.items.map(\.id)), protections: [], running: [], journal: journal)
        guard results.count == 1, results[0].success else { throw CleanupError.refused(results.first?.message ?? "No candidate") }
        let entry = try journal.load()[0]
        try service.restore(entry, journal: journal, protections: [])
        precondition(fm.fileExists(atPath: file.path))
        print("PASS: real warm collector delivered two snapshots and stopped; native macOS Trash move and restore succeeded on disposable fixture")
    }
}
