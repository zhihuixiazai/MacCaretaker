# 内置引擎骨架

当前清单明确标记 unavailable，不复制本机 Homebrew 二进制，不下载或执行未经锁定的上游代码。

下一阶段：锁定 Mole 1.53.0 的确切源码提交及校验值，审计构建依赖和许可证，从源码构建 arm64 的 status-go、analyze-go，再增加脚本适配层。

产物放入 Engine/Artifacts/（不入库）。构建脚本将其复制到 App 的 Contents/Helpers；仅当两个组件齐全并通过集成验证后，才将清单 state 改为 ready。不得只改状态伪装引擎已就绪。
