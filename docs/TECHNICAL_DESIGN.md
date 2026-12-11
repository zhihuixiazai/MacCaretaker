# Mac 管家技术方案

版本：0.1 · 日期：2026-09-05 · 状态：开发基线，尚未实现

## 1. 目标与决定

交付可拖入 Applications、双击启动、从 Dock 独立操作的原生 macOS `.app`。使用者无需 Codex、终端、Homebrew、Go 或 Python，也无需预先安装 Mole。核心功能离线运行。

| 项目 | 决定 |
| --- | --- |
| 界面 | SwiftUI；必要时使用 AppKit 接入 Finder、目录选择与窗口行为 |
| 语言与并发 | Swift 6，async/await 与 actor；界面状态在 MainActor 更新 |
| 系统目标 | macOS 14+；支持 Apple Silicon arm64 与 Intel x86_64 |
| 引擎 | 随 App 打包固定版本的 Mole CLI 组件与项目适配代码 |
| 工程 | Xcode App target + 本地 Swift Package 承载核心逻辑 |
| 分发 | 首版 `.app`，对外分发提供签名、公证的 DMG；不走 Mac App Store |
| 权限 | 主应用普通用户运行；不启用 App Sandbox，保留 Hardened Runtime；系统隐私限制仍有效 |
| 数据 | 本地配置、缓存与操作历史；无服务端 |

最低系统版本是产品支持目标，需用该版本的实际系统验收全部内置二进制后才能声明支持。开发工具版本在首个可复现构建时锁定。

## 2. 架构

```mermaid
flowchart TD
    UI[SwiftUI 页面与 ViewModel] --> S[应用服务：状态、扫描、应用、历史]
    S --> E[EngineClient：协议映射与能力检测]
    E --> P[ProcessRunner：普通用户子进程]
    P --> M[App 内置 Mole 组件]
    S --> L[本地配置与历史存储]
    S --> F[AppKit：Finder、目录选择、废纸篓]
    S -.后续特权任务.-> H[XPC + 受限权限 Helper]
```

- UI 只接收业务模型，不依赖 Mole 的字段或终端输出样式。
- EngineClient 隔离上游版本变化，并支持模拟引擎用于界面开发。
- ProcessRunner 统一处理启动、输出、退出、超时、取消和错误。
- V0.1 不安装常驻服务或管理员 Helper；关闭应用后结束采集子进程。
- 窗口关闭后默认停止采集；菜单栏常驻在 V0.3 作为用户主动开启的能力。

## 3. 内置引擎与独立运行

### 3.1 获取和打包

以已核实的 Mole 1.53.0 为初始候选基线，在集成阶段解析并记录准确 tag、commit、源码校验值及构建工具版本。构建从固定源码生成产物，不从开发机 Homebrew 目录直接复制成发布依赖。

保留所需 shell 库及脚本，并构建匹配目标架构（arm64 或 x86_64）和最低系统版本的 Go 组件。Go 仅为开发依赖，最终交付编译后的可执行文件。

建议包结构：

```text
MacCaretaker.app/Contents/
  MacOS/MacCaretaker
  Helpers/analyze-go
  Helpers/status-go
  Resources/Mole/                 # 固定版本脚本、库和适配入口
  Resources/EngineManifest.json  # 上游版本、协议版本、能力清单
  Resources/ThirdPartyNotices/
```

Mach-O 工具放在适合嵌套代码签名的位置；脚本作为受应用签名封装的资源。上游依赖相邻文件布局的入口需通过受版本控制的补丁适配，不依赖可写 App 内容或临时自更新。

### 3.2 依赖审计

逐个审查命令使用的外部工具：macOS 自带工具使用绝对路径；`brew`、`fd` 等额外工具只作为可选能力。缺少 Homebrew 时仍能列出普通应用；Homebrew 专属管理功能标记不可用。若发现必需的非系统工具，应随包提供或替换实现，不能静默要求用户安装。

发布 App 的运行时 PATH 不包含开发机工具链；不读取用户 shell 启动文件，不下载可执行代码，不调用 `mo update` 修改内置引擎。引擎跟随整个 App 一起升级。

