# Mac 管家（暂定名）

基于 Mole CLI 的中文 macOS 图形化管理工具。当前已实现首批只读功能与本地安装包。

目标是内置引擎、可从 Finder 独立启动的 macOS App，使用者无需另外安装 Mole 或 Homebrew。

## 项目文档

- [产品需求文档（PRD）](docs/PRD.md)：阶段范围、页面流程、实现边界与验收标准。
- [技术方案](docs/TECHNICAL_DESIGN.md)：原生 App 架构、内置引擎、权限、打包与开发顺序。

## 产品方向

- 查看系统状态、磁盘占用、应用列表和操作历史。
- 后续提供清理计划预览、精确选择和执行结果。
- 拟采用 SwiftUI 原生界面与 Mole 命令适配层。

## 开发顺序

1. 接通只读查询，处理权限不足和数据不可用状态。
2. 完善结构化计划与精确执行接口，再开放清理操作。
3. 增加维护任务、保护规则和菜单栏监控。

## 版本管理

- 主分支：`main`。
- 功能分支：`feat/<功能名>`；修复分支：`fix/<问题名>`。
- 每个提交聚焦一个完整改动，提交前检查差异。
- 不提交密钥、个人扫描结果、运行日志及构建产物。

## 上游

- Mole CLI：https://github.com/tw93/Mole
- 官方 Mac 应用：https://mole.fit

本项目尚未引入上游源码，也尚未确定自身发布许可证。

## 当前版本：0.3.0 人工测试版

已接入内置引擎的系统状态与目录分析，以及原生应用列表和本 App 操作记录。支持目录下钻、取消扫描、应用搜索和 Finder 定位；新增清理与卸载计划、按项移至废纸篓、保护目录、CPU 趋势和记录导出；不永久删除或执行系统维护。

## 构建与运行

Apple Silicon、macOS 14+；本机已验证 macOS 26，最低系统仍待实机验证。

```sh
./Scripts/build-engine.sh
./Scripts/build-local.sh
open build/MacCaretaker.app
```

首次构建需要联网获取锁定的源码、Go 编译器和模块。无需系统 Homebrew；运行时无需编译工具或网络。模块代理连接不畅时可设置 `GOPROXY=https://goproxy.cn,direct`。

完整 Xcode 可打开 `MacCaretaker.xcodeproj` 与共享 Scheme；需先构建引擎。当前环境仅验证了 Command Line Tools 构建，Xcode 构建尚未验收。

```sh
./Scripts/smoke-test.sh   # 不依赖 Swift Testing 的核心检查
./Scripts/package.sh      # build/MacCaretaker-0.3.0-arm64.dmg
```

Swift Testing 套件在带该模块的 Xcode 工具链下运行 `./Scripts/test.sh`。当前使用本地临时签名，未做 Developer ID 分发签名或公证。

源码锁定与许可见 [引擎说明](Engine/README.md)；功能和验证范围见 [开发状态](docs/DEVELOPMENT_STATUS.md)。

人工验收请参照 [测试清单](docs/MANUAL_TEST.md)。DMG 附带惰性样本；先复制到个人目录测试。
