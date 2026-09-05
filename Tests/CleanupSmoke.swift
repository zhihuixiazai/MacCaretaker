import Foundation
import MacCaretakerCore

@main struct CleanupSmoke {
    static func main() throws {
        let fm = FileManager.default
        let root = URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent("build/cleanup-test-" + UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let downloads = root.appendingPathComponent("Downloads")
        let trash = root.appendingPathComponent("test-trash")
        try fm.createDirectory(at: downloads, withIntermediateDirectories: true)
        try fm.createDirectory(at: trash, withIntermediateDirectories: true)
        let service = CleanupService(home: root, selfPath: "/unrelated.app")
        func create(_ url: URL, _ data: String = "test") throws {
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(data.utf8).write(to: url)
        }
        let a = downloads.appendingPathComponent("a.dmg"), b = downloads.appendingPathComponent("b.pkg")
        try create(a); try create(b)
        try create(downloads.appendingPathComponent("notes.txt"))
        let plan = try service.plan(root: downloads, kind: .installers, protections: [], running: [])
        precondition(plan.items.count == 2)
        let selected = plan.items.first { $0.path == a.path }!
        let results = try service.execute(plan: plan, selected: [selected.id], protections: [], running: [], trash: { url in
            try FileManager.default.moveItem(at: url, to: trash.appendingPathComponent(url.lastPathComponent))
            return trash.appendingPathComponent(url.lastPathComponent)
        })
        precondition(results.count == 1 && results[0].success)
        precondition(fm.fileExists(atPath: b.path) && !fm.fileExists(atPath: a.path))
        let changedPlan = try service.plan(root: downloads, kind: .installers, protections: [], running: [])
        try create(b, "changed content")
        let changed = try service.execute(plan: changedPlan, selected: Set(changedPlan.items.map(\.id)), protections: [], running: [], trash: { _ in fatalError("Changed file reached mover") })
        precondition(!changed[0].success)
        let protectedPlan = try service.plan(root: downloads, kind: .installers, protections: [], running: [])
        let protectedResult = try service.execute(plan: protectedPlan, selected: Set(protectedPlan.items.map(\.id)), protections: [downloads.path], running: [], trash: { _ in fatalError("Protected file reached mover") })
        precondition(!protectedResult[0].success)
        let fresh = try service.plan(root: downloads, kind: .installers, protections: [], running: [])
        try fm.moveItem(at: b, to: downloads.appendingPathComponent("backup.txt"))
        try fm.createSymbolicLink(at: b, withDestinationURL: downloads.appendingPathComponent("backup.txt"))
        let linked = try service.execute(plan: fresh, selected: Set(fresh.items.map(\.id)), protections: [], running: [], trash: { _ in fatalError("Link reached mover") })
        precondition(!linked[0].success)
        let projects = root.appendingPathComponent("Projects")
        try create(projects.appendingPathComponent("web/package.json"), "{}")
        try create(projects.appendingPathComponent("web/node_modules/module.js"))
        try create(projects.appendingPathComponent("unrelated/target/keep.txt"))
        let projectsPlan = try service.plan(root: projects, kind: .projects, protections: [], running: [])
        precondition(projectsPlan.items.count == 1)
        let cancel = CancellationFlag(); cancel.cancel()
        let cancelled = try service.execute(plan: projectsPlan, selected: Set(projectsPlan.items.map(\.id)), protections: [], running: [], cancellation: cancel, trash: { _ in fatalError("Cancelled item reached mover") })
        precondition(!cancelled[0].success)
        let app = root.appendingPathComponent("Applications/Fixture.app")
        let plist: [String: Any] = ["CFBundleIdentifier": "org.example.maccaretaker.testfixture", "CFBundleName": "Fixture", "CFBundlePackageType": "APPL"]
        try fm.createDirectory(at: app.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(to: app.appendingPathComponent("Contents/Info.plist"))
        let appPlan = try service.plan(root: app, kind: .application, protections: [], running: [])
        precondition(appPlan.items.count == 1)
        let runningResult = try service.execute(plan: appPlan, selected: Set(appPlan.items.map(\.id)), protections: [], running: ["org.example.maccaretaker.testfixture"], trash: { _ in fatalError("Running app reached mover") })
        precondition(!runningResult[0].success)
        let appResult = try service.execute(plan: appPlan, selected: Set(appPlan.items.map(\.id)), protections: [], running: [], trash: { url in
            try FileManager.default.moveItem(at: url, to: trash.appendingPathComponent(url.lastPathComponent))
            return trash.appendingPathComponent(url.lastPathComponent)
        })
        precondition(appResult[0].success)
        print("PASS: exact selection, changed plan, protection, symlink replacement, project markers, cancellation, running app, application move")
    }
}
