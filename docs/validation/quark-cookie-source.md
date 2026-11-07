# 夸克网盘实验验收

仅用于 macOS Debug 只读实验。正式分发仍需确认夸克平台许可及可持续的第三方接入方式。接口、下载地址和网页登录流程可能随服务端变化。

## 启动隔离实验

在实验分支的工作区根目录运行以下命令。本机需要 Flutter 3.44.9、Xcode 和 CocoaPods。

```sh
bash tools/run_manjian_acceptance.sh quark-preview
# 验证会话、资料库与离线副本跨应用进程恢复
bash tools/run_manjian_acceptance.sh quark-preview --restart
```

脚本构建并运行独立应用标识 `com.example.comicnotes.quark-experiment`。资料库、缓存和下载位于本次运行的临时目录，钥匙串使用独立的单次运行服务。带 `--restart` 时，在第一轮保存阅读位置和笔记后用 ⌘Q 退出，脚本会用同一个临时资料库和钥匙串命名空间自动启动第二轮。第一轮保持来源连接，第二轮确认恢复后可断开来源，核对已下载副本。最后一次退出或脚本收到可捕获的中断时，会清除本次会话及临时目录。脚本被强制终止后若有残留，可在钥匙串访问中按 `com.example.comicnotes.quark-experiment.credentials.v1.` 前缀识别。日常安装请另用标准构建。

`quark-preview` 默认关闭取链对照开关。复现已授权的 EPUB／CBZ 取链对照时，隔离 Debug 构建需要额外传入 `--dart-define=MANJIAN_QUARK_LINK_COMPARISON=true` 和 `--dart-define=MANJIAN_QUARK_LINK_COMPARISON_LEGACY=true`。本机单独安装的实验版通过配套启动器运行，以便重用独立资料库和钥匙串范围。

1. 打开「设置 → 数据与账号 → 管理网盘账号…」，选择「夸克网盘（实验性）」。
2. 添加账号时可设置 6 位数字连接密码。已有本机来源请选择「更新会话」，首次为该来源设置密码或输入原密码。扫码后选择「确认账号一致并连接」。漫笺核验夸克会话和根目录，并用夸克返回的昵称和连接密码匹配本机来源。未使用连接密码时仍可自动尝试核验，也可点「已登录，立即核验」。
3. 应用内登录页无法使用时，可以点「高级：输入 Cookie」，在应用中粘贴自己夸克网页请求标头的 Cookie。手动输入采用同一套核验流程，Cookie 仅用于夸克账号和网盘的两个 API 主机。
4. 进入侧栏「网盘来源」，选择该连接并打开测试目录。输入内容可筛选当前目录，回车发起网盘搜索并显示首批结果。点击漫画单本登记，或勾选漫画、选择文件夹后按既有流程批量登记。
5. 到书库打开漫画。如果提示无法在线读取，选择卷册的下载操作，在下载队列开始任务。成功后可断开来源，重新打开已下载副本。
6. 使用测试副本核对移动或重命名。仍可按原 FID 找到时直接打开。原 FID 失效时，应用核对同账号索引中的候选。无法确认唯一结果时，可以选择新目录和文件，应用核对版本与内容后才接回原记录。

尚未完成原件准备的夸克 PDF 可以从书库卷册直接打开。标题显示「夸克 PDF 预览」，使用底部进度条跳页。预览会话与原件的页表、进度和笔记分开。已准备的原件及离线副本使用原阅读流程。

本机来源用夸克昵称作为显示名称。使用连接密码时，重新登录可沿用原来源编号、书库、进度和笔记。匹配依赖登录后的昵称和用户确认，昵称变化时会拒绝更新原来源。旧来源需在原设备设置连接密码，或用原密码更新会话一次后再同步。另一台设备同步同一个坚果云目录后，在已有夸克账号下选择「在此设备授权」，输入原连接密码并扫码确认。通过核验后，直接从书库打开已有卷册，继续同步过来的阅读进度。夸克会话留在各自设备的钥匙串。有服务端账号标识的来源继续用稳定 ID 核验重连。

## 能力与边界

| 格式 | 实验实现 |
| --- | --- |
| CBZ | 复用 ZIP 中央目录和页面索引，按区间读取原始文件 |
| 图片 EPUB | 复用图片 EPUB 的既有分段读取和缓存 |
| PDF | 复用 PDFKit 和远程 PDF 缓存。实验书库中的待准备夸克 PDF 可以使用独立的在线预览 |
| MOBI | 隔离版书库支持 MOBI 6 图片漫画按页读取。会话只读，整册校验和离线缓存沿用原流程 |
| 整册下载 | 显式走现有下载队列，完整校验后发布离线副本 |

在线读取核对 HTTP 206、区间与总长、编码和实际字节数。签名下载链接仅在本次打开期间缓存，失效时按原始 FID 重新获取。服务端忽略 Range 时会提示整册下载。应用复用现有书库、章节、阅读进度、书签和笔记。缓存、Cookie 和签名链接留在本机，稳定账号与原始 FID 通过[坚果云同步的独立清单](../sync-format.md)传递。

