# 功能继承验收表

[回到结论](assessment.md) · [查看升级流程](upgrade.md) · 依据 [WebUI f9245dd](https://github.com/nesquena/hermes-webui/tree/f9245dd16b57e7172013ef0708149242a052ac93)

**149 项候选验收场景，每端至少 142 项完整通过，标有 ✦ 的 27 项全部通过。** 142 / 149 ≈ 95.30%，141 / 149 ≈ 94.63%。两端各自计算，每端至多允许 7 项非核心缺口。当前两端均未实测，实际继承率待确认。已实现某个网页按钮或成功编译客户端都不能当作通过。

## 如何使用

- 先用指定版本和配置在原版 WebUI 上执行，确认预期，再在同一后端用两部手机分别复测。记录 WebUI、Agent、App 构建号、设备、系统、WebView 版本、网络、结果和证据。按编号关联录屏或缺陷，遮去个人会话与密钥。
- 一个编号表示一项可以独立验收的用户任务。入口、快捷键、手势、同义命令不重复计分。同一行的多种格式、操作或状态须全部满足才算通过。桌面拖动可由触控菜单完成。业务操作须在 App 内可达，系统登录、文档选择、授权、共享和上游本来就外开的链接可以跳转并返回。
- 结果填「通过」「部分」「失败」「阻塞」「待测」。只有「通过」进入分子。表内难度是采用双端原生容器并保留 WebUI 时的迁移判断。低表示以复测为主，中表示需要布局或状态适配，高表示涉及系统能力、跨应用流程、恢复机制或影响服务器数据的操作。
- 需要 OIDC、通行密钥、Gateway、Git、调度器、语音、Office、MCP、扩展或终端等前提时，使用具备对应能力的独立测试环境。无环境记录为「阻塞」。账号变更、公开分享、删除、恢复、服务启停与升级仅使用无隐私的可还原测试环境。禁止在真实业务服务上试验。
- 本表是基于源码的初版拆分。首次实测前需与原版各菜单再核对并冻结，漏项补入，错误项凭原版证据修订。同时保留旧版结果。排除服务器安装部署、无界面的内部 API、未实现的 RFC 和任意第三方插件自身的全部业务。保留插件加载、配置和入口。App 独有的配对、设备返回手势、后台切回体验与视觉检查另设验收，不能用来提高继承率。
- 上游条件限制须单列。例如 [原生 Windows 服务端没有交互终端](../upstream/webui/api/terminal.py#L27)，E23、E24 需在支持终端的服务器复测。仅文档出现且未确认操作入口的高级 Git 动作列为待确认。仓库浏览、工作树和检查点按已有界面计入。

## A 登录与身份

| 编号 | 验收场景 | 难度 | 依据 | Android | iOS |
| --- | --- | :---: | --- | :---: | :---: |
| A01 ✦ | 沿用当前服务器密码登录，重启 App 后遵守服务器会话有效期 | 高 | [README.md:279](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/README.md?plain=1#L279) | 待测 | 待测 |
| A02 ✦ | 退出后重新进入受保护页面，要求重新登录 | 中 | [index.html:1672](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/index.html#L1672) | 待测 | 待测 |
| A03 | 使用已配置的 OIDC 服务登录，并从认证页面回到原会话 | 高 | [README.md:285](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/README.md?plain=1#L285) | 待测 | 待测 |
| A04 | 注册、使用和移除通行密钥，在受支持的域名验证无密码登录 | 高 | [panels.js:13412](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/panels.js#L13412) | 待测 | 待测 |
| A05 | 按管理员配置修改密码或切换认证方式，受限项显示原因 | 中 | [index.html:1645](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/index.html#L1645) | 待测 | 待测 |
| A06 | 查看个人配置列表、当前模型及网关状态 | 低 | [panels.js:7402](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/panels.js#L7402) | 待测 | 待测 |
| A07 ✦ | 切换个人配置，历史、草稿、审批、技能和任务均归属正确 | 中 | [panels.js:7728](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/panels.js#L7728) | 待测 | 待测 |
| A08 | 创建或克隆个人配置，可填写自定义模型地址 | 中 | [panels.js:8170](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/panels.js#L8170) | 待测 | 待测 |
| A09 | 确认后删除测试配置，返回可用配置 | 中 | [panels.js:7600](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/panels.js#L7600) | 待测 | 待测 |

## B 对话、模型与工具

| 编号 | 验收场景 | 难度 | 依据 | Android | iOS |
| --- | --- | :---: | --- | :---: | :---: |
| B01 ✦ | 新建对话并正确打开空白输入区 | 低 | [routes.py:20669](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/api/routes.py#L20669) | 待测 | 待测 |
| B02 ✦ | 中英文输入、换行和发送，流式回复完整且只执行一轮 | 高 | [messages.js:2343](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/messages.js#L2343) | 待测 | 待测 |
| B03 ✦ | 断网、锁屏或退回后台后恢复进度，结果不重不漏 | 高 | [sse-streams.md:15](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/docs/sse-streams.md?plain=1#L15) | 待测 | 待测 |
| B04 ✦ | 停止正在进行的回复，随后可以正常续聊 | 中 | [boot.js:68](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/boot.js#L68) | 待测 | 待测 |
| B05 ✦ | 忙时排队，切换会话再返回，按原顺序发送 | 中 | [ui.js:268](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/ui.js#L268) | 待测 | 待测 |
| B06 ✦ | 编辑历史提问并从该处重新生成 | 中 | [ui.js:25569](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/ui.js#L25569) | 待测 | 待测 |
| B07 ✦ | 重试上一条回复，保留正确的会话分支 | 中 | [messages.js:2590](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/messages.js#L2590) | 待测 | 待测 |
| B08 ✦ | 切换提供商与模型，发送后再进入能核对所选模型 | 中 | [README.md:199](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/README.md?plain=1#L199) | 待测 | 待测 |
| B09 | 调整推理强度，验证支持和不支持该设置的模型 | 中 | [ui.js:8096](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/ui.js#L8096) | 待测 | 待测 |
| B10 | 选择本轮可用工具集，切换后显示真实状态 | 中 | [ui.js:8591](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/ui.js#L8591) | 待测 | 待测 |
| B11 ✦ | 展开、收起工具调用，读取参数和结果 | 中 | [README.md:204](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/README.md?plain=1#L204) | 待测 | 待测 |
| B12 | 区分子代理活动和主代理消息，查看正确的任务归属 | 中 | [README.md:205](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/README.md?plain=1#L205) | 待测 | 待测 |
| B13 | 展开并折叠可用的思考过程 | 低 | [README.md:208](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/README.md?plain=1#L208) | 待测 | 待测 |
| B14 ✦ | 在测试会话中允许或拒绝待审批操作，切换会话后不串单 | 高 | [routes.py:22677](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/api/routes.py#L22677) | 待测 | 待测 |
| B15 ✦ | 回复澄清请求并继续原任务，重复进入不重复提交 | 高 | [routes.py:19546](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/api/routes.py#L19546) | 待测 | 待测 |
| B16 | 查看上下文占用、用量及费用估算 | 低 | [README.md:219](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/README.md?plain=1#L219) | 待测 | 待测 |
| B17 | 在支持的提供商上查看并刷新配额 | 低 | [index.html:729](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/index.html#L729) | 待测 | 待测 |
| B18 | 斜杠命令联想、参数选择、取消和未识别指令转发 | 中 | [commands.js:15](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/commands.js#L15) | 待测 | 待测 |
| B19 | 压缩上下文并可继续对话，别名得到同一结果 | 中 | [commands.js:17](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/commands.js#L17) | 待测 | 待测 |
| B20 | 设置、暂停、恢复及清除目标 | 中 | [commands.js:29](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/commands.js#L29) | 待测 | 待测 |
| B21 | 中断当前任务并传入下一条指令 | 中 | [commands.js:31](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/commands.js#L31) | 待测 | 待测 |
| B22 | 向运行中的任务补充方向并验证反馈 | 中 | [commands.js:32](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/commands.js#L32) | 待测 | 待测 |
| B23 | 撤销上一轮，重新加载后结果一致 | 中 | [commands.js:35](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/commands.js#L35) | 待测 | 待测 |
| B24 | 发送旁路提问，原任务仍可继续 | 中 | [commands.js:36](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/commands.js#L36) | 待测 | 待测 |
| B25 | 启动后台任务并查询状态，结果回到正确的对话 | 中 | [commands.js:37](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/commands.js#L37) | 待测 | 待测 |
| B26 | 选择及应用角色设定 | 中 | [commands.js:25](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/commands.js#L25) | 待测 | 待测 |
| B27 | 在隔离测试服务核验自动审批开关、提示及恢复默认值 | 高 | [commands.js:41](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/commands.js#L41) | 待测 | 待测 |

## C 阅读、输入与多媒体

| 编号 | 验收场景 | 难度 | 依据 | Android | iOS |
| --- | --- | :---: | --- | :---: | :---: |
| C01 ✦ | 阅读 Markdown、表格和代码块，长行独立滚动，可复制 | 低 | [README.md:213](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/README.md?plain=1#L213) | 待测 | 待测 |
| C02 | 渲染 Mermaid 图，失败时仍可读取源码 | 中 | [ui.js:26322](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/ui.js#L26322) | 待测 | 待测 |
| C03 | 查看数学公式，窄屏可读 | 中 | [index.html:75](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/index.html#L75) | 待测 | 待测 |
| C04 | 打开回复中的网页和允许的本地媒体，能返回原对话 | 中 | [README.md:217](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/README.md?plain=1#L217) | 待测 | 待测 |
| C05 | 选择并引用一段消息，引用内容准确进入输入框 | 中 | [messages.js:856](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/messages.js#L856) | 待测 | 待测 |
| C06 | 从保存的提示词库插入文本 | 低 | [messages.js:909](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/messages.js#L909) | 待测 | 待测 |
| C07 ✦ | 按会话保存和恢复未发送的草稿 | 中 | [sessions.js:520](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/sessions.js#L520) | 待测 | 待测 |
| C08 | 按偏好把大段粘贴内容转为附件，可撤销选择 | 中 | [boot.js:3277](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/boot.js#L3277) | 待测 | 待测 |
| C09 ✦ | 文件选择、多附件上传和移除，发送后重新进入仍可访问 | 高 | [ui.js:28142](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/ui.js#L28142) | 待测 | 待测 |
| C10 ✦ | 拍照或选图发送，处理取消、拒绝权限和重选 | 高 | [index.html:649](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/index.html#L649) | 待测 | 待测 |
| C11 | 从系统剪贴板粘贴图片并发送 | 高 | [boot.js:3311](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/boot.js#L3311) | 待测 | 待测 |
| C12 ✦ | 录音转成可编辑文字，支持撤销，拒绝授权后仍能打字 | 高 | [boot.js:1142](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/boot.js#L1142) | 待测 | 待测 |
| C13 | 语音模式连续对话，来电或切后台后可以退出和恢复 | 高 | [boot.js:2077](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/boot.js#L2077) | 待测 | 待测 |
| C14 | 选用可用的朗读引擎，播放并停止朗读 | 高 | [EXTENSIONS.md:718](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/docs/EXTENSIONS.md?plain=1#L718) | 待测 | 待测 |
| C15 | 超长记录按需加载，跳转首尾并保持阅读位置 | 中 | [ui.js:2198](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/ui.js#L2198) | 待测 | 待测 |
| C16 | 用对话大纲定位历史提问 | 中 | [outline.js:1](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/outline.js#L1) | 待测 | 待测 |

## D 历史、项目与共享

| 编号 | 验收场景 | 难度 | 依据 | Android | iOS |
| --- | --- | :---: | --- | :---: | :---: |
| D01 ✦ | 从分组历史恢复会话，能继续原有上下文 | 中 | [sessions.js:2791](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/sessions.js#L2791) | 待测 | 待测 |
| D02 ✦ | 按标题和消息内容搜索，打开正确结果 | 中 | [README.md:222](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/README.md?plain=1#L222) | 待测 | 待测 |
| D03 | 重命名会话，历史分组正确更新 | 低 | [README.md:222](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/README.md?plain=1#L222) | 待测 | 待测 |
| D04 | 置顶及取消置顶，遵守当前配置的上限 | 低 | [README.md:225](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/README.md?plain=1#L225) | 待测 | 待测 |
| D05 | 归档、查看归档及恢复会话 | 低 | [README.md:227](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/README.md?plain=1#L227) | 待测 | 待测 |
| D06 | 复制会话，副本独立可编辑 | 中 | [README.md:222](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/README.md?plain=1#L222) | 待测 | 待测 |
| D07 | 从指定上下文创建分支，父会话保持不变 | 中 | [commands.js:42](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/commands.js#L42) | 待测 | 待测 |
| D08 | 确认后删除单一测试会话，不影响相邻记录 | 中 | [sessions.js:12671](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/sessions.js#L12671) | 待测 | 待测 |
| D09 | 批量选择并归档、移动或删除指定会话 | 中 | [sessions.js:6342](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/sessions.js#L6342) | 待测 | 待测 |
| D10 | 按标题标签筛选匹配会话 | 低 | [README.md:231](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/README.md?plain=1#L231) | 待测 | 待测 |
| D11 | 创建、重命名和删除项目，保留正确的会话归属 | 中 | [sessions.js:13740](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/sessions.js#L13740) | 待测 | 待测 |
| D12 | 把会话移入或移出项目，筛选结果准确 | 中 | [sessions.js:6424](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/sessions.js#L6424) | 待测 | 待测 |
| D13 | 设置项目默认模型和工作区，从项目发起新对话 | 中 | [sessions.js:13787](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/sessions.js#L13787) | 待测 | 待测 |
| D14 | 按 CLI、定时任务等来源控制历史可见性 | 中 | [index.html:1474](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/index.html#L1474) | 待测 | 待测 |
| D15 | 导入可续聊的外部会话，保留历史及只读限制 | 高 | [sessions.js:3723](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/sessions.js#L3723) | 待测 | 待测 |
| D16 | 查看外部会话交接信息并按可用入口衔接 | 中 | [sessions.js:4008](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/sessions.js#L4008) | 待测 | 待测 |
| D17 | 从只读定时任务会话派生可编辑对话 | 中 | [CHANGELOG.md:10](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/CHANGELOG.md?plain=1#L10) | 待测 | 待测 |
| D18 | 经会话深链接进入指定对话，不误跳到同组的其他会话 | 高 | [sessions.js:6155](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/sessions.js#L6155) | 待测 | 待测 |
| D19 | 导出 Markdown、JSON、独立 HTML，各格式可用系统应用打开 | 高 | [index.html:998](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/index.html#L998) | 待测 | 待测 |
| D20 | 导入有效 JSON，异常文件给出提示且不破坏原会话 | 高 | [index.html:1003](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/index.html#L1003) | 待测 | 待测 |
| D21 | 创建或刷新只读共享链接，用独立浏览器核对内容边界 | 中 | [sessions.js:6937](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/sessions.js#L6937) | 待测 | 待测 |
| D22 ✦ | 撤销共享后原链接不可继续读取快照 | 中 | [sessions.js:6975](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/sessions.js#L6975) | 待测 | 待测 |
| D23 | 清空测试对话内容并正确刷新会话界面 | 中 | [index.html:1004](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/index.html#L1004) | 待测 | 待测 |

## E 工作区、预览与终端

| 编号 | 验收场景 | 难度 | 依据 | Android | iOS |
| --- | --- | :---: | --- | :---: | :---: |
| E01 | 添加及编辑工作区名称、路径，检验无效路径提示 | 低 | [panels.js:6842](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/panels.js#L6842) | 待测 | 待测 |
| E02 | 移除工作区记录，不误删服务器文件 | 低 | [panels.js:6828](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/panels.js#L6828) | 待测 | 待测 |
| E03 ✦ | 切换工作区并新建对话，发送到正确的工作目录 | 中 | [panels.js:7080](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/panels.js#L7080) | 待测 | 待测 |
| E04 ✦ | 从侧栏进入文件树，按面包屑返回，展开与刷新目录 | 中 | [workspace.js:1072](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/workspace.js#L1072) | 待测 | 待测 |
| E05 | 按偏好排序并切换隐藏文件可见性 | 低 | [ui.js:26882](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/ui.js#L26882) | 待测 | 待测 |
| E06 | 从对话产物列表或工作区链接直达对应文件 | 中 | [workspace.js:654](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/workspace.js#L654) | 待测 | 待测 |
| E07 ✦ | 预览文本、代码、Markdown、CSV 和图片，可关闭并回到原位置 | 中 | [workspace.js:1256](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/workspace.js#L1256) | 待测 | 待测 |
| E08 | 查看 PDF 和 HTML 预览，加载失败时能退出 | 高 | [index.html:1787](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/index.html#L1787) | 待测 | 待测 |
| E09 | 预览并按服务端能力保存支持的 Office 文档内容 | 高 | [workspace.js:1722](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/workspace.js#L1722) | 待测 | 待测 |
| E10 ✦ | 编辑并保存文本，未保存时切换工作区有保护 | 高 | [workspace.js:1467](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/workspace.js#L1467) | 待测 | 待测 |
| E11 | 在目标目录新建文件或文件夹 | 中 | [ui.js:27931](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/ui.js#L27931) | 待测 | 待测 |
| E12 | 重命名文件或目录，引用和目录列表更新 | 中 | [ui.js:27870](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/ui.js#L27870) | 待测 | 待测 |
| E13 | 触控完成文件或目录移动，核对源及目标 | 高 | [ui.js:27331](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/ui.js#L27331) | 待测 | 待测 |
| E14 | 确认后删除测试文件或目录，取消时保留内容 | 中 | [ui.js:27911](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/ui.js#L27911) | 待测 | 待测 |
| E15 | 复制文件的相对或绝对路径 | 低 | [workspace.js:1798](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/workspace.js#L1798) | 待测 | 待测 |
| E16 | 把本地文件上传到指定工作区目录 | 高 | [workspace.js:1851](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/workspace.js#L1851) | 待测 | 待测 |
| E17 ✦ | 下载二进制文件到系统文件应用并验证内容 | 高 | [workspace.js:1740](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/workspace.js#L1740) | 待测 | 待测 |
| E18 | 查看工作区 Git 分支及修改状态 | 低 | [workspace.js:1173](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/workspace.js#L1173) | 待测 | 待测 |
| E19 | 基于 Git 工作树新建独立会话 | 中 | [panels.js:6535](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/panels.js#L6535) | 待测 | 待测 |
| E20 | 单独移除测试工作树，其他工作区不变 | 中 | [sessions.js:12585](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/sessions.js#L12585) | 待测 | 待测 |
| E21 | 浏览检查点及文件差异 | 中 | [panels.js:14989](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/panels.js#L14989) | 待测 | 待测 |
| E22 | 在临时工作区恢复指定检查点，核对文件内容 | 高 | [panels.js:15079](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/panels.js#L15079) | 待测 | 待测 |
| E23 | 在支持的服务器打开交互终端，键盘输入、滚动和关闭均可用 | 高 | [terminal.js:650](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/terminal.js#L650) | 待测 | 待测 |
| E24 | 终端复制、清屏、折叠、恢复及重启后状态正确 | 高 | [index.html:597](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/index.html#L597) | 待测 | 待测 |

## F 定时任务、脚本与看板

| 编号 | 验收场景 | 难度 | 依据 | Android | iOS |
| --- | --- | :---: | --- | :---: | :---: |
| F01 | 切换配置并查看其定时任务、运行状态和诊断 | 低 | [panels.js:1288](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/panels.js#L1288) | 待测 | 待测 |
| F02 | 创建任务，验证预设、手工表达式、模型、技能和投递选项 | 中 | [panels.js:1987](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/panels.js#L1987) | 待测 | 待测 |
| F03 | 编辑任务并确认下次运行时间正确 | 中 | [panels.js:1958](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/panels.js#L1958) | 待测 | 待测 |
| F04 | 复制定时任务后独立保存 | 低 | [panels.js:1881](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/panels.js#L1881) | 待测 | 待测 |
| F05 | 立即执行测试任务并查看本次运行结果 | 中 | [panels.js:1829](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/panels.js#L1829) | 待测 | 待测 |
| F06 | 暂停和恢复调度，状态持续有效 | 低 | [panels.js:1830](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/panels.js#L1830) | 待测 | 待测 |
| F07 | 删除测试任务，刷新后不再调度 | 低 | [panels.js:1922](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/panels.js#L1922) | 待测 | 待测 |
| F08 | 查看历史运行输出及用量信息 | 中 | [panels.js:1676](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/panels.js#L1676) | 待测 | 待测 |
| F09 | 接收任务完成提示并清除当前配置未读标记 | 中 | [panels.js:14590](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/panels.js#L14590) | 待测 | 待测 |
| F10 | 只读浏览当前配置可用的脚本及说明 | 低 | [scripts-panel.md:3](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/docs/scripts-panel.md?plain=1#L3) | 待测 | 待测 |
| F11 | 创建、改名并切换看板，任务按看板隔离 | 中 | [panels.js:4517](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/panels.js#L4517) | 待测 | 待测 |
| F12 | 查看看板、切换视图、筛选并刷新统计 | 中 | [panels.js:3183](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/panels.js#L3183) | 待测 | 待测 |
| F13 | 创建卡片并设置归属及计划 | 中 | [panels.js:3618](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/panels.js#L3618) | 待测 | 待测 |
| F14 | 修改卡片详情，重新打开核对 | 中 | [panels.js:3807](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/panels.js#L3807) | 待测 | 待测 |
| F15 | 用触控按钮安排、阻塞、解除阻塞、提交审核、完成及归档 | 中 | [kanban.md:26](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/docs/kanban.md?plain=1#L26) | 待测 | 待测 |
| F16 | 批量更新选中的卡片，未选卡片不变 | 中 | [panels.js:3460](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/panels.js#L3460) | 待测 | 待测 |
| F17 | 添加评论并查看历史记录 | 低 | [panels.js:4177](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/panels.js#L4177) | 待测 | 待测 |
| F18 | 添加和删除任务依赖，核验父子任务状态 | 中 | [panels.js:4191](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/panels.js#L4191) | 待测 | 待测 |
| F19 | 在专用测试看板触发调度器并观察状态变化 | 高 | [panels.js:3390](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/panels.js#L3390) | 待测 | 待测 |
| F20 | 在对话或侧栏中查看实时待办进度，两处展示符合偏好 | 低 | [panels.js:4308](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/panels.js#L4308) | 待测 | 待测 |

## G 技能、记忆与模型管理

| 编号 | 验收场景 | 难度 | 依据 | Android | iOS |
| --- | --- | :---: | --- | :---: | :---: |
| G01 | 搜索并阅读技能及关联文件 | 低 | [panels.js:5699](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/panels.js#L5699) | 待测 | 待测 |
| G02 | 新建技能并保存到正确配置 | 中 | [panels.js:5773](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/panels.js#L5773) | 待测 | 待测 |
| G03 | 修改技能内容并重新加载 | 中 | [panels.js:5759](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/panels.js#L5759) | 待测 | 待测 |
| G04 | 确认删除测试技能 | 中 | [panels.js:5878](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/panels.js#L5878) | 待测 | 待测 |
| G05 | 在会话中调用指定技能并验证生效 | 中 | [commands.js:27](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/commands.js#L27) | 待测 | 待测 |
| G06 | 查看记忆和用户信息，切换配置后内容正确 | 中 | [panels.js:6184](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/panels.js#L6184) | 待测 | 待测 |
| G07 | 编辑并保存记忆，再次打开验证内容 | 中 | [panels.js:6211](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/panels.js#L6211) | 待测 | 待测 |
| G08 | 在服务端配置及移除测试提供商密钥，页面不泄露明文 | 高 | [panels.js:13107](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/panels.js#L13107) | 待测 | 待测 |
| G09 | 配置自托管模型提供商并刷新模型目录 | 中 | [panels.js:13239](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/panels.js#L13239) | 待测 | 待测 |
| G10 | 保存辅助模型分工，重新加载后保持选择 | 中 | [panels.js:14146](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/panels.js#L14146) | 待测 | 待测 |
| G11 | 搜索 MCP 工具，查看工具信息 | 低 | [panels.js:14860](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/panels.js#L14860) | 待测 | 待测 |
| G12 | 启用或停用指定 MCP 服务，核对状态 | 中 | [panels.js:14689](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/panels.js#L14689) | 待测 | 待测 |
| G13 | 浏览插件列表并打开已启用插件面板 | 中 | [panels.js:12160](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/panels.js#L12160) | 待测 | 待测 |
| G14 | 浏览扩展库，在隔离环境处理授权、安装及移除 | 高 | [panels.js:11970](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/panels.js#L11970) | 待测 | 待测 |
| G15 | 查看并复制扩展诊断信息 | 低 | [panels.js:12105](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/panels.js#L12105) | 待测 | 待测 |

## H 偏好、服务管理与数据

| 编号 | 验收场景 | 难度 | 依据 | Android | iOS |
| --- | --- | :---: | --- | :---: | :---: |
| H01 | 完成可用的新手引导步骤，跳过后仍可继续配置 | 中 | [index.html:1820](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/index.html#L1820) | 待测 | 待测 |
| H02 | 搜索设置项并定位相应面板 | 低 | [index.html:379](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/index.html#L379) | 待测 | 待测 |
| H03 | 切换系统主题、深浅色及皮肤，重开后偏好不丢 | 低 | [README.md:296](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/README.md?plain=1#L296) | 待测 | 待测 |
| H04 | 切换界面语言和文字方向，导航标签无遮挡 | 中 | [index.html:1270](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/index.html#L1270) | 待测 | 待测 |
| H05 | 配置面板可见性、会话滚动、展示和渲染偏好，逐项回读 | 中 | [index.html:1077](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/index.html#L1077) | 待测 | 待测 |
| H06 | 调整发送快捷键，验证实体键盘与手机软键盘换行规则 | 中 | [README.md:305](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/README.md?plain=1#L305) | 待测 | 待测 |
| H07 | 切换屏幕阅读模式，用系统读屏完成一轮对话 | 高 | [index.html:1407](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/index.html#L1407) | 待测 | 待测 |
| H08 | 配置声音和通知，审批、澄清及后台异常在允许时有效提示 | 高 | [index.html:1344](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/index.html#L1344) | 待测 | 待测 |
| H09 | 按预置或自定义日期查阅用量分析，区间正确 | 中 | [panels.js:4922](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/panels.js#L4922) | 待测 | 待测 |
| H10 | 切换日志、过滤、刷新并复制当前结果 | 低 | [panels.js:4803](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/panels.js#L4803) | 待测 | 待测 |
| H11 | 查看 WebUI 与 Agent 版本，检查更新和版本说明 | 低 | [index.html:1638](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/index.html#L1638) | 待测 | 待测 |
| H12 | 在可还原环境核验上游服务更新、受限状态和恢复提示 | 高 | [index.html:440](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/index.html#L440) | 待测 | 待测 |
| H13 | 查看网关健康状态，在允许的环境验证生命周期控制 | 高 | [panels.js:14958](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/panels.js#L14958) | 待测 | 待测 |
| H14 | 在专用环境确认关闭测试服务，客户端显示断连且支持重连 | 高 | [index.html:1677](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/index.html#L1677) | 待测 | 待测 |
| H15 | 设置并打开受支持的 Dashboard 地址，返回仍能继续原会话 | 高 | [index.html:1689](https://github.com/nesquena/hermes-webui/blob/f9245dd16b57e7172013ef0708149242a052ac93/static/index.html#L1689) | 待测 | 待测 |
