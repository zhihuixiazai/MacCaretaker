import SwiftUI
import MacCaretakerCore

@main
struct MacCaretakerApp: App {
    var body: some Scene {
        WindowGroup { MainView().frame(minWidth: 820, minHeight: 540) }
            .defaultSize(width: 1020, height: 680)
        Settings { Text("Mac 管家 · 开发版本\n数据仅在本机处理") .padding(40) }
    }
}

struct MainView: View {
    private let pages = ["概览", "磁盘分析", "实时状态", "应用管理", "操作记录", "引擎设置"]
    @State private var selection: String? = "概览"
    @State private var engineVersion = "未加载"
    @State private var engineMessage = "正在检查内置引擎"
    var body: some View {
        NavigationSplitView {
            List(pages, id: \.self, selection: $selection) { page in
                Label(page, systemImage: icon(page)).tag(page)
            }
            .navigationTitle("Mac 管家")
            .safeAreaInset(edge: .bottom) {
                Text("开发骨架 · 0.1.0").font(.caption).foregroundStyle(.secondary).padding()
            }
        } detail: {
            VStack(alignment: .leading, spacing: 24) {
                Text(selection ?? "概览").font(.largeTitle.bold())
                if selection == "概览" || selection == "引擎设置" {
                    Text("你的 Mac，清晰可见").font(.title3).foregroundStyle(.secondary)
                    GroupBox {
                        VStack(alignment: .leading, spacing: 14) {
                            Label("独立 macOS 应用", systemImage: "macwindow").font(.headline)
                            Text("无需终端启动。引擎随应用打包，功能将逐步接入。")
                            Divider()
                            LabeledContent("引擎版本", value: engineVersion)
                            Text(engineMessage).foregroundStyle(.secondary)
                            Button("重新检查", action: inspectEngine)
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(12)
                    }
                    Text("当前没有扫描、清理或修改你的文件。")
                        .font(.callout).foregroundStyle(.secondary)
                } else {
                    ContentUnavailableView(selection ?? "", systemImage: icon(selection ?? ""), description: Text("此页面将在只读功能阶段接入真实数据。当前没有示例数值或可执行清理操作。"))
                }
                Spacer()
            }.padding(32).navigationTitle(selection ?? "概览")
        }.tint(.teal).task { inspectEngine() }
    }
    private func inspectEngine() {
        guard let resource = Bundle.main.resourceURL else { engineMessage = "应用资源缺失"; return }
        do {
            let client = try EngineClient(manifestURL: resource.appendingPathComponent("EngineManifest.json"), helpersURL: Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers"))
            engineVersion = client.manifest.engineVersion
            _ = try client.executable(for: "status")
            _ = try client.executable(for: "analyze")
            engineMessage = "内置引擎已就绪；功能页面待接入。"
        } catch { engineMessage = error.localizedDescription }
    }
    private func icon(_ page: String) -> String {
        switch page {
        case "概览": "square.grid.2x2"
        case "磁盘分析": "internaldrive"
        case "实时状态": "waveform.path.ecg"
        case "应用管理": "app.badge"
        case "操作记录": "clock.arrow.circlepath"
        default: "gearshape"
        }
    }
}
