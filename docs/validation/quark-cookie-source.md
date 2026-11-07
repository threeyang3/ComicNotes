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

1. 打开「设置 → 数据与账号 → 管理网盘账号…」，选择「夸克网盘（实验性）」。
2. 点击「同意并打开夸克登录页」，在 WebKit 窗口按网页提示自行登录。漫笺从该窗口的临时 Cookie 存储读取会话，自动尝试一次核验。登录会话和根目录权限通过核验后，Cookie 保存到本机钥匙串。新连接若缺少稳定账号标识，会添加为独立的本机来源。自动核验未触发时可点「已登录，立即核验」。
3. 应用内登录页无法使用时，可以点「高级：输入 Cookie」，在应用中粘贴自己夸克网页请求标头的 Cookie。手动输入采用同一套核验流程，Cookie 仅用于夸克账号和网盘的两个 API 主机。
4. 进入侧栏「网盘来源」，选择该连接并打开测试目录。输入内容可筛选当前目录，回车发起网盘搜索并显示首批结果。点击漫画单本登记，或勾选漫画、选择文件夹后按既有流程批量登记。
5. 到书库打开漫画。如果提示无法在线读取，选择卷册的下载操作，在下载队列开始任务。成功后可断开来源，重新打开已下载副本。
6. 使用测试副本核对移动或重命名。仍可按原 FID 找到时直接打开。原 FID 失效时，应用核对同账号索引中的候选。无法确认唯一结果时，可以选择新目录和文件，应用核对版本与内容后才接回原记录。

尚未完成原件准备的夸克 PDF 可以从书库卷册直接打开。标题显示「夸克 PDF 预览」，使用底部进度条跳页。预览会话与原件的页表、进度和笔记分开。已准备的原件及离线副本使用原阅读流程。

