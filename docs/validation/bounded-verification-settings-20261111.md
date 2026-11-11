# 有界核验与统一设置：2026-11-11

## 基线与范围

接续 PR #54 `12c65a77708848f71f325329fafbb6442ddd326c`，新分支
`codex/bounded-verification-settings-20261111`。按用户要求不运行 Actions；只在
macOS 使用锁定的 Flutter 3.44.9 做本机验证。

本轮删除外挂关联/发布路径中的整文件 SHA-256 和逐页内容扫描，新增严格预算的目录索引 + 前两页抽样。
设置两端共用目录、校验及原有存储，补阅读偏好监听、快照顺序、跨分类搜索及系统作用域说明。

## 实际执行

- `bash tools/check_comicnotes.sh` 退出 0：格式检查 0 文件变化，全仓静态分析无问题，
  各纯 Dart/Flutter 包测试全部通过；应用测试 **1168 项通过、5 项跳过、0 失败**。
- 本轮定向有界抽样、外挂 schema、编解码、存储、服务和对话框测试 **43 项通过**；
  设置目录、设置页和原生外观测试 **32 项通过**；数据库全套 **127 项通过**。
- `flutter analyze apps/comicnotes packages/comicnotes_database`：无问题。
- Python SQLite 执行从本轮 Dart 文件抽取的 **实际** v32/v33 DDL 和发布 INSERT：旧整文件摘要保留、新核验类型、外键级联、非法类型拒绝，以及第二个 ALTER 失败后第一项 ALTER 回滚、v32 仍可读。全部通过。
- `python3 tools/check_bounded_companion_contracts.py`：上述 SQL 检查与关键源代码契约检查通过。源代码契约不是执行 Dart 逻辑，也不是网络集成验收。
- `swiftc -frontend -parse apps/comicnotes/macos/Runner/ManjianSettingsWindow.swift`
  通过，随后 `flutter build macos --debug` 成功生成
  `apps/comicnotes/build/macos/Build/Products/Debug/comicnotes.app`；构建覆盖 AppKit/FlutterMacOS
  类型检查和链接。
- `git diff --check`、冲突标记扫描和暂存内容检查通过；没有提交测试数据库、构建产物或临时文件。
- App 旧版本回滚夹具在设置 `user_version` 前显式移除 v32/v33 外挂表；v29 最小启动夹具补齐
  v32 索引所需的 `documents` 列。修改只恢复历史夹具形状，没有放宽生产迁移或完整性校验。

## 没有执行

- 未触发、等待或重跑 GitHub Actions。历史 PR #52 的测试数不覆盖本次，也不重复累计。
- 未验证 iPad、Linux 或 Release/分发构建；本轮范围只有本机 macOS Debug。
- 未读取真实百度账号或对真实网盘文件执行端点 Range smoke。适配器 fixture、严格 Range、
  预算和“不回退整本下载”代码路径已通过本机测试，但这里不宣称真实百度网络集成已验收。
- 未做人工桌面交互截图；macOS 行为由 widget/原生逻辑测试和完整 Debug 构建覆盖。

新增 `bounded_companion_test.dart` 覆盖预算提前拒绝、失败/重复请求计费、取消、返回过量、抽样预览不立即关联、确认不重复读正文、审核后草稿变化、PDF/MOBI 零 IO 拒绝、v1/v2 语义和抽样局限。现有服务夹具加入不可压缩非页面数据，避免“整份微小 ZIP 正好是全部样本”的不真实测试。

新增 `settings_coordination_test.dart` 覆盖选项目录唯一性、非法值拒绝、系列覆盖项保留、阅读偏好通知、快照序号、销毁后不推送，以及宽/窄窗搜索与外部偏好更新。既有 native/settings/service tests 仍须一起运行。

## 本机定向命令

```sh
flutter pub get
dart format apps/comicnotes/lib/features/companions \
  apps/comicnotes/lib/features/settings apps/comicnotes/test/*companion* \
  apps/comicnotes/test/settings_coordination_test.dart \
  packages/comicnotes_database/lib/src/database_schema.dart
dart analyze apps/comicnotes/lib/features/companions \
  apps/comicnotes/lib/features/settings apps/comicnotes/test \
  packages/comicnotes_database/lib/src/database_schema.dart
cd apps/comicnotes
flutter test test/bounded_companion_test.dart test/companion_model_test.dart \
  test/companion_schema_test.dart test/companion_storage_test.dart \
  test/companion_service_test.dart test/companion_dialog_test.dart
flutter test test/settings_coordination_test.dart test/native_settings_test.dart \
  test/settings_page_test.dart test/account_settings_status_test.dart \
  test/settings_search_navigation_test.dart test/native_appearance_test.dart
flutter build macos --debug
```

发布后如需声明真实百度网盘已验收，仍须在临时书库核验真实 Range 请求范围与字节量；
覆盖太小/太大的文件、超大前两页、连接中断、200 非 Range 返回、同体积修改、日期变化、
同账号重连和取消，并确认没有普通下载/准备路径被当作失败退路。

人工 macOS 发布验收仍应覆盖 ⌘, 与应用内入口、系统深浅色切换、显式浅/深覆盖、
系统设置按钮、减少动态效果/高对比度、长账号名、拖动亮度、关闭窗口后的异步返回，
以及失败保存不显示成成功。

## 明确限制

- 只允许 CBZ/EPUB 的外挂探测；PDF/MOBI 原阅读不变，外挂探测暂停而非整本降级。
- 小文件/超大索引/超大前两页可能无法在 25%/8 MiB/64 读限额完成，直接拒绝。
- 总预算是随机访问层申请正文，认证/协议开销和适配器重试不是相同计数；百度原有 strict Range 验证不取消。
- 抽样不是强同一性证明。继续需要人工确认，不增加自动合并私人记录。
- v1 数据可解码保留，但没有前两页证据的 v1/混合外挂集合不能自动采用、续写或重放。没有为“兼容”读取整本。
- 本轮没有重写所有应用模块，也没有宣称日常版本已经升级。
