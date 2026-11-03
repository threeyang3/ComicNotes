# N3：笔记独立性与数据生命周期

日期：2026-11-03。改进基于 PR #21 合并提交 `bac9d1cba3f1034018f8fb255274b5a156278d6c` 的笔记系统，开发工作区另保留后续主页、欲读清单及存储书架改进。本记录描述当前 N3 实现与本机安装，不改写此前 CI、安装或实机验收的历史结论。GitHub 提交与 CI 结果以对应 PR 为准，本地结果不代替远端检查。

## 本轮完成范围

用户补充报告将下一批明确为 N3：先解决原作移除后的笔记访问、附件生命周期、持久回收站与独立恢复，再建设合集和跨系统工作流。

| 用户可见结果 | 实现证据 | 验证入口 |
| --- | --- | --- |
| 直接创建整页草稿，翻页后仍保存原页 | `ComicReaderScreen` 的 pageNote 入口、`ReaderLauncher`、共享 `NoteComposer` | `comic_reader_screen_test.dart`、`reader_source_test.dart` |
| 原作不在书库时仍可检索与编辑笔记，已存图片不依赖原漫画 | 全局 AnnotationStore 查询、`note_sources.dart` 展示占位、出处快照、持久附件优先读取 | `notes_workspace_test.dart`、`note_backup_test.dart`、`note_attachment_health_test.dart` |
| 重启后仍能恢复删除的笔记，支持批量操作 | schema v13、AnnotationDeletion 查询、NoteService 批量软删除／恢复／永久删除 | annotations／database 的 `annotation_lifecycle_test.dart`、`note_service_test.dart` |
| 区分来源失联、附件缺失、损坏、出处不匹配；安全修复原选区 | `NoteAttachments.inspect`、`NoteThumbnails.inspect/repair`、详情状态与显式检查 | `note_attachment_health_test.dart` |
| 可见附件占用，并由用户回收确认无引用的旧文件 | 附件统计、管理面板、`collectOrphans` | `note_attachment_health_test.dart`、`notes_workspace_test.dart` |
| 无原作也能把笔记恢复到另一份资料库 | `NoteBackup` 的便携笔记格式、完整 PNG 字节与单批存储提交 | `note_backup_test.dart` |
| 独立标题、人工整理状态、批量标记和标签重命名／合并 | Annotation 字段、Memory／SQLite 查询、NoteService、编辑／筛选及管理入口 | 数据层 lifecycle／workspace／service、`note_composer_test.dart`、`native_forms_test.dart`、`note_native_panels_test.dart` |
| 导出保留稳定回源，不能把相同 Page ID 当成同版证据 | Markdown／HTML 的 NoteSourceLink、ReaderLauncher 版本核对 | `note_export_test.dart`、`note_html_export_test.dart`、`reader_source_test.dart` |

## 数据与删除约定

- schema v13 追加可选标题、人工整理状态、删除时间与可空来源快照；升级保留旧行与锚点。旧笔记为空标题、inbox、未删除，正文是否为空不决定整理状态。新采集笔记采用 UUID，原 ID 不随编辑、备份或恢复改变。
- 普通查询、作品／页面笔记和最近标签默认排除回收站；回收站状态写入存储，崩溃或重启不依赖 SnackBar 撤销。批量操作先重载选中身份，SQLite 使用同一 Savepoint；失败整体回滚。
- 「永久删除」只作用于回收站记录，用户再次确认后执行。30 天是「附件与回收站管理…」中显式清理的到期条件；没有启动、浏览或后台定时自动清空。
- 删除记录不立即删除图片。用户选择「回收无引用附件…」时重新取得普通笔记和回收站的全部引用，仅清理超过 24 小时的受管孤儿目录；正在写入、新建或仍有引用的附件受保护。永久删除与实际附件回收分开完成。
- 附件保存先于笔记落库；落库失败仅撤销本次新增图片，已有图片保留。图片属于持久资料，与缩略图、封面及阅读缓存生命周期分离。

## 来源与修复约定

来源快照保存标题、格式及捕获版本指纹，避免原作书库记录消失后连出处文字也丢失；它不是独立 Work 身份，不建立 Series 与 Work 的等价关系，也不会通过文件名将重导入的新 Document ID 关联回旧笔记。

详情先检查附件，用户选择「检查原作版本与页面」后才读取当前来源。健康的持久图片在原作失联时仍可查看、复制、导出和备份。缺失／损坏图片只能在捕获指纹与当前指纹一致、Document ID 和稳定 Page ID 精确匹配时显式修复；缺少可靠版本、页面或来源时保留原附件并说明原因。

