import SwiftUI
import AppKit
import MacCaretakerCore

@main struct MacCaretakerApp: App {
    var body: some Scene {
        Window("Mac 管家", id: "main") { MainView().frame(minWidth: 880, minHeight: 600) }.defaultSize(width: 1080, height: 720)
        Settings { Text("Mac 管家 · 0.3.0\n数据仅在本机处理 · 人工测试版").padding(40) }
    }
}
@MainActor @Observable final class AppModel {
    var client: EngineClient?
    var engineMessage = "正在检查引擎"
    var snapshot: Snapshot?
    var statusError: String?
    var statusBusy = false
    var report: DiskReport?
    var scanError: String?
    var scanBusy = false
    var scanPath = ""
    var apps: [ApplicationItem] = []
    var appsBusy = false
    var activities: [Activity] = []
    var historyError: String?
    var scanTask: Task<Void, Never>?
    var cleanupPlan: CleanupPlan?
    var cleanupSelection: Set<UUID> = []
    var cleanupResults: [CleanupResult] = []
    var cleanupBusy = false
    var cleanupError: String?
    var cleanupCancel: CancellationFlag?
    var showReview = false
    var protections = UserDefaults.standard.stringArray(forKey: "protectedPaths") ?? []
    var historyExportMessage: String?
    var selectedCleanupKind: CleanupKind = .installers
    var lastStatusAt: Date?
    var trend: [Double] = []
    func saveProtections() { UserDefaults.standard.set(protections, forKey: "protectedPaths") }
    func prepareCleanup(_ root: URL, kind: CleanupKind) {
        guard !cleanupBusy, !scanBusy else { return }
        cleanupBusy = true; cleanupError = nil; cleanupPlan = nil; cleanupResults = []; cleanupSelection = []
        let flag = CancellationFlag(); cleanupCancel = flag
        let protections = protections
        let service = CleanupService()
        let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        Task {
            defer { cleanupBusy = false; cleanupCancel = nil }
            do {
                let plan = try await Task.detached {
                    let applications = kind == .caches ? ApplicationCatalog.load() : []
                    return try service.plan(root: root, kind: kind, protections: protections, running: running, applications: applications, cancellation: flag)
                }.value
                if flag.isCancelled { throw CancellationError() }
                cleanupPlan = plan
                showReview = true
                record("清理计划已生成", "\(kind.rawValue)：\(plan.items.count) 个候选项，未执行")
            } catch is CancellationError { cleanupError = "计划扫描已取消" }
            catch { cleanupError = error.localizedDescription }
        }
    }
    func executeCleanup() {
        guard !cleanupBusy, let plan = cleanupPlan, !cleanupSelection.isEmpty else { return }
        cleanupBusy = true
        let flag = CancellationFlag(); cleanupCancel = flag
        let protections = protections, selected = cleanupSelection
        let service = CleanupService()
        let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        Task {
            defer { cleanupBusy = false; cleanupCancel = nil }
            do {
                cleanupResults = try await Task.detached {
                    try service.execute(plan: plan, selected: selected, protections: protections, running: running, cancellation: flag)
                }.value
                for result in cleanupResults { record(result.success ? "已移至废纸篓" : "项目未处理", "\(result.path)\n\(result.message)") }
                let succeeded = cleanupResults.filter(\.success).count
                cleanupError = "处理结束：\(succeeded) 项移至废纸篓，\(cleanupResults.count - succeeded) 项未处理。未永久删除，未承诺释放空间。"
                apps = apps.filter { app in !cleanupResults.contains { $0.success && $0.path == app.path } }
            } catch { cleanupError = error.localizedDescription; record("清理执行失败", error.localizedDescription) }
        }
    }
    init() {
        do { activities = try ActivityStore.load() } catch { historyError = "历史读取失败：\(error.localizedDescription)" }
        do {
            let bundle = Bundle.main
            let engine = try EngineClient(manifestURL: bundle.resourceURL!.appendingPathComponent("EngineManifest.json"), helpersURL: bundle.bundleURL.appendingPathComponent("Contents/Helpers"))
            _ = try engine.executable(for: "status"); _ = try engine.executable(for: "analyze")
            client = engine; engineMessage = "Mole \(engine.manifest.engineVersion) · 内置引擎就绪"
        } catch { engineMessage = error.localizedDescription }
    }
    func refreshStatus() async {
        guard !statusBusy, let client else { return }
        statusBusy = true
        defer { statusBusy = false }
        do {
            let data = try await client.status()
            try Task.checkCancellation()
            snapshot = try JSONDecoder().decode(Snapshot.self, from: data)
            statusError = nil
            lastStatusAt = Date()
            if let value = snapshot?.cpu?.usage { trend.append(value); trend = Array(trend.suffix(60)) }
        } catch is CancellationError { }
        catch { statusError = "无法更新系统状态：\(error.localizedDescription)" }
    }
    func record(_ title: String, _ detail: String) {
        activities.insert(Activity(title: title, detail: detail), at: 0)
        activities = Array(activities.prefix(200))
        do { try ActivityStore.save(activities); historyError = nil }
        catch { historyError = "历史保存失败：\(error.localizedDescription)" }
    }
    func scan(_ url: URL) {
        guard !scanBusy, !cleanupBusy, let client else { return }
        scanBusy = true; scanError = nil; scanPath = url.path; report = nil
        scanTask = Task {
            defer { scanBusy = false; scanTask = nil }
            do {
                let data = try await client.query("analyze", arguments: ["--json", url.path], timeout: 300)
                try Task.checkCancellation()
                report = try JSONDecoder().decode(DiskReport.self, from: data)
                record("磁盘分析完成", url.path)
            } catch is CancellationError { scanError = "扫描已取消"; record("磁盘分析取消", url.path) }
            catch { scanError = error.localizedDescription; record("磁盘分析失败", error.localizedDescription) }
        }
    }
    func loadApps() async {
        guard !appsBusy else { return }
        appsBusy = true
        apps = await Task.detached { ApplicationCatalog.load() }.value
        appsBusy = false
        record("应用列表已刷新", "找到 \(apps.count) 个应用；范围为系统及用户 Applications 目录")
    }
}
struct MainView: View {
    private let pages = ["概览", "磁盘分析", "实时状态", "应用管理", "空间清理", "操作记录", "引擎设置"]
    @State private var selection: String? = "概览"
    @State private var model = AppModel()
    @State private var search = ""
    @Environment(\.scenePhase) private var phase
    private var statusActive: Bool { phase == .active && (selection == "概览" || selection == "实时状态") }
    var body: some View {
        NavigationSplitView {
            List(pages, id: \.self, selection: $selection) { page in Label(page, systemImage: icon(page)).tag(page) }
                .navigationTitle("Mac 管家")
                .safeAreaInset(edge: .bottom) { Text("本地运行 · 人工测试版 0.3.0").font(.caption).foregroundStyle(.secondary).padding() }
        } detail: {
            VStack(alignment: .leading, spacing: 18) {
                Text(selection ?? "概览").font(.largeTitle.bold())
                switch selection {
                case "磁盘分析": diskView
                case "应用管理": appsView
                case "操作记录": historyView
                case "空间清理": cleanupView
                case "引擎设置": engineView
                default: statusView
                }
            }.padding(28).navigationTitle(selection ?? "概览")
        }
        .tint(.teal)
        .task(id: statusActive) {
            guard statusActive else { return }
            repeat {
                await model.refreshStatus()
                do { try await Task.sleep(for: .seconds(5)) } catch { return }
            } while !Task.isCancelled
        }
        .task(id: selection) { if selection == "应用管理" && model.apps.isEmpty { await model.loadApps() } }
        .sheet(isPresented: $model.showReview) { CleanupReview(model: model) }
        .onDisappear { model.scanTask?.cancel(); model.cleanupCancel?.cancel() }
    }
    private var statusView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Text(model.snapshot?.host ?? "正在读取这台 Mac").foregroundStyle(.secondary)
                    Spacer()
                    if model.statusBusy { ProgressView().controlSize(.small) }
                    if let updated = model.lastStatusAt { Text(updated, style: .time).font(.caption).foregroundStyle(.secondary) }
                    Button("刷新") { Task { await model.refreshStatus() } }.disabled(model.statusBusy || model.client == nil)
                }
                if model.client == nil { message(model.engineMessage) }
                if let error = model.statusError { message(error + (model.snapshot == nil ? "" : "；下方保留上次数据")) }
                if let s = model.snapshot {
                    HStack(spacing: 14) {
                        metric("CPU 使用率", percent(s.cpu?.usage), "cpu")
                        metric("内存使用率", percent(s.memory?.used_percent), "memorychip")
                    }
                    HStack(spacing: 14) {
                        metric("已用内存", bytes(s.memory?.used), "chart.bar")
                        metric("物理内存", bytes(s.memory?.total), "desktopcomputer")
                    }
                    if model.trend.count > 1 {
                        GroupBox("CPU 最近 \(model.trend.count) 次采样 · 0–100%") {
                            GeometryReader { geometry in
                                Path { path in
                                    for (i, value) in model.trend.enumerated() {
                                        let point = CGPoint(x: geometry.size.width * Double(i) / Double(max(1, model.trend.count - 1)), y: geometry.size.height * (1 - min(100, max(0, value)) / 100))
                                        if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
                                    }
                                }.stroke(.teal, lineWidth: 2)
                            }.frame(height: 75).padding(8).accessibilityLabel("CPU 最近采样趋势")
                        }
                    }
                    GroupBox("磁盘容量") {
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(s.disks ?? [], id: \.mount) { d in
                                HStack { Text(d.mount); Spacer(); Text("已用 \(bytes(d.used)) / \(bytes(d.total))") }
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(8)
                    }
                    if selection == "实时状态" {
                        GroupBox("网络速度") {
                            VStack(alignment: .leading) {
                                ForEach(s.network ?? [], id: \.name) { n in
                                    HStack { Text(n.name); Spacer(); Text("↓ \(rate(n.rx_rate_mbs))    ↑ \(rate(n.tx_rate_mbs))") }
                                }
                            }.padding(8)
                        }
                        GroupBox(s.process_stale == true ? "进程 · 上次采样" : "进程 CPU") {
                            VStack {
                                ForEach(Array((s.top_processes ?? []).prefix(8))) { p in
                                    HStack { Text(p.name); Spacer(); Text(percent(p.cpu)) }
                                }
                            }.padding(8)
                        }
                    }
                    Text("采样：\(s.collected_at) · 每次采集结束后 5 秒刷新\n运行时间：\(s.uptime ?? "未知")")
                        .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                } else if !model.statusBusy && model.statusError == nil { message("暂无状态数据") }
            }
        }
    }
    private var diskView: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Button("选择文件夹…", action: chooseDirectory).disabled(model.scanBusy || model.cleanupBusy || model.client == nil)
                if let report = model.report {
                    Button("上一级") { model.scan(URL(fileURLWithPath: report.path).deletingLastPathComponent()) }.disabled(model.scanBusy || report.path == "/")
                }
                Spacer()
                if model.scanBusy { ProgressView().controlSize(.small); Button("取消扫描") { model.scanTask?.cancel() } }
            }
            Text(model.scanPath.isEmpty ? "选择一个目录开始分析，不会自动扫描整个磁盘。" : model.scanPath)
                .font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
            if let error = model.scanError { message(error) }
            if let r = model.report {
                Text("已测量：\(bytes(r.total_size)) · \((r.entries ?? []).count) 个直接子项").font(.headline)
                Text("不可访问或引擎跳过的内容可能未计入；不代表整个磁盘的完整用量。") .font(.caption).foregroundStyle(.secondary)
                List((r.entries ?? []).sorted { ($0.size ?? -1) > ($1.size ?? -1) }) { e in
                    HStack {
                        Label(e.name, systemImage: e.is_dir ? "folder" : "doc")
                        Spacer(); Text(bytes(e.size)).monospacedDigit()
                        if e.is_dir { Button("展开") { model.scan(URL(fileURLWithPath: e.path)) }.disabled(model.scanBusy) }
                        Button("Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: e.path)]) }
                    }.padding(.vertical, 4)
                }
                if (r.entries ?? []).isEmpty { message("此目录没有可显示的子项，可能为空或访问受限。") }
            } else { Spacer() }
        }
    }
    private var appsView: some View {
        VStack(alignment: .leading) {
            HStack {
                TextField("搜索应用名称", text: $search).textFieldStyle(.roundedBorder)
                Button("刷新列表") { Task { await model.loadApps() } }.disabled(model.appsBusy)
            }
            Text("系统与用户 Applications 目录 · \(model.apps.count) 个应用 · 原生枚举，暂不估算关联文件大小")
                .font(.caption).foregroundStyle(.secondary)
            if let error = model.cleanupError { message(error) }
            if model.appsBusy || model.cleanupBusy { ProgressView() }
            List(model.apps.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) }) { app in
                HStack {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: app.path)).resizable().frame(width: 30, height: 30)
                    VStack(alignment: .leading) { Text(app.name); Text("\(app.version) · \(app.path)").font(.caption).foregroundStyle(.secondary) }
                    Spacer()
                    Button("预览卸载") { model.prepareCleanup(URL(fileURLWithPath: app.path), kind: .application) }
                        .disabled(model.cleanupBusy || model.scanBusy || app.bundleID.hasPrefix("com.apple.") || app.path.hasPrefix("/System/") || app.path == Bundle.main.bundlePath)
                    Button("Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: app.path)]) }
                }.padding(.vertical, 5)
            }
        }
    }
    private var historyView: some View {
        VStack(alignment: .leading) {
            HStack { Button("导出测试记录…", action: exportHistory); Spacer(); if let result = model.historyExportMessage { Text(result).font(.caption) } }
            Text("本 App 最近 200 条操作记录；导出文件包含路径，请自行决定是否分享。") .font(.caption).foregroundStyle(.secondary)
            if let error = model.historyError { message(error) }
            if model.activities.isEmpty { ContentUnavailableView("暂无记录", systemImage: "clock", description: Text("完成目录分析或刷新应用列表后，记录会保存在本机。")) }
            else {
                List(model.activities) { a in
                    VStack(alignment: .leading, spacing: 5) {
                        HStack { Text(a.title).bold(); Spacer(); Text(a.date, style: .date); Text(a.date, style: .time) }
                        Text(a.detail).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                    }.padding(.vertical, 6)
                }
            }
        }
    }
    private var engineView: some View {
        VStack(alignment: .leading, spacing: 18) {
            Label(model.engineMessage, systemImage: model.client == nil ? "exclamationmark.triangle" : "checkmark.seal").font(.title3)
            Text("源码版本：Mole 1.53.0\n提交：1b9023b5f151c2d963bbcb9cb658f4824137b8aa\n架构：Apple Silicon · 本地开发签名") .textSelection(.enabled)
            Text("状态与磁盘分析由内置引擎提供；应用枚举与本 App 历史由原生代码提供。无需 Homebrew、终端或外部 Mole。")
            Button("查看开源许可") {
                if let url = Bundle.main.resourceURL?.appendingPathComponent("ThirdPartyNotices") { NSWorkspace.shared.open(url) }
            }
            Text("支持预览与移至废纸篓；不永久删除，不自动申请管理员权限。") .foregroundStyle(.secondary)
            GroupBox("受保护路径") {
                VStack(alignment: .leading) {
                    Text("受保护目录及其子项不会进入清理计划；添加保护后，已有计划执行时也会重新校验。") .font(.caption)
                    ForEach(model.protections, id: \.self) { path in
                        HStack { Text(path).font(.caption).textSelection(.enabled); Spacer(); Button("取消保护") { model.protections.removeAll { $0 == path }; model.saveProtections() }.disabled(model.cleanupBusy) }
                    }
                    Button("添加保护目录…", action: protectDirectory).disabled(model.cleanupBusy)
                }.padding(8)
            }
            Spacer()
        }
    }
    private var cleanupView: some View {
        VStack(alignment: .leading, spacing: 18) {
            Picker("类型", selection: $model.selectedCleanupKind) {
                ForEach([CleanupKind.installers, .projects, .caches], id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented).disabled(model.cleanupBusy)
            Text(cleanupDescription).foregroundStyle(.secondary)
            HStack {
                Button(model.selectedCleanupKind == .caches ? "扫描可识别的缓存" : "选择扫描目录…", action: chooseCleanupDirectory).disabled(model.cleanupBusy || model.scanBusy)
                if model.cleanupBusy { ProgressView().controlSize(.small); Button("取消") { model.cleanupCancel?.cancel() } }
                if model.cleanupPlan != nil { Button("查看当前计划") { model.showReview = true }.disabled(model.cleanupBusy) }
            }
            if let error = model.cleanupError { message(error) }
            GroupBox {
                VStack(alignment: .leading, spacing: 10) {
                    Label("先预览，再决定", systemImage: "list.bullet.rectangle")
                    Text("所有候选项默认不选。确认后只将所选项目移至废纸篓，不执行 Mole 全量清理。")
                    Text("移至废纸篓不等于释放空间。你可以在 Finder 中检查、找回；此 App 不清空废纸篓。")
                }.frame(maxWidth: .infinity, alignment: .leading).padding(12)
            }
            Spacer()
        }
    }
    private var cleanupDescription: String {
        switch model.selectedCleanupKind {
        case .installers: "扫描个人目录中的 DMG、PKG、MPKG、ISO 和 XIP；不包含普通 ZIP 文件。"
        case .projects: "根据项目声明识别 node_modules、Rust target 和 Swift .build。删除后需重新安装依赖或构建；近期活动项目也不会默认选择。"
        case .caches: "仅匹配已安装、未运行第三方应用的精确 bundle ID 缓存；不触碰系统缓存、偏好设置和文档。应用可能需要重新下载或生成缓存。"
        case .application: "应用本体和精确归属缓存。"
        }
    }
    private func chooseCleanupDirectory() {
        if model.selectedCleanupKind == .caches {
            model.prepareCleanup(FileManager.default.homeDirectoryForCurrentUser, kind: .caches)
        } else {
            let panel = NSOpenPanel(); panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.allowsMultipleSelection = false
            panel.prompt = "扫描候选项目"
            if panel.runModal() == .OK, let url = panel.url { model.prepareCleanup(url, kind: model.selectedCleanupKind) }
        }
    }
    private func protectDirectory() {
        let panel = NSOpenPanel(); panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            let path = url.resolvingSymlinksInPath().path
            if !model.protections.contains(path) { model.protections.append(path); model.saveProtections() }
        }
    }
    private func exportHistory() {
        let panel = NSSavePanel(); panel.nameFieldStringValue = "MacCaretaker-test-history.json"
        if panel.runModal() == .OK, let url = panel.url {
            do { let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]; try encoder.encode(model.activities).write(to: url, options: .atomic); model.historyExportMessage = "已导出" }
            catch { model.historyExportMessage = error.localizedDescription }
        }
    }
    private func chooseDirectory() {
        let panel = NSOpenPanel(); panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.allowsMultipleSelection = false
        panel.prompt = "分析此目录"
        if panel.runModal() == .OK, let url = panel.url { model.scan(url) }
    }
    private func metric(_ label: String, _ value: String, _ symbol: String) -> some View {
        GroupBox { VStack(alignment: .leading, spacing: 10) { Label(label, systemImage: symbol).foregroundStyle(.secondary); Text(value).font(.system(size: 30, weight: .semibold, design: .rounded)) }.frame(maxWidth: .infinity, alignment: .leading).padding(12) }
    }
    private func message(_ text: String) -> some View { Text(text).font(.callout).foregroundStyle(.secondary).textSelection(.enabled) }
    private func bytes(_ value: Int64?) -> String { value.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "不可用" }
    private func percent(_ value: Double?) -> String { value.map { String(format: "%.1f%%", $0) } ?? "不可用" }
    private func rate(_ value: Double?) -> String { value.map { String(format: "%.2f MB/s", $0) } ?? "不可用" }
    private func icon(_ page: String) -> String {
        switch page { case "概览": "square.grid.2x2"; case "磁盘分析": "internaldrive"; case "实时状态": "waveform.path.ecg"; case "应用管理": "app.badge"; case "空间清理": "sparkles"; case "操作记录": "clock.arrow.circlepath"; default: "gearshape" }
    }
}

