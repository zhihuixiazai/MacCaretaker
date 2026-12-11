# Mac 管家 1.0.0 · 公开测试版

独立 macOS 应用，内置 Mole 引擎，无需另装 Mole、Homebrew 或开发工具。

## 下载与安装

1. 下载下方 Assets 中的 **MacCaretaker-1.0.0-arm64.dmg**（Apple Silicon）或 **MacCaretaker-1.0.0-x86_64.dmg**（Intel），不是 Source code。
2. 双击打开，将 **MacCaretaker.app** 拖入 **Applications（应用程序）**。
3. 从“应用程序”启动“Mac 管家”；安装后可推出映像。升级前先退出旧版，再替换 App。

[Apple Silicon 下载](https://github.com/terrencebupt/MacCaretaker/releases/download/v1.0.0/MacCaretaker-1.0.0-arm64.dmg) · [Intel 下载](https://github.com/terrencebupt/MacCaretaker/releases/download/v1.0.0/MacCaretaker-1.0.0-x86_64.dmg)

适用 Apple Silicon（M 系列）和 Intel，目标 macOS 14+；核心验证环境为 macOS 26，最低系统及完整界面交互仍待验收。

**尚未经过 Developer ID 签名与 Apple 公证。** 如果首次打开受阻，仅在确认来自本仓库且信任此版本后，参考 [Apple 官方说明](https://support.apple.com/zh-cn/102445)，在尝试打开后到“系统设置 → 隐私与安全性”查看“仍要打开”选项。不要关闭整体系统安全保护；若提示损坏或恶意软件，请停止并反馈。

## 使用

- **空间清理**：选择类型与目录 → 扫描预览 → 逐项勾选 → 确认移至废纸篓。
- **应用管理**：搜索 → 预览卸载 → 核对应用本体和缓存 → 确认。保留偏好、账号及共享数据。
- **操作记录**：查看结果并恢复；不覆盖原位置同名文件。
- **磁盘分析**：选择目录、下钻、查找大文件或在 Finder 定位。
- **实时状态与设置**：查看 CPU / 内存等数据，调整采样和菜单栏开关。
- **系统维护**：阅读说明后执行固定单项任务。

首次清理建议使用 DMG 附带的测试样本。移至废纸篓通常不立即释放空间，应用不会永久删除或自动清空废纸篓。

[完整安装与使用说明](https://github.com/terrencebupt/MacCaretaker#下载与安装) · [人工测试清单](https://github.com/terrencebupt/MacCaretaker/blob/main/docs/MANUAL_TEST.md)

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

## 校验与验证范围

同时下载 DMG 和 `.sha256` 文件，在下载目录执行：

```sh
shasum -a 256 -c MacCaretaker-1.0.0-<arch>.dmg.sha256
```

通过核心/清理/生命周期测试、真实引擎连续采样、自建样本的 macOS 废纸篓移动和恢复，以及安装映像完整性与本地签名校验。完整 UI 流程、干净机器和最低系统仍待人工测试。不含管理员提权、自动更新或全量系统优化。

本次安装包对应应用代码 `307a3fc`，发布提交仅补充下载使用文档及校验文件生成方式。DMG 包含上游 Mole 1.53.0 源码和开源许可。
