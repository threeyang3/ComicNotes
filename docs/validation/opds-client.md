# OPDS 客户端与外部阅读验证

验证日期：2026-11-18。使用方式见[在线书库](../guide/online-catalogs.md)，数据与预算决策见 [ADR 0010](../adr/0010-opds-external-catalogs.md)。

## 真实基线与改动范围

执行时 `main` 为 `e3ee3c0b68017980f7a370bfb1a6b9fa8e100224`，最新未合并的阅读辅助／DeepL 分支为 `codex/japanese-reading-translation-phase1`，HEAD 为 `07c011a81d57404c0376423515df3c162d1e7623`。本轮基于后者创建独立分支 `codex/opds-client-20261118`，保留其功能，以叠加草稿 PR 审查本轮差异。

主要增量是纯 Dart `comicnotes_catalogs` 包、在线书库的次级界面与服务，以及 SQLite schema 37 → 38。现有阅读器、Document/Page 身份、进度、笔记、受管离线副本和下载队列仍负责对应数据。原主页、正式馆藏组织和翻译界面的布局没有重做。

## 自动验证环境

- Linux 执行环境，Flutter 3.44.9、Dart 3.12.2，依赖通过已有缓存离线解析。
- SQLite 使用内存数据库或测试创建的临时目录。本环境运行应用测试时为系统 SQLite 设置了 `LD_LIBRARY_PATH`；不修改应用依赖来适配该容器。
- 网络样本是测试在随机 loopback 端口启动的真实 HTTP server，正文使用最小合法 PNG、CBZ 或受控 PDF fixture。
- Keychain 使用可注入、可延迟的内存替身，PDF 原生方法使用测试 channel。它们不等同于 Apple 真机验收。
- 没有访问真实漫画服务器、调用付费接口、运行 GitHub Actions、安装日常应用或发布构建。

## 已执行的测试

各行按其实际范围计数；重复运行不重复累计。

| 范围 | 结果 | 主要覆盖 |
| --- | --- | --- |
| `comicnotes_catalogs` 解析／HTTP | 25 项通过 | XML 命名空间、相对路径、中文搜索、详情、分页；HTTP 认证、重定向、取消、超时、限流与响应预算 |
| `comicnotes_catalogs` PSE／文件传输 | 17 项通过 | PSE 7 项；严格 Range、真实 CBZ 读取与完整下载传输 10 项 |
| `comicnotes_database` 全包 | 174 项通过 | 新增 22 项目录存储用例，以及既有迁移、组织、进度、笔记和同步测试 |
| core 与 CBZ／EPUB 兼容 | 37 项通过 | 旧 locator JSON、原页面身份、远端 typed locator、归档读取兼容 |
| 在线服务／controller／UI／reader／记录闭环 | 45 项通过 | service 17；controller 9；UI 10；reader 7；完整备份／导出记录闭环 2 |
| 原有功能定向回归 | 124 项通过 | 下方命令列出的 14 个应用测试文件 |
| 既有准备／整理／封面路径 | 76 项通过 | remote preparation 21；Editorial session 13；cover cache 与 editorial quick access 合计 42 |
| PDF | 10 项通过 | 原有 PDF 功能及新增 3 项 OPDS 完整下载确认保护 |

### 可复跑的关键命令

在已配置 Flutter/Dart 和系统 SQLite 的开发环境执行，工作目录在注释中给出。测试不需要真实账号。