已有 Homebrew Mole 仅用于开发对比，不作为正式默认引擎；App 不修改其安装与配置。历史可在用户主动选择后读取已有 Mole 记录，并明确标注来源。

### 3.3 独立运行验收

在未安装 Mole、Homebrew、Go 的干净用户环境，断网并从 Finder 启动 App，完成状态查询、应用枚举和指定目录分析。必须使用签名后的真实 `.app` 测试，不能只在终端或 Codex 环境验证。

## 4. 命令与数据协议

V0.1 复用 JSON 接口：状态快照、状态 NDJSON 流、磁盘报告、应用列表、历史。直接调用内置 Go 工具处理状态和分析；应用列表等调用经审计的脚本入口。所有输出均由适配层转换。

项目业务模型：

| 模型 | 关键字段 |
| --- | --- |
| EngineCapabilities | engineVersion、protocolVersion、supportedFeatures |
| SystemSnapshot | collectedAt、CPU/内存/磁盘/网络、指标有效性、stale |
| DiskReport | root、entries、sizeBytes（可空）、completion、warnings |
| InstalledApplication | id、bundleID、path、name、source、sizeBytes（可空） |
| OperationRecord | id、时间、类型、来源、状态、逐项结果、实际空间变化 |
| CleanupPlan（V0.2） | planID、engineVersion、创建时间、目标身份、动作、预计大小 |

数值统一使用字节、秒等基础单位，格式化留给 UI。上游缺失、未知或不可用字段不填 0；不把格式化大小字符串当作精确字节数。解码允许新增字段，对缺失必要字段报告协议不兼容。

ProcessRunner 要求：

- 通过 Foundation Process 使用固定 executableURL 和参数数组；脚本通过 `/bin/bash` 加脚本路径启动，不拼接 `sh -c`。
- stdout 与 stderr 同时持续读取，避免管道堵塞；JSON 与诊断分别处理。
- NDJSON 按行增量解码，有输出缓冲上限；畸形行作为协议异常上报。
- 普通查询设可配置超时，长扫描展示未知进度并允许取消，不能虚构百分比。
- 取消先请求退出，再在宽限期后结束本任务进程；脚本子进程树必须一起回收，不按名称杀进程。
- 同时最多一个重扫描、一个状态采集器；未来删除任务串行。
- 持续状态初始采用 2 秒采样，页面不需要时停止；失败采用有限重试与退避。

应用统一错误分类：引擎缺失、协议不兼容、权限不足、超时、用户取消、执行失败、部分成功。显示可操作的中文说明，并保留诊断信息。

## 5. 清理执行扩展（V0.2）

现有 `clean` 不支持按界面勾选项精确执行。项目采用固定上游源码加小范围补丁的方式，扩展非交互结构化入口，复用已审查的规则；不通过模拟终端按键实现正式清理。

新增协议是项目能力，不能当作上游既有参数：

1. `scan`：输出 planID 和候选项目，记录路径、资源身份、动作、权限及保护原因。
2. `execute`：只接受 planID 和选中 itemID，不接受来自 UI 的任意 shell 命令。
3. `events`：输出开始、进度、逐项结果及结束事件。

执行器保存并重新校验计划；检查文件身份、符号链接、允许根目录、活动状态、引擎版本与保护规则。对递归目标采用避免链接跟随及路径替换的文件操作；无法保证安全的目标跳过。不能只比较字符串路径就永久删除。

普通用户文件优先使用 macOS 废纸篓 API；永久删除有独立动作标识。禁止将整个 `mo clean` 作为选中项目的替代操作。清理缓存与记录也属于操作，应纳入结果说明。

本阶段先支持用户目录范围，管理员任务可延期；不让缺少特权 Helper 阻塞普通功能。

## 6. 权限与特权任务

目录选择使用 NSOpenPanel，Finder 定位使用 NSWorkspace。按需说明受限位置的访问要求，不在首次启动强制要求完全磁盘访问。

