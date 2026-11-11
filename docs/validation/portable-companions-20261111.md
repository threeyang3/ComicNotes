# 外挂资料与跨来源身份 — 实现与验证记录

日期：2026-11-11。基线：PR #53 的 `a2f512b4bfc871bc2abd98d7a910f34c59f0eca6`，包括 PR #52 的整理器。分支：`codex/portable-companions-20261111`。保持 Draft，不主动派发 Actions。

## 已实现的代码路径

- 公开 `.manjian.json` 与不可变同目录完整修订；严格字段/版本/大小限制、完整性摘要、父修订 heads、人工字段和明确清空、章节层级及本机 PageId 重映射。
- 原文档显式关联本地或百度副本；完整文件 SHA-256 + CBZ 页面强摘要 + 页面映射校验，保留 DocumentId、PageId、进度及批注；已经属于别的文档的 locator 不被抢占。
- 本机强身份档案允许原路径缺失后核验新的副本；不把弱 ZIP 指纹或 sidecar 的 idHint 当成身份授权。
- 本地无覆盖硬链接发布与百度现有不覆盖上传、完整回读；权限/位置/版本变化阻断；逐位置持久意图、幂等结果核对、重试和取消。
- 读取先比较后推入一条草稿历史，正式保存仍走现有事务。单一新 head 和并发分支都需要基于已查看修订确认，避免“没有分叉”被误当成可以用旧书库覆盖新资料。
- 编辑器原生菜单入口、目标列表/勾选、位置预览、授权目录、源浏览、冲突审核和任务状态。未增加默认后台写任务。

## 本轮实际执行

执行环境为 Linux 容器，使用隔离临时目录/内存数据库，无用户漫画和真实网盘凭据。

1. 对新增/修改的 14 份 Dart 文件做分隔符、注释、字符串及插值结构检查，且无尾部空白。这**不是** Dart 语法解析、类型检查或格式化。
2. 用 Python 的 SQLite 执行从 Dart 源码提取的 v32 DDL 和回执 INSERT：验证新增表/索引、保留旧记录、状态 CHECK、级联删除、注入错误后的事务回滚与 v31 版本保留。只验证实际 SQL 契约，不冒充 Dart 业务测试。
3. 在临时目录检查当前宿主 POSIX `link` 的独占发布、已存在目标拒绝、移除暂存链接后产物保留。**没有执行 Dart FFI 调用，也不是 Apple 文件提供者验收。**
4. 修改前的编辑器文件与 GitHub 原 blob `2ba99a7251c415c18e18707464ff1bfb2f2871e1` 逐字节校验一致；仅添加面板调用和菜单入口，不替换原编辑/保存流程。

复跑有限宿主检查：`python3 tools/check_companion_contracts.py`。

## 已提交但没有运行的测试

| 文件 | 重点 |
| --- | --- |
| `companion_model_test.dart` | 公开格式、清空/层级、字段注入、未来版本、强身份、ComicInfo-only 情况、文件名边界、分支、独立完整快照、PageId 映射 |
| `companion_storage_test.dart` | 本地真实临时文件、旧文件/原件不变、幂等、拒绝覆盖、符号链接、临时文件忽略、损坏侧车 |
| `companion_service_test.dart` | 本地→外部远端同 ID、进度/笔记不变、阅读来源切换、强身份恢复、丢失上传回执、分支与新 head、旧任务阻断、取消/换账号、超限前停止、删除书目 |
| `companion_schema_test.dart` | 旧表完整保留、31→32、未来库拒绝、失败回滚、幂等及外键 |
| `companion_dialog_test.dart` | 1000/390 px、打开无联网、草稿不能发布、无装配测试宿主 |

服务测试使用内存数据库、临时合成 CBZ 和 fake remote；这不是百度接口实测。既有 PR #52 的 276 通过不覆盖本轮。PR #53 自身的未验收项仍然存在。

## 阻塞合并/发行的本地验证

**当前环境没有 Dart/Flutter SDK，也无法执行 Apple 构建。未运行下列命令，不宣称编译通过、测试全绿或功能已在真机可用。**

```sh
flutter pub get
dart format apps/comicnotes/lib/features/companions \
  apps/comicnotes/lib/features/editorial/editorial_dialog.dart \
  apps/comicnotes/lib/app/app_dependencies.dart \
  apps/comicnotes/test/companion*.dart \
  packages/comicnotes_database/lib/src/database_schema.dart
dart analyze apps/comicnotes/lib/features/companions \
  apps/comicnotes/lib/features/editorial/editorial_dialog.dart \
  apps/comicnotes/lib/app/app_dependencies.dart \
  apps/comicnotes/lib/app/app_dependencies_base.dart \
  packages/comicnotes_database apps/comicnotes/test/companion*.dart
(cd apps/comicnotes && flutter test \
  test/companion_model_test.dart test/companion_storage_test.dart \
  test/companion_service_test.dart test/companion_schema_test.dart \
  test/companion_dialog_test.dart \
  test/editorial_dialog_test.dart test/editorial_session_test.dart \
  test/editorial_offline_session_test.dart test/local_comic_import_test.dart \
  test/baidu_import_upload_test.dart test/reading_progress_sync_test.dart \
  test/library_backup_test.dart)
flutter test packages/comicnotes_source_baidu/test/upload_test.dart
```

随后在隔离 Mac 应用中：保存元数据/章节/笔记/进度→写本地侧车→用百度客户端外部上传漫画→在原书目关联云端→写云端侧车→移除本地副本后从云端继续阅读→核对所有旧记录。再验真实只读授权、断网、切账号、重复点击、崩溃后结果核对、同名异书、外部新 head、长文件名、同文件重命名、硬链接不支持的磁盘及 iPad 文件提供者。

## 明确未实现/不承诺

全库自动去重、自动合并两个已有 DocumentId、后台自动发布、覆盖漫画原件、云端 rename/delete/CAS、跨格式锚点迁移、私有笔记随公开侧车分享、其他网盘写入、自动历史压缩/垃圾清理均不在本轮。不可变修订集替代条件覆盖，以保留冲突与重试证据；普通读取入口不会因此扫描全盘或自动覆盖书库。