```bash
# packages/comicnotes_catalogs
dart test --reporter expanded

# packages/comicnotes_database
dart test --reporter expanded

# packages/comicnotes_core
dart test --reporter expanded

# packages/comicnotes_documents
dart test test/cbz_document_test.dart test/epub_document_test.dart --reporter expanded

# apps/comicnotes：新增应用层测试
flutter test --no-pub \
  test/online_catalog_service_test.dart \
  test/online_catalog_controller_test.dart \
  test/online_catalog_ui_test.dart \
  test/online_catalog_reader_integration_test.dart \
  test/online_catalog_record_flow_test.dart --reporter expanded

# apps/comicnotes：124 项原功能回归
flutter test --no-pub \
  test/library_backup_test.dart \
  test/portable_library_archive_test.dart \
  test/notes_sync_data_test.dart \
  test/reading_progress_sync_test.dart \
  test/note_workspace_sources_test.dart \
  test/download_queue_test.dart \
  test/downloaded_logged_out_test.dart \
  test/source_ui_test.dart \
  test/reader_editorial_launcher_test.dart \
  test/reading_aid_navigation_test.dart \
  test/translation_session_test.dart \
  test/reader_volume_transition_test.dart \
  test/app_bootstrap_test.dart \
  test/startup_reading_test.dart --reporter expanded

# apps/comicnotes：受影响的旧入口保护
flutter test --no-pub \
  test/remote_preparation_test.dart \
  test/editorial_session_test.dart \
  test/cover_cache_test.dart \
  test/editorial_quick_access_test.dart \
  test/pdf_document_test.dart --reporter expanded
```

这些命令可按文件拆开执行。本轮在同一隔离环境分组运行，避免把格式解析测试或界面测试的成功写成真实服务器兼容结论。

## 请求数量与性能证据

本轮核对的是有界行为、真实请求和字节计数，没有给出真实服务器“秒开”或设备总内存承诺。

| 操作／fixture | 观察与断言 |
| --- | --- |
| 纯目录和详情浏览 | 正式作品、卷册、文档表不增加；不获取漫画正文 |
| PSE `open` | 0 个页面请求；初始化身份不抓取整卷 |
| 读取三页样本中的第 0、2 页 | 恰好 2 个图片请求；重读第 0 页命中缓存，不新增请求；越界不发请求 |
| PSE 并发与关闭 | 同时最多 2 个 HTTP 图片传输；最多 8 个待处理请求；关闭取消挂起传输并拒绝迟到结果 |
| 可见封面 | 并发最多 2；大量排队请求取消后不继续启动；同图等待者合并且独立取消 |
| 已入馆藏在线条目的缩略图缺失 | 旧 CoverCache 不会为生成封面自动打开在线正文；已有缓存仍可使用 |
| 服务重启／恢复下载队列 | attach 0 个 Keychain 读取、0 个 HTTP 请求、不启动队列；显式下载后 HEAD→GET→HEAD 共享 1 次目录刷新，旧签名不成为永久身份 |
| Range 返回 `200`／错误范围／缺失强 ETag | 在接受正文之前停止；不把整卷响应偷偷消费为 Range |
| 下载后丢失本地 PDF | 对 `pdf-sha256:` OPDS 文档，远端正文读取 0 字节，不创建完整缓存或临时副本，关闭 source 后要求下载确认 |
| 同样丢失副本的原有非 OPDS PDF | 继续原完整校验流程，保留指纹和 PageId |
| OPDS `pdf-range-v1:` fixture | 首开与重开各读取 128 KiB 样本，PageId 保持；这是样本读取量，不是完整内容一致性证明 |

预算包括：单页目录 2 MiB／500 条、单次浏览最多 100 页／5000 条；封面压缩缓存 4 MiB；PSE 单页响应 16 MiB、压缩页缓存 8 MiB、20,000 页上限。实际图像解码继续受现有阅读器控制；压缩字节缓存上限不是进程 RSS 上限。详情、封面和正文均执行 URL、解码尺寸、取消与会话代际检查。完整上界见 ADR。

## 个人记录、备份与兼容证据

`online_catalog_record_flow_test.dart` 使用真实 `service.prepare` 生成 PSE 页映射，随后写入原 AnnotationStore、reading progress 和 PNG 摘录附件。经断开连接、取消收藏、完整 LibraryBackup 快照、下次启动恢复后，逐项核对五张新表、DocumentId、PageId、内容观察版本、笔记正文和 PNG 内容。NoteWorkspaceSources 仍能找到同一出处。