完全磁盘访问、文件隐私授权和管理员权限是不同机制。应用签名、取消 App Sandbox 或以 root 运行都不意味着绕过 TCC。引擎子进程的权限归属必须在真实签名 App 下验证；无法继承所需访问时调整引擎进程结构，不要求用户给终端授权作为长期方案。

后续确有需要时引入原生 Helper，通过 SMAppService 管理后台服务并使用 XPC 通信。用户在系统界面批准相关服务；拒绝时普通功能继续可用。

Helper 必须验证连接方代码签名与身份、校验请求协议及操作授权，仅提供固定动作。独立校验目标和允许范围，不运行用户提供的脚本或任意命令，不以 root 执行整套 Mole；不从用户可写目录加载特权代码。Helper 的更新、注销和失败恢复作为同阶段验收内容。

## 7. 本地存储

- 偏好：UserDefaults，保存界面选项和扫描偏好。
- 项目配置与历史：`~/Library/Application Support/<bundle-id>/`，JSON 配置与按会话保存的 JSON 历史，使用原子写入及 schemaVersion。
- 扫描缓存：`~/Library/Caches/<bundle-id>/`；可清除、可过期，不作为执行依据。
- 诊断：OSLog，默认不输出完整个人路径；详细导出由用户发起。
- 不伪造 HOME 来隔离 Mole；通过引擎补丁显式注入配置、缓存、日志路径。真实扫描身份仍使用当前用户。

正式 bundle identifier 在首个 App target 创建时确定，此文中的占位符不是发布配置。

## 8. 工程布局

```text
App/                          # App 入口、页面、ViewModel、资源
Packages/MacCaretakerCore/     # 模型、服务、ProcessRunner、存储
Engine/                       # 固定版本清单、下载构建脚本、补丁
Tests/                        # 协议、进程管理、隔离目录执行测试
Scripts/                      # 构建、打包、签名与验证
Configuration/                # entitlements、构建配置
MacCaretaker.xcodeproj/
docs/                         # PRD 与技术方案
```

Xcode 工程纳入 Git，共享 Scheme；生成产物不入库。上游源码由锁定清单可复现获取，补丁入库，发布时保留对应源码和构建材料。界面先使用模拟数据开发，但模拟模式明确标识，验收使用真实引擎。

## 9. 构建、安装与更新

开发流程：构建固定引擎 → 执行核心测试 → 构建 Xcode App → 验证内置组件与架构 → 从 Finder 运行。

本机检查结果：Swift 6.3.3、arm64；当前开发目录为 `/Library/Developer/CommandLineTools`。这不等于确认完整 Xcode 已安装或已选用。应用工程阶段检查完整 Xcode、SDK 和签名身份，使用项目级 DEVELOPER_DIR 选择工具链，避免擅自改变全局配置。

本机自用构建可先用本地签名验证，不等同于可直接分发给其他电脑。对外分发流程：

1. 使用 Developer ID 对内置可执行组件和 App 从内到外签名，启用 Hardened Runtime。
2. 验证嵌套代码签名、权限声明及包内依赖，不能用递归强制签名掩盖布局问题。
3. 通过 Apple notarization 服务提交并检查结果，附加公证票据。
4. 制作并验证 DMG，完成下载隔离属性场景、拖入 Applications 和首次启动验收。

Developer ID 分发需要相应开发者账户和证书；凭证不写入仓库。首版手动替换整个 App 更新，不做自更新引擎；后台 Helper 未引入前可直接移除 App 卸载，用户数据保留策略另行提示。

## 10. 验证与实施顺序

| 里程碑 | 交付与验证 |
| --- | --- |
| M1：独立 App 骨架 | Xcode 工程、导航、内置引擎清单；Finder 启动且不依赖系统 Mole |
| M2：只读闭环 | 状态、应用、历史、磁盘报告；测试 JSON 缺字段、stderr 大量输出、超时与取消 |
| M3：首版打包 | 干净环境离线运行；目标 macOS 验收；无假数据、无残留子进程、无删除操作 |
| M4：普通清理 | 隔离测试目录验证选中范围、链接替换、过期计划、保护路径、部分失败与取消 |
| M5：维护与菜单栏 | 如确有必要加入 Helper，测试允许、拒绝、升级、注销与恢复 |

