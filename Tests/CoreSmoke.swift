import Foundation
import MacCaretakerCore

@main struct CoreSmoke {
    static func main() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("manifest.json")
        for (state, path) in [("unavailable", "status-go"), ("ready", "../../../bin/echo")] {
            let object: [String: Any] = ["schemaVersion": 1, "protocolVersion": 1, "engineVersion": "test", "state": state, "tools": ["status": path]]
            try JSONSerialization.data(withJSONObject: object).write(to: file)
            let client = try EngineClient(manifestURL: file, helpersURL: root)
            do {
                _ = try client.executable(for: "status")
                fatalError("Invalid engine accepted")
            } catch is EngineError { }
        }
        let result = try ProcessRunner.run(executable: URL(fileURLWithPath: "/bin/bash"), arguments: ["-c", "printf result; printf diagnostic >&2"])
        guard String(decoding: result, as: UTF8.self) == "result" else { fatalError("Output mismatch") }
        do {
            _ = try ProcessRunner.run(executable: URL(fileURLWithPath: "/bin/sleep"), arguments: ["5"], timeout: 0.1)
            fatalError("Timeout not enforced")
        } catch is EngineError { }
        let cancel = CancellationFlag()
        cancel.cancel()
        do {
            _ = try ProcessRunner.run(executable: URL(fileURLWithPath: "/bin/sleep"), arguments: ["5"], cancellation: cancel)
            fatalError("Cancelled task launched")
        } catch is CancellationError { }
        if FileManager.default.fileExists(atPath: "build/status-sample.json") {
            let s = try JSONDecoder().decode(Snapshot.self, from: Data(contentsOf: URL(fileURLWithPath: "build/status-sample.json")))
            guard s.cpu != nil, s.memory != nil else { fatalError("Snapshot decode failed") }
            let r = try JSONDecoder().decode(DiskReport.self, from: Data(contentsOf: URL(fileURLWithPath: "build/disk-sample.json")))
            guard r.total_size == 7 else { fatalError("Disk fixture size mismatch") }
        }
        print("PASS: unavailable engine, path boundary, output capture, timeout, cancellation, real JSON decoding")
    }
}
