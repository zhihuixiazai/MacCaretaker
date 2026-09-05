# Mac 管家

独立运行的中文 macOS 原生管理应用，当前为 **1.0.0 本地版**。内置 Mole 引擎，无需用户安装 Mole、Homebrew 或编译工具。

## 功能

- 概览、持续系统监控、CPU 趋势与可选菜单栏状态。
- 磁盘目录分析、搜索、下钻、Finder 定位和所选文件清理预览。
- 安装包、项目产物及精确归属缓存清理；保护目录、逐项确认和取消。
- 应用本体与精确缓存卸载；保留偏好设置、文档和共享数据。
- 移至废纸篓、持久操作日志及恢复；恢复不覆盖同名项目。
- Quick Look 单项维护、Spotlight 状态及磁盘信息检查。
- 外观、采样间隔、扫描目录设置，本地指南与诊断导出。

## 构建与验证

Apple Silicon、目标 macOS 14+，当前实测环境 macOS 26。完整 Xcode、最低系统与干净机器仍需人工验收。

```sh
./Scripts/build-engine.sh
./Scripts/build-local.sh
./Scripts/smoke-test.sh
./Scripts/native-integration-test.sh
./Scripts/package.sh
```

首次引擎构建需联网；源码、Go 编译器及模块校验固定。网络代理可通过 GOPROXY 配置。原生集成测试会将程序自建的临时文件移至真实废纸篓再恢复。构建产物位于 `build/`；安装包为 `MacCaretaker-1.0.0-arm64.dmg`。完整 Xcode 可打开工程与共享 Scheme。

当前为本地临时签名，未做 Developer ID 签名及 Apple 公证，不含 Intel 版本。不提供管理员提权、永久删除、废纸篓清空、全量系统优化或自动更新。

## 文档与版本管理

- [产品需求](docs/PRD.md)
- [技术方案](docs/TECHNICAL_DESIGN.md)
- [开发及验证状态](docs/DEVELOPMENT_STATUS.md)
- [人工测试清单](docs/MANUAL_TEST.md)
- [使用指南](App/Resources/USER_GUIDE.html)
- [引擎来源及许可](Engine/README.md)

主分支 main；新分支使用 codex/ 前缀。不提交个人扫描结果、密钥和构建产物。上游为 https://github.com/tw93/Mole ，本项目不是其官方客户端；自身发布许可证尚未确定。