本机来源用夸克昵称作为显示名称，每次添加分配独立的本机来源标识。它在已保存的会话仍有效时可继续使用。会话失效后可添加新来源，旧来源的书库记录、进度和本地副本仍保留。本机来源的远程引用不会同步到其他设备。有服务端账号标识的来源继续用稳定 ID 核验重连。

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
- rclone 提案描述了按 FID 获取原文件、异步下载链接和提案作者的 Range 验证。[rclone 夸克提案](https://github.com/rclone/rclone/issues/9661)

## EPUB 与 CBZ 预览调查

检查了夸克公开网页包 4.5.90 的预览分发和压缩包操作。网页根据文件元数据的 `preview_way` 和 `obj_category` 选择 PDF、文档、图片或富文本预览。压缩包的 `/archive/preview_tree` 用于列出名称、大小和路径编号，网页只允许进入子目录。普通图片的 `/file/advanced_preview` 使用网盘文件 FID 和父目录 FID。云解压 `/archive/unarchive` 会在网盘生成文件，返回新文件的 FID。[夸克网页包](https://g.alicdn.com/uc-cloud-drive-web-system/cloud-drive-web/4.5.90/index.js) · [夸克云解压说明](https://pan.quark.cn/articles/003)

- 《胆大党》第 14 卷的元数据返回 `application/epub+zip`、`obj_category=default`，无 `preview_way`。`/doc/previewnew` 返回了数据对象，缺少网页阅读器需要的 `preview_info` 和预览地址。`/pdf/preview` 返回 HTTP 400、错误码 `26001`，网页将其标为格式不支持。
- 《薰香花朵凛然綻放》第 17 卷的元数据返回 `application/zip`、`obj_category=archive`，无 `preview_way`。确认基础权益可用后调用 `/archive/preview_tree`，有界轮询及之后复查均返回 `finish=false`，没有目录条目、原件地址或单页图像地址。该样本的包内图片读取尚未验证。
- 后续对《胆大党》第 14 卷的 EPUB 原件实测 `/archive/preview_tree`。确认基础权益可用后，服务端返回 HTTP 400、错误码 `26103`，夸克网页包将该码标为文件格式不支持。用同一账号搜索书名并按第 14 卷筛选，返回结果中没有另一份 PDF、EPUB、CBZ 或 MOBI。网页的云解压入口按服务端格式字段判断，未查到可先在同一网盘复制再改名的受支持入口。此次没有改名、解压或读取原件正文。[夸克网页包](https://g.alicdn.com/uc-cloud-drive-web-system/cloud-drive-web/4.5.90/index.js) · [夸克格式转换说明](https://www.quark.cn/documents/help/drive-format-conversion)

本轮实测仅访问已登记的两个样本，漫画正文传输 0 字节。尚无能用于隔离版首、中、末页验证的预览或原件地址。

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
| 本机来源隔离 | 适配器和账号测试验证缺少 ID 时创建独立来源、同昵称不会合并、重连不能替换本机来源。数据库及坚果云同步测试验证本机来源不导出或绑定远程引用 |
| iOS／iPadOS | 协议层可复用，本仓库当前没有 iOS Runner，尚未编译和实机验证 |

实验版运行时会输出成功传输的文件大小、偏移、有效字节数、内容请求数和耗时。内容请求数包含下载重定向和重试，不含元数据请求。远程 CBZ 的首屏和跳页会记录 `Quark reader frame`，页码从 1 开始。首屏从开始打开文档计时，跳页从阅读器接受目标页计时，两者都在当前页解码完成并提交 Flutter 帧后记录。预读、提交跳页前的交互和系统显示器呈现时间不计入。

PDF 预览验收使用已登录、已登记目标 PDF 的隔离进程。Flutter 调试连接保留原 `MANJIAN_QUARK_EXPERIMENT=true`，同时传入 `--dart-define=MANJIAN_QUARK_PDF_PREVIEW_BYTES=163904393` 并热重启。验收入口按原文件大小选择唯一的夸克 PDF，使用 PDFKit 渲染首、中、末页并记录累计有效字节数。请求预算小于预览总长。验收仅在本次打开期间使用预览链接和页面数据。

从书库验证手动跳页时，使用未启用自动探针的实验版。`Quark PDF reader frame` 和 `Quark MOBI reader frame` 记录画面提交时的页码、数据源总长、累计有效字节、内容请求数和耗时。

若网页登录成功而应用核验失败，可在标题为「夸克网盘登录 · 漫笺诊断版」的窗口保留网页会话。WebKit 会在同一网页登录会话内再请求一次账号接口，用于和应用请求的结果对照。日志只记录接口阶段、响应分类、固定字段的类型和作用域计数。账号接口返回空资料和返回资料但缺少 UID 会给出不同提示。[夸克公开桌面网页包](https://g.alicdn.com/uc-cloud-drive-web-system/cloud-drive-web/4.5.90/index.js)

此前的真实复测中，两次请求都识别了网页会话，账号资料中有昵称和配置，缺少可核验的 UID。改用手动 Cookie 输入没有改变结果。要用新的授权接回旧来源，仍需核验服务端提供的稳定账号身份。

对网盘页、分享页及其延迟加载模块的静态检查，没有发现普通网页登录可调用的替代身份接口。网页读取 Cookie、夸克原生容器读取 `uidWsg`，均未提供普通网页会话可用的服务端账号验证依据。[网盘页脚本](https://g.alicdn.com/uc-cloud-drive-web-system/cloud-drive-web/4.5.90/index.js) · [分享页脚本](https://g.alicdn.com/uc-cloud-drive-web-system/cloud-drive-web/4.5.90/share.js)

[夸克官方网盘 Skill](https://www.quark.cn/documents/help/quark-drive-skill) 使用独立授权，官方包的用户信息接口读取服务端 `user_id`。普通网页登录 Cookie 不适用于这条授权路径。尚未确认独立原生应用的注册方式、只读权限及账号 ID 稳定性，实验版不依赖该 Skill。

### 独立授权的合作路径

夸克官方 CLI 1.0.25 调用 `/open/v1/file/get_download_url` 获取原件地址，再对下载地址发送 `Range` 请求。取链请求使用应用签名，原件请求使用对应的应用身份和 OAuth 令牌。官方 `read-file` 命令把整文件保存到本机。公开资料尚未给出漫笺自助注册网盘应用或申请只读权限的入口。[官方发布清单](https://open-api-drive.quark.cn/agent/v1/skill_config) · [官方授权文档](https://github.com/quark-clouddrive/quarkclouddrive_offical/blob/main/skills/quarkclouddrive/references/auth.md) · [官方读取文档](https://github.com/quark-clouddrive/quarkclouddrive_offical/blob/main/skills/quarkclouddrive/references/file-read.md)

夸克网页包 4.5.90 的 `/download/list` 用于展开选中目录，`/download/list/export` 提供路径和 FID 清单。网页随后仍逐文件调用 `/file/download`。隔离版复测《胆大党》第 14 卷与《薰香花朵凛然綻放》第 17 卷时，计划先读原件头尾各 1 KiB。两个请求均在取链阶段收到 HTTP 400 和 `23018`，未向 CDN 发送正文请求。应用授权路径的 HTTP 206 和中、末页读取仍待实测。[夸克网页包](https://g.alicdn.com/uc-cloud-drive-web-system/cloud-drive-web/4.5.90/index.js)

隔离版另外核对了上述两本书能否沿用已有分享。用同一网页会话核验两个文件后，只读请求 `/share/mypage/detail`，该账号的完整「我分享的」列表返回 0 条。没有可用于验证分享取链的现有记录。这次未创建分享，也未读取漫画正文。夸克公开的开发者平台提供小程序文档，网盘接入指南指向官方网盘 Skill。[分享管理说明](https://www.quark.cn/documents/help/file-share) · [夸克开发者平台](https://open.quark.cn/) · [网盘接入指南](https://b.quark.cn/apps/quarkcloud_skill_info/routes/V-sc7gOBT)

绿联 NAS 的网盘工具会跳转至夸克页面，由用户登录并授权，再通过夸克 API 访问文件。这是独立于 Skill 的接入先例。其公开资料未披露账号标识和权限范围，也未确认漫笺能自助注册同类应用。OpenList 的 QuarkOpen 驱动会读取 `/open/v1/user/info` 的服务端用户 ID，但需要独立的应用凭据和令牌。两项证据分别确认了合作接入的可行性和用户信息接口的存在，不能据此认定绿联使用相同接口。[绿联授权流程](https://support.ugnas.com/detail/article/zh-CN/705) · [绿联 API 清单](https://support.ugnas.com/detail/article/zh-CN/189) · [QuarkOpen 用户信息源码](https://github.com/OpenListTeam/OpenList/blob/main/drivers/quark_open/driver.go#L36-L49)

如向夸克咨询独立接入，可请官方说明是否接受漫笺这样的 macOS 原生阅读器申请、应用专属授权与回调如何注册、是否提供目录和原文件的只读权限及 HTTP Range，以及账号标识在重登、令牌刷新和跨设备时的稳定范围。账号核验和文件访问应基于同一次授权。夸克公开的商务合作邮箱为 `Quark-VIP@service.alibaba.com`。[夸克官方多端生态与联系方式](https://www.quark.cn/documents/help/multi-device)

取得受支持的授权后，在隔离书库用两个账号验证。账号 A 在全新会话重新授权后应恢复原来源和阅读进度。用账号 B 重新连接 A 的来源应在保存凭据前被拒绝，A 的来源和书库记录继续保留。B 作为独立来源接入时，缓存与书库引用必须保持隔离。确认真实 CBZ 区间读取后再结束验收。

### 本地大文件 Range fixture

使用临时目录生成两份稀疏 CBZ，每份有九张内容各异的 PNG，页偏移分布在文件头部、中部和尾部。生产 `QuarkStorageSource`、块缓存和 CBZ 解析器通过模拟传输读取实际归档字节。每份共验证 100 次页内容，包含正反翻页与重开后的读取。

| 归档总字节 | 读取字节 | 内容请求 | 链接请求 | 模拟链接失效 | 整册下载 |
| ---: | ---: | ---: | ---: | ---: | --- |
| 134,218,333 | 2,884,794 | 12 | 3 | 1 | 无 |
| 536,871,517 | 2,884,794 | 12 | 3 | 1 | 无 |

两份归档的首段均为 `0–262143`。中段分别为 `67108864–67371007` 和 `268435456–268697599`，尾段分别读到最后一个字节 `134218332` 和 `536871516`。一次模拟 403 触发按原 FID 刷新下载地址。重开后文档指纹一致。这里测量的是模拟传输字节和请求数。真实夸克 CDN 的 Range 行为、首屏与跳页耗时仍待实测。