核心协议与读取逻辑在纯 Dart package 中。iOS／iPadOS 仍需应用端的登录与 Keychain 接入及平台构建验证。

## 协议来源

- OpenList 的公开驱动佐证目录、下载、Cookie 更新与 Web 代理需求。仓库采用 AGPL-3.0。[OpenList 驱动](https://github.com/OpenListTeam/OpenList/tree/main/drivers/quark_uc) · [许可证](https://github.com/OpenListTeam/OpenList/blob/main/LICENSE)
- Sync Vault 的公开指南使用网页登录 Cookie。其 [Agent 取址代码](https://github.com/abcamus/sync-vault-agent/blob/02b426fb2364bd25d2a1c3ef7061eb6465ce3792/src/drives/quark.ts#L175-L230) 调用同一个 `/file/download`，兼容下载项数组、`data.list`、按 FID 索引的对象和单个对象。漫笺参考这些响应格式，仍按所请求的 FID 核对单个下载项，并校验目标和 Cookie 作用域。没有 UID 时，Agent 的账号 ID 为空，不能据此恢复旧来源。[夸克配置指南](https://sync-vault.com/zh/cloud-setup/quark/) · [账号读取代码](https://github.com/abcamus/sync-vault-agent/blob/02b426fb2364bd25d2a1c3ef7061eb6465ce3792/src/drives/quark.ts#L233-L287)
- Agent 的 [`readFile`](https://github.com/abcamus/sync-vault-agent/blob/02b426fb2364bd25d2a1c3ef7061eb6465ce3792/src/drives/quark.ts#L142-L172) 请求文件头部，按文本解码，且拒绝超过 10 MiB 的文件。Sync Vault 的[产品文档](https://sync-vault.com/zh/data-and-media/cloud-hyperlinks/)描述了夸克在线 PDF 预览，但 [CE 公开驱动目录](https://github.com/abcamus/obsidian-sync-vault-ce/tree/6c3fafecae0586901ac8d9e9b882587f8bc56cfa/src/service/vendor)不含夸克驱动。公开代码没有证明夸克 Cookie 路径能读取触发 `23018` 的大文件原件。
- [Sync Vault 播放指南](https://sync-vault.com/zh/data-and-media/video-playback/)确认桌面可按需播放夸克视频和切换清晰度，未公开请求接口或原文件读取方式。[夸克网页代码](https://g.alicdn.com/uc-cloud-drive-web-system/cloud-drive-web/4.5.90/index.js)分别通过 `/file/v2/play` 取视频播放流、通过 `/pdf/preview` 取在线 PDF 预览地址。后者可独立验证同一 156.3 MiB PDF 是否允许预览和首中末区间读取；不作为原件下载途径，也不能用于 CBZ 或 MOBI。
- Sync Vault 的预览文档与更新记录确认夸克支持图片、文本、在线 PDF 和桌面视频。公开资料尚未确认 EPUB、CBZ、CBR 或 MOBI 在线翻页。插件的云盘超链接由 Obsidian 解析。CLI 的读取命令公开了 `maxLength`，没有起始字节参数。[云盘预览说明](https://sync-vault.com/zh/data-and-media/cloud-hyperlinks/) · [更新日志](https://sync-vault.com/zh/reference/changelog/) · [CLI 命令](https://sync-vault.com/zh/ai/cli/)
- 另用《胆大党》第 14 卷（221,126,225 字节）和《薰香花朵凛然綻放》第 17 卷（164,015,125 字节）的实测大小离线执行 UniDrive Agent 的公开 `readFile` 方法。两份模拟元数据均触发 10 MiB 上限，取链接调用和正文请求均为 0。该 Agent 的 `download_cloud_file` 会返回原件 URL，夸克驱动仍调用已在两个样本上收到 `23018` 的 `/file/download`。本次未通过 Sync Vault 专业版连接账号或打开漫画。[Agent 读取与取链代码](https://github.com/abcamus/sync-vault-agent/blob/main/src/drives/quark.ts#L129-L185) · [Agent 工具定义](https://github.com/abcamus/sync-vault-agent/blob/main/src/tools/files.ts)
- rclone 夸克驱动仍为草案。作者报告普通区间读取验证通过，另有 20 MiB + 123 字节的分片往返测试。驱动仍经网页 `/file/download` 取原件地址，公开记录未覆盖本次两个大文件。草案另有服务端复制实现，但没有证据表明复制并改名会使夸克重新识别 EPUB 为可预览的 ZIP。[测试报告](https://github.com/rclone/rclone/issues/9661) · [草案源码](https://github.com/zly2006/rclone/blob/769c59282351f18590e7c59d33ce910a06d4e379/backend/quark/quark.go)
- VeneraPlus 支持按需读取图片型 EPUB 和 CBZ，但其当前夸克配置使用内置 OpenList Cookie 驱动。固定内核对普通文件仍调用 `/file/download`，只有取得链接且远端支持有效 HTTP Range 后才能翻页。未找到大 EPUB 或 CBZ 绕过网页取链限制的验证。[配置及读取条件](https://github.com/Venera-Works/Venera-Plus/blob/main/docs/user/multi_cloud.zh.md#L172-L190) · [固定内核的取链代码](https://github.com/Venera-Works/Venera-OpenList-Core/blob/36e90ae48ed50319daa7fff0612b5c1ed349abdc/drivers/quark_uc/util.go#L113-L136)
- quarkDav 通过另一条 TV 取链接口代理 Range，但复用了 TV 客户端身份，授权码和刷新令牌发给第三方 HTTP 端点。115-media-hub 作者报告同一 2.6 GB 文件能分段读取，其实现遇到网页限制时使用桌面客户端身份。两者均不作为漫笺的授权实现。[quarkDav 授权源码](https://github.com/H2orange/quarkDav/blob/main/src/quarkTv.mjs#L117-L138) · [115-media-hub 实测说明](https://github.com/xianer235/115-media-hub/blob/main/README.md#L383-L390)

### 参考 VeneraPlus 优化 EPUB 读取

VeneraPlus 取得夸克原件地址后，才会按区间读取 ZIP 尾部索引。它把 EPUB 阅读顺序里使用的相邻 XHTML 和 SVG 合并读取，再按 EPUB 阅读顺序解析，翻到某一页才读该页图片。公开的翻页测试使用本地模拟服务器。其当前登录流程用 `/file/sort` 验证 Cookie 能列出目录，重登沿用本地来源 ID，不能据此确认夸克账号未变。漫笺不采用该账号绑定方式。[VeneraPlus 发布说明](https://github.com/Venera-Works/Venera-Plus/releases/tag/v3.2.0) · [EPUB 合并读取](https://github.com/Venera-Works/Venera-Plus/blob/14b0bae9a8b3d1603ab1844fd69e5a413c12e852/lib/features/comic_storage/remote_epub.dart#L214-L287) · [登录核验](https://github.com/Venera-Works/Venera-Plus/blob/main/lib/features/storage/quark_login.dart#L18-L71) · [重登保存来源](https://github.com/Venera-Works/Venera-Plus/blob/main/lib/features/storage/storage_accounts_page.dart#L476-L497)

漫笺用原有 ZIP 解析器和块缓存实现相邻页面说明的合并读取，每组最多 1 MiB，预取总量不超过 8 MiB 或缓存容量的一半。EPUB 图片也复用 CBZ 合并读取条目头部与压缩内容的路径。用相同的 5,382,922 字节 EPUB fixture 和夸克模拟传输对照，打开书籍的正文区间请求从 4 次降为 3 次，均读取 926,474 字节。按 EPUB 阅读顺序读取首、中、末三个不连续目标页后，累计读取 4,072,202 字节，页内容一致。该结果验证了减少请求和跳页，不代表夸克为真实样本签发了原件链接。此次未改变取链和身份核验。

### VeneraPlus 实机对照

2026 年 11 月 8 日，从 VeneraPlus `v3.2.0` 和锁定的 OpenList 内核构建独立 macOS 只读版。保留其取链、ZIP 和 EPUB 读取流程。测试版改用自身标识，扫码使用原生 WebKit 默认标识，修复桌面桥接错误捕获不可跨隔离区传递的对象的问题，禁用网盘写入和整册下载，正文取链仅允许 221,126,225 字节的目标样本。此处的测试对象是隔离诊断版，未实测使用夸克旧桌面客户端标识的原版。[VeneraPlus v3.2.0](https://github.com/Venera-Works/Venera-Plus/releases/tag/v3.2.0) · [内核版本锁](https://github.com/Venera-Works/Venera-Plus/blob/v3.2.0/native/openlist_core/core.lock.json#L1-L7) · [原版取链标识](https://github.com/Venera-Works/Venera-OpenList-Core/blob/36e90ae48ed50319daa7fff0612b5c1ed349abdc/drivers/quark_uc/meta.go#L26-L38)

用户在隔离应用内扫码后，成功列出 `/漫画/`。在发现页打开《胆大党》第 14 卷，阅读器计划先读原件尾部 65,633 字节（偏移 221,060,592）。封面和详情加载共发出 7 次取链请求，均返回 HTTP 400、夸克错误码 `23018`，没有签发下载链接，也没有发出任何 EPUB 正文 HTTP 请求。正文传输 0 字节，首、中、末页未能打开。

VeneraPlus 通过内置 OpenList 向 `drive.quark.cn` 发 `POST /1/clouddrive/file/download`，漫笺通过自身 Dart 适配器向 `drive-pc.quark.cn` 发同一路径。两者均使用已登录的 Cookie 和目标 FID。VeneraPlus 驱动读取下载项数组，漫笺另支持按 FID 索引、单项和异步任务响应，并核对 FID。本样本的错误发生在服务端签发链接前，响应解析、区间请求及 EPUB 阅读优化均未介入。[VeneraPlus 取链](https://github.com/Venera-Works/Venera-OpenList-Core/blob/36e90ae48ed50319daa7fff0612b5c1ed349abdc/drivers/quark_uc/util.go#L113-L136) · [漫笺取链](../../packages/comicnotes_source_quark/lib/src/quark_api.dart)

### 漫笺隔离书库实测 EPUB 跳页

2026 年 11 月 8 日，隔离版在同一次扫码会话中通过 Dart 访问 `drive.quark.cn` 的取链接口。漫笺标识收到 HTTP 400 和 `23018` 后，针对《胆大党》第 14 卷（221,126,225 字节）以相同 Cookie、URL、请求体和其他请求头重试，仅切换为旧桌面客户端的 `User-Agent`。服务端签发了指向 `dl-pc-sz.pds.quark.cn` 或 `dl-pc-sz.drive.quark.cn` 的链接。隔离版为后一个主机增加精确放行，正文区间请求使用漫笺标识。取链对照和旧标识重试由独立的构建开关控制，默认关闭。账号核验仍由漫笺处理，这次接入为本机来源。重启沿用了同一会话。

从隔离书库重开后，阅读器显示 207 页。下表统计页面主画面出现时的累计正文传输，含打开时读取的 ZIP 索引及跳页过程中的预取。

| 已显示页面 | 累计正文 | 占原件 | 区间请求 |
| --- | ---: | ---: | ---: |
| 第 1 页 | 925,265 字节 | 0.42% | 3 |
| 第 103 页 | 8,527,441 字节 | 3.86% | 27 |
| 第 207 页 | 27,139,665 字节 | 12.27% | 92 |

最后一页显示后的预取也计入时，重开这轮共 105 次经校验的 HTTP 206 请求、31,071,825 字节，占原件 14.05%。整册下载请求为 0。

### 漫笺隔离书库实测 CBZ 跳页

2026 年 11 月 8 日，沿用已核验的夸克本机来源，从「漫画」登记《薰香花朵凛然綻放》第 17 卷（164,015,125 字节）。漫笺标识先收到 HTTP 400 和 `23018`，仅对该样本切换旧桌面客户端标识重试后，夸克签发 `dl-pc-zb.pds.quark.cn` 的链接。正文请求使用漫笺标识。书库阅读器共显示 198 页，实测首页、第 100 页及末页的主画面均已渲染。

| 已显示页面 | 累计正文 | 占原件 | 区间请求 |
| --- | ---: | ---: | ---: |
| 第 1 页 | 4,457,535 字节 | 2.72% | 18 |
| 第 100 页 | 8,389,695 字节 | 5.12% | 30 |
| 第 198 页 | 17,826,879 字节 | 10.87% | 63 |

累计传输含入库后准备页数和封面的请求，也含跳页期间的预取和经过的第 197 页。63 次正文请求均为经校验的 HTTP 206，整册下载请求为 0。CBZ 的重开、链接失效、显式下载和跨账号重新登录仍待真实验收。

### 扩展 EPUB 和 CBZ 按需取链

隔离版的区间读取按 `.epub` 和 `.cbz` 扩展名判断，兼容大小写。取链先用漫笺标识，收到 HTTP 400 和 `23018` 后才用旧桌面客户端标识重试。正文和显式整册下载取链使用漫笺标识。两个实验开关默认关闭。

模拟夸克分别为 4 页 EPUB 和 9 页 CBZ 拒绝第一次取链，在第二次签发链接，再返回所请求的区间。两个解析器都按预期读取了首、中、末页的原始图像字节，累计传输小于原件大小。模拟账号 A 更新会话后复用原来源、文档和进度。账号 B 与 A 的昵称和 FID 相同，仍无法替换 A 的连接，独立添加时打开各自的卷册。

同一真实账号在隔离版重新扫码后建立了新的本机来源。断开旧会话后，原两册仍在书库，《薰香花朵凛然綻放》第 17 卷保留第 198 / 198 页，状态为「暂不可读 · 来源账号未连接」。新来源可以浏览网盘，原卷册在新来源中显示「加入资料库」。这次真实账号仍未提供稳定 UID。换账号隔离由两个模拟账号验证。

从新来源登记用户补充的两本漫画。两个样本均在漫笺标识收到 `23018` 后由旧标识取链成功。下表传输量从登记开始累计，计入封面准备和页面预取。两本的整册下载请求均为 0。

| 卷册与格式 | 原件大小 | 已显示页 | 末页显示时 | 预取结束后 |
| --- | ---: | --- | ---: | ---: |
| 《老夫老妻重返青春》第 1 卷，EPUB | 90,667,400 字节 | 1、370、735 | 5,139,608 字节，18 次请求 | 5,139,608 字节（5.67%） |
| 《名侦探柯南》第 1 卷，CBZ | 53,206,670 字节 | 1、47、93 | 19,372,970 字节，54 次请求 | 20,159,402 字节（37.89%），57 次请求 |

### 无稳定账号 ID 时恢复旧卷册

隔离版为已准备的 EPUB 和 CBZ 提供「从夸克恢复此卷」。用户选择一个已连接的夸克本机来源。漫笺在新会话查找原 FID，核对格式、页数、卷册指纹以及核验前后的文件版本，再为原书库条目添加新副本。新旧来源各自保留凭据和身份，恢复结果留在本机。只有选中的卷册会建立新连接。

沿用上述同账号重新扫码后得到的新会话，原来源仍断开。手动恢复《薰香花朵凛然綻放》第 17 卷后，原条目打开第 198 页。《胆大党》第 14 卷此时仍显示原来源未连接，单独恢复后从原条目打开第 207 页。模拟测试中，另一个来源的文件拥有相同 FID、名称、大小、版本、页数和首页，但第二页不同，恢复被拒绝。内容匹配的样本保留原文档、页码、进度和笔记。

随后加入来源级「更新会话」。模拟账号先为旧来源设置连接密码，再用不同 Cookie 重新登录。匹配昵称和密码时复用原来源，原卷册仍可按原页码打开。错误密码或不同昵称无法覆盖选定来源。会话更新只验证账号资料与根目录，无需逐册核验。此流程尚待真实账号扫码验收。

跨设备验收使用两套独立 SQLite 库、模拟夸克和本机 WebDAV。接收端同步后看到已有账号、卷册和第 2 页进度，授权前没有可用文件副本。用同一昵称和连接密码授权后直接打开旧 CBZ，第 2 页图像字节与原件一致。错误密码、不同昵称和使用不同连接密码的同昵称账号均不能绑定。断开接收端授权后，文件访问关闭，进度和笔记仍可查看。尚未进行两台实体设备的扫码验收。

## EPUB 与 CBZ 预览调查

检查了夸克公开网页包 4.5.90 的预览分发和压缩包操作。网页根据文件元数据的 `preview_way` 和 `obj_category` 选择 PDF、文档、图片或富文本预览。压缩包的 `/archive/preview_tree` 用于列出名称、大小和路径编号，网页只允许进入子目录。普通图片的 `/file/advanced_preview` 使用网盘文件 FID 和父目录 FID。云解压 `/archive/unarchive` 会在网盘生成文件，返回新文件的 FID。[夸克网页包](https://g.alicdn.com/uc-cloud-drive-web-system/cloud-drive-web/4.5.90/index.js) · [夸克云解压说明](https://pan.quark.cn/articles/003)

- 《胆大党》第 14 卷的元数据返回 `application/epub+zip`、`obj_category=default`，无 `preview_way`。`/doc/previewnew` 返回了数据对象，缺少网页阅读器需要的 `preview_info` 和预览地址。`/pdf/preview` 返回 HTTP 400、错误码 `26001`，网页将其标为格式不支持。
- 《薰香花朵凛然綻放》第 17 卷的元数据返回 `application/zip`、`obj_category=archive`，无 `preview_way`。确认基础权益可用后调用 `/archive/preview_tree`，有界轮询及之后复查均返回 `finish=false`，没有目录条目、原件地址或单页图像地址。
- 后续对《胆大党》第 14 卷的 EPUB 原件实测 `/archive/preview_tree`。确认基础权益可用后，服务端返回 HTTP 400、错误码 `26103`，夸克网页包将该码标为文件格式不支持。用同一账号搜索书名并按第 14 卷筛选，返回结果中没有另一份 PDF、EPUB、CBZ 或 MOBI。网页的云解压入口按服务端格式字段判断，未查到可先在同一网盘复制再改名的受支持入口。此次没有改名、解压或读取原件正文。[夸克网页包](https://g.alicdn.com/uc-cloud-drive-web-system/cloud-drive-web/4.5.90/index.js) · [夸克格式转换说明](https://www.quark.cn/documents/help/drive-format-conversion)

上述预览接口实验仅访问已登记的两个样本，漫画正文传输 0 字节。预览接口未返回可用于跳页的地址。

## 验收记录

```sh
bash tools/check_comicnotes.sh
```

真实 CBZ 验收使用已授权测试账号和指定文件。选择至少 100 MB 的 CBZ，记录文件大小、读取区间、实际数据量、请求次数和时间，分别验证首次打开、首中末跳页、重开、链接失效和显式下载。500 MB 左右的测试使用同样步骤。只记录测量结果与状态。

| 验收项 | 当前证据 |
| --- | --- |
| 全量检查 | `2688eb1` 在 Flutter 3.44.9 下通过格式、静态分析和 1,122 项自动化测试。此前一次全量运行的 Bangumi 计时断言在单独复跑和本轮全量中均通过 |
| 目录、账号与 Range | 适配器 fixture 验证账号隔离、分页、原始 FID、Cookie 更新、任意区间、重定向、链接过期及截断 |
| 登记与阅读 | 应用 fixture 通过来源浏览器重复登记同一 CBZ，校验首、中、末页实际内容、重开、断开及笔记保留 |
| 下载与离线 | SQLite fixture 验证服务端缺少 Range 时可整册下载，重开后可离线阅读，截断时保持原记录 |
| 移动与同步 | fixture 验证 FID 保持、候选核验和同步后的旧地址退役，原始 V2 客户端兼容性另有基线对照 |
| macOS | 已构建并启动隔离 Debug 应用。用两个合成钥匙串项目验证清理仅删除指定范围 |
| 重启验收流程 | 替身进程验证两轮使用同一临时库和钥匙串范围，并覆盖失败和中断清理。真实账号的第二轮待测 |
| 真实账号与目录 | 本机来源实验版扫码后自动读取 Cookie，核验了服务端登录会话及根目录访问。隔离库确认新增一个已启用的本机夸克来源，并可浏览指定子目录 |
| 真实 MOBI 与 PDF | 同一次隔离运行分别从「漫画」和「来自：分享」登记单本 MOBI（33.9 MiB）和 PDF（156.3 MiB）。两本均无法直接打开，整本下载均以 `protocol` 失败，隔离库中两笔任务均有已知文件大小、落盘 0 字节。此次未定位到具体失败的请求。后续将文件详情改为网页使用的接口，并在实验版增加按阶段记录错误类型、HTTP 状态和数字服务错误码的诊断，待真实复测。真实 CBZ 留待后续验收 |
| 真实 MOBI 与 PDF 诊断复测 | 新隔离版扫码后连接并重新登记同样的两本书。33.9 MiB MOBI 的后台准备和直接打开均在 `downloadLink` 阶段以 `protocol` 失败，无 HTTP 状态或数字服务错误码，尚不能确定是响应解析还是地址校验失败。156.3 MiB PDF 打开时同一阶段返回 HTTP 400、夸克错误码 `23018`。[夸克网页代码](https://g.alicdn.com/uc-cloud-drive-web-system/cloud-drive-web/4.5.90/index.js) 将该码归为文件过大并引导使用客户端。这轮两本均无成功内容读取 |
| 真实 MOBI 下载地址复测 | 在已有隔离书库点「开始阅读」打开《金牌得主》卷 07（35,507,256 字节）。新版解析器提取了 HTTPS 下载地址，目标为 `dl-pc-zb.drive.quark.cn` 的 443 端口。原件下载目标规则未列入这个主机，因而在 `downloadLink` 阶段报告 `rejectedTarget`。两次均未请求正文，读取 0 字节，未进入 MOBI 解析 |
| 真实 MOBI 原件阅读 | 原件接口返回的 `dl-pc-zb.drive.quark.cn` 通过 HTTPS 主机名及证书校验，[公共 DNS](https://dns.google/resolve?name=dl-pc-zb.drive.quark.cn&type=CNAME) 指向阿里云 CDN。按精确主机名加入原件下载规则后，隔离书库成功打开同一本卷 07，显示第 1 / 186 页。首次打开用 34 次有效的 206 区间请求完整读取 35,507,256 字节（33.86 MiB），校验并缓存原件。书库记录 186 页和 MOBI 指纹，无离线下载任务 |
| 书库 MOBI 按页读取 | 从隔离书库打开同一本《金牌得主》卷 07，标题显示「夸克 MOBI 按页读取」。该会话绕开已有的整册缓存。第 1、94、186 页显示时分别累计读取 196,608、1,638,400、3,473,408 字节，内容 GET 分别为 3、22、47 次。首屏 1,430 毫秒，两次跳页分别为 192 和 390 毫秒。邻页预取结束后累计 3,801,088 / 35,507,256 字节（10.7%），52 次有效区间 GET，传输集中在三个不连续区间。原整册指纹、186 页页表、阅读进度和原缓存保留，无新增离线任务 |
| 真实大 EPUB 与 CBZ | 从「漫画」依次登记《胆大党》第 14 卷（EPUB，221,126,225 字节）和《薰香花朵凛然綻放》第 17 卷（CBZ，164,015,125 字节）。目录浏览和登记成功。后台准备及「开始阅读」均在 `/file/download` 取原件链接时收到 HTTP 400、夸克错误码 `23018`。两个文件各读取 0 字节，尚未发出正文区间请求，首、中、末页均未验证。应用识别该原件限制并引导用户用夸克客户端下载后本地导入。 |
| 真实 PDF 按需预览 | 在同一隔离账号对同一本 156.3 MiB PDF 调用 `/pdf/preview`。预览地址指向 `dl-c-zb-u.drive.quark.cn`，首次不带 Cookie 的区间请求返回 412。对该 HTTPS 主机按域和路径发送 Cookie 并附上网页 Origin 后，严格校验的 206 区间响应成功。PDFKit 渲染并解码共 116 页中的第 1、58、116 页。累计预览数据分别为 2,752,393、4,980,617 和 6,946,697 字节，共 103 次内容 GET。预览总长 163,904,393 字节，本轮读取 4.24% |
| 书库 PDF 手动跳页 | 从隔离书库点「开始阅读」打开同一卷。首次显示第 1 页时读取 2,752,393 字节。用户手动跳到第 45、94、115、116 页，阅读器逐次提交了画面。第 116 页显示时累计读取 25,231,241 / 163,904,393 字节，内容 GET 378 次。预览使用会话内缓存，原件无新增离线任务、进度或页表 |
| 登录核验修复 | 夸克适配器及账号界面共 38 项相关测试通过，覆盖重试、关闭取消和账号响应识别。无凭据对照确认成功响应外壳也可能包含空账号资料 |
| 自动读取网页会话 | macOS WebKit 模拟页验证触发次数、作用域、关窗取消和登录前手动核验。早期仅接受稳定 ID 的版本实测了自动与手动核验，夸克均返回已登录资料但缺少稳定 ID |
| 昵称来源隔离 | 适配器和账号测试验证同昵称不同密码的会话不会替换已绑定来源。只有设置了可同步连接密码的来源才发布卷册引用，接收端授权对应来源后才能打开 |
| iOS／iPadOS | 协议层可复用，本仓库当前没有 iOS Runner，尚未编译和实机验证 |

实验版运行时会输出成功传输的文件大小、偏移、有效字节数、内容请求数和耗时。内容请求数包含下载重定向和重试，不含元数据请求。远程 CBZ 的首屏和跳页会记录 `Quark reader frame`，页码从 1 开始。首屏从开始打开文档计时，跳页从阅读器接受目标页计时，两者都在当前页解码完成并提交 Flutter 帧后记录。预读、提交跳页前的交互和系统显示器呈现时间不计入。

PDF 预览验收使用已登录、已登记目标 PDF 的隔离进程。Flutter 调试连接保留原 `MANJIAN_QUARK_EXPERIMENT=true`，同时传入 `--dart-define=MANJIAN_QUARK_PDF_PREVIEW_BYTES=163904393` 并热重启。验收入口按原文件大小选择唯一的夸克 PDF，使用 PDFKit 渲染首、中、末页并记录累计有效字节数。请求预算小于预览总长。验收仅在本次打开期间使用预览链接和页面数据。

从书库验证手动跳页时，使用未启用自动探针的实验版。`Quark PDF reader frame` 和 `Quark MOBI reader frame` 记录画面提交时的页码、数据源总长、累计有效字节、内容请求数和耗时。

若网页登录成功而应用核验失败，可在标题为「夸克网盘登录 · 漫笺诊断版」的窗口保留网页会话。WebKit 会在同一网页登录会话内再请求一次账号接口，用于和应用请求的结果对照。日志只记录接口阶段、响应分类、固定字段的类型和作用域计数。账号接口返回空资料和返回资料但缺少 UID 会给出不同提示。[夸克公开桌面网页包](https://g.alicdn.com/uc-cloud-drive-web-system/cloud-drive-web/4.5.90/index.js)

此前的真实复测中，两次请求都识别了网页会话，账号资料中有昵称和配置，缺少可核验的 UID。改用手动 Cookie 输入没有改变结果。要用新的授权接回旧来源，仍需核验服务端提供的稳定账号身份。

对网盘页、分享页及其延迟加载模块的静态检查，没有发现普通网页登录可调用的替代身份接口。网页读取 Cookie、夸克原生容器读取 `uidWsg`，均未提供普通网页会话可用的服务端账号验证依据。[网盘页脚本](https://g.alicdn.com/uc-cloud-drive-web-system/cloud-drive-web/4.5.90/index.js) · [分享页脚本](https://g.alicdn.com/uc-cloud-drive-web-system/cloud-drive-web/4.5.90/share.js)

在隔离版用同一个已授权网页会话只读检查了网页调用的 `/1/clouddrive/member`（`fetch_identity=true`）。请求返回 HTTP 200。诊断只记录固定字段名、类型和数量，会员数据中未找到可绑定来源的账号标识。模拟测试确认，两个会话返回同一服务端 UID 时，即使第二次走普通「添加账号」入口，也只保留原来源和阅读进度。

另用同一隔离会话检查了 `/account/info` 的账号对象及其嵌套对象。诊断仅判断常见手机号字段是否存在，没有找到完整或脱敏的号码字段。夸克允许注销后用原手机号注册新账号，因此手机号本身也不适合作为跨会话的来源主键。[夸克账号申诉服务协议](https://appeal.quark.cn/aq/quAreegement)

[夸克官方网盘 Skill](https://www.quark.cn/documents/help/quark-drive-skill) 使用独立授权，官方包的用户信息接口读取服务端 `user_id`。普通网页登录 Cookie 不适用于这条授权路径。尚未确认独立原生应用的注册方式、只读权限及账号 ID 稳定性，实验版不依赖该 Skill。

### 独立授权的合作路径

夸克官方 CLI 1.0.25 调用 `/open/v1/file/get_download_url` 获取原件地址，再对下载地址发送 `Range` 请求。取链请求使用应用签名，原件请求使用对应的应用身份和 OAuth 令牌。官方 `read-file` 命令把整文件保存到本机。公开资料尚未给出漫笺自助注册网盘应用或申请只读权限的入口。[官方发布清单](https://open-api-drive.quark.cn/agent/v1/skill_config) · [官方授权文档](https://github.com/quark-clouddrive/quarkclouddrive_offical/blob/main/skills/quarkclouddrive/references/auth.md) · [官方读取文档](https://github.com/quark-clouddrive/quarkclouddrive_offical/blob/main/skills/quarkclouddrive/references/file-read.md)

一份公开问题报告记录了同一账号在官方 CLI 1.0.25 上小文件下载成功、约 60 MiB 的 TAR 取链失败并返回 `23018`。账号持有人称为 SVIP，报告未独立核验其权益映射。这不能作为所有应用授权的统一限制，但说明获得应用授权后仍需单独验证非视频原件的大小限制和 Range。[官方仓库问题 #15](https://github.com/quark-clouddrive/quarkclouddrive_offical/issues/15)

夸克网页包 4.5.90 的 `/download/list` 用于展开选中目录，`/download/list/export` 提供路径和 FID 清单。网页随后仍逐文件调用 `/file/download`。隔离版复测《胆大党》第 14 卷与《薰香花朵凛然綻放》第 17 卷时，计划先读原件头尾各 1 KiB。两个请求均在取链阶段收到 HTTP 400 和 `23018`，未向 CDN 发送正文请求。应用授权路径的 HTTP 206 和中、末页读取仍待实测。[夸克网页包](https://g.alicdn.com/uc-cloud-drive-web-system/cloud-drive-web/4.5.90/index.js)

隔离版另外核对了上述两本书能否沿用已有分享。用同一网页会话核验两个文件后，只读请求 `/share/mypage/detail`，该账号的完整「我分享的」列表返回 0 条。没有可用于验证分享取链的现有记录。这次未创建分享，也未读取漫画正文。夸克公开的开发者平台提供小程序文档，网盘接入指南指向官方网盘 Skill。[分享管理说明](https://www.quark.cn/documents/help/file-share) · [夸克开发者平台](https://open.quark.cn/) · [网盘接入指南](https://b.quark.cn/apps/quarkcloud_skill_info/routes/V-sc7gOBT)

绿联 NAS 的网盘工具会跳转至夸克页面，由用户登录并授权，再通过夸克 API 访问文件。这是独立于 Skill 的接入先例。其公开资料未披露账号标识和权限范围，也未确认漫笺能自助注册同类应用。OpenList 的 QuarkOpen 驱动会读取 `/open/v1/user/info` 的服务端用户 ID，但需要独立的应用凭据和令牌。两项证据分别确认了合作接入的可行性和用户信息接口的存在，不能据此认定绿联使用相同接口。[绿联授权流程](https://support.ugnas.com/detail/article/zh-CN/705) · [绿联 API 清单](https://support.ugnas.com/detail/article/zh-CN/189) · [QuarkOpen 用户信息源码](https://github.com/OpenListTeam/OpenList/blob/main/drivers/quark_open/driver.go#L36-L49)

绿联确认视频直链通过网盘官方开放接口获取，后续更新在桌面和手机端加入夸克视频原画直链。新版文件管理也支持挂载夸克。公开资料未确认挂载可以导出为 WebDAV 或读取 EPUB、CBZ 原件区间。飞牛 fnOS 有夸克挂载，实操记录显示可将挂载目录设置为 SMB 或 WebDAV 可见。若已有飞牛设备，可用漫笺的 HTTPS WebDAV 来源隔离测试。冷缓存先读取原件尾部及中部各 64 KiB，校验 `206` 和 `Content-Range`，并核对 NAS 从夸克读取的流量，再验收首、中、末页。仅看到 NAS 返回 `206` 无法排除 NAS 先缓存整册。本轮仅调查公开资料，没有连接 NAS 或对原件发起新请求。[绿联直链说明](https://support.ugnas.com/detail/article/zh-CN/811) · [绿联原画更新](https://support.ugnas.com/detail/article/zh-CN/919) · [绿联挂载说明](https://support.ugnas.com/detail/article/zh-CN/153) · [飞牛共享协议](https://help.fnnas.com/articles/v1/file-service) · [飞牛挂载实操](https://www.ipve.cn/nas/469.html)

如向夸克咨询独立接入，可请官方说明是否接受漫笺这样的 macOS 原生阅读器申请、应用专属授权与回调如何注册、是否提供目录和原文件的只读权限及 HTTP Range，以及账号标识在重登、令牌刷新和跨设备时的稳定范围。账号核验和文件访问应基于同一次授权。夸克公开的商务合作邮箱为 `Quark-VIP@service.alibaba.com`。[夸克官方多端生态与联系方式](https://www.quark.cn/documents/help/multi-device)

取得受支持的授权后，在隔离书库用两个账号验证。账号 A 在全新会话重新授权后应恢复原来源和阅读进度。用账号 B 重新连接 A 的来源应在保存凭据前被拒绝，A 的来源和书库记录继续保留。B 作为独立来源接入时，缓存与书库引用必须保持隔离。

### 本地大文件 Range fixture

使用临时目录生成两份稀疏 CBZ，每份有九张内容各异的 PNG，页偏移分布在文件头部、中部和尾部。生产 `QuarkStorageSource`、块缓存和 CBZ 解析器通过模拟传输读取实际归档字节。每份共验证 100 次页内容，包含正反翻页与重开后的读取。

| 归档总字节 | 读取字节 | 内容请求 | 链接请求 | 模拟链接失效 | 整册下载 |
| ---: | ---: | ---: | ---: | ---: | --- |
| 134,218,333 | 2,884,794 | 12 | 3 | 1 | 无 |
| 536,871,517 | 2,884,794 | 12 | 3 | 1 | 无 |

两份归档的首段均为 `0–262143`。中段分别为 `67108864–67371007` 和 `268435456–268697599`，尾段分别读到最后一个字节 `134218332` 和 `536871516`。一次模拟 403 触发按原 FID 刷新下载地址。重开后文档指纹一致。这里测量的是模拟传输字节和请求数。真实夸克 CDN 的 Range 行为、首屏与跳页耗时仍待实测。