V0.1 性能目标：窗口尽快呈现，采集不阻塞主线程；仅按需重扫描。稳定采样后记录 CPU、内存和扫描耗时作为基线，再设有依据的性能阈值。

## 11. 尚待验证的事项

- Mole 固定版本完整依赖审计和最低 macOS 兼容性。
- 签名 App 启动脚本、Go 组件时的 TCC 行为。
- 清理协议扩展的上游补丁范围及长期维护成本。
- 公开发布的名称、bundle ID、签名身份与许可证安排。

以上不阻塞只读 App 骨架。项目尚未引入上游源码；引入时保留许可证和来源。Mole 仓库标注 GPL-3.0，公开发布包含修改引擎的版本前准备对应源码和构建说明，并确认整个分发方案；不假定进程隔离自动消除许可证义务。

## 12. 官方依据

- [Mole 源码与许可证](https://github.com/tw93/Mole)：引擎结构及功能依据。
- [Apple SMAppService](https://developer.apple.com/documentation/servicemanagement/smappservice)：后台辅助服务管理。
- [Apple App Sandbox](https://developer.apple.com/documentation/security/app-sandbox)：应用沙盒边界。
- [Apple notarization](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution)：外部分发公证流程。

本文描述技术决策与待验证目标，不表示 App、打包或授权流程已经实现。

## 13. 0.2.0 实施记录（2026-09-05）

已实现独立内置 status/analyze 引擎。为缩小运行依赖，应用列表改为原生枚举，历史仅记录本 App 行为，暂不使用 CLI 的应用列表与历史脚本。实时状态暂采用有取消能力的快照轮询（采集完成后 5 秒），NDJSON 持续流留待优化。源码、编译器与依赖已锁定校验，App 与内置组件采用本地签名；详细验证和缺口见 DEVELOPMENT_STATUS.md。

## 14. 0.3.0 人工测试版实现

本轮优先清理与卸载。采用独立原生 CleanupService 生成不可持久化的内存计划，避免把终端全量 clean 映射为局部勾选。范围为个人目录安装包、带项目标记的构建产物、精确 bundle ID 缓存及 Applications 直属第三方应用本体。

计划逐项记录完整目录元数据指纹（不读取文件内容）、UUID、大小与时间，10 分钟失效。执行检查最新保护规则、应用运行状态、路径与符号链接及指纹变化；普通用户调用 Foundation 废纸篓 API，不提权、不永久删除。此方案是可恢复移动，无法提供针对恶意并发文件替换的原子操作保证，因此不扩展到特权删除。缓存与应用元数据变化可能导致保守拒绝，应重新扫描。

自动验收使用注入的隔离移动函数；真实 Finder 废纸篓、界面交互由人工验收。未实现上游结构化清理补丁、系统维护 Helper、完整应用残留删除。应用只允许单主窗口，避免多个窗口同时执行相互冲突的计划。

## 1.0 实现补充

SwiftUI 共享 AppModel 驱动主窗口、Settings 与 MenuBarExtra。内置 status-go 通过 NDJSON 流输出，按到达数据拆行、限制行大小、取消并回收进程，最多三次失败重试。目录分析沿用有界子进程接口。

原生 CleanupService 生成不可默认选中的计划，执行前复核指纹、保护目录和运行应用。OperationJournal 以每操作独立 JSON 原子写入 pending，再调用系统废纸篓接口并记录目标路径。恢复验证来源、指纹及目标冲突；异常中断留下待核对状态，不推断操作成功。日志位于用户 Application Support 下。

MaintenanceTask 只允许固定系统工具和参数，写操作在界面确认后执行；不接收自由 shell 文本。偏好使用 UserDefaults，帮助 HTML 内置资源。原生编译脚本和 Xcode 工程包含 AppServices；核心包自动包含新增源文件。
