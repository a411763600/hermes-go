# Android V0.1.1 技术预览

[返回项目](../README.md) · [APK 构建记录](https://github.com/a411763600/hermes-go/actions/workflows/android.yml) · [模拟器检查记录](https://github.com/a411763600/hermes-go/actions/workflows/smoke.yml)

本次 Android 更新加入自签名 HTTPS 的证书核对、应用内密码登录和分步连接诊断。[下载预览版](https://github.com/a411763600/hermes-go/releases/tag/v0.1.1-preview.1)。本次签名与 V0.1 不同，请先保存未发草稿、卸载旧预览版，再安装新版。

## 首次使用

- 建议先选「先试试本地演示」。三个示例问题点一次填入输入框，点发送后逐步显示固定回复。可停止、复制、打开历史、搜索标题、切换会话或新建。演示和真实服务各有独立的聊天状态。
- 真实环境需要一个已部署的 [nesquena/hermes-webui](https://github.com/nesquena/hermes-webui) 及可运行的 Agent 和模型。先用手机浏览器确认地址可达。若服务只监听电脑回环地址，手机不能直接访问。推荐上游的[私网与反向代理指南](../upstream/webui/docs/remote-access.md)。
- 地址支持 HTTPS 和路径前缀。明确填写 `http://192.168.1.10:8787/` 这类局域网地址会二次确认。示例 IP 和端口需替换成你自己的地址。HTTP 本身没有传输加密，只应在受信私网测试。公网上请使用 HTTPS，不要暴露未鉴权的服务。
- 对系统信任的 HTTPS 和已确认的局域网 HTTP，登录通过原版网页完成。顶层页面仅允许相同协议、主机和端口，暂不支持跨站 OIDC 跳转。没有附带试用模型、服务器或任何登录凭据。
- 进入后默认显示新对话，只有发送时才向服务器请求创建会话。历史抽屉显示当前配置的常规 WebUI 会话，按标题做本地筛选。单次请求最近 100 条上游记录，工具内部消息会过滤，较长历史及完整内容请看 WebUI。
- 服务器返回审批或追问时，点聊天页右上角「WebUI」使用原有功能。如果内嵌网页已有未发草稿、待上传文件或未保存编辑，App 会保留原状态，需手动选中目标对话。切换到内嵌网页会停止本地订阅，只有明确点「停止生成」才请求服务器取消任务。
- 一旦发送状态不明，先在历史或原版页面确认进度，或下拉刷新。断线后 App 尝试按游标恢复并校正服务器快照，不承诺在 Android 杀进程后持续执行本地代码。离开会话不代表服务器上的任务已取消。

## 自签名 HTTPS

浏览器保存的信任例外不会自动传给 App。只有在你管理的服务器明确使用自签名 HTTPS 时，才执行以下步骤。普通网站意外出现证书错误时，应先联系管理员修复证书。

1. 从服务器管理端导出当前站点的**公开证书**，或在服务器上对配置使用的证书文件运行 `openssl x509 -in server.crt -noout -fingerprint -sha256`。请将文件名换成实际路径。不要导出私钥或携带私钥的 PFX、P12 文件。
2. 在 App 输入带协议和端口的首页地址。出现「核对服务器证书」时，选「从文件导入证书」并选择单张 PEM 或 DER 公开证书（不超过 32 KiB），或粘贴管理端指纹的 64 个十六进制字符，保留冒号也可以，点「导入并连接」。请勿直接照抄 App 展示的指纹作为核验依据。
3. 验证成功后，按提示输入 **WebUI 网页登录密码**。登录成功即可在 App 内使用历史、发送消息、查看流式回复和停止生成。高级功能从「WebUI」进入系统浏览器，浏览器单独验证站点、登录和选择会话。
4. 返回连接页或结束进程后，该连接的登录会话不再保留。下次连接同一主机和端口时，App 会核对已保存的指纹。更换证书后须重新从管理端确认。多个端口需要分别核对。

![Android 15 模拟器显示核对证书、密码登录和对话界面](android-connection.png)

图中地址、证书和回复来自临时测试服务。小屏手机返回连接页时如果键盘遮挡了按钮，可以直接按键盘上的前往键，或先收起键盘。

| 诊断停在 | 建议检查 |
| --- | --- |
| 网络连接 | 手机网络、域名、地址、端口和服务是否在线 |
| 证书验证 | 与管理端核对完整指纹，并检查手机时间、证书有效期和证书覆盖的域名或 IP。错误的域名或过期证书需要在服务端修复 |
| WebUI 识别 | 确认填写最终首页和正确的反向代理路径。自签名连接不会自动跟随 HTTP 重定向 |
| 登录状态 | 确认服务器启用了密码登录，使用网页密码。遇到请求过于频繁的提示请稍后再试 |

## 数据与限制

| 事项 | V0.1.1 行为 |
| --- | --- |
| 保存范围 | Flutter 偏好保存上次成功连接的地址及已确认的公开证书指纹。自签名登录凭据和聊天草稿限当前连接内存。原 WebView 按 Android 和服务端策略保存 Cookie、网站数据和缓存 |
| 清除方式 | 连接页右上角清除最近地址、所有已核对的证书指纹和 App 的 WebView Cookie。系统浏览器需单独注销。彻底清除网站缓存和存储请使用系统设置的清除应用数据。不会删除服务端对话 |
| 会话与密钥 | 应用内网页桥直接使用网页同源请求，不导出认证 Cookie、模型密钥或 CSRF 值。只连接你信任的 WebUI |
| 功能范围 | Flutter 处理文本对话、停止、Markdown、复制、历史抽屉、标题搜索和草稿。模型与工作区遵循服务端默认值和会话配置。待办、看板、技能等继续在网页操作 |
| 仍待验证 | 真机软键盘、不同 Android WebView、真实服务器与其他 WebUI 版本、长任务及断线、代理路径和登录差异。预览版没有原生语音、附件或后台通知，网页入口也不等于系统权限和下载链路已经可用 |
| 版本 | Android 包名 `io.github.a411763600.hermesgo.preview`，最低 API 26。使用 GitHub 临时运行器的测试签名，适合内部验证。不同构建可能使用不同密钥，不能保证覆盖安装。正式版应改用持久签名及独立应用 ID |

## 构建与验证

APK 只在 GitHub Actions 生成。首次发布前不应把第三方密钥、服务器地址、用户对话或个人签名文件提交到仓库。

1. [Android preview](../.github/workflows/android.yml) 在影响应用的提交推入 main 或手动触发后，检出 Flutter 3.50.4 并核对提交，使用 Temurin JDK 21、Java 17 编译目标、锁文件、测试及 Android release 构建。
2. 工作流以 `apksigner verify` 验证测试签名，并输出最低系统版本、应用 ID、支持的架构和 SHA-256。Actions 工件保留 14 天，指定预览版另通过私有仓库 Releases 提供。
3. [Android emulator check](../.github/workflows/smoke.yml) 可手动指定构建运行 ID。它下载相同 APK，校验摘要、在 GitHub Android 15 虚拟设备上安装，连接仅在该运行器可见的 [固定测试服务](../ci/fixture.py)。运行结果请查对应记录。该服务只返回固定文本与测试 Cookie，不会接触真实 Agent 或用户账号。
4. [桥接测试](../tests_js/bridge.test.cjs) 还从本仓库上游快照读取原始页面 CSRF 处理逻辑，覆盖断线、重复事件、发送不重试及登录过期。[Flutter 测试](../test) 覆盖状态、输入、草稿、深浅色、历史与连接页。自动化测试数与正式版功能计数是两套指标。

## V0.1.1 验证记录

[构建 52422422308](https://github.com/a411763600/hermes-go/actions/runs/52422422308) 完成静态分析、49 项 Flutter 测试、15 项 JavaScript 测试和 Android v2 签名验证。APK 包含 arm64-v8a、armeabi-v7a 与 x86_64，大小 55,728,283 字节。SHA-256 为 `9e970ea0add85623498238d43e699cb6735cff0bb66fb19184c92c8d85a340a1`。

[独立换证测试](../ci/certificate_rotation_test.dart) 在同一地址和端口更换测试服务证书。之前通过核验的客户端和新的重连请求均在发送 HTTP 数据前被阻止。可用 `flutter test --no-pub ci/certificate_rotation_test.dart` 复查。

## V0.1 验证记录

[构建 52268638387](https://github.com/a411763600/hermes-go/actions/runs/52268638387) 完成 22 项 Flutter 测试、14 项 JavaScript 桥接测试和 Android 打包。APK 使用 v2 测试签名，包含 arm64-v8a、armeabi-v7a 与 x86_64，文件大小 54,433,291 字节。

[Android 15 模拟器运行 52272558006](https://github.com/a411763600/hermes-go/actions/runs/52272558006) 使用同一 APK。模拟器成功连接带测试 Cookie 的模拟服务，发送一条消息并接收流式回复，打开网页后再返回 Flutter 同一会话。计数为发送 1 次、流订阅 1 次、打开网页会话 1 次、读取快照 2 次。此验证不涉及真实模型、真实用户登录或实体手机。

![Android 15 模拟器中的连接、聊天、切换网页和返回会话过程](android-emulator.png)

SHA-256 为 `3c42129d2bd591532f86a50d8cb1289e1138696d00d166b9521fe6f30470725f`。

## 原版接口检查

本次分别在 WebUI v0.52.797 和 f9245dd 的独立快照上运行 [check_webui.py](../ci/check_webui.py) 与 [check_webui.cjs](../ci/check_webui.cjs)。两个版本都通过服务识别、读取会话列表、新建空会话和读取同一会话四项校验。使用的是真实 WebUI 请求处理器与页面请求包装逻辑，浏览器环境由 Node 模拟。未调用任何真实模型，也没有测试用户自己的登录信息。

要复测当前源码，在仓库根目录运行 `python -B ci/check_webui.py`。测试依赖 Python 3.11–3.13、WebUI 的 [Python 依赖](../upstream/webui/requirements.txt) 和 Node.js 22 或更高版本。服务仅监听本机随机回环端口，使用隔离的临时目录，在测试完成时关闭。请仅在已审核的上游快照上执行。

自签名连接另用 `flutter test --no-pub ci/check_private_test.dart` 校验，需将 Python 和 OpenSSL 1.1.1 或更高版本加入 PATH。测试临时生成证书和密码，用原版请求处理器验证证书、登录、Cookie、CSRF、列表、新建与读取。WebUI v0.52.797 和 f9245dd 均已通过这项测试。不会启动模型。Flutter 常规 TLS 单测也需要 OpenSSL。

## 上游变更如何处理

上游合并按[升级文档](upgrade.md)进行。升级 WebUI 后，先看 `static/index.html` 的同源请求包装、`api/routes.py` 的认证和会话响应、SSE 事件及 `loadSession` 接口是否改变。网页适配集中到 [hermes_bridge.js](../assets/hermes_bridge.js) 和 [WebApi](../lib/web_api.dart)，自签名连接同步检查 [PrivateSession](../lib/private_session.dart) 和 [PrivateApi](../lib/private_api.dart)。每次升级都跑两条路径的自动化测试，再连接当前版本和候选版本的测试服务核验真实模型行为。

## 真机验证清单

- [ ] 原版密码登录成功，注销后无法读取旧会话，新配置下没有旧草稿。
- [ ] 中文连续输入、换行、长内容滚动、深浅色、停止与再次发送均可操作。
- [ ] 手机切网或锁屏后，恢复原会话能看到正确结果，服务端每次发送仅启动一轮任务。
- [ ] 触发安全的测试审批，切入原版网页完成操作，回到聊天看到同一会话和最终结果。
- [ ] 确认部署的 WebUI 版本、Agent 版本和系统 WebView 版本，记录复测差异。
