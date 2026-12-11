# 内置引擎

已锁定 Mole 1.53.0：`1b9023b5f151c2d963bbcb9cb658f4824137b8aa`。源码及 Go 编译器的 URL、SHA-256 在 engine-lock.json。

运行 `./Scripts/build-engine.sh` 从源码构建目标架构（arm64 或 x86_64，由 `uname -m` 自动检测）的 status-go、analyze-go；必要时用 `GOPROXY=https://goproxy.cn,direct` 切换模块代理，go.sum 验证保持开启。脚本在项目 build 目录缓存工具与源码，不依赖系统 Homebrew。

产物保存在 Engine/Artifacts/（不入库），由 embed-engine.sh 复制到 Contents/Helpers 并单独签名；Xcode 和本机构建共用此步骤。Notices 保留 Mole 与依赖的许可证。应用不调用自更新命令，不修改系统 Mole。

本版本仅暴露 JSON 状态及目录分析，不提供 TUI、清理或卸载入口。应用列表通过 Foundation 原生枚举，历史是本 App 的独立记录，不混同于 CLI 日志。
