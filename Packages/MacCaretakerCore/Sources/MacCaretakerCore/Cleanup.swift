import Foundation
import CryptoKit
import AppKit
import Darwin

public enum CleanupKind: String, CaseIterable, Sendable, Codable {
    case files = "所选文件", installers = "安装包", projects = "项目产物", caches = "应用缓存", application = "应用本体"
}
public struct CleanupCandidate: Identifiable, Sendable {
    public let id: UUID
    public let path: String
    public let kind: CleanupKind
    public let size: Int64
    public let modified: Date
    public let fingerprint: String
    public let bundleID: String?
    public var name: String { URL(fileURLWithPath: path).lastPathComponent }
}
public struct CleanupPlan: Sendable {
    public let id: UUID
    public let created: Date
    public let items: [CleanupCandidate]
    public let warnings: [String]
}
public struct CleanupResult: Sendable, Identifiable {
    public let id: UUID
    public let path: String
    public let success: Bool
    public let message: String
    public var trashPath: String? = nil
}
public enum CleanupError: LocalizedError {
    case refused(String)
    public var errorDescription: String? { switch self { case .refused(let text): text } }
}

/// Local, unprivileged, recoverable operations only. No shell cleanup commands.
public struct CleanupService: Sendable {
    private let home: URL
    private let selfPath: String
    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser, selfPath: String = Bundle.main.bundlePath) {
        self.home = home.resolvingSymlinksInPath().standardizedFileURL
        self.selfPath = URL(fileURLWithPath: selfPath).standardizedFileURL.path
    }
    private func within(_ path: String, _ root: String) -> Bool { path == root || path.hasPrefix(root + "/") }
    private func blocked(_ path: String, protections: [String]) -> Bool {
        protections.contains { let p = URL(fileURLWithPath: $0).resolvingSymlinksInPath().standardizedFileURL.path; return within(path, p) || within(p, path) }
    }
    private func checkLinks(_ url: URL) throws {
        var current = url.standardizedFileURL
        while current.path != "/" {
            let a = try FileManager.default.attributesOfItem(atPath: current.path)
            if a[.type] as? FileAttributeType == .typeSymbolicLink { throw CleanupError.refused("跳过符号链接：\(current.path)") }
            current.deleteLastPathComponent()
        }
    }
    private func validate(_ url: URL, kind: CleanupKind, bundleID: String?, protections: [String], running: Set<String>) throws {
        let path = url.standardizedFileURL.path
        try checkLinks(url)
        guard !blocked(path, protections: protections) else { throw CleanupError.refused("受保护路径") }
        guard path != selfPath, !within(selfPath, path) else { throw CleanupError.refused("不能移除当前 App") }
        let fm = FileManager.default
        switch kind {
        case .application:
            let parent = url.deletingLastPathComponent().path
            guard parent == "/Applications" || parent == home.appendingPathComponent("Applications").path,
                  url.pathExtension == "app", let id = bundleID, !id.hasPrefix("com.apple."),
                  Bundle(url: url)?.bundleIdentifier == id else { throw CleanupError.refused("仅支持 Applications 直属的第三方应用") }
            guard !running.contains(id), NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty else { throw CleanupError.refused("应用仍在运行，请完全退出后重新预览") }
        case .caches:
            guard url.deletingLastPathComponent().path == home.appendingPathComponent("Library/Caches").path,
                  let id = bundleID, url.lastPathComponent == id, !id.hasPrefix("com.apple."), !running.contains(id), NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty else { throw CleanupError.refused("缓存归属不明确、受保护或应用正在运行") }
        case .files:
            let forbidden = ["Library", ".Trash", ".ssh", ".gnupg", ".codex"]
            guard within(path, home.path), !forbidden.contains(where: { within(path, home.appendingPathComponent($0).path) }),
                  !url.lastPathComponent.hasPrefix("."),
                  (try fm.attributesOfItem(atPath: path)[.type] as? FileAttributeType) == .typeRegular else { throw CleanupError.refused("仅支持个人目录中的普通文件；系统、配置和目录不在此入口处理") }
        case .installers:
            guard within(path, home.path), !within(path, home.appendingPathComponent("Library").path), !within(path, home.appendingPathComponent(".Trash").path),
                  ["dmg", "pkg", "mpkg", "iso", "xip"].contains(url.pathExtension.lowercased()) else { throw CleanupError.refused("不是支持的个人目录安装包") }
        case .projects:
            guard within(path, home.path), !within(path, home.appendingPathComponent("Library").path), !within(path, home.appendingPathComponent(".Trash").path) else { throw CleanupError.refused("仅处理个人项目目录") }
            let marker: String
            switch url.lastPathComponent { case "node_modules": marker = "package.json"; case "target": marker = "Cargo.toml"; case ".build": marker = "Package.swift"; default: throw CleanupError.refused("不支持的构建目录") }
            let manifest = url.deletingLastPathComponent().appendingPathComponent(marker)
            guard fm.fileExists(atPath: manifest.path) else { throw CleanupError.refused("未发现项目声明文件") }
            try checkLinks(manifest)
        }
        guard fm.isWritableFile(atPath: url.deletingLastPathComponent().path) else { throw CleanupError.refused("无写入权限；此版本不请求管理员权限") }
    }
    // Fingerprint the entire candidate, not only the directory inode. Symlinks
    // within a tree are hashed as links and never followed.
    private func inspect(_ url: URL, cancellation: CancellationFlag) throws -> (Int64, Date, String) {
        let fm = FileManager.default
        var digest = SHA256(), size: Int64 = 0, newest = Date.distantPast, count = 0
        let deadline = Date().addingTimeInterval(45)
        func add(_ file: URL) throws {
            if cancellation.isCancelled { throw CancellationError() }
            count += 1
            guard count <= 100_000, Date() < deadline else { throw CleanupError.refused("项目过大或检查超时，已跳过") }
            let attrs = try fm.attributesOfItem(atPath: file.path)
            let modified = attrs[.modificationDate] as? Date ?? .distantPast
            newest = max(newest, modified)
            let type = attrs[.type] as? FileAttributeType
            let bytes = (attrs[.size] as? NSNumber)?.int64Value ?? 0
            if type == .typeRegular { size += bytes }
            let inode = (attrs[.systemFileNumber] as? NSNumber)?.stringValue ?? "?"
            let change = attrs[.creationDate] as? Date ?? .distantPast
            var row = "\(String(file.path.dropFirst(url.path.count)))|\(inode)|\(type?.rawValue ?? "?")|\(bytes)|\(modified.timeIntervalSince1970)|\(change.timeIntervalSince1970)"
            if type == .typeSymbolicLink { row += try fm.destinationOfSymbolicLink(atPath: file.path) }
            digest.update(data: Data(row.utf8))
        }
        try add(url)
        if (try fm.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType) == .typeDirectory {
            var readError: Error?
            guard let walker = fm.enumerator(at: url, includingPropertiesForKeys: nil, options: [], errorHandler: { _, error in readError = error; return false }) else { throw CleanupError.refused("无法读取目录") }
            var children: [URL] = []
            for case let child as URL in walker {
                if cancellation.isCancelled { throw CancellationError() }
                guard children.count < 100_000, Date() < deadline else { throw CleanupError.refused("项目过大或检查超时，已跳过") }
                children.append(child)
            }
            if let readError { throw readError }
            for child in children.sorted(by: { $0.path < $1.path }) { try add(child) }
        }
        return (size, newest, digest.finalize().map { String(format: "%02x", $0) }.joined())
    }
    public func plan(root: URL, kind: CleanupKind, protections: [String], running: Set<String>, applications: [ApplicationItem] = [], cancellation: CancellationFlag = CancellationFlag()) throws -> CleanupPlan {
        let fm = FileManager.default
        try checkLinks(root)
        guard fm.isReadableFile(atPath: root.path) else { throw CleanupError.refused("目录不可读") }
        var targets: [(URL, String?)] = []
        var warnings: [String] = []
        if kind == .files {
            targets = [(root, nil)]
        } else if kind == .application {
            targets = [(root, Bundle(url: root)?.bundleIdentifier)]
        } else if kind == .caches {
            let cacheRoot = home.appendingPathComponent("Library/Caches")
            for id in Set(applications.map(\.bundleID)).sorted() where id != "未知" {
                let url = cacheRoot.appendingPathComponent(id)
                if fm.fileExists(atPath: url.path) { targets.append((url, id)) }
            }
        } else {
            guard within(root.path, home.path), !within(root.path, home.appendingPathComponent("Library").path) else { throw CleanupError.refused("请选择个人目录，不支持系统目录或 Library") }
            let start = Date(); var visited = 0
            guard let walker = fm.enumerator(at: root, includingPropertiesForKeys: [.isSymbolicLinkKey], options: [.skipsPackageDescendants], errorHandler: { url, _ in warnings.append("访问受限：\(url.path)"); return true }) else { throw CleanupError.refused("无法扫描目录") }
            for case let url as URL in walker {
                if cancellation.isCancelled { throw CancellationError() }
                visited += 1
                if visited > 100_000 || Date().timeIntervalSince(start) > 60 { warnings.append("扫描达到上限，结果不完整，请缩小范围"); break }
                if blocked(url.path, protections: protections) { walker.skipDescendants(); continue }
                if url.lastPathComponent == ".git" || url.lastPathComponent == ".Trash" { walker.skipDescendants(); continue }
                if (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true { walker.skipDescendants(); continue }
                let candidate = kind == .installers ? ["dmg","pkg","mpkg","iso","xip"].contains(url.pathExtension.lowercased()) : ["node_modules","target",".build"].contains(url.lastPathComponent)
                if candidate { targets.append((url, nil)); walker.skipDescendants() }
                if targets.count >= 300 { warnings.append("最多显示 300 个候选项目，请缩小范围"); break }
            }
        }
        var items: [CleanupCandidate] = []
        let inspectionDeadline = Date().addingTimeInterval(120)
        for (url, id) in targets {
            if Date() > inspectionDeadline { warnings.append("候选检查达到时间上限，请缩小范围"); break }
            if cancellation.isCancelled { throw CancellationError() }
            do {
                try validate(url, kind: kind, bundleID: id, protections: protections, running: running)
                let (size, date, fingerprint) = try inspect(url, cancellation: cancellation)
                items.append(CleanupCandidate(id: UUID(), path: url.path, kind: kind, size: size, modified: date, fingerprint: fingerprint, bundleID: id))
            } catch is CancellationError { throw CancellationError() }
            catch { warnings.append("\(url.lastPathComponent)：\(error.localizedDescription)") }
        }
        if kind == .application, let appID = items.first?.bundleID {
            let cache = home.appendingPathComponent("Library/Caches").appendingPathComponent(appID)
            if fm.fileExists(atPath: cache.path) {
                do {
                    try validate(cache, kind: .caches, bundleID: appID, protections: protections, running: running)
                    let (size, date, fingerprint) = try inspect(cache, cancellation: cancellation)
                    items.append(CleanupCandidate(id: UUID(), path: cache.path, kind: .caches, size: size, modified: date, fingerprint: fingerprint, bundleID: appID))
                } catch is CancellationError { throw CancellationError() }
                catch { warnings.append("关联缓存：\(error.localizedDescription)") }
            }
        }
        return CleanupPlan(id: UUID(), created: Date(), items: items.sorted { $0.size > $1.size }, warnings: Array(warnings.prefix(100)))
    }
    public func execute(plan: CleanupPlan, selected: Set<UUID>, protections: [String], running: Set<String>, cancellation: CancellationFlag = CancellationFlag(), journal: OperationJournal? = nil, onResult: @Sendable (CleanupResult) -> Void = { _ in }, trash: @Sendable (URL) throws -> URL? = { url in
        var destination: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &destination)
        return destination as URL?
    }) throws -> [CleanupResult] {
        guard Date().timeIntervalSince(plan.created) < 600 else { throw CleanupError.refused("计划超过 10 分钟，请重新扫描") }
        guard selected.isSubset(of: Set(plan.items.map(\.id))), !selected.isEmpty else { throw CleanupError.refused("选择无效") }
        var results: [CleanupResult] = []
        func append(_ result: CleanupResult) { results.append(result); onResult(result) }
        for item in plan.items where selected.contains(item.id) {
            if cancellation.isCancelled { append(CleanupResult(id: item.id, path: item.path, success: false, message: "已取消，未处理")); continue }
            var began = false
            do {
                guard Date().timeIntervalSince(plan.created) < 600 else { throw CleanupError.refused("计划已过期，请重新扫描") }
                let url = URL(fileURLWithPath: item.path)
                try validate(url, kind: item.kind, bundleID: item.bundleID, protections: protections, running: running)
                let (_, _, fingerprint) = try inspect(url, cancellation: cancellation)
                guard fingerprint == item.fingerprint else { throw CleanupError.refused("内容已变化，请重新扫描") }
                try validate(url, kind: item.kind, bundleID: item.bundleID, protections: protections, running: running)
                if cancellation.isCancelled { throw CancellationError() }
                try journal?.begin(item); began = true
                let destination = try trash(url)
                var message = "已移至废纸篓，可在操作记录中恢复"
                do { try journal?.finish(id: item.id, state: "moved", trashPath: destination?.path, message: message) }
                catch { message = "已移至废纸篓，但记录保存失败：\(error.localizedDescription)。请在 Finder 中核对" }
                var result = CleanupResult(id: item.id, path: item.path, success: true, message: message)
                result.trashPath = destination?.path
                append(result)
            } catch {
                let message = error is CancellationError ? "已取消，未处理" : error.localizedDescription
                if began { try? journal?.finish(id: item.id, state: "failed", message: message) }
                append(CleanupResult(id: item.id, path: item.path, success: false, message: message))
            }
        }
        return results
    }
    public func restore(_ entry: JournalEntry, journal: OperationJournal, protections: [String], cancellation: CancellationFlag = CancellationFlag()) throws {
        guard entry.state == "moved", let trashPath = entry.trashPath else { throw CleanupError.refused("该记录不能自动恢复，请在 Finder 中核对") }
        let fm = FileManager.default
        let source = URL(fileURLWithPath: trashPath), destination = URL(fileURLWithPath: entry.originalPath)
        guard within(source.path, home.appendingPathComponent(".Trash").path), source.path != home.appendingPathComponent(".Trash").path else { throw CleanupError.refused("只支持从当前用户废纸篓恢复") }
        try checkLinks(source); try checkLinks(destination.deletingLastPathComponent())
        guard !blocked(destination.path, protections: protections) else { throw CleanupError.refused("目标受保护，请先检查保护设置") }
        guard !fm.fileExists(atPath: destination.path), (try? fm.attributesOfItem(atPath: destination.path)) == nil else { throw CleanupError.refused("原位置已有同名项目，不会覆盖") }
        let parent = destination.deletingLastPathComponent().path
        guard (within(destination.path, home.path) && !within(destination.path, home.appendingPathComponent(".Trash").path)) || (entry.kind == .application && parent == "/Applications") else { throw CleanupError.refused("恢复位置不在允许范围") }
        if let id = entry.bundleID, !NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty { throw CleanupError.refused("关联应用正在运行，请退出后再恢复") }
        let (_, _, fingerprint) = try inspect(source, cancellation: cancellation)
        guard fingerprint == entry.fingerprint else { throw CleanupError.refused("废纸篓中的项目已变化，请在 Finder 中手动核对") }
        if cancellation.isCancelled { throw CancellationError() }
        try journal.finish(id: entry.id, state: "restoring", message: "开始恢复，异常退出后请核对原路径")
        do { try fm.moveItem(at: source, to: destination) }
        catch { try? journal.finish(id: entry.id, state: "moved", message: "恢复失败：\(error.localizedDescription)"); throw error }
        try journal.finish(id: entry.id, state: "restored", message: "已恢复到原路径")
    }
}
