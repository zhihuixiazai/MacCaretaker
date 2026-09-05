# Mac 管家（暂定名）

基于 Mole CLI 的中文 macOS 图形化管理工具。当前处于项目初始化阶段。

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

## 构建与运行

首版骨架支持 Apple Silicon、macOS 14+。当前引擎明确处于待集成状态，页面不执行扫描或删除。

使用现有 Apple Command Line Tools 即可构建本地开发 App：

```sh
./Scripts/build-local.sh
open build/MacCaretaker.app
```

安装完整 Xcode 后，可打开 `MacCaretaker.xcodeproj`，选择共享的 `MacCaretaker` Scheme 运行。当前使用本地临时签名，未做 Developer ID 分发签名或公证。

核心模块测试：

```sh
./Scripts/test.sh
```

`Engine/README.md` 说明后续引擎集成步骤。当前只建立清单、加载校验和构建资源路径，未引入上游源码与二进制。

当前 Command Line Tools 环境缺少 Swift Testing 模块；可运行 `./Scripts/smoke-test.sh` 完成不依赖该框架的核心验证。完整测试套件需带 Swift Testing 的 Xcode 工具链。
