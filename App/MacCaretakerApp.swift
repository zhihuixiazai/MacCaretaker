import SwiftUI
import AppKit
import MacCaretakerCore

@main struct MacCaretakerApp: App {
    var body: some Scene {
        WindowGroup { MainView().frame(minWidth: 880, minHeight: 600) }.defaultSize(width: 1080, height: 720)
        Settings { Text("Mac 管家 · 0.2.0\n数据仅在本机处理 · 只读版本").padding(40) }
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
        guard !scanBusy, let client else { return }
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
    private let pages = ["概览", "磁盘分析", "实时状态", "应用管理", "操作记录", "引擎设置"]
    @State private var selection: String? = "概览"
    @State private var model = AppModel()
    @State private var search = ""
    @Environment(\.scenePhase) private var phase
    private var statusActive: Bool { phase == .active && (selection == "概览" || selection == "实时状态") }
    var body: some View {
        NavigationSplitView {
            List(pages, id: \.self, selection: $selection) { page in Label(page, systemImage: icon(page)).tag(page) }
                .navigationTitle("Mac 管家")
                .safeAreaInset(edge: .bottom) { Text("本地运行 · 只读版本 0.2.0").font(.caption).foregroundStyle(.secondary).padding() }
        } detail: {
            VStack(alignment: .leading, spacing: 18) {
                Text(selection ?? "概览").font(.largeTitle.bold())
                switch selection {
                case "磁盘分析": diskView
                case "应用管理": appsView
                case "操作记录": historyView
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
        .onDisappear { model.scanTask?.cancel() }
    }
    private var statusView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Text(model.snapshot?.host ?? "正在读取这台 Mac").foregroundStyle(.secondary)
                    Spacer()
                    if model.statusBusy { ProgressView().controlSize(.small) }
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
                Button("选择文件夹…", action: chooseDirectory).disabled(model.scanBusy || model.client == nil)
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
            if model.appsBusy { ProgressView() }
            List(model.apps.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) }) { app in
                HStack {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: app.path)).resizable().frame(width: 30, height: 30)
                    VStack(alignment: .leading) { Text(app.name); Text("\(app.version) · \(app.path)").font(.caption).foregroundStyle(.secondary) }
                    Spacer(); Button("Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: app.path)]) }
                }.padding(.vertical, 5)
            }
        }
    }
    private var historyView: some View {
        VStack(alignment: .leading) {
            Text("本 App 最近 200 条扫描与查询记录；不包含独立 Mole CLI 历史。") .font(.caption).foregroundStyle(.secondary)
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
            Text("本版本只读，不提供卸载、永久删除或系统维护操作。") .foregroundStyle(.secondary)
            Spacer()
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
        switch page { case "概览": "square.grid.2x2"; case "磁盘分析": "internaldrive"; case "实时状态": "waveform.path.ecg"; case "应用管理": "app.badge"; case "操作记录": "clock.arrow.circlepath"; default: "gearshape" }
    }
}
