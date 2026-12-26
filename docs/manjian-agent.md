# 用 MCP 操作漫笺

[说明目录](README.md) · [书库与阅读](guide/library-and-reading.md) · [聚合目录与卷册元数据](guide/metadata-and-chapters.md)

Mac 和 Windows 均可启用漫笺的本机 MCP，让 Codex 查询作品、卷册、文件版本、阅读位置和笔记，或按你的指令导入漫画、更新笔记、核对卷册资料。账号授权、文件选择和恢复书库等操作可用 `open_workflow` 打开漫笺窗口继续。

本文适用于漫笺 `1.0.4+63` 的 Mac 和 Windows 桌面版及配套适配器。可在「设置 → 通用 → 关于」确认构建号，再用 `get_library_info` 核对接口版本。iPhone、iPad 和 Android 不提供本机 Agent 入口。[平台功能对照](guide/features.md#平台功能对照)

完成配置后，可先让 Codex 查找一部已经入库的作品并列出它的版别和卷册。读写操作使用同一个运行中的漫画书库，凭据由你在设置里授予。[在 Codex 中启用漫笺](#在-codex-中启用)

## 可用工具

当前主分支的适配器提供 51 个工具，应用接口报告 `capabilityVersion: 5`。更新适配器后请重新载入客户端。已有调用可以继续使用原来的工具名。

| 要做的事 | 工具 |
| --- | --- |
| 查询书架、文件版本、阅读位置与页 ID | `list_shelves`、`get_document`、`list_document_pages` |
| 搜索、读取与编辑笔记 | `search_annotations`、`get_annotation`、`create_annotation`、`change_annotation`，支持回收站、恢复与笔记深链 |
| 修改阅读进度、个人评价与整理备注 | `set_reading_progress`、`save_personal_review`、`get_library_remark`、`save_library_remark` |
| 整理卷册资料和目录 | `get_editorial`、`search_volume_metadata`、`save_editorial`、`fill_mangatag_metadata`，支持台版与日版检索、出版社补充及 MangaTag 侧车补齐 |
| 浏览网盘和登记远程漫画 | `list_sources`、`browse_source`、`preview_imports`、`commit_imports`，使用漫笺已连接的账号 |
| 管理离线下载、坚果云同步和本机偏好 | `list_downloads`、`manage_downloads`、`get_sync_status`、`sync_now`、`get_preferences`、`set_preferences` |
| 导入本地文件 | `get_local_import_inbox`、`import_local_files` |
| 按原文件名批量重算显示名称 | `preview_volume_names`、`apply_library_changes` |
| 批量扫描目录、导出卷册 | `scan_volume_chapters`、`export_volume` |
| 转换及发送 Kindle EPUB | `export_volume` 的 `kindleEpub` 格式、`send_kindle_epub` |
| 导出笔记、合并标签 | `export_annotations`、`list_annotation_tags`、`merge_annotation_tags` |
| 创建备份、管理缓存 | `create_backup`、`get_storage_usage`、`clear_cache` |
| 打开需要交互的功能 | `open_workflow`，支持原生文件选择、裁封面、卷册资料、笔记发布、备份恢复、账号及同步配置 |

新增写入工具建议传入 `get_library_info` 返回的 `libraryId`。笔记、书目资料、阅读进度、评价和备注的写入接口使用当前修订或原值核对变更。下载工具支持选择 `replicaId`。除百度可使用 fsid 或精确路径，其他网盘使用 `browse_source` 返回的 locator，导入提交时重新核对文件版本。

例如，要求漫笺打开指定卷册的 Kindle 发送窗口。

```json
{"workflow":"kindleSend","documentId":"document-from-get-document"}
```

`dispatched: true` 表示漫笺已接收打开请求。账号授权、系统文件选择、备份恢复及原文件删除可在窗口内完成。笔记截图取自阅读器。漫笺在 Mac 上使用系统钥匙串，在 Windows 上使用当前用户的 DPAPI 保护凭据。

## 直接操作本机文件

- `get_local_import_inbox` 返回本机导入目录。把漫画文件复制到该目录，再用 `import_local_files` 传入明确的文件名。漫笺读取内嵌资料和文件名，使用与界面导入相同的卷号、语言版别和入库规则。
- `scan_volume_chapters` 可检查最多 20 册本机漫画。EPUB 优先读取原生目录，CBZ 和 PDF 可传 `ocrLanguage` 扫描印刷目录。Windows 需安装对应的 OCR 语言组件。返回的 `pageIndex` 从 0 起算，无法确定时为空。先核对候选，再用 `get_editorial`、`list_document_pages` 和 `save_editorial` 保存已确认的页锚点。Mac 可用 `export_volume` 的 `nativeCopy` 格式导出含原生目录的副本和匹配侧车。Windows 请用 `editorialJson` 或 `mangaTag` 导出资料。
- `export_volume` 也支持 `editorialJson`、`mangaTag` 和 `kindleEpub`。Kindle 文件默认采用 Paperwhite 3／4 尺寸，单册 EPUB 上限为 49,999,999 字节，可按邮件附件限额调低 `byteLimit`。收到明确发送请求后，把已完成的导出任务 ID 传给 `send_kindle_epub`。发件和收件地址取自漫笺已配置的账号。成功状态表示 SMTP 接受了附件，Kindle 到达和转换由设备端确认。
- `export_annotations` 按笔记 ID 导出 Markdown 或独立 HTML。`create_backup` 支持 `notes` 和 `library` 两种范围，返回备份文件夹及清单路径。

长操作返回 `jobId`。用 `get_job` 查看进度、结果、失败原因和本地输出路径。进程内保留最近 50 个文件任务，生成的文件留在本机导出目录。支持取消的任务可以调用 `cancel_job`。云端导入仍使用原有持久任务。

## 在 Codex 中启用

1. 运行包含「Agent 接入」的桌面版漫笺。准备配套的 `tools/manjian_mcp` 适配器与 Node.js 20.3 或更高版本，从仓库根目录安装依赖。Mac 终端使用以下命令。

   ```sh
   npm ci --prefix tools/manjian_mcp --omit=dev
   command -v node
   ```

   Windows PowerShell 使用以下命令。

   ```powershell
   npm.cmd ci --prefix tools/manjian_mcp --omit=dev
   (Get-Command node.exe).Source
   ```

2. 在漫笺打开「设置 → 数据 → 自动化 → Agent 接入」，开启「允许本机 Agent 接入」。输入或选择本仓库中 `tools/manjian_mcp/server.mjs` 的绝对路径。如果 Codex 由桌面应用启动，可填写上一步显示的 Node 绝对路径。
3. 点击「复制 Codex 配置」。将两段配置合并到本机的 Codex 配置文件。默认路径在 Mac 为 `~/.codex/config.toml`，在 Windows 为 `%USERPROFILE%\.codex\config.toml`。已有 `[mcp_servers.manjian]` 时更新对应项，保留其他服务器及全局设置。配置含本机访问凭据，请勿公开分享。
4. 保持漫笺运行，重启 Codex 会话以载入配置。让客户端调用 `manjian` 的 `get_library_info`。应返回 `connected: true`、接口版本和资料库 ID。漫笺设置页会显示监听地址和最近一次鉴权请求的时间。

下面以 Mac 路径为例。Windows 请直接使用设置页生成的配置，保留其中的路径转义。[Codex 官方 MCP 配置](https://developers.openai.com/codex/mcp/)

```toml
[mcp_servers.manjian]
command = "/absolute/path/to/node"
args = ["/absolute/path/to/ComicNotes/tools/manjian_mcp/server.mjs"]
tool_timeout_sec = 180

[mcp_servers.manjian.env]
MANJIAN_AGENT_URL = "http://127.0.0.1:17383"
MANJIAN_AGENT_TOKEN = "PASTE_FROM_MANJIAN_SETTINGS"
```

关闭「允许本机 Agent 接入」会关闭监听。重新开启可继续使用同一凭据。点击「撤销旧凭据」会轮换凭据，旧客户端之后的新请求会失败，重新复制配置并重启客户端即可恢复。应用已接收的任务仍可在重新连接后查询。

macOS 上点主窗口的红叉会收起窗口，漫笺继续运行，Agent 仍可查询和管理书库。此时菜单栏右侧会显示漫笺图标，点图标后可选择「打开漫笺」或「退出漫笺」。也可以点 Dock 图标或通过 Agent 打开作品来恢复窗口，恢复后菜单栏图标会收起。没有可见窗口时，漫笺暂停自动解析、封面队列和定时同步轮询。已开始的任务、主动下载与变更触发的同步可以继续。按 ⌘Q 或选择「退出漫笺」会结束进程和本机接入。

## 从百度网盘导入指定漫画

以下示例适用于已配置个人百度应用并连接对应账号的 Mac。1.0.4 正式版不提供百度或 115 的私测网页快捷授权。使用 Windows 时，可通过 `list_sources` 查看其他已连接的来源，用 `browse_source` 返回的 `locator` 选择文件。[各网盘的连接条件](guide/data-and-sync.md#连接自己的网盘)

先在漫笺「设置 → 账号 → 管理网盘账号…」连接对应百度账号，再在 Codex 启用能够访问同一账号的百度网盘 MCP。使用账号内的现有文件。分享链接及提取码需先由用户通过网盘流程处理。

1. 对 Agent 说明明确范围，例如「在百度网盘 /漫画/海边来信 目录里找第 1、2 卷 CBZ，作为新作品《海边来信》，版本填『普通版』。只登记远程文件。」
2. Agent 使用客户端发现的百度工具查找候选。提供文件名搜索和列目录的接入可分别使用 `file_keyword_search`、`file_list`。例如在支持这些参数的接入中，使用 `file_keyword_search` 的 `key` 搜索作品名，按 `page` 翻页。工具参数及名称以客户端发现的契约为准。
3. 用漫笺 `list_sources` 选择已连接的百度来源并取得 `sourceId` 与 `accountId`。用 `search_library` 和 `get_series` 检查已有作品、版别和重复候选。如果有多个账号且身份无法确定，请先选择一个。精确 fsid 必须按十进制字符串传递。无法确认数字转换是否保留原值时，请传网盘内的精确路径。
4. 通过 `preview_imports` 核验具体文件并冻结计划。以下为合成示例，请替换来源 ID、账号 ID 和路径。已登记作品使用 `seriesId`。新作品使用明确指定的 `newSeriesTitle`。

   ```json
   {
     "provider": "baidu",
     "sourceId": "source-from-list-sources",
     "accountId": "account-from-list-sources",
     "files": [
       {"path": "/漫画/海边来信/海边来信 01.cbz", "volumeNumber": 1},
       {"path": "/漫画/海边来信/海边来信 02.cbz", "volumeNumber": 2}
     ],
     "defaults": {"newSeriesTitle": "海边来信", "edition": "普通版"},
     "download": false
   }
   ```

5. 检查预览返回的账号、版本证据、目标和逐项状态。有重复候选或归属歧义时集中确认。确认后将返回的 `planId` 和本次稳定的 `requestId` 传给 `commit_imports`。响应丢失时复用两者查询同一任务。目录扫描返回 `complete: false` 时，检查 `discoveryErrors` 和已发现项，再决定是否用 `allowPartial: true` 提交这一子集。
6. 用 `get_job` 查看逐项结果和 `resource.link`。已登记项可在书库打开，或用 `open_resource` 发送现有深链。打开单本为查阅模式，保留正常阅读进度。未准备成功的文件仍可显示为已登记。需要整册离线时在预览显式设 `download: true`，并从应用的下载队列查看下载进展。
7. 需要更正整理结果时，使用 `preview_library_changes`、`apply_library_changes`。例如先预览 `{"changes":[{"kind":"wantToRead","seriesId":"series-from-result","patch":{"included":true}}]}`。使用返回的计划 ID 与新请求 ID 提交。

`registered` 表示本机登记完成，`prepared` 表示本机已保存页索引，`downloaded` 表示本机已有完整下载副本。`preparationState` 会区分待准备、已准备和失败。若下载队列已停止，请在漫笺手动继续队列。`sync` 会区分 `notConfigured`、`pending` 和 `published`。已发布表示本机快照上传完成，另一台设备可在随后同步时接收。重启后首次确认快照前显示待发布。

## 接口与参数

MCP 适配器使用 stdio 和 MCP TypeScript SDK，通过本机 HTTP 转发。直接使用 HTTP 时，向 `POST http://127.0.0.1:17383/v1/tools/<tool>` 发送 JSON 对象。使用 `Content-Type: application/json` 和 `Authorization: Bearer <本机凭据>`。最大请求体为 1 MiB。服务仅绑定 IPv4 回环地址，检查 Host 并拒绝带 Origin 的请求。[MCP SDK 文档](https://ts.sdk.modelcontextprotocol.io/v2/)

HTTP 成功响应为 `{"result":{...}}`，失败响应为 `{"error":{"code":"...","message":"...","details":{...}}}`。MCP 成功时直接返回结果对象作为结构化内容，失败时标记 `isError` 并保留 `error` 对象。适配器自身输入验证失败由 MCP SDK 返回。应用未运行或未启用接入时，MCP 调用返回 `app_unavailable`。

| 工具 | 参数和行为 |
| --- | --- |
| `get_library_info`、`list_sources` | 空对象。查询资料库标识、版本、来源状态及非秘密账号标识。 |
| `search_library` | `query` 最长 300 字符，可省略。默认 `limit: 30`，范围 1–100。`offset` 默认 0，续页使用 `nextOffset`，空值表示到达末页。返回卷册／文件和所属作品。 |
| `get_series` | `seriesId`。返回作品资料、卷册与版别、书架、书签、副本和资源缺口概览。 |
| `list_annotations` | `documentId` 必填，可传 `get_library_info` 返回的 `libraryId` 核对当前库。分页参数同 `search_library`。按更新时间倒序返回单本的有效笔记，时间相同时按笔记 ID 排序。 |
| `get_personal_review` | `targetType` 为 `publication` 或 `series`，`targetId` 为漫笺对应稳定 ID。可传 `libraryId` 核对当前库。只读返回本人评价、修订号、清空标记与独立来源快照。 |
| `get_reading_statistics` | 可传 `seriesId` 限定系列，省略时汇总当前库；可传 `libraryId` 核对。只读返回今日、本周、本月、本年与累计的已保存有效阅读毫秒数。 |
| `preview_imports` | `sourceId`、`accountId` 必填，`provider` 可声明 `baidu`。传 1–500 个 `files`，或一个 `directory` 加显式 `recursive`。目录扫描最多处理 500 个文件、500 个目录，超出或枚举失败会标记不完整。支持 CBZ、PDF、图像 EPUB 和经典图像 MOBI，实际内容由应用的生产阅读链路校验。 |
| `commit_imports` | `planId`、`requestId` 必填。`allowPartial` 用于确认不完整目录的子集。返回带 `jobId` 的任务。 |
| `get_job`、`cancel_job`、`retry_job` | `jobId`。查询、取消剩余项，或恢复重启中断的待处理项／重试可重试失败项。已提交项保留。 |
| `preview_library_changes` | `changes` 为 1–100 项整理 patch。计划包含基于预览时的资料检查。 |
| `apply_library_changes` | `planId`、`requestId`。应用计划并返回 `operationId`。已被编辑的目标会要求重新预览。 |
| `undo_operation` | `operationId`。入库任务使用其 `jobId`。有后续编辑、阅读或笔记依赖时会保留对应数据并报告冲突。 |
| `open_resource` | `seriesId`、`documentId` 或 `annotationId` 三选一。返回派发状态，界面按现有深链流程处理并保护未保存工作。 |

`list_annotations` 自 `capabilityVersion: 2` 可用。结果含 `libraryId`、`documentId`、`items` 和 `nextOffset`。每项含 `documentId`、`annotationId`、`pageId`、`kind`（`region`、`pageNote` 或 `bookmark`）及漫笺原生笔记 `link`。若已有页序，`pageIndex` 从 0 起算。标题或无标题时的正文摘要最多 160 个字符，截图、附件和完整正文留在漫笺。可使用原样 `link` 回到笔记。书库切换时若提供旧 `libraryId`，返回 `library_mismatch`。当前库找不到指定单本时，返回 `document_not_found`。

`get_editorial` 默认读取已保存的卷册资料。传入 `includeSourceMetadata: true` 可读取漫画和同名 MangaTag 侧车，并将原资料单独返回在 `sourceMetadata` 中。此操作可能访问网盘。对已入库的系列，可调用 `fill_mangatag_metadata` 并传入 `seriesId`。用 `get_job` 查看补齐、无需更新、无可用侧车和失败卷数。批量补齐保留人工字段和草稿。

### 个人评价与阅读时间的只读接口

`get_personal_review`、`get_reading_statistics` 自 `capabilityVersion: 3` 可用。二者不会联网拉取、写入本机数据、打开阅读器或修改阅读进度，也不向 MediaCore、Bangumi 或其他平台提交内容。调用前用 `get_library_info` 获取 `libraryId`，需要跨应用保存时始终保留这一命名空间。

个人评价示例：

```json
{"targetType":"publication","targetId":"publication-from-search-library","libraryId":"library-from-get-library-info"}
```

`targetId` 使用 `search_library` 或 `get_series` 返回的 `publicationId`／`seriesId`，不能填 `documentId`、标题、Bangumi ID 或 MediaCore UID。同一卷册的不同文件版本共享 `PublicationId`；整部作品的评价独立存储。返回完整的 `manjian-personal-review/v1` 对象：

- `libraryId` 和 `target: {type, id}` 标识当前库内的评价对象。
- `review: null` 表示尚无本机评价记录；已有记录包含 `revision`、`rating`、`comment`、创建／更新时间以及可能的 `deletedAt`。评分为 0–10，可带小数；`null` 表示未评分，0 是有效分数。
- 主动清空会保留递增修订号和 `deletedAt`，不能当成从未评价。来源快照不会将清空的评价自动恢复。
- `sources` 保留已明确关联的来源、账号范围、外部对象和候选快照。候选快照的 `fields` 中缺字段表示来源没有提供，显式 `rating: null` 或 `comment: ""` 表示来源明确为空。
- 对未删除的本机评价，可提供 `mediaCoreCollection` 兼容投影，面向未来 MediaCore 适配。完整清空和修订语义仍以外层对象为准；当前没有 MediaCore 写入端或双向同步。

评价与历史记录独立于漫画文件寿命；接口可以读取文件移除后保留的数据。没有记录的有效目标返回 `review: null` 和空来源列表；这不验证目标是否仍在书库中。未知 `targetType` 或无效参数返回 `invalid_arguments`。具体身份映射、来源采纳和清空处理见[阅读统计与个人评价](reading-stats-and-personal-reviews.md)。

阅读时间结果含 `libraryId`、`seriesId`（全库时为 `null`）、`asOf`、`localDay`、`utcOffsetMinutes`、`weekStartsOn: "monday"`、`unit: "milliseconds"`，以及整数 `today`、`week`、`month`、`year`、`total`。前四项按应用本地日历汇总到当日，本周从周一开始；`total` 为累计有效阅读时间。结果读取已落库的检查点，不会为查询额外计时。无记录时返回 0，指定系列也可读取漫画移除后保留的时间。两个接口提供了错误的 `libraryId` 时均返回 `library_mismatch`。

每个百度文件至少传 `fsid`（正十进制字符串，须在有符号 64 位范围内）或 `path`（网盘账号内绝对路径）。可提供 `name`、`size`（正整数字节）、`revision`、`modifiedAt`（ISO 8601）辅助核验。实际采用的 `source` 证据包含核实后的 ID、路径、文件名、大小、格式、版本和修改时间。版本使用百度提供的摘要，或退回到明确的修改时间证据。文件建议与可选的 `defaults` 可提供 `title`、`seriesId` 或 `newSeriesTitle`、`publicationType`、`volumeNumber`、`sortOrder`、`edition`、`shelfIds`（最多 50 项）。省略 `publicationType` 时登记为 `volume`。只有 `volume`、`chapter` 可指定 `volumeNumber`。卷号和排序支持 0–1,000,000 的整数。排序默认沿用卷号，无卷号时默认为 0。预览会把核实的来源和拟应用的整理结果分开返回。

同一册的不同格式或版别可在一个显式文件计划中逐项设置相同的 `publicationGroup`。同组至少有两个不同且尚未登记的来源文件，须明确提供同一个 `title`，并采用相同系列、类型、卷号和排序。各文件可以指定不同的 `edition`。预览为整组冻结一个出版物 ID，提交后每个文件仍有独立的文档 ID。已登记的文件需要保留原有书库身份。单个文件提交失败时可检查该项的结果，应用会保留已成功的登记。

整理 patch 的 `kind` 决定目标及字段。省略表示保持原值，明确的 `null` 只用于允许清空的字段。

| `kind` | 目标和 `patch` |
| --- | --- |
| `series` | `id` 为系列 ID。可改 `title`、`originalTitle`、`sortTitle`、`author`、`description`、`publicationStatus`。 |
| `publication` | `id` 为卷册 ID。可改显示名 `title`、全名 `fullTitle`、`seriesId`、`type`、`number`、`sortOrder`、`releaseDate`。类型支持 `volume`、`chapter`、`special`、`fanbook`、`artbook`、`other`。发行日期使用 ISO 8601。 |
| `edition` | `documentId`，以及 `label`。 |
| `wantToRead` | `seriesId`，以及 `included`。 |
| `shelf` | 更新／删除时传 `shelfId`，创建时传标题。可改 `title`、`sortOrder`，或传 `delete: true`。 |
| `shelfMembership` | `shelfId` 和 `seriesId`／`documentId` 之一，以及 `included`。 |
| `bookmark` | `seriesId`，编辑／删除时传书签 `id`。可改 `url`、`label`、`position`，或传 `delete: true`。 |

典型失败包括 `unauthorized`（更新凭据），`account_mismatch`（重新选择实际匹配的来源），`path_unresolved`（检查账号内的唯一精确路径），`version_changed`（重新核验文件），`incomplete_discovery`（检查目录扫描范围）及 `revision_conflict`（重新预览）。每次不同提交使用不同 `requestId`，复用同一键只能提交同一冻结计划。同账号、同 fsid、同版本的已登记项保留既有笔记、进度和人工整理。

下面是 `get_job` 的简化示例。第一项已登记，第二项的来源版本发生变化，需要重新预览。

```json
{
  "jobId": "job-from-commit",
  "state": "finished",
  "items": [
    {"index": 0, "state": "registered", "documentId": "actual-document-id", "sync": "pending"},
    {"index": 1, "state": "failed", "code": "version_changed", "retryable": false}
  ]
}
```

旧登记缺少可核对的版本证据时返回 `existing_version_unverified`，保留原有条目供核对。撤销入库会先检查整批新增条目的后续依赖，有任一冲突时可从 `details.documentId` 找到该条目。

凭据授权覆盖当前资料库的查询和编辑，包含完整笔记和短评、阅读进度，以及用已连接账号浏览网盘、下载和同步。请将凭据交给你信任的本机客户端。Agent 凭据保存在本机 Keychain。应用设置可暂停监听，轮换凭据可撤销客户端后续访问。网页书签会按用户保存的原网址返回。来源密码、网盘令牌和临时下载地址由应用内部管理。
