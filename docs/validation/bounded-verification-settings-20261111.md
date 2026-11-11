# 有界核验与统一设置：2026-11-11

## 基线与范围

接续 PR #54 `12c65a77708848f71f325329fafbb6442ddd326c`，新分支
`codex/bounded-verification-settings-20261111`。不合并、不改 main、不运行 Actions。

本轮删除外挂关联/发布路径中的整文件 SHA-256 和逐页内容扫描，新增严格预算的目录索引 + 前两页抽样。
设置两端共用目录、校验及原有存储，补阅读偏好监听、快照顺序、跨分类搜索及系统作用域说明。

## 实际执行

- Python SQLite 执行从本轮 Dart 文件抽取的 **实际** v32/v33 DDL 和发布 INSERT：旧整文件摘要保留、新核验类型、外键级联、非法类型拒绝，以及第二个 ALTER 失败后第一项 ALTER 回滚、v32 仍可读。全部通过。
- `python3 tools/check_bounded_companion_contracts.py`：上述 SQL 检查与关键源代码契约检查通过。源代码契约不是执行 Dart 逻辑，也不是网络集成验收。
- `swiftc -frontend -parse apps/comicnotes/macos/Runner/ManjianSettingsWindow.swift` 通过。这只证明 Swift 语法可解析，**没有 Apple SDK，未做 AppKit/FlutterMacOS 类型检查或链接**。
- 生成工作区 `git diff --cached --check` 通过。无真实用户书库、漫画、网盘或账号参与。

## 没有执行

本环境没有 Dart/Flutter SDK；未执行 formatter、analyzer、Flutter tests、App 构建、macOS/iPad UI 或真实百度请求。新增测试不记为“已通过”。历史 PR #52 的 276 项通过数不覆盖本次，也不重复累计。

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

必须先在临时书库验证真实百度 Range 请求范围与字节量；核验太小/太大的文件、超大前两页、连接中断、200 非 Range 返回、同体积修改、日期变化、同账号重连和取消。确认没有普通下载/准备路径被当作失败退路。

macOS 验收应覆盖 ⌘, 与应用内入口、系统深浅色切换、显式浅/深覆盖、系统设置按钮、减少动态效果/高对比度、长账号名、拖动亮度、关闭窗口后的异步返回，以及失败保存不显示成成功。

## 明确限制

- 只允许 CBZ/EPUB 的外挂探测；PDF/MOBI 原阅读不变，外挂探测暂停而非整本降级。
- 小文件/超大索引/超大前两页可能无法在 25%/8 MiB/64 读限额完成，直接拒绝。
- 总预算是随机访问层申请正文，认证/协议开销和适配器重试不是相同计数；百度原有 strict Range 验证不取消。
- 抽样不是强同一性证明。继续需要人工确认，不增加自动合并私人记录。
- v1 数据可解码保留，但没有前两页证据的 v1/混合外挂集合不能自动采用、续写或重放。没有为“兼容”读取整本。
- 本轮没有重写所有应用模块，也没有宣称日常版本已经升级；请保持 Draft 直到本机验证完成。