另一条记录流程将外部资源明确加入馆藏，并同时放入普通文档、普通笔记和附件作为对照：本机／云模式 PortableLibraryArchive、旧书库和进度编码、NotesSyncData 均排除本轮在线文档及其笔记，普通记录仍正常导出。完整 SQLite 备份包含新增记录；平台 Keychain 独立，不随该数据库备份复制。

插页或文件指纹变化会保留旧记录，并要求确认新阅读版本。PSE 同页数换图／重排且没有可靠远端版本证据时，无法自动证明内容是否相同；不能将这项限制描述为已解决。

真实 HTTP 的 UI 用例将 PSE 页数从 2 改为 3：第一次阅读被拒绝；取消新版本确认不增加文档；确认后使用新 DocumentId、3 页映射，从空进度开始。旧 PageId、版本、笔记与进度不变，新版本不自动加入馆藏，该流程不请求漫画正文。

## 界面与构建

界面使用现有 CNDialog 与主题。隔离 widget 样本包括无连接、缺资料、无封面、下载但未入馆藏、断连且有笔记、已关联馆藏。已检查 520×420／1.5 倍字号的深浅主题和 1080×760 布局；临时渲染截图经过目检。窄窗详情正文滚动，关闭和阅读操作保留在可达位置。

改动路径静态分析无问题，48 个改动 Dart 文件格式检查无变化。以下构建成功，退出码为 0，产出了完整应用的 Dart kernel 和 Flutter 资源：

```bash
# apps/comicnotes
flutter --suppress-analytics --verbose build bundle \
  --debug --no-pub --target-platform linux-x64 --target lib/main.dart
```

首次使用默认目标时因容器没有 Android SDK 退出；改为 Linux 目标后，在结束并行测试、独立重跑时完成。本结果验证 Dart 与资源打包，不代表 macOS／iPad 原生编译、签名、系统 Keychain 或原生 PDF／OCR 桥接已通过。

## 最短真机与服务器验收

真实 TaleBook、Calibre、Komga 及平台 Keychain 尚待验证。建议使用隔离测试书库，记录服务器版本、OPDS 地址形态和支持入口；不要把账号、密码或签名链接写入报告。

1. Mac 与 iPad 分别编译测试版本，确认旧书库、已下载漫画、笔记和翻译入口正常；检查深色、大字号、旋转与窄窗。
2. 用匿名及 Basic OPDS 1.2 连接，确认目录、中文搜索、下一页、详情和 HTTP 单连接授权。
3. 对 PSE 首尾页、跨页图及服务端记录位置做阅读验证；留下图文笔记，退出后续读，再断开连接检查笔记与出处。
4. 对支持强 ETag／206 的 CBZ、图片 EPUB 和 PDF 阅读；再用不支持 Range 的入口确认只在同意后进入完整下载队列。取消／失败不得发布半成品。
5. 收藏和下载保持外部状态；确认加入新作品及已有卷册，检查 DocumentId、笔记、进度不变，既有馆藏资料不被稀疏元数据覆盖。
6. 重启后直接进入下载队列；已连接来源按需恢复，启动前没有目录或图片请求。更新签名 URL 后可继续明确启动的下载。
7. 在隔离副本中测试远端插页／文件替换，确认旧记录保留，新版本从第一页开始；最后验证完整备份恢复与旧端同步边界。

## 发布边界与回退

本轮只交付独立分支和草稿 PR。工作流在核对时只有面向 `main` 的 pull request 和手动触发入口，无 push 触发；叠加 PR 以阅读辅助分支为 base，并保留 `[skip ci]` 提交标记。不修改工作流，不合并、不发布、不替换日常应用。

schema 38 为增量迁移，既有 DocumentId、PageId 和归档 JSON 不重写。旧版本会拒绝较新的 schema；如要退回旧应用，先保存本轮完整备份，再使用升级前的完整备份与原应用恢复，不直接让旧版本打开升级后的数据库。仅停止使用在线书库或断开连接不需要降级，也不会清除个人记录。