// A frozen plan is reviewed before any filesystem operation. All selection is opt-in.
struct CleanupReview: View {
    @Bindable var model: AppModel
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack { Text("处理计划").font(.title.bold()); Spacer(); Button("关闭") { model.showReview = false }.disabled(model.cleanupBusy) }
            Text("所选项目将移至废纸篓，不会永久删除。移入废纸篓后磁盘可用空间通常不会增加。计划有效期 10 分钟。")
                .font(.callout).foregroundStyle(.secondary)
            if let plan = model.cleanupPlan {
                List(plan.items) { item in
                    HStack(alignment: .top) {
                        Toggle("", isOn: Binding(get: { model.cleanupSelection.contains(item.id) }, set: { yes in
                            if yes { model.cleanupSelection.insert(item.id) } else { model.cleanupSelection.remove(item.id) }
                        })).labelsHidden().disabled(model.cleanupBusy || !model.cleanupResults.isEmpty)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.name).bold()
                            Text(item.path).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                            Text("\(item.kind.rawValue) · \(ByteCountFormatter.string(fromByteCount: item.size, countStyle: .file))").font(.caption)
                            if item.modified > Date().addingTimeInterval(-7 * 86400) {
                                Text("最近 7 天有活动，请确认不再需要").font(.caption).foregroundStyle(.orange)
                            }
                            if let result = model.cleanupResults.first(where: { $0.id == item.id }) {
                                Label(result.message, systemImage: result.success ? "checkmark.circle" : "exclamationmark.circle").font(.caption)
                            }
                        }
                        Spacer()
                        Button("Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.path)]) }
                    }.padding(.vertical, 5)
                }.frame(minHeight: 220)
                if !plan.warnings.isEmpty {
                    DisclosureGroup("\(plan.warnings.count) 条跳过或扫描提示") {
                        ScrollView { Text(plan.warnings.joined(separator: "\n")).font(.caption).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled) }.frame(maxHeight: 110)
                    }
                }
                if plan.items.contains(where: { $0.kind == .application }) {
                    Text("应用卸载仅处理选中的应用本体和精确归属缓存；保留偏好设置、文档、账号和共享数据。恢复文件不保证恢复应用的全部状态。") .font(.caption).foregroundStyle(.secondary)
                }
                if let error = model.cleanupError { Text(error).foregroundStyle(.orange).textSelection(.enabled) }
                HStack {
                    Text("已选 \(model.cleanupSelection.count) 项 · \(ByteCountFormatter.string(fromByteCount: plan.items.filter { model.cleanupSelection.contains($0.id) }.reduce(0) { $0 + $1.size }, countStyle: .file))")
                    Spacer()
                    if model.cleanupBusy { ProgressView().controlSize(.small); Button("停止后续项目") { model.cleanupCancel?.cancel() } }
                    else if model.cleanupResults.isEmpty {
                        Button("确认移至废纸篓", role: .destructive) { model.executeCleanup() }.disabled(model.cleanupSelection.isEmpty)
                    } else { Button("打开废纸篓") { NSWorkspace.shared.open(FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash")) } }
                }
            }
        }.padding(24).frame(width: 760, height: 590).interactiveDismissDisabled(model.cleanupBusy)
    }
}
