# OPDS 客户端与外部阅读验证

最新一轮见[源站连接复用、预生成与自动画质实测](opds-cbz-first-load-20261227.md)。

内置云端漫画库的后续实测见[百度直链分段读取与离线验收](opds-baidu-range-20261227.md)、[在线翻页的弱网验收](opds-weak-network-20261227.md)、[持续低速与停留预取验收](opds-sustained-slow-20261227.md)、[服务端按页出图评估](opds-page-delivery-feasibility-20261227.md)和[内置 CBZ 按页服务实站验收](opds-cbz-page-delivery-20261227.md)（2026-12-27）。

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

## 第一轮已执行的测试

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

## 第二轮复审（2026-11-18）

本次继续审查 PR #91，以首轮提交 `4b5e0b46046c078438c3c06987b5dce7034a2625` 为起点。下方只记录第二轮发现、修改及重新执行的验证，不将首轮 508 项测试重复累计。没有新增依赖、数据库迁移、后台任务或首页布局调整。

### 确认的问题与处理

| 问题 | 修正与回归证据 |
| --- | --- |
| 最近阅读按阅读时间排序，打开时却选最新准备的格式／版本 | 保存条目携带实际最近阅读的 `DocumentId`，详情按这个 ID 恢复；超过最新 20 条资源仍能单点找回。UI 用例保留旧离线副本、笔记和进度，再准备 22 个新版本，确认仍打开原文档 |
| 较早保留的版本缺少可达选择入口 | 在“更多条目操作”内增加本机版本选择，每页 20 条；UI 用例在 520×420、1.5 倍字、深色主题下翻至下一页并读取旧离线文档，Keychain 读取／写入均为 0。旧版本没有原副本时不借用最新内容 |
| 旧云端引用／位置迁移同步可绕过在线记录隔离 | 6 处 SQL 路径补充按文档主键检查 `catalog_resources`，覆盖导入、导出和远端同文件复用。4 个公开 API 用例先复现了在线记录被接受、导出或错误合并，再验证修复；普通文档同步和本机主动云端副本修复仍通过 |
| 文件 resolver 的取消没有传到共享目录刷新 | stat、Range 打开、下载使用可取消 resolver；详情和文件按条目合并刷新。一个等待者退出不取消其他等待者，最后一个退出停止 HTTP、阻止迟到读取回填，并跳过尚未开始的排队观察写入 |
| 快速取消／重试可绕过尚未返回的系统读取配额 | 共享刷新最多 24 项；已经取消但仍等待本次快照／凭据读取返回或提交退出的任务继续计数。外层取消和 HTTP 错误仍及时返回，新操作不加入已取消任务。已开始的系统写入按原流程提交或处理错误，不承诺可撤销 |
| 首次连接的数据库写入失败可能遗留孤立凭据 | 在原连接提交队列内清理这次新写入的认证 secret，后续成功登录不受旧清理影响 |
| 返回目录失败丢失历史；封面离屏后立即重现会复用取消任务 | 只有成功返回上级才出栈；再次可见的封面使用新任务。真实 HTTP 用例分别覆盖 503 后重试、旧请求未退出时立即重新请求 |
| MIME 写法变化使刷新后的签名链接被误判为两个版本；HTML 段落黏连 | 只对直接获取链接规范化 MIME 分组，保留 Atom 参数语义及真正的多版本歧义保护；纯文本简介保留段落和换行，原解析预算不变 |
| 声明 CBZ／ZIP 却返回 PDF 的响应会先下载后拒绝 | 3 种支持的 ZIP／CBZ MIME 在文件头阶段要求 ZIP 签名。真实分块 HTTP 在修复前向队列交付错误内容，修复后在后续正文尚未发送时拒绝，交付字节数为 0 |

### 查询开销

最初的最近阅读版本查询会在分页之前重复计算，合成样本中增加约 22–25 ms，未采用该写法。最终实现先排序分页，再为可见条目解析最近阅读版本；版本选择器和阅读按钮另用 `progressForDocument` 按主键取得进度，不构造整个 `LibraryEntry`、枚举所有版本或加载页面映射。

下面是 Python `sqlite3` 内存数据库的最小表／索引基准：单连接、10,000 条保存条目、30,000 个资源版本、20,000 条进度，每页 80 条、`OFFSET 0`。旧、新 SQL 交替执行 9 轮，丢弃前两轮，取后 7 轮中位数。计时含 SQL 与 `fetchall()`，不含样本构造、Dart 模型解析、网络或渲染。

| 查询 | 首轮 SQL | 第二轮最终 SQL | 增量 |
| --- | ---: | ---: | ---: |
| 收藏列表 | 4.538 ms | 4.692 ms | +0.154 ms |
| 最近阅读列表 | 40.211 ms | 40.783 ms | +0.572 ms |

样本同时断言排序未变、最近阅读文档正确。`EXPLAIN QUERY PLAN` 显示分页子查询之后才按 `catalog_resources_latest` 索引前缀和进度主键查找；新增旧同步隔离同样使用资源文档主键。以上只说明本次查询改动的局部开销，不代表实际设备的整屏耗时或总体内存。

### 第二轮重新执行的验证

| 范围 | 结果 | 说明 |
| --- | --- | --- |
| `comicnotes_catalogs` 全包 | 47 项通过 | 包含本轮新增 5 项解析、取消和传输用例 |
| `comicnotes_database` 全包 | 180 项通过 | 包含本轮新增 6 项版本身份、分页和旧同步隔离用例 |
| 在线应用层 | 57 项通过 | service 25；controller 11；UI 12；reader 7；记录闭环 2；其中本轮新增 12 项 |
| 原有应用路径定向回归 | 62 项通过 | 完整备份、便携归档、笔记同步、进度同步、笔记出处、下载队列、登出离线阅读、PDF，共 8 个文件 |

合计 **346 项独立测试通过**，本轮新增 **23 项**；没有把分批重复运行的测试重复计数。快照和凭据延迟读取测试在修复前都观察到第 25 个读取仍被启动，修复后第 25 次被限流，释放已有读取后可恢复；另覆盖仅断开 session、没有 caller token 时的及时取消。

协议和数据库在各自包中执行 `dart test --reporter expanded`。本次应用合跑命令为：

```bash
# apps/comicnotes
flutter test --no-pub \
  test/online_catalog_service_test.dart \
  test/online_catalog_controller_test.dart \
  test/online_catalog_ui_test.dart \
  test/online_catalog_reader_integration_test.dart \
  test/online_catalog_record_flow_test.dart \
  test/library_backup_test.dart \
  test/portable_library_archive_test.dart \
  test/notes_sync_data_test.dart \
  test/reading_progress_sync_test.dart \
  test/note_workspace_sources_test.dart \
  test/download_queue_test.dart \
  test/downloaded_logged_out_test.dart \
  test/pdf_document_test.dart --reporter expanded
```

第二轮修改的 15 个 Dart 文件静态分析无问题，格式检查无变化，`git diff --check` 通过。再次独立执行上文的 Linux debug bundle 构建，退出码 0；这仍是 Dart kernel 与资源打包验证，不代替 Apple 原生编译、系统 Keychain 或真实服务器联调。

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