回源同时考虑笔记快照和同锚点附件中的原始指纹：已知证据相互冲突，或原始版本与实际文件不同，即拒绝跳转。快照恰好等于当前文件版本，也不能覆盖附件中记录的旧版证据；不改变图片、锚点或正常阅读进度。旧笔记没有捕获指纹时不把当前资料库指纹伪装成历史捕获版本。

## 两种备份的边界

| 类型 | 内容与格式 | 恢复合同 |
| --- | --- | --- |
| 完整资料库备份 | 书库 SQLite、受管漫画、离线副本、笔记附件和阅读设置；`manjian-library-backup` v1 | 同一台 Mac、相同资料路径；下次启动替换整个资料目录并保留恢复前副本 |
| 笔记独立备份 | 全部笔记（含回收站）、标题、正文、标签、整理状态、出处、完整 PNG；`notes-backup.json`，`manjian-notes-backup`、schemaVersion 1 | 可恢复到另一份资料库；不需要漫画，不替换书库、账号、进度或设置 |

独立备份通过「笔记管理 → 独立备份全部笔记…」创建新目录，恢复选择整个 `Manjian-notes-<id>` 目录。图片原字节、SHA-256、Annotation ID 与原锚点保持。相同身份与内容重复恢复时跳过，内容或图片冲突保留当前数据并报告，不自动覆盖。

源附件不可读取时，备份保留文字和出处并报告；备份没有声明图片的笔记可以恢复文字并提示。声明的图片在备份目录中缺失、被改动、超限或路径无效时拒绝恢复，避免把传输损坏冒充完整成功。恢复先准备经验证的图片，再一次提交笔记；数据库失败回滚本次新增内容，不删除已有图片。

普通 Markdown 的 `manjian-notes-export` v2 manifest 继续用于归档，新增 sourceLinks 等兼容字段；它不是上述独立备份恢复协议，也未实现任意 Markdown 导入。HTML 与 Markdown 各条笔记均带稳定 `manjian://` 回源链接。Eagle 保持主动导入、重复跳过且保留人工修改的现有语义。

## 已执行的专项验证

使用 Flutter 3.44.9／Dart 3.12.2。本地文件与组件测试采用合成资料，不对日常漫画、账号或笔记执行删除及覆盖恢复。

| 专项 | 已确认结果 | 说明 |
| --- | --- | --- |
| 笔记数据模型、迁移、Memory／SQLite 查询与服务 | 初次专项 60 项通过 | 包括重开恢复、旧 schema 升级、批量失败回滚与状态默认值；后续新增回归以最终统一验收为准 |
| 笔记独立备份／恢复 | 最新 19 项通过 | 包括脱离漫画、重复恢复、冲突保留、图片哈希及失败回滚 |
| 附件健康与生命周期 | 15 项通过 | 包括校验、修复原始版本限制及安全孤儿回收 |
| 整页创建、编辑及 Markdown／HTML 导出 | 37 项通过 | 五个直接回归文件，包含正文为空仍可显式标为已整理、稳定链接解析与 HTML 转义 |
| 原生筛选面板 | 3 项通过 | 通道模拟验证人工整理状态选择、保持和重置，不等同于 AppKit 实窗验收 |
| ReaderLauncher 来源查阅 | 最新 9 项通过 | 真正写入整页 PNG 与快照；新旧来源版本拒绝、快照／附件版本冲突及进度保护 |
| 相关创建／编辑／导出静态分析 | 无问题 | 最新集成仍需下方全仓统一检查 |

可复跑命令（仓库根目录）：

```sh
flutter test apps/comicnotes/test/note_composer_test.dart apps/comicnotes/test/native_forms_test.dart apps/comicnotes/test/note_export_test.dart apps/comicnotes/test/note_html_export_test.dart packages/comicnotes_reader/test/comic_reader_screen_test.dart --reporter expanded
flutter test apps/comicnotes/test/reader_source_test.dart apps/comicnotes/test/note_native_panels_test.dart --reporter expanded
flutter test apps/comicnotes/test/note_backup_test.dart apps/comicnotes/test/note_attachment_health_test.dart apps/comicnotes/test/notes_workspace_test.dart --reporter expanded
```

这些是不同阶段的专项结果，不能相加当作最终全仓测试数；最终源代码状态的统一检查、macOS 构建及真实窗口情况在收尾后补入下节。

