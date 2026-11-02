# 笔记 N1 / N2 验证

2026-11-02，本地 Flutter 3.44.9 / Dart 3.12.2。

范围继承本轮需求：先快速采集，再集中整理；保留现有持久附件和快照导出。未引入新依赖版本、数据结构迁移、OCR、AI、双向同步或 Obsidian 发布。

| 验收 | 实现 | 验证 |
| --- | --- | --- |
| 空正文画面收藏、创建标签、页面书签 | ReaderLauncher、ComicReaderScreen、NoteComposer | reader 流程测试；应用真实裁图、SQLite 重开；空正文按类型显示 |
| 草稿固定页面/选区，失败保留，可取消 | reader 草稿、统一 NoteService、共用编辑区 | 翻页后锚点不变、失败重试、取消不落库、未保存确认与输入焦点保护 |
| 来源/类型/标签组合筛选、分页和排序 | AnnotationQuery、Memory/SQLite store | 两种存储的共用查询合同测试；旧标签索引回填；微秒排序回归 |
| 批量标签保留其他内容、整批提交 | NoteService.changeTags、saveAll | 添加/移除/替换、无变化不改时间、过限不写入、注入 SQLite 失败回滚 |
| 工作区详情、返回状态、响应式草稿 | NotesGallery | 工作区 widget 流程与明暗/窄窗口检查 |
| 小缩略图与持久摘录分离 | NoteThumbnails、NoteAttachments | 离线大图缩小、详情原尺寸、缓存预算/LRU、正文修改复用缓存、来源只裁一次 |
| 已有快照导出和附件不退化 | 原有 exporter / attachments | 原有导出、取消、离线持久图测试 |

关键测试：`apps/comicnotes/test/{note_composer,notes_workspace,note_previews,note_attachments,widget}_test.dart`、`packages/comicnotes_reader/test`、`packages/comicnotes_application/test/note_service_test.dart`、`packages/comicnotes_database/test/annotation_workspace_test.dart`。

本地完整检查已通过：格式检查、静态分析、11 组测试共 526 项全部通过。将 Flutter 3.44.9 的 `bin` 放在 PATH 首位后，执行 `bash tools/check_comicnotes.sh` 可复跑。另从 `apps/comicnotes` 运行 `flutter test test/notes_workspace_test.dart --dart-define=UI_CAPTURE=true`，7 项通过，生成并检查明色、暗色、窄窗口截图；没有溢出，保存与关闭按钮可达。

未启动 Chrome，未推送或触发托管 CI。N1 和 N2 分开本地提交。后续 N3–N5 仍按需求另行开展。未做 macOS 原生编译或日常资料库实机操作；本轮变更由 Flutter/SQLite 的合成数据与实际临时附件验证。
