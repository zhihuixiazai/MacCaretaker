import SwiftUI
import AppKit
import MacCaretakerCore

@main struct MacCaretakerApp: App {
    @State private var model = AppModel()
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    var body: some Scene {
        Window("Mac 管家", id: "main") {
            MainView(model: model).frame(minWidth: 920, minHeight: 640)
                .preferredColorScheme(model.colorScheme)
                .onAppear { delegate.model = model }
        }.defaultSize(width: 1120, height: 760)
        .commands {
            CommandGroup(replacing: .help) { Button("Mac 管家使用指南") { model.openGuide() } }
        }
        Settings { PreferencesView(model: model).preferredColorScheme(model.colorScheme) }
        MenuBarExtra(isInserted: $model.menuBarEnabled) {
            MenuStatusView(model: model)
        } label: {
            Label("Mac 管家", systemImage: "desktopcomputer")
                .task(id: model.monitorInterval) { await model.monitor() }
        }.menuBarExtraStyle(.window)
    }
}
@MainActor @Observable final class AppModel {
    var menuBarEnabled = UserDefaults.standard.bool(forKey: "menuBarEnabled") { didSet { UserDefaults.standard.set(menuBarEnabled, forKey: "menuBarEnabled") } }
    var monitorInterval = max(2, UserDefaults.standard.integer(forKey: "monitorInterval") == 0 ? 5 : UserDefaults.standard.integer(forKey: "monitorInterval")) { didSet { UserDefaults.standard.set(monitorInterval, forKey: "monitorInterval") } }
    var appearance = UserDefaults.standard.string(forKey: "appearance") ?? "跟随系统" { didSet { UserDefaults.standard.set(appearance, forKey: "appearance") } }
    var scanDirectories = UserDefaults.standard.stringArray(forKey: "scanDirectories") ?? []
    var colorScheme: ColorScheme? { appearance == "浅色" ? .light : (appearance == "深色" ? .dark : nil) }
    var journalEntries: [JournalEntry] = []
    let journal = OperationJournal()
    var monitorActive = false
    var maintenanceBusy = false
    var maintenanceCancel: CancellationFlag?
    var maintenanceOutput = ""
    var restoreBusy = false
    var cleanupProgress = 0
    var activeTask: Bool { cleanupBusy || scanBusy || maintenanceBusy || restoreBusy }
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
    var historyWritable = true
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
        guard !activeTask else { return }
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
        guard !activeTask, let plan = cleanupPlan, !cleanupSelection.isEmpty else { return }
        cleanupBusy = true; cleanupProgress = 0
        let flag = CancellationFlag(); cleanupCancel = flag
        let protections = protections, selected = cleanupSelection
        let journal = journal
        let service = CleanupService()
        let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        Task {
            defer { cleanupBusy = false; cleanupCancel = nil }
            do {
                cleanupResults = try await Task.detached {
                    try service.execute(plan: plan, selected: selected, protections: protections, running: running, cancellation: flag, journal: journal, onResult: { result in
                        Task { @MainActor in self.cleanupProgress += 1 }
                    })
                }.value
                reloadJournal()
                for result in cleanupResults { record(result.success ? "已移至废纸篓" : "项目未处理", "\(result.path)\n\(result.message)") }
                let succeeded = cleanupResults.filter(\.success).count
                cleanupError = "处理结束：\(succeeded) 项移至废纸篓，\(cleanupResults.count - succeeded) 项未处理。未永久删除，未承诺释放空间。"
                apps = apps.filter { app in !cleanupResults.contains { $0.success && $0.path == app.path } }
            } catch { cleanupError = error.localizedDescription; record("清理执行失败", error.localizedDescription) }
        }
    }
    init() {
        reloadJournal()
        do { activities = try ActivityStore.load() } catch { historyWritable = false; historyError = "历史读取失败：\(error.localizedDescription)。原文件已保留，本次会话不覆盖旧记录" }
        do {
            let bundle = Bundle.main
            let engine = try EngineClient(manifestURL: bundle.resourceURL!.appendingPathComponent("EngineManifest.json"), helpersURL: bundle.bundleURL.appendingPathComponent("Contents/Helpers"))
            _ = try engine.executable(for: "status"); _ = try engine.executable(for: "analyze")
            client = engine; engineMessage = "Mole \(engine.manifest.engineVersion) · 内置引擎就绪"
        } catch { engineMessage = error.localizedDescription }
    }
    func refreshStatus() async {
        guard !statusBusy, !monitorActive, let client else { return }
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
        guard historyWritable else { return }
        do { try ActivityStore.save(activities) }
        catch { historyError = "历史保存失败：\(error.localizedDescription)" }
    }
    func scan(_ url: URL) {
        guard !activeTask, let client else { return }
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
    private let pages = ["概览", "磁盘分析", "实时状态", "应用管理", "空间清理", "系统维护", "操作记录", "设置与关于"]
    @State private var selection: String? = "概览"
    @Bindable var model: AppModel
    @State private var search = ""
    @State private var diskSearch = ""
    @Environment(\.scenePhase) private var phase
    private var statusActive: Bool { !model.menuBarEnabled && phase == .active && (selection == "概览" || selection == "实时状态") }
    var body: some View {
        NavigationSplitView {
            List(pages, id: \.self, selection: $selection) { page in Label(page, systemImage: icon(page)).tag(page) }
                .navigationTitle("Mac 管家")
                .safeAreaInset(edge: .bottom) { Text("本地运行 · 本地版 1.0.0").font(.caption).foregroundStyle(.secondary).padding() }
        } detail: {
            VStack(alignment: .leading, spacing: 18) {
                Text(selection ?? "概览").font(.largeTitle.bold())
                switch selection {
                case "磁盘分析": diskView
                case "应用管理": appsView
                case "操作记录": historyView
                case "空间清理": cleanupView
                case "设置与关于": ScrollView { PreferencesView(model: model) }
                case "系统维护": MaintenanceView(model: model)
                default: statusView
                }
            }.padding(28).navigationTitle(selection ?? "概览")
        }
        .tint(.teal)
        .task(id: "\(statusActive)-\(model.monitorInterval)") {
            guard statusActive else { return }
            await model.monitor()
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
                    if model.monitorActive { Text("持续采集").font(.caption).foregroundStyle(.teal) } else { Button("刷新") { Task { await model.refreshStatus() } }.disabled(model.statusBusy || model.client == nil) }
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
                    Text("采样：\(s.collected_at) · 持续采集，间隔 \(model.monitorInterval) 秒\n运行时间：\(s.uptime ?? "未知")")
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
                TextField("筛选当前目录", text: $diskSearch).textFieldStyle(.roundedBorder)
                List((r.entries ?? []).filter { diskSearch.isEmpty || $0.name.localizedCaseInsensitiveContains(diskSearch) }.sorted { ($0.size ?? -1) > ($1.size ?? -1) }) { e in
                    HStack {
                        Label(e.name, systemImage: e.is_dir ? "folder" : "doc")
                        Spacer(); Text(bytes(e.size)).monospacedDigit()
                        if e.is_dir { Button("展开") { model.scan(URL(fileURLWithPath: e.path)) }.disabled(model.activeTask) }
                        else { Button("清理预览") { model.prepareCleanup(URL(fileURLWithPath: e.path), kind: .files) }.disabled(model.activeTask) }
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
            if model.appsBusy || model.cleanupBusy { HStack { ProgressView(); if model.cleanupBusy { Button("取消") { model.cleanupCancel?.cancel() } } } }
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
            HStack { Button("导出记录…", action: exportHistory); Spacer(); if let result = model.historyExportMessage { Text(result).font(.caption) } }
            Text("本 App 最近 200 条操作记录；导出文件包含路径，请自行决定是否分享。") .font(.caption).foregroundStyle(.secondary)
            if let error = model.historyError { message(error) }
            if !model.journalEntries.isEmpty {
                DisclosureGroup("清理记录与恢复（\(model.journalEntries.count)）") {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 12) {
                            ForEach(model.journalEntries) { entry in
                                HStack {
                                    VStack(alignment: .leading) { Text(URL(fileURLWithPath: entry.originalPath).lastPathComponent).bold(); Text(entry.message).font(.caption); Text(entry.originalPath).font(.caption).foregroundStyle(.secondary).textSelection(.enabled) }
                                    Spacer()
                                    if entry.state == "moved" && entry.trashPath != nil { Button("恢复到原位置") { model.restoreEntry(entry) }.disabled(model.activeTask) }
                                    if entry.state == "pending" || entry.state == "restoring" { Text("需人工核对").foregroundStyle(.orange) }
                                }
                                Divider()
                            }
                        }
                    }.frame(maxHeight: 230)
                }
            }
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
    private var cleanupView: some View {
        VStack(alignment: .leading, spacing: 18) {
            Picker("类型", selection: $model.selectedCleanupKind) {
                ForEach([CleanupKind.installers, .projects, .caches], id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented).disabled(model.cleanupBusy)
            Text(cleanupDescription).foregroundStyle(.secondary)
            if model.selectedCleanupKind != .caches && !model.scanDirectories.isEmpty {
                Menu("已保存的扫描目录") {
                    ForEach(model.scanDirectories, id: \.self) { path in
                        Button(path) { model.prepareCleanup(URL(fileURLWithPath: path), kind: model.selectedCleanupKind) }
                    }
                }.disabled(model.activeTask)
            }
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
        case .files: "仅处理明确选中的个人文件。"
        }
    }
    private func chooseCleanupDirectory() {
        if model.selectedCleanupKind == .caches {
            model.prepareCleanup(FileManager.default.homeDirectoryForCurrentUser, kind: .caches)
        } else {
            let panel = NSOpenPanel(); panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.allowsMultipleSelection = false
            panel.prompt = "扫描候选项目"
            if panel.runModal() == .OK, let url = panel.url { model.rememberDirectory(url); model.prepareCleanup(url, kind: model.selectedCleanupKind) }
        }
    }
    private func exportHistory() {
        let panel = NSSavePanel(); panel.nameFieldStringValue = "MacCaretaker-history.json"
        if panel.runModal() == .OK, let url = panel.url {
            do { let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]; try encoder.encode(HistoryExport(activities: model.activities, operations: model.journalEntries)).write(to: url, options: .atomic); model.historyExportMessage = "已导出" }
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
        switch page { case "概览": "square.grid.2x2"; case "磁盘分析": "internaldrive"; case "实时状态": "waveform.path.ecg"; case "应用管理": "app.badge"; case "空间清理": "sparkles"; case "系统维护": "wrench.and.screwdriver"; case "操作记录": "clock.arrow.circlepath"; default: "gearshape" }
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
                if plan.items.isEmpty { Text("没有可处理的项目。请查看扫描提示，或选择其他范围。").foregroundStyle(.secondary) }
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
                    if model.cleanupBusy { Text("已处理 \(model.cleanupProgress)/\(model.cleanupSelection.count)").font(.caption); ProgressView().controlSize(.small); Button("停止后续项目") { model.cleanupCancel?.cancel() } }
                    else if model.cleanupResults.isEmpty {
                        Button("确认移至废纸篓", role: .destructive) { model.executeCleanup() }.disabled(model.cleanupSelection.isEmpty)
                    } else { Button("打开废纸篓") { NSWorkspace.shared.open(FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash")) } }
                }
            }
        }.padding(24).frame(width: 760, height: 590).interactiveDismissDisabled(model.cleanupBusy)
    }
}
