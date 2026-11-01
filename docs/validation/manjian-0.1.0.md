# 漫笺 0.1.0 本机验证 · 2026-11-01

基线：F4A PR #9 合并后的 `267ffa7`。本轮品牌分支 `codex/manjian-brand`，尚未推送。

## 品牌与安装

- 用户选定的 PNG 原图、透明背景 1024×1024 PNG 母版、iconset/icns、Xcode 全尺寸 AppIcon 已保存。
- 窗口、应用菜单、关于面板实机显示「漫笺」；关于面板显示「漫笺 Manjian」、ComicNotes、0.1.0 (1) 及所选图标。
- 保留 Bundle Identifier `com.example.comicnotes`、Keychain service、数据库路径和 Dart package；不重置数据库。
- `flutter build macos --debug` 成功；安装到 `~/Applications/Manjian-Test.app`，实测独立启动成功。二进制为 arm64，未声称 Intel 支持。
- Flutter Debug App.framework 原签名不完整；仅对安装副本重签 ad-hoc、保留 Debug 权限后，`codesign --verify --deep --strict` 成功。未做公证或 Developer ID 发行。
- 安装前完整复制应用数据目录，备份 SQLite integrity_check 为 ok。当前日常资料库原本无漫画；未把隔离测试笔记写入日常库。恢复演练未执行。

## 本地自动化

`bash tools/check_comicnotes.sh` 成功：纯 Dart 175、Reader 9、Design 7、App 98，总计 **289 项通过**，format/analyze/diff check通过。新增真实验证入口另外定向 analyze通过，不加入自动 CI。

## 授权后的真实单册下载

用户指定台版漫画，经百度 MCP 定位后选择第 1 卷。账号、网盘路径、文件 ID 和令牌不写入仓库；完整漫画不进入 Git。

使用 `baidu_offline_smoke_test.dart` 在 macOS 原生宿主运行真实 `AddRemotePublication`、`OfflineCoordinator`、SQLite 和 Keychain bridge，数据在沙盒独立 `f4a-real-smoke` 下。

- 本册 **139,983,344 字节，160 页**；完整下载一次，未自动重试。
- 操作记录为 `completed`，受管 CBZ 已发布；生产协调器完成 SHA-256 读回及逐页长度/CRC 校验。
- 下载前写入第 2 页进度及区域笔记；下载后逐行比较 Series、Publication、Document、Page、关联关系、进度和笔记，断言通过，保存身份快照。
- 下载阶段通过临时 Keychain 写入与读回既有 token，不测试新 OAuth 或 refresh。
- **首次 download 阶段整体测试未完成**：下载与身份断言通过后，Reader 加载停留，主动中止，产生测试通道关闭错误。不能把这次记录写为测试通过；没有完整该次传输流量计量报告，也不推断根因。
- 后续只复用已有文件，未再下载：`resumeOffline` 在新进程、不注册远程来源的条件下完成 recover、身份/笔记比较、真实页解码、Reader 图片加载检查，**1 passed**。
- `restart` 再次启动不同 PID，重复上述流程，**1 passed**；两次离线验证均 **0 远程请求**，恢复至 pageIndex=1（第 2 页）。此结果不等于物理断网测试。
- 使用有界 Reader 等待保留真实解码断言，没有跳过失败断言或替换生产文件读取。首次 UI 停留的原因仍未确定，后续两次验证没有复现。

手动验证命令（需用户授权及私有 input.json；默认不运行）：

```sh
cd apps/comicnotes
flutter test integration_test/baidu_offline_smoke_test.dart -d macos --dart-define=F4A_REAL_PHASE=download --reporter expanded
flutter test integration_test/baidu_offline_smoke_test.dart -d macos --dart-define=F4A_REAL_PHASE=resumeOffline --reporter expanded
flutter test integration_test/baidu_offline_smoke_test.dart -d macos --dart-define=F4A_REAL_PHASE=restart --reporter expanded
flutter test integration_test/baidu_offline_smoke_test.dart -d macos --dart-define=F4A_REAL_PHASE=cleanup --reporter expanded
```

`download` 要求空的隔离库；已有成功文件直接用 `resumeOffline`，不得清空日常库或反复下载来满足测试前提。输入结构同只读 smoke：token 对象、directory、fsid 字符串、size 整数。临时凭据输入权限0600，目录0700。cleanup 只删除本次临时 Keychain 项及 input.json，保留隔离漫画、SQLite 与无凭据报告；原 probe token 不变。

cleanup 原生阶段 **1 passed**，已确认临时 input.json 被删除；原 probe token 保留。安装副本重新启动成功，显示蓝色强调色与空资料库，日常库未被测试数据覆盖。

本机日志：`/tmp/manjian-check.log`、`/tmp/manjian-build.log`、`/tmp/manjian-real-download.log`、`/tmp/manjian-real-offline.log`、`/tmp/manjian-real-restart.log`、`/tmp/manjian-real-cleanup.log`。

CoreSimulator 版本不匹配和测试宿主 foreground 警告仍存在；macOS 构建及上述离线原生测试实际执行完成。未改 SDK、模拟器或系统设置。

## 日常资料库导入复核

用户随后要求把验收所用第 1 卷导入日常库。实机发现 Import CBZ 无反应；系统日志明确提示缺少 User Selected File Read sandbox entitlement。已在 DebugProfile/Release entitlements 增加 `com.apple.security.files.user-selected.read-only`，并重签已安装 Debug 副本；未授予全磁盘权限。签名检查通过，原生文件选择器实际弹出，导入 160 页成功。

日常数据库现在包含 1 本漫画，副本为 available/managedLocal，保存在应用 documents 目录，139,983,344 字节。Reader 实际显示第 1 页封面并留供用户试读。未重新下载、未复制测试笔记；原隔离文件保留，导入用临时副本已移除。本轮无需 Dart 逻辑变更，以实际文件选择、入库与显示验证权限修复，未重复触发 CI。
