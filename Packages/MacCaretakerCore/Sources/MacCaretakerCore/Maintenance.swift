import Foundation

public enum MaintenanceTask: String, CaseIterable, Identifiable, Sendable {
    case quickLookCache, quickLookReload, spotlightStatus, diskInfo
    public var id: String { rawValue }
    public var title: String {
        switch self { case .quickLookCache: "刷新缩略图缓存"; case .quickLookReload: "重新加载预览组件"; case .spotlightStatus: "检查 Spotlight 状态"; case .diskInfo: "检查系统磁盘信息" }
    }
    public var detail: String {
        switch self {
        case .quickLookCache: "清除当前用户 Quick Look 缩略图缓存；后续预览会重新生成。不会删除原始文件。"
        case .quickLookReload: "重新加载 Quick Look 预览组件列表，用于预览异常。正在显示的预览可能需要重开。"
        case .spotlightStatus: "只读取系统盘索引状态，不重建索引，不修改搜索设置。"
        case .diskInfo: "读取系统磁盘与卷信息，不修复、不卸载、不抹除磁盘。"
        }
    }
    public var executable: URL { URL(fileURLWithPath: self == .diskInfo ? "/usr/sbin/diskutil" : (self == .spotlightStatus ? "/usr/bin/mdutil" : "/usr/bin/qlmanage")) }
    public var arguments: [String] {
        switch self { case .quickLookCache: ["-r", "cache"]; case .quickLookReload: ["-r"]; case .spotlightStatus: ["-s", "/"]; case .diskInfo: ["info", "/"] }
    }
    public var changesState: Bool { self == .quickLookCache || self == .quickLookReload }
    public func run(cancellation: CancellationFlag) throws -> String {
        let data = try ProcessRunner.run(executable: executable, arguments: arguments, timeout: 45, cancellation: cancellation)
        let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? "任务成功完成（系统未返回其他信息）" : text
    }
}
