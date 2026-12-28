# Hermes Go

面向 Android 和 iOS 的 Hermes WebUI 移动端项目。目标是让手机连接已有的 Hermes WebUI 服务，采用简洁的对话界面，并让每个平台都能完成至少 95% 的基准功能。

当前阶段为可行性评估。仓库保存可追溯的上游源码，尚未构建或发布 Hermes Go 安装包。

## 代码来源

| 目录 | 项目 | 在本项目中的用途 |
| --- | --- | --- |
| [upstream/webui](upstream/webui) | [nesquena/hermes-webui](https://github.com/nesquena/hermes-webui) | Web 前端、后端协议和功能验收基准 |
| [upstream/android](upstream/android) | [hermes-webui/hermes-android](https://github.com/hermes-webui/hermes-android) | Android 原生容器参考 |
| [upstream/ios](upstream/ios) | [hermes-webui/hermes-swift-ios](https://github.com/hermes-webui/hermes-swift-ios) | iPhone 原生容器参考 |

三个目录通过 Git subtree 独立引入，正常克隆即可获得完整快照。各自的 MIT 许可、版权声明与第三方声明随源文件保留。Hermes Go 为独立项目，与上游分别发布。
