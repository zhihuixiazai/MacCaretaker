# Mac 管家

独立运行的中文 macOS 原生管理应用，当前为 **1.0.0 本地版**。内置 Mole 引擎，无需用户安装 Mole、Homebrew 或编译工具。

## 下载与安装

[**下载 Mac 管家 1.0.0 · Apple Silicon 安装包**](https://github.com/terrencebupt/MacCaretaker/releases/download/v1.0.0/MacCaretaker-1.0.0-arm64.dmg) · [**下载 Mac 管家 1.0.0 · Intel 安装包**](https://github.com/terrencebupt/MacCaretaker/releases/download/v1.0.0/MacCaretaker-1.0.0-x86_64.dmg) · [版本说明与校验文件](https://github.com/terrencebupt/MacCaretaker/releases/tag/v1.0.0)

当前提供 **1.0.0 公开测试版**，适用于 Apple Silicon（M 系列芯片）和 Intel 的 Mac，目标系统 macOS 14 或更新版本；已在 macOS 26 验证核心功能，最低系统与完整界面流程仍在验收。

1. 下载上方的 `.dmg` 安装包。无需下载 GitHub 的 `Source code` 压缩包，也无需安装开发工具。
2. 双击打开 DMG，将其中的 **MacCaretaker.app** 拖到 **Applications（应用程序）**。
3. 从“应用程序”打开“Mac 管家”，随后可推出磁盘映像。
4. 升级时先退出旧版，再替换 App；个人设置和操作记录会保留。目前不自动更新，请从 Releases 下载新版本。

### 首次打开

此版本使用本地临时签名，**尚未经过 Developer ID 签名和 Apple 公证**，首次下载打开可能受到 macOS 安全检查阻止。确认下载来自本仓库且你信任该版本后，可按 [Apple 官方说明](https://support.apple.com/zh-cn/102445)，在尝试打开 App 后前往“系统设置 → 隐私与安全性”，查看是否有“仍要打开”选项并自行确认。不要关闭系统整体安全保护。如果提示文件已损坏或存在恶意软件，请停止打开并提交问题。

### 可选：核对下载完整性

将 Release 中的 `.dmg` 和 `.dmg.sha256` 文件下载到同一目录，在该目录执行：

```sh
shasum -a 256 -c MacCaretaker-1.0.0-arm64.dmg.sha256
```

显示 `OK` 表示文件与发布时的校验值一致；校验不代替 Apple 公证。

## 使用方法

| 页面 | 操作方法 |
| --- | --- |
| 概览 / 实时状态 | 查看 CPU、内存、磁盘与采样趋势；采样间隔可在设置中调整。 |
| 磁盘分析 | 选择文件夹，查看占用、搜索、下钻或在 Finder 中定位；普通文件可进入清理预览。 |
| 空间清理 | 选择安装包、项目产物或缓存，扫描后逐项勾选，核对路径，再确认移至废纸篓。 |
| 应用管理 | 搜索应用，预览卸载范围，勾选应用本体或精确归属缓存，再确认。运行中和系统应用不可卸载。 |
| 操作记录 | 查看执行结果；对可恢复条目选择恢复，原位置有同名项目时不会覆盖。 |
| 系统维护 | 选择单项检查或 Quick Look 维护，阅读提示后执行。 |
| 设置与关于 | 设置外观、菜单栏监控、采样间隔、扫描快捷目录和保护目录，打开指南或导出诊断。 |

第一次使用建议先将安装映像中的“测试样本”复制到个人目录，按照 [人工测试清单](docs/MANUAL_TEST.md) 操作。`Fixture Demo.app` 是不可执行的卸载测试包，不要启动它。

清理只移至废纸篓，不永久删除，也不会自动清空废纸篓，因此移动后通常不会立即释放空间。卸载保留偏好设置、账号数据、用户文档与共享容器。访问受限时按界面提示处理；只在确有需要时授予目录访问权限。操作记录包含本地路径，分享前请检查。

应用内“帮助 → Mac 管家使用指南”可离线查看说明。遇到问题请在 [Issues](https://github.com/terrencebupt/MacCaretaker/issues) 提供系统版本、操作步骤与错误原文。

## 卸载 Mac 管家

以下步骤用于卸载本应用；卸载其他软件请使用“应用管理”页面。

1. 如有需要恢复的清理项目，先在“操作记录”中恢复，并等待当前任务完成。
2. 从应用菜单选择退出，或在菜单栏面板点击“退出 Mac 管家”。开启菜单栏监控时，仅关闭主窗口不会退出应用。
3. 打开 Finder 的“应用程序”，将 **MacCaretaker.app（Mac 管家）** 移至废纸篓。如果安装在其他目录，请移走对应的 App。

删除 App 后，内置引擎随 App 一同移除，无需另外卸载 Mole 或 Homebrew；不会影响你自行安装的 Mole。个人设置和操作记录默认保留，方便重新安装后继续使用。卸载不会自动恢复此前清理的文件，也不会清空废纸篓。

### 可选：删除设置与操作记录

确认不再需要记录和应用内恢复入口后，先退出 Mac 管家。在 Finder 中选择“前往 → 前往文件夹…”（Shift + Command + G），分别输入以下路径，仅将对应项目移至废纸篓；不存在的项目可跳过。

| 路径 | 内容与影响 |
| --- | --- |
| `~/Library/Application Support/com.terrence.maccaretaker` | 扫描历史和清理恢复记录。删除后，重新安装也无法通过这些记录恢复文件；原先移入废纸篓的文件仍留在废纸篓，可用 Finder 手动处理。 |
| `~/Library/Preferences/com.terrence.maccaretaker.plist` | 外观、菜单栏、采样间隔、扫描目录和保护目录等偏好设置。 |

其中 `~` 表示你的个人文件夹。仅删除表格中属于本应用的项目，不要删除整个 Library、Application Support 或 Preferences 文件夹。若只是升级或重装修复，通常无需删除这些数据。

## 功能

- 概览、持续系统监控、CPU 趋势与可选菜单栏状态。
- 磁盘目录分析、搜索、下钻、Finder 定位和所选文件清理预览。
- 安装包、项目产物及精确归属缓存清理；保护目录、逐项确认和取消。
- 应用本体与精确缓存卸载；保留偏好设置、文档和共享数据。
- 移至废纸篓、持久操作日志及恢复；恢复不覆盖同名项目。
- Quick Look 单项维护、Spotlight 状态及磁盘信息检查。
- 外观、采样间隔、扫描目录设置，本地指南与诊断导出。

## 构建与验证

支持 Apple Silicon 和 Intel x86_64，目标 macOS 14+，当前实测环境 macOS 26。完整 Xcode、最低系统与干净机器仍需人工验收。

```sh
./Scripts/build-engine.sh
./Scripts/build-local.sh
./Scripts/smoke-test.sh
./Scripts/native-integration-test.sh
./Scripts/package.sh
```

首次引擎构建需联网；源码、Go 编译器及模块校验固定。网络代理可通过 GOPROXY 配置。原生集成测试会将程序自建的临时文件移至真实废纸篓再恢复。构建产物位于 `build/`；安装包为 `MacCaretaker-1.0.0-<arch>.dmg`（`<arch>` 为 `arm64` 或 `x86_64`，由构建机器的 `uname -m` 自动检测，也可通过 `TARGET_ARCH` 环境变量指定）。完整 Xcode 可打开工程与共享 Scheme。

当前为本地临时签名，未做 Developer ID 签名及 Apple 公证。不提供管理员提权、永久删除、废纸篓清空、全量系统优化或自动更新。

## 文档与版本管理

- [产品需求](docs/PRD.md)
- [技术方案](docs/TECHNICAL_DESIGN.md)
- [开发及验证状态](docs/DEVELOPMENT_STATUS.md)
- [人工测试清单](docs/MANUAL_TEST.md)
- [使用指南](App/Resources/USER_GUIDE.html)
- [引擎来源及许可](Engine/README.md)

主分支 main；新分支使用 codex/ 前缀。不提交个人扫描结果、密钥和构建产物。上游为 https://github.com/tw93/Mole ，本项目不是其官方客户端；自身发布许可证尚未确定。
