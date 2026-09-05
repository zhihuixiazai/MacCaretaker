import Foundation
import Testing
@testable import MacCaretakerCore

@Test func missingEngineIsNotReady() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let manifest = root.appendingPathComponent("manifest.json")
    try Data(#"{"schemaVersion":1,"protocolVersion":1,"engineVersion":"test","state":"unavailable","tools":{}}"#.utf8).write(to: manifest)
    let client = try EngineClient(manifestURL: manifest, helpersURL: root)
    #expect(throws: EngineError.self) { try client.executable(for: "status") }
}

@Test func rejectsEscapingExecutable() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let manifest = root.appendingPathComponent("manifest.json")
    try Data(#"{"schemaVersion":1,"protocolVersion":1,"engineVersion":"test","state":"ready","tools":{"status":"../../../bin/echo"}}"#.utf8).write(to: manifest)
    let client = try EngineClient(manifestURL: manifest, helpersURL: root)
    #expect(throws: EngineError.self) { try client.executable(for: "status") }
}

@Test func capturesBothStreamsWithoutDeadlock() throws {
    let data = try ProcessRunner.run(executable: URL(fileURLWithPath: "/bin/bash"), arguments: ["-c", "printf result; printf diagnostic >&2"])
    #expect(String(decoding: data, as: UTF8.self) == "result")
}