## 最终统一验收

使用与 `tools/check_comicnotes.sh` 相同范围的显式本地命令完成检查，不依赖远程 CI：

| 检查 | 结果 |
| --- | --- |
| 全范围 Dart 格式检查 | 240 个文件，0 个需要修改 |
| 11 个应用／包静态分析 | 无问题 |
| 八个核心包 `dart test` | 239 项通过（4／12／22／5／5／19／43／129） |
| 阅读器、设计组件及应用全量 Flutter 回归 | 463 项通过 |
| 最后增补的分页与旧笔记恢复回归 | 工作区 8 项、独立备份 19 项通过，含全量回归之后新增的 2 项测试 |
| 最终 macOS Debug 构建及本机更新 | 构建成功，已按固定签名脚本安装并正常启动本地测试版 |
| Flutter 明色／深色／760px 窄窗渲染 | 10 项通过，逐图检查无溢出，保存操作可见 |
| diff 空白检查 | 通过 |

全量回归共 702 项通过，最后新增的 2 项回归也已通过；专项执行次数不重复计入测试总数。分页回归确认孤立笔记来源目录只读取每文档代表，不把全部笔记正文加载到界面；结果仍使用原有分页。旧笔记在备份补充出处后恢复到原库时跳过未改变的记录，不把缺少可选快照误报为内容冲突。

主要复跑命令：

```sh
flutter analyze packages/comicnotes_{core,sources,application,annotations,library,documents,database,reader,design,source_baidu} apps/comicnotes
for package in core sources application annotations library documents database source_baidu; do
  (cd "packages/comicnotes_${package}" && dart test --reporter expanded) || exit 1
done
flutter test packages/comicnotes_reader/test packages/comicnotes_design/test apps/comicnotes/test --reporter expanded
(cd apps/comicnotes && flutter build macos --debug)
(cd apps/comicnotes && flutter test --dart-define=UI_CAPTURE=true test/notes_workspace_test.dart --reporter expanded)
git diff --check
```

本地执行日志：`/private/tmp/manjian-n3-verified-dart.log`、`manjian-n3-final-flutter.log`、`manjian-n3-paged-workspace.log`、`manjian-n3-legacy-backup.log`、`manjian-n3-verified-analyze.log`、`manjian-n3-verified-build.log`。视觉检查使用合成资料和缺附件场景，不冒充日常资料库或 AppKit 真机交互截图。构建中 Xcode 提示 iOS CoreSimulator 版本过旧，不影响 macOS 构建成功；本轮未执行 iOS 验收。

未使用外部 Chrome。Profile／Release、Keychain 宿主及真实 Eagle 沿用历史独立验证，不将它们算作本批次重新执行。PR 创建仅使用常规自动检查，不手动追加 CI 或 Profile／Release 构建。

## 本地测试版安装验收（2026-11-03）

- 正常退出旧测试版后，通过 `bash tools/install_manjian_local.sh` 更新 `~/Applications/Manjian-Test.app`，启动成功，并在实际窗口确认笔记工作区、回收站及「笔记管理」中的附件管理／独立备份／恢复入口。
- 构建与安装版 Dart 内核 SHA-256 一致；深度严格签名验证通过；安装的凭据 helper 与原固定签名 helper 字节一致，未改变凭据访问身份。
- 首次启动将实际资料库从 schema v12 升到 v13；SQLite integrity_check 为 ok，foreign_key_check 无错误。升级前后已有书库数量及阅读进度一致。安装时实际资料库没有笔记／附件，非空笔记与附件迁移、恢复的保证来自上面的合成资料与 SQLite 回归测试。
- 实际窗口验收仅导航与查看入口，未对用户资料执行删除、回收、备份恢复或重建图片。验收图保留于本机，不上传到 PR。
- 本次 PR 基于远端 main `bac9d1c`，还包含此前尚未推送的存储书架／安全文件移除和 Books 主页／手动欲读清单两个独立提交；N3 另作独立提交，PR 标题与正文覆盖最终实际范围。

## 后续批次

本轮没有实现合集、独立 Work 身份及跨系统映射、Obsidian 按作品持续发布／人工编辑冲突合并、通用 Markdown 导入、笔记版本历史、OCR、AI、知识网络、专题封面或完整数据分析。下一步应在现有独立备份和生命周期之上建设合集，再处理 Work 映射与 Obsidian 发布。普通创建时间排序继续可用，但没有将其称为新的时间线展示模式。
