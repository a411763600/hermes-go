# Hermes Go

面向 Android 和 iOS 的 Hermes WebUI 移动端项目。目标是让手机连接已有的 Hermes WebUI 服务，采用简洁的对话界面，并让每个平台都能完成至少 95% 的基准功能。

当前阶段为可行性评估。仓库保存可追溯的上游源码，尚未构建或发布 Hermes Go 安装包。

## 评估结论

**建议先复用 Android 和 iOS 原生容器，通过 WebUI 扩展打磨聊天、历史与输入体验。** 在可管理自托管服务器的前提下，先用 4–7 人日验证文件、语音、断线恢复和审批。双端达到预期功能覆盖的初估总量为 40–65 人日，包含验证阶段。工期、运行兼容性和实际覆盖率待确认。

| 文档 | 用途 |
| --- | --- |
| [立项评估](docs/assessment.md) | 四条技术路线、移动界面目标、工期成本、授权和上架条件 |
| [功能验收表](docs/features.md) | 149 项候选场景附源码依据，每端至少 142 项通过且 27 项核心全过 |
| [上游升级与回退](docs/upgrade.md) | 版本账本、可复现的合并命令、回退演练和发布检查 |

## 代码来源

| 目录 | 项目 | 在本项目中的用途 |
| --- | --- | --- |
| [upstream/webui](upstream/webui) | [nesquena/hermes-webui](https://github.com/nesquena/hermes-webui) | Web 前端、后端协议和功能验收基准 |
| [upstream/android](upstream/android) | [hermes-webui/hermes-android](https://github.com/hermes-webui/hermes-android) | Android 原生容器参考 |
| [upstream/ios](upstream/ios) | [hermes-webui/hermes-swift-ios](https://github.com/hermes-webui/hermes-swift-ios) | iPhone 原生容器参考 |

三个目录通过 Git subtree 独立引入，正常克隆即可获得完整快照。各自的 MIT 许可、版权声明与第三方声明随源文件保留。Hermes Go 为独立项目，与上游分别发布。

本次已将 WebUI 从 `v0.52.797` 升级到 `f9245dd`，从 GitHub 重新克隆并验证了升级与回退。日后自有代码应与三个上游目录分开存放。同步源码不会修改已部署的服务器。
