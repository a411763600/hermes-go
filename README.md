# Hermes Go · Android

用 Flutter 在手机上与自己的 [Hermes WebUI](https://github.com/nesquena/hermes-webui) 对话。聊天、历史抽屉和输入区由 Flutter 绘制，右上角的 **WebUI** 打开同一台服务器的原版页面。现阶段只开发 Android。

![聊天首页、图片预览和全屏查看](docs/android-images.png)

*Android 15 模拟器截图，使用本地测试服务及项目图标作为示例图片。*

回复生成时可从侧栏切换会话或新建对话，切回后同步进度。侧栏的 **使用统计** 可查看费用、Token 趋势、模型排行和活跃时段。

点击问题下方的步骤栏可以查看工具执行记录。命令、文件路径和结果取决于 WebUI 实际返回的数据，详见[执行记录](docs/android-preview.md#执行记录)。

点击输入框的麦克风使用[语音输入](docs/android-preview.md#语音输入)。默认转成可编辑文字，录音面板可开启自动发送。需要 WebUI 报告本地转写可用。

## 试用 V0.1.7

1. 从 [GitHub Releases](https://github.com/a411763600/hermes-go/releases/tag/v0.1.7-preview.1) 下载本项目的 Android 预览版 APK。需使用能访问私有仓库的账号。支持 Android 8.0 及以上，建议使用更新的 Android System WebView。
2. 打开后可以点 **先试试本地演示**。演示仅使用预置文本，不会请求模型。关闭演示后清空示例会话。
3. 真实连接请填写手机浏览器可以直接打开的可信 WebUI 首页，例如 `https://hermes.example.com/` 或带路径前缀的地址。省略协议默认使用 HTTPS。不要填写模型 API、Agent Gateway、管理员 Dashboard、带口令或令牌的链接。
4. 首次连接[自签名 HTTPS](docs/android-preview.md#自签名-https) 时，逐组比对 App 与服务器管理端显示的完整 SHA-256 指纹。完全一致后点 **信任此证书并继续**，无需输入指纹。也可导入管理端提供的公开证书。以后 App 会自动核验同一主机和端口上的证书，换证时会暂停连接，要求重新核对。
5. 在 **登录 Hermes WebUI** 页面输入网页密码。可选 **记住密码** 或 **下次自动登录**。使用系统信任证书的 HTTPS 站点可从网页登录页上方切换到 App 内登录。
6. 点击顶部模型名选择模型。可按模型名、ID 或供应商搜索。已有会话的模型由服务器保存，最近一次选择也用作本机同站点、同配置的新对话默认值。
7. 点击模型名下方的 **累计 Token** 查看该会话总量和输入、输出、缓存明细。单按返回留在聊天，2 秒内再按一次退到后台。
8. 回复中的生成图片会显示为缩略图。点开后可双指缩放、拖动，按返回键回到原会话。图片不可用时可点重试。
9. 从左上角查看历史、搜索标题或新建对话。遇到审批和追问时点 **WebUI**。使用 App 内密码登录的连接会在系统浏览器单独打开原版网站，需独立验证证书和登录。网络中断或发送结果不明确时，先刷新会话确认结果。App 不自动重发消息。

**预览限制**　使用测试签名，后续构建如签名不同，需要卸载旧版再安装，先保存尚未发送的草稿。暂未实现原生通用附件上传、语音回放、独立审批卡和系统推送。WebUI 高级面板按服务器能力提供，跨站登录、下载和权限交互仍需适配。95% 是正式版验收目标，当前没有实测覆盖率。

## 项目指南

| 文档 | 用途 |
| --- | --- |
| [Android 预览版说明](docs/android-preview.md) | 连接、数据边界、功能限制、构建和验证方式 |
| [功能验收表](docs/features.md) | 149 项候选场景附源码依据，正式版目标至少 142 项且 27 项核心全过 |
| [上游升级与回退](docs/upgrade.md) | 三个上游目录的版本、合并命令和回退演练 |
| [初始双端评估](docs/assessment.md) | 早期路线比较与估算，当前已选择 Android 优先、Flutter 聊天与网页混合方案 |

## 代码边界

- [lib/](lib) 维护 Flutter 界面、会话状态、连接和生命周期。原生工程在 [android/](android)。
- [assets/hermes_bridge.js](assets/hermes_bridge.js) 负责同源请求、网页会话切换和 SSE 事件转换。无需安装服务器扩展。
- [证书验证](lib/certificate.dart)、[独立登录](lib/private_session.dart)和[原生聊天接口](lib/private_api.dart)处理经用户核对的自签名 HTTPS。两条连接路径共用 Flutter 聊天界面和会话控制器。
- [test/](test)、[tests_js/](tests_js)、[ci/](ci) 分别包含 Flutter 测试、桥接测试和模拟服务端到端检查。
- [upstream/webui](upstream/webui)、[upstream/android](upstream/android)、[upstream/ios](upstream/ios) 为独立 Git subtree，保留上游 MIT 许可和第三方声明。三个参考目录均未作为完整应用打包进 APK。同步源码不会修改用户服务器。

Hermes Go 为独立项目，与上游分别发布。
