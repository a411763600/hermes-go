# 上游同步与回退

[评估结论](assessment.md) · [功能验收表](features.md) · [本次实际升级差异](https://github.com/a411763600/hermes-go/compare/a8d735b0dc1937b44f3912f61967654a15a1176d...dc184b5e0ff029c9af5e9418867fe7a3332b85c4)

## 1. 版本账本

以下是**评估基线**。三份上游代码共 3,019 个受 Git 跟踪的文件，随普通克隆一同获取。各目录都保留了原版许可。Git 目录树 ID 用于核对文件内容、目录和可执行位。

| 目录 | 上游版本 | Git 目录树 ID |
| --- | --- | --- |
| [upstream/webui](../upstream/webui) | [nesquena/hermes-webui · f9245dd](https://github.com/nesquena/hermes-webui/commit/f9245dd16b57e7172013ef0708149242a052ac93) | `88984ae24a6d254823e02320bcd18e590d808e66` |
| [upstream/android](../upstream/android) | [hermes-webui/hermes-android · 08812cc](https://github.com/hermes-webui/hermes-android/commit/08812cc8720b209c857db9f3e8e887f8032a0005) | `de57240a0b2113e96e9e31a10c7d8415aeea3ac6` |
| [upstream/ios](../upstream/ios) | [hermes-webui/hermes-swift-ios · 4edfac4](https://github.com/hermes-webui/hermes-swift-ios/commit/4edfac4da8c641933588ec2eba1acbb32ab71d6a) | `0aec3c7b32f2b77ca4fa0c8f58f7e661209e2b96` |
| 用户服务器 | Hermes Agent、WebUI 实际版本、配置及状态目录 | **待确认**，未连接生产环境 |
| Hermes Go | 界面扩展、Android 与 iOS 构建 | Android V0.1.8 采用独立 Flutter 工程，详见[预览版记录](android-preview.md)。未开发 iOS |

WebUI 的 `master` 有 [Unreleased 内容](../upstream/webui/CHANGELOG.md)，本仓库的基线用于审查和测试。发布时应另选经过验证的 WebUI 与 Agent 配对，按 [上游兼容性约定](../upstream/webui/README.md#compatibility) 一起固定。实际运行中的 UI 由连接的服务器提供。更新这里的 Git 快照不会部署服务器，不会给已安装 App 自动升级。

## 2. 本次实际演练

1. 用 Git subtree 分别引入 [WebUI v0.52.797](https://github.com/nesquena/hermes-webui/commit/f2d0130ea8150d9bd8e5d34699329b66273835da) 和两份客户端源码。此时 Hermes Go 提交为 [a8d735b](https://github.com/a411763600/hermes-go/commit/a8d735b0dc1937b44f3912f61967654a15a1176d)。
2. 将 WebUI 单独合并到 `f9245dd`，生成 [dc184b5](https://github.com/a411763600/hermes-go/commit/dc184b5e0ff029c9af5e9418867fe7a3332b85c4)。涉及 44 个文件，增加 3,928 行、删除 215 行。仅 7 个文件位于 `static/` 和 `api/`。没有代码冲突，两个原生目录都没有变化。
3. 将三个目录树的 ID 与对应上游提交比对，再通过 GitHub API 核对远端 ID。均一致。
4. 从 GitHub 重新克隆 Hermes Go，在独立副本从 `a8d735b` 再次执行合并，输入为已下载的同一对上游提交。结果与远端三个目录零差异。随后反向合并旧版，WebUI 恢复为 `d7166e4ae1e6816806190d1eefee24409b4178cf`，再次与升级前的三个目录比对，零差异。回退仅在验证副本中进行。

**验证边界**　这次验证了 Git 操作、源码一致性与可回退性。当前没有定制代码，零冲突不能预测未来改造后的冲突率。演练使用浅取的上游快照，Git 自动生成的摘要可能将旧提交列为 REVERT，判断以实际文件差异和目录树 ID 为准。未进行数据库迁移、服务器重启、真机联调或商店发布。

## 3. 日常维护约定

- 让 `upstream/` 下的三个目录持续和各自上游一致。自有主题、适配代码、构建配置、测试和品牌素材放在目录外。需要改壳时，优先使用平台的配置覆盖与独立适配文件。确需修改上游源码时，建议维护小型、有编号的补丁，在独立构建副本应用，每次检查补丁是否仍需要。
- 分开管理三条发布线。先只升级一个目录并验证，发现跨端依赖时再将对应改动纳入同一验证范围。必要时单独保留上一个已验证的 App 与服务器组合。
- 建议每周看一次上游 Release 和影响移动端的改动，紧急修复单独处理。当前没有启用定时任务、机器人或自动部署。通过 GitHub PR 合入升级时，选 **Create a merge commit**，保留 Git subtree 的父提交和 `git-subtree-split` 元数据。不要对整条升级 PR 再做 squash 或 rebase。
- 升级 PR 写明旧／新提交、影响的验收编号、WebUI 与 Agent 版本、双端构建号、实测证据、已知缺口、回退目标。只要网页结构或原生桥变了，就检查 Android 容器的网页选择器和 iOS 下载、语音、登录回跳。

## 4. 复现与下一次升级

以下是 PowerShell 演练命令。需安装带 `git subtree` 的 Git，并已配置提交身份。在干净的独立克隆里执行，使用已知版本演示。只在本地新分支操作，不会更新主分支或服务器。完整拉取历史可能较大，演练仅取两个提交。

```powershell
git switch -c rehearsal/webui-052797 a8d735b
$url = 'https://github.com/nesquena/hermes-webui.git'
$old = 'f2d0130ea8150d9bd8e5d34699329b66273835da'
$new = 'f9245dd16b57e7172013ef0708149242a052ac93'
git fetch --no-tags --depth=1 $url $old $new
if ($LASTEXITCODE -ne 0) { throw 'Fetch failed' }
git diff --stat $old $new -- static/ api/ docs/
git subtree merge --prefix=upstream/webui --squash $new
if ($LASTEXITCODE -ne 0) { throw 'Review merge conflicts' }
git diff --exit-code "${new}^{tree}" 'HEAD:upstream/webui'
if ($LASTEXITCODE -ne 0) { throw 'Unexpected WebUI differences' }
git diff --exit-code a8d735b HEAD -- . ':(exclude)upstream/webui'
if ($LASTEXITCODE -ne 0) { throw 'Unexpected changes outside WebUI' }
```

下一次升级从最新 `main` 新建独立分支，把 `$old` 设为当前账本提交，把 `$new` 设为已评审候选提交，将目录外差异检查中的 `a8d735b` 换成本次分支起点。长期工作副本如需完整上游提交历史，可去掉 `--depth=1`。Android 和 iOS 分别换为对应的上游 URL、目录和提交。每次都先导入旧、新两个上游对象，以便新克隆也能找到上一次同步点。提交前更新账本及测试结论。

## 5. 升级是否可以发布

升级 WebUI 时分别复测内嵌网页和自签名 HTTPS 路径。先运行 `python -B ci/check_webui.py` 和 `flutter test --no-pub ci/check_private_test.dart`，再在 GitHub Actions 用本次 APK 执行 Android emulator check。若接口发生变化，同步更新 `assets/hermes_bridge.js` 和 `lib/private_api.dart` 的映射。认证协议变化还需检查 `lib/private_session.dart`。模型列表、供应商路由和会话统计字段变化需复测 `lib/model_catalog.dart`、两条连接路径的模型切换和用量显示。若媒体接口变化，核对 `/api/media` 对 `session_id`、`path` 和 `snap` 的处理，并复测历史图片、两种登录方式和全屏返回。三份上游目录保持原样。

| 影响范围 | 首轮复测 | 拦截条件 |
| --- | --- | --- |
| 页面结构、主题、移动布局 | B14、B15、C07、C12，中文键盘弹出、长审批、深浅色和返回手势 | 审批不可见、误点、草稿消失或无法恢复原界面 |
| 认证及配置 | A01–A07，切换服务、注销再进、OIDC 和通行密钥 | 身份串用、会话泄漏、无法退出 |
| 请求、流与重试 | B02–B08、B19，弱网、后台、重生成、压缩后切回 | 重复执行、重复扣费、结果缺失或错会话 |
| 上传、下载、权限 | C09–C14、D19–D20、E17，媒体授权拒绝与再次授权 | 附件丢失、文件错误、授权失败后卡死 |
| 新能力、配置、数据变化 | 增量更新功能表，按旧版和新版分别复测，测试备份恢复 | 任一核心项未过，任一平台低于 95%，或存在未解决的数据完整性与隐私问题 |

**回退顺序**　先停用有问题的自有扩展，保留原版页面入口。若仍有问题，在独立分支加载当前与上一个已验证提交，用相同的 `git subtree merge --prefix=upstream/webui --squash $old` 生成回退版本并校验目录，再经审核合入。生产环境另按部署方式恢复配套的 WebUI、Agent 和扩展。涉及数据库或状态格式时先在副本验证恢复，不能仅靠 Git 回退业务数据。第三方服务器不可控时，客户端应允许切回原版并展示兼容性提示。
