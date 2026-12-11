import SwiftUI
import AppKit
import MacCaretakerCore

struct HistoryExport: Encodable { let activities: [Activity]; let operations: [JournalEntry] }

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var model: AppModel?
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model, model.activeTask else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "当前任务尚未完成"
        alert.informativeText = "可停止后续项目，待结果记录完成后退出。已经移至废纸篓的项目不会自动回滚。"
        alert.addButton(withTitle: "继续等待")
        alert.addButton(withTitle: "停止任务")
        if alert.runModal() == .alertSecondButtonReturn { model.cancelTasks() }
        return .terminateCancel
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { !(model?.menuBarEnabled ?? false) }
}
extension AppModel {
    func cancelTasks() { scanTask?.cancel(); cleanupCancel?.cancel(); maintenanceCancel?.cancel() }
    func rememberDirectory(_ url: URL) {
        let path = url.standardizedFileURL.path
        scanDirectories.removeAll { $0 == path }; scanDirectories.insert(path, at: 0)
        scanDirectories = Array(scanDirectories.prefix(12))
        UserDefaults.standard.set(scanDirectories, forKey: "scanDirectories")
    }
    func reloadJournal() {
        do { journalEntries = try journal.load() }
        catch { historyError = "清理记录读取失败：\(error.localizedDescription)。请先在 Finder 核对，不要重复执行。" }
    }
    func restoreEntry(_ entry: JournalEntry) {
        guard !activeTask else { return }
        let alert = NSAlert(); alert.messageText = "恢复 \(URL(fileURLWithPath: entry.originalPath).lastPathComponent)？"
        alert.informativeText = "恢复到：\(entry.originalPath)\n原位置存在同名项目时不会覆盖。"
        alert.addButton(withTitle: "恢复"); alert.addButton(withTitle: "取消")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        restoreBusy = true
        let journal = journal, protections = protections
        Task {
            defer { restoreBusy = false; reloadJournal() }
            do {
                try await Task.detached { try CleanupService().restore(entry, journal: journal, protections: protections) }.value
                record("已恢复", entry.originalPath)
            } catch { historyError = "恢复失败：\(error.localizedDescription)"; record("恢复未完成", "\(entry.originalPath)\n\(error.localizedDescription)") }
        }
    }
    func receive(_ value: Snapshot) {
        snapshot = value; statusError = nil; lastStatusAt = Date()
        if let usage = value.cpu?.usage { trend.append(usage); trend = Array(trend.suffix(60)) }
    }
    func monitor() async {
        // A menu-bar collector and a visible-window collector never overlap.
        while monitorActive && !Task.isCancelled { try? await Task.sleep(for: .milliseconds(100)) }
        guard !Task.isCancelled, let client else { return }
        monitorActive = true
        defer { monitorActive = false; statusBusy = false }
        var retries = 0
        while !Task.isCancelled {
            do {
                statusBusy = snapshot == nil
                for try await sample in try client.watch(interval: monitorInterval) {
                    try Task.checkCancellation(); receive(sample); statusBusy = false; retries = 0
                }
                if Task.isCancelled { return }
                throw EngineError.failed(-1, "采集器已退出")
            } catch is CancellationError { return }
            catch {
                if Task.isCancelled { return }
                statusBusy = false; statusError = "采集暂不可用：\(error.localizedDescription)；保留上次数据"
                retries += 1
                if retries >= 3 { return }
                do { try await Task.sleep(for: .seconds(retries * 3)) } catch { return }
            }
        }
    }
    func runMaintenance(_ task: MaintenanceTask) {
        guard !activeTask else { return }
        let alert = NSAlert(); alert.messageText = task.title; alert.informativeText = task.detail
        alert.addButton(withTitle: task.changesState ? "执行维护" : "开始检查"); alert.addButton(withTitle: "取消")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        maintenanceBusy = true; maintenanceOutput = "正在执行：\(task.title)"
        let flag = CancellationFlag(); maintenanceCancel = flag
        Task {
            defer { maintenanceBusy = false; maintenanceCancel = nil }
            do {
                maintenanceOutput = try await Task.detached { try task.run(cancellation: flag) }.value
                record(task.title, maintenanceOutput)
            } catch is CancellationError { maintenanceOutput = "任务已停止；已经完成的维护不会自动撤销"; record(task.title, maintenanceOutput) }
            catch { maintenanceOutput = "执行失败：\(error.localizedDescription)"; record(task.title, maintenanceOutput) }
        }
    }
    func openGuide() {
        if let path = Bundle.main.resourceURL?.appendingPathComponent("USER_GUIDE.html") { NSWorkspace.shared.open(path) }
    }
    func exportDiagnostics() {
        let panel = NSSavePanel(); panel.nameFieldStringValue = "MacCaretaker-diagnostics.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
#if arch(x86_64)
        let archLabel = "x86_64"
#else
        let archLabel = "arm64"
#endif
        let values: [String: String] = ["appVersion": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown", "os": ProcessInfo.processInfo.operatingSystemVersionString, "engine": engineMessage, "statusError": statusError ?? "", "architecture": archLabel, "lastSample": snapshot?.collected_at ?? "未采样", "scope": "不含完整扫描结果、操作记录或主机名"]
        do { try JSONSerialization.data(withJSONObject: values, options: [.prettyPrinted, .sortedKeys]).write(to: url, options: .atomic) }
        catch { historyError = "诊断导出失败：\(error.localizedDescription)" }
    }
}
struct PreferencesView: View {
    @Bindable var model: AppModel
    var body: some View {
        Form {
            Section("显示与监控") {
                Picker("外观", selection: $model.appearance) { ForEach(["跟随系统","浅色","深色"], id: \.self) { Text($0) } }
                Toggle("在菜单栏显示状态", isOn: $model.menuBarEnabled)
                Picker("采样间隔", selection: $model.monitorInterval) { ForEach([2,5,10,30], id: \.self) { Text("\($0) 秒").tag($0) } }
                Text("菜单栏开启时，即使主窗口关闭也会继续采集；关闭菜单栏后仅在状态页面前台采集。") .font(.caption).foregroundStyle(.secondary)
            }
            Section("扫描与保护") {
                ForEach(model.scanDirectories, id: \.self) { path in
                    HStack { Text(path).font(.caption).textSelection(.enabled); Spacer(); Button("移除快捷入口") { model.scanDirectories.removeAll { $0 == path }; UserDefaults.standard.set(model.scanDirectories, forKey: "scanDirectories") }.disabled(model.activeTask) }
                }
                Button("添加扫描目录…") { chooseFolder { model.rememberDirectory($0) } }.disabled(model.activeTask)
                ForEach(model.protections, id: \.self) { path in
                    HStack { Label(path, systemImage: "lock").font(.caption); Spacer(); Button("取消保护") { model.protections.removeAll { $0 == path }; model.saveProtections() }.disabled(model.activeTask) }
                }
                Button("添加保护目录…") { chooseFolder { url in let path = url.resolvingSymlinksInPath().path; if !model.protections.contains(path) { model.protections.append(path); model.saveProtections() } } }.disabled(model.activeTask)
            }
            Section("权限与帮助") {
                Text("访问受限的目录会跳过或提示失败。仅在需要时到系统设置授予文件访问权限；管理员权限与完全磁盘访问是不同机制。") .font(.callout)
                Button("打开隐私与安全设置") { if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security") { NSWorkspace.shared.open(url) } }
                Button("使用指南", action: model.openGuide)
                Button("导出诊断信息…", action: model.exportDiagnostics)
            }
            Section("关于 Mac 管家") {
                LabeledContent("版本", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "未知")
                Text(model.engineMessage).textSelection(.enabled)
#if arch(x86_64)
                Text("本地版 · Intel x86_64 · 无云端服务\n由内置 Mole 引擎和原生清理服务提供功能。应用不自动下载更新，替换整个 App 即可升级，个人设置与记录保留。") .font(.caption).foregroundStyle(.secondary)
#else
                Text("本地版 · Apple Silicon · 无云端服务\n由内置 Mole 引擎和原生清理服务提供功能。应用不自动下载更新，替换整个 App 即可升级，个人设置与记录保留。") .font(.caption).foregroundStyle(.secondary)
#endif
                Button("查看开源许可") { if let url = Bundle.main.resourceURL?.appendingPathComponent("ThirdPartyNotices") { NSWorkspace.shared.open(url) } }
            }
        }.formStyle(.grouped).frame(minWidth: 560, minHeight: 560)
    }
    private func chooseFolder(_ action: (URL) -> Void) {
        let panel = NSOpenPanel(); panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url { action(url) }
    }
}
struct MenuStatusView: View {
    @Bindable var model: AppModel
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Mac 管家").font(.headline)
            Text("CPU  \(model.snapshot?.cpu?.usage.map { String(format: "%.1f%%", $0) } ?? "不可用")")
            Text("内存  \(model.snapshot?.memory?.used_percent.map { String(format: "%.1f%%", $0) } ?? "不可用")")
            if let date = model.lastStatusAt { Text(date, style: .time).font(.caption).foregroundStyle(.secondary) }
            if let error = model.statusError { Text(error).font(.caption).lineLimit(3) }
            Divider()
            Button("打开主窗口") { openWindow(id: "main"); NSApp.activate(ignoringOtherApps: true) }
            Button("退出 Mac 管家") { NSApp.terminate(nil) }
        }.padding(18).frame(width: 260)
    }
}
struct MaintenanceView: View {
    @Bindable var model: AppModel
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("按问题执行单项任务。不会运行全量优化或申请管理员权限。") .foregroundStyle(.secondary)
                ForEach(MaintenanceTask.allCases) { task in
                    GroupBox {
                        HStack {
                            VStack(alignment: .leading, spacing: 6) { Text(task.title).font(.headline); Text(task.detail).font(.callout).foregroundStyle(.secondary) }
                            Spacer()
                            Button(task.changesState ? "预览维护" : "检查") { model.runMaintenance(task) }.disabled(model.activeTask)
                        }.padding(10)
                    }
                }
                if model.maintenanceBusy { HStack { ProgressView(); Button("停止等待") { model.maintenanceCancel?.cancel() } } }
                if !model.maintenanceOutput.isEmpty { GroupBox("执行结果") { Text(model.maintenanceOutput).font(.system(.callout, design: .monospaced)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(8) } }
            }
        }
    }
}
