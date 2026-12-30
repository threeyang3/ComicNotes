# 当前功能与开发状态

[说明目录](README.md) · [功能地图](guide/features.md) · [开发说明](development.md) · [首轮改进](improvements-20261119.md) · [接续改进](improvements-20261119-followup.md) · [个人资料、正文索引与阅读版本](improvements-20261119-personal-data.md)

更新于 2026-12-30。查看[平台功能对照](guide/features.md#平台功能对照)，或访问[漫笺说明网站](https://manjian.threeyang.top/)、[日本語ガイド](https://manjian.threeyang.top/guide/ja.html)和[备用站](https://threeyang.top/ComicNotes/)。

**[漫笺 1.0.7+66](https://github.com/threeyang3/ComicNotes/releases/tag/v1.0.7) 已在五个平台发布。** 本次改进日文书目、检索与阅读辅助，优化导入和启动体验。从 1.0.5 升级的设备也能按系列加入[云端漫画库](guide/online-catalogs.md#使用漫笺云端漫画库)中的卷册，并同步 OPDS 连接与个人记录。

## 正式版下载与安装条件

| 平台 | 最新公开包 | 安装条件 |
| --- | --- | --- |
| Mac | [1.0.7+66 通用 DMG、未签名 PKG](https://github.com/threeyang3/ComicNotes/releases/tag/v1.0.7) | macOS 12 及以上，Intel 或 Apple 芯片。应用采用 Ad Hoc 签名，未经 Apple 公证 |
| Windows | [1.0.7+66 EXE](https://github.com/threeyang3/ComicNotes/releases/tag/v1.0.7) | Windows 10 或 11 x64。安装程序未签名，漫画网站与文字 EPUB 需要 WebView2 |
| iPhone、iPad | [1.0.7+66 通用 IPA](https://github.com/threeyang3/ComicNotes/releases/tag/v1.0.7) | iOS 或 iPadOS 15 及以上，arm64。IPA 未签名，需自行签名并配置设备 |
| Android 手机、平板 | [1.0.7+66 APK](https://github.com/threeyang3/ComicNotes/releases/tag/v1.0.7) | Android 8 及以上，ARM64。`versionCode=2066`，沿用构建 64 的开发签名 |

在「设置 → 通用 → 关于」核对版本。升级前先备份，按对应发行页的 `SHA256SUMS.txt` 核对安装包。若其他设备仍用 1.0.5，请先保留账号进度同步，暂缓合并含 OPDS 数据的账号书库。[安装与升级指南](guide/getting-started.md)

**Android 升级提醒。** GitHub 上的 1.0.0 和 1.0.2 APK 未通过 `apksigner` 验证，无法据此确认它们与本版的签名兼容性。升级前请在原设备核对已装应用的签名，出现冲突时请保留原应用和资料。[Android 安装说明](guide/android-tablet-testing.md#安装并导入第一本漫画)

Windows 在线漫画使用集成标题栏，保留拖动区和系统窗口按钮。窗口变窄后仍可收起、展开侧栏或通过图标切换页面。[Windows 桌面指南](guide/windows-desktop-preview.md#在线漫画与跨设备续读) · [窗口布局测试](../apps/comicnotes/test/windows_library_chrome_test.dart)

## 2026-12-30 五平台更新

- **日文书目与检索**　[书目匹配](guide/library-and-reading.md)按来源区分作品，日文维基百科与 Bangumi 的同号条目不会再因编号相同而合并。卷次和版本有冲突时保留待核对状态。平假名、片假名和半角片假名可互搜，[EPUB 正文搜索](guide/content-search.md)跳过振假名。旧章节在开启收录后重新打开时更新索引。
- **阅读与导入**　改进翻页手势、草稿保护和无障碍提示。新导入的 CBZ 按全角数字的数值排列页面，能匹配旧页表的文件保留原顺序。切换[翻译服务](guide/japanese-translation.md)后，原本等待本机翻译的任务不会自动向新服务发送文字。
- **资料保护**　启动时显示资料库检查与迁移进度，加快升级前的备份。Mac、iPhone 和 iPad 复制文件到应用管理的目录时，会拒绝通过目录链接写到指定范围之外。
- **从 1.0.5 升级**　[云端系列书架](guide/online-catalogs.md#使用漫笺云端漫画库)、图片 EPUB 在线画质、[OPDS 同步](guide/data-and-sync.md#opds-在线书库同步)和[应用内检查更新](guide/getting-started.md#在漫笺内检查更新)现已覆盖五个平台。安装方式和同步服务仍有平台差异。

五个安装文件均从主分支 [f527cf27](https://github.com/threeyang3/ComicNotes/commit/f527cf2705b6bc158648f6aa4acd5f9855591aab) 构建。[版本检查与应用回归](https://github.com/threeyang3/ComicNotes/actions/runs/52738396154)已通过。各端改动见 [PR #166](https://github.com/threeyang3/ComicNotes/pull/166)、[PR #167](https://github.com/threeyang3/ComicNotes/pull/167) 和 [PR #168](https://github.com/threeyang3/ComicNotes/pull/168)。

- **发行文件**　已从 GitHub Releases 下载五个安装文件、[校验值](https://github.com/threeyang3/ComicNotes/releases/download/v1.0.7/SHA256SUMS.txt)和[发行清单](https://github.com/threeyang3/ComicNotes/releases/download/v1.0.7/release-manifest.json)，核对文件大小与 SHA-256。DMG 与 PKG 内的 11 个原生二进制文件一致。Android APK 通过签名验证，与 1.0.5 使用同一证书。
- **应用内更新**　使用实际发行文件和本地模拟的下载响应，确认 Mac、Windows、Android 分别选择并校验 PKG、EXE、APK，iPhone 与 iPad 前往发行页。同版本不会重复提示更新。
- **验收范围**　本次未在真机上验证全新安装、覆盖升级、跨版本凭据迁移和资料恢复。以下历史记录仅适用于当时的构建与测试环境。

## 2026-12-29 Mac 书库与同步更新

- [OPDS 连接和个人记录](guide/data-and-sync.md#opds-在线书库同步)可随 iCloud Drive、坚果云或账号书库同步。1.0.5 会忽略文件夹中的独立 OPDS 清单，遇到含 OPDS 数据的账号书库时会停止合并。旧版自动同步授权需要重新确认。Mac 的整理冲突面板按作品或文件分组，可对照候选内容后再决定。
- 内置书库可在 Cloudflare 保存经校验的书目和缩略图，逐次验证登录会话，定期检查新增、修改和下架。文件跳转和正文页不进入共享副本。账号 Worker 的 65 项本地测试通过，使用模拟源站和隔离的 SQLite 数据验证了混合目录、按需取图、增量同步、会话撤销和错误恢复。[服务端说明](../cloudflare/account/README.md#可选的-cloudflare-目录和缩略图缓存)
- 1.0.6 仅在 Mac 发布，见 [1.0.6 校验值](https://github.com/threeyang3/ComicNotes/releases/download/v1.0.6/SHA256SUMS.txt)和[发行清单](https://github.com/threeyang3/ComicNotes/releases/download/v1.0.6/release-manifest.json)。以下 1.0.5 的打包、测试与测速记录仅适用于当时的版本。

## 2026-12-27 开发与验收

[1.0.5 正式版](https://github.com/threeyang3/ComicNotes/releases/tag/v1.0.5) 的四个安装包均从主分支 [a4f4e839](https://github.com/threeyang3/ComicNotes/commit/a4f4e839e619ed3fb49ea56b2f54f248e7d2e71f) 构建。已从公开链接下载全部六份附件，确认文件大小和 SHA-256 与本地一致。下载后可用[发行清单](https://github.com/threeyang3/ComicNotes/releases/download/v1.0.5/release-manifest.json)和[校验值](https://github.com/threeyang3/ComicNotes/releases/download/v1.0.5/SHA256SUMS.txt)核对。

- [PR #162](https://github.com/threeyang3/ComicNotes/pull/162) 修复 Windows 和 Android 保存离线副本失败的问题。[合并前检查](https://github.com/threeyang3/ComicNotes/actions/runs/52105175880)和[主分支检查](https://github.com/threeyang3/ComicNotes/actions/runs/52106181035)均已通过。
- 在 Windows 构建机上通过了 544 项测试，包括重启后继续下载、首次保存到默认目录和自选目录、目标文件冲突时保留原文件。另核对了 Android 安装包的版本码和开发签名。未运行 Windows 图形安装程序，也未在 Android 设备上验证下载。
- 此前的在线书库改进见 [PR #161](https://github.com/threeyang3/ComicNotes/pull/161)，其[合并前检查](https://github.com/threeyang3/ComicNotes/actions/runs/52082266948)和[主分支检查](https://github.com/threeyang3/ComicNotes/actions/runs/52083140697)均已通过。
- 发行检查通过了 2,920 项应用测试和 1,494 项依赖包测试。受环境或测试开关限制跳过的 25 项也已单独补测通过，包括 QuickJS 16 项、macOS RAR 4 项、模拟授权 5 项。另通过发行工具 57 项、OPDS 按页服务 53 项、账号 Worker 50 项和图片质量 9 项测试。
- 离线保存修复前，在 Mac 上用内置书库的同一批 3 册漫画实测，优化前后各在线翻页 15 次。3 份整册原文件均已校验。离线重读的 18 页与在线原图一致，离线期间没有发起 HTTP 请求。
- Mac 应用中的 11 个原生二进制文件均含 arm64 和 x86_64 两种架构。应用采用 Ad Hoc 签名，未经公证，未通过本机 Gatekeeper 评估。未签名的 arm64 IPA 同时声明支持 iPhone 和 iPad。
- 本次未在真机上验证首装、覆盖升级和跨版本凭据迁移，也未在 Intel Mac 或最低支持的系统版本上实测。历史素材与第三方服务的分发许可仍需逐项核实。[验收范围与历史记录](release/README.md#验收范围与历史记录)

## 1.0.5 在线书库更新

- 修复 Windows 和 Android 整册下载在保存离线副本时可能失败的问题。旧版任务失败后可在下载队列中重试。[整册下载与校验](guide/online-catalogs.md#明确下载完整文件)
- 内置云端漫画库支持校验百度网盘文件版本并按需分段读取，修复了部分卷册在 1.0.4 无法在线打开的问题。临时链接过期时，会尝试刷新并继续核对原版本。[分段与离线实测](validation/opds-baidu-range-20261227.md)
- 在线阅读 CBZ 和图片 EPUB 时，会根据近期网速、图片大小和阅读停留时间安排预取。内置书库中支持按页生成的 CBZ 可切换自动、节省流量、高清或原图。原图分享、翻译和整册下载沿用原件。[画质与适用范围](guide/online-catalogs.md#内置书库的在线画质)
- 开发期间在 Mac 上用无窗口阅读器比较按页生成和自动选图优化前后的表现。两册 CBZ 各读前六页，应用接收正文限速 112 KiB/s 时，两册加载首图合计从 17.97 秒降至 10.71 秒，十次翻页等待合计从 18.81 秒降至 5.84 秒，客户端收到的 HTTP 正文减少 33.2%。不限速时，自动模式接收的正文约为优化前的 3.5 倍。这组数据来自开发版，正式包在不同设备和网络上的表现可能有差异。[实测方法与完整数据](validation/opds-cbz-first-load-20261227.md)

## 2026-12-26 开发与验收

- [1.0.4 正式版](https://github.com/threeyang3/ComicNotes/releases/tag/v1.0.4)以主分支 [6be80528](https://github.com/threeyang3/ComicNotes/commit/6be805287d084783a5dda507ac1820458f723db5) 构建。四个安装包覆盖五个平台。已比对 GitHub 附件与本地文件的长度及 SHA-256。[构建清单](https://github.com/threeyang3/ComicNotes/releases/download/v1.0.4/release-manifest.json) · [校验值](https://github.com/threeyang3/ComicNotes/releases/download/v1.0.4/SHA256SUMS.txt)
- [发行检查](https://github.com/threeyang3/ComicNotes/actions/runs/51929948729)通过了 2,904 项应用测试。另有 25 项依赖本机环境或测试开关，在 Mac 单独补测通过，覆盖 QuickJS、RAR 和模拟授权。Windows 构建机另跑 48 项界面和阅读回归。模拟旧库在两种 SQLite 日志模式下中断升级后均能恢复重开。
- 在 iOS 27 模拟器使用合成书库。iPhone 验证了导入、宽页分割和重开续读，iPad 验证了整册下载、退出、断开账号和离线续读。未向日常设备安装。
- Mac 的 11 个原生二进制均含 arm64 和 x86_64，DMG 挂载与签名完整性验证通过。未公证的应用没有通过本机 Gatekeeper 评估。Intel、最低系统、真实下载首装、跨版本钥匙串、网盘续期、移动真机和 Windows 安装程序未实机验收。随包许可文本已核对，其他待核查项见[发行与验收](release/README.md)。

- [PR #155](https://github.com/threeyang3/ComicNotes/pull/155) 已合入主分支，包含大书库分批写入与后台合并、在线漫画首图和换章调度、隐私空间、笔记删除及资料库恢复修复。[合并前检查](https://github.com/threeyang3/ComicNotes/actions/runs/51909361118)通过。合并本身不部署账号服务或发布安装包。
- 自动测试覆盖 iPhone、iPad、Android 手机、Android 平板和 Windows 布局的在线入口与返回操作。三站实测使用 Mac 上的无窗口 WebKit，两版各 9 组均读到第三章。包子漫画连续翻两章的中位耗时缩短了 1.61 秒，首图却多等了 0.43 秒。完整样本与网络波动见[三站实测记录](validation/web-comics-connections-20261226.md)。
- 上述验证没有覆盖 1.0.4 正式版在所有设备上的安装、实际账号同步和逐站连续阅读。升级前请备份，所有参与同步的设备升级后再合并。旧客户端无法合并含永久删除记录的 V5 账号笔记清单，详见[同步与备份格式](sync-format.md)。

## 功能状态

| 领域 | 当前源码能力 | 使用条件与范围 |
| --- | --- | --- |
| 应用内帮助 | 在「设置 → 帮助」中搜索随包提供的离线使用说明，或打开说明网站 | [快速上手](guide/getting-started.md)介绍各平台安装和导入方式，在线说明可直接访问 |
| 书库与作品详情 | 原有主页、媒体库、全部、经典详情和四页工作区继续保留；网格／列表选择在重启后保留；阅读首页按一个版本显示，默认优先台版，手动选择持久保存 | [媒体库与详情](guide/media-library-and-cinematic-detail.md)；阅读首页的继续、卷册和目录使用同一版本，资源页独立保留全部文件及多标签筛选；不同文件进度保持独立 |
| 网盘漫画阅读 | 为正在阅读的页面保留请求名额。跨平台可连接坚果云、WebDAV 或 OneDrive，Apple 设备还可用夸克 | 正式版不提供百度、115 的私测网页快捷授权。各来源的授权、读取方式和限制见[网盘与下载](guide/data-and-sync.md#连接自己的网盘) |
| 在线漫画 | 在包子漫画、拷贝国内和拷贝海外搜索、选章、收藏与续读，连续翻章时复用阅读器 | [在线漫画与自定义书源](guide/features.md#在线漫画与自定义书源)介绍站点差异。账号只同步可核对身份的收藏与阅读记录，排除脚本和临时地址 |
| 漫笺账号 | 注册需要邀请码。可单独同步进度，或同步书库、笔记文字与个人资料。新设备分批写入，已有大书库在后台合并修改 | [书库同步](guide/data-and-sync.md#同步书库与个人资料)在服务端支持时按变更传输，否则使用完整快照。原件与笔记图片留在本机 |
| 文字 EPUB | 支持重排、字体与主题、语义位置、文字书签、脚注和插图 | [EPUB 指南](guide/epub-reading.md)介绍排版和定位。使用系统网页组件，Windows 需要 WebView2 |
| EPUB 与轻小说同步 | 文件夹同步和漫笺账号的「同步书库与个人资料…」都可接续精确文字位置、文字书签和轻小说文字笔记 | 漫笺账号单独同步进度时仅定位到章节。坚果云适用于所有平台，iCloud Drive 限 Apple 设备。[同步方式](guide/data-and-sync.md#如何选择同步方式) |
| 轻小说可选模块 | 区分译本，保存摘录与文字笔记 | [轻小说指南](guide/light-novel-module.md)列出本机设置和同步范围 |
| 在线书库 | OPDS 目录、外部收藏、按需阅读、网速自适应预取及整册离线下载 | [内置云端漫画库](guide/online-catalogs.md#内置书库的在线画质)中支持按页取图的 CBZ 和图片 EPUB 可切换画质。只有 PSE 的条目无法整册下载。外部记录可按需加入馆藏 |
| 日语阅读辅助 | 漫画 OCR／译文、正文查词、共享服务设置与生词本保留；新个人资料文件同步明确保存的生词和人工纠正 | [阅读辅助指南](guide/japanese-translation.md)；按需触发，机器缓存／提供方配置／密钥不传输；旧 hash-only 修订需精确绑定后才加入 |
| 个人评价与阅读时间 | 同步评分／短评及会话检查点；冲突候选可核对选择，旧草稿受保护，同会话不重复计时 | [统计与评价](reading-stats-and-personal-reviews.md#保存与同步)；保留原目标身份，不按同名系列或卷册合并；第三方来源候选仍在本机 |
| 正文搜索 | 手动开启本机索引，收录已打开 EPUB 章节和主动 OCR 的页面；可暂停、清空、查看覆盖 | [正文搜索](guide/content-search.md)；最多 2,000 单元／8 MiB 正文，不补抓远端或自动 OCR；结果按精确来源版本核对跳转 |
| 离线下载 | 原有顺序、停止、取消及批量网络重试保留；有强版本证据的分段来源可以保留并验证断点，重启后等待明确继续 | [数据与同步](guide/data-and-sync.md#在线阅读与整册离线)；绑定原账号及授权代次、文档身份和源文件版本；百度／夸克／115 当前整文件路径仍从头下载；未完成片段有 8 项／512 MiB／7 天上限 |
| 笔记工作区与文件操作 | 画面摘录、文字笔记、Markdown 和 HTML 导出 | [笔记与导出](guide/notes-and-export.md)列出各端文件操作。Eagle 和[本机 MCP](manjian-agent.md)限 Mac 与 Windows |
| 完整资料库备份 | 1.0.5 使用 SQLite schema 45，支持 [OPDS 同步](guide/data-and-sync.md#opds-在线书库同步)的 Mac 1.0.6 和各平台 1.0.7 使用 schema 46。按是否含在线漫画库和隐私空间配置写入 V3–V6，支持读取 V1–V6 | [备份格式](sync-format.md#完整资料库备份-v3v6)中 V5 和 V6 包含在线漫画记录，旧版程序无法读取。备份排除书源脚本、缓存和临时链接 |
| 工作区检查 | 可按受影响的包验证和复用已解析的依赖 | [检查入口](../tools/README-checks.md)列出命令与适用范围，设备验收需单独执行 |
| 第三方许可 | 在设置中查看打包依赖许可、随包第三方声明与图标来源 | [第三方说明](third-party-notices.md)；源码许可、品牌素材与项目自身授权分别核对，不把来源链接当作再分发授权 |

## 维护规则

每次改变功能或数据范围，同时更新本文件、使用指南及检查记录。区分源码实现、自动检查、主分支合并、实机验收和公开发行。涉及同步、资料保存或来源身份时，写清兼容范围和失败后的保留行为。

---

以下保留各轮开发与验收记录。版本、预览范围和未发行状态均以记录当时为准。

## 2026-12-13 源码改进（未发行）

- 主页把最近加入放在续读区下方，未读统计按阅读版别去重。作品详情先显示续读操作与进度，区分「继续阅读」「阅读下一卷」和「重新阅读」。手动添加书目会避开同名隐私作品。
- 阅读器显示短暂的缩放比例，缩小后保留有效的平移范围。桌面阅读设置列出当前生效的快捷键。双页切换时等待两页就绪，目标页出错会让出重试界面。
- 下载校验依次显示文件校验字节、逐页检查数量和来源复核状态。同步设置显示最近成功时间，漫笺账号按批次显示未确认进度，坚果云和 iCloud Drive 显示上次核对发现的冲突与缺失附件。两个服务均可处理笔记和书库整理冲突。
- 「关于」和复制的诊断信息共用版本与构建号。通过[带提交号的构建](development.md#识别同版本的不同构建)还能区分源码提交和本机改动。
- 目录损坏时允许重试读取，保留原记录，其他目录仍可恢复。自动入库和批量确认减少重复读取。
- 书库管理视图切换排序时复用已提交的馆藏数据。全局搜索连续输入时缩小候选范围，隐私设置和同步别名变更会更新笔记可见范围。
- 阅读器首次打开失败后，重试成功可正常记录进度。翻页时给正文保留读取名额，已命中磁盘缓存的内容无需等待相邻网盘请求。离线续传减少临时内存分配，兼容原断点摘要。详见[性能与回归记录](performance-analysis.zh.md)。
- 维护者 Mac 支持[原位替换](development.md#维护者-mac-的原位替换)，支持只检查构建和替换失败回滚。

## 2026-12-12 源码改进（未发行）

- 主页「继续阅读」展开后保留读完当前卷、可以接读下一卷的作品。文字 EPUB 续读会核对本机精确位置和书库进度的更新时间。
- 阅读统计支持从年份、月份逐级查看当天明细。年度活动新增阅读天数、最长连续阅读、阅读日平均时长和最长阅读日入口。
- 启用漫笺账号自动同步后，关闭阅读器会尝试提前同步待发进度。离线启动后可以在前台自动重试恢复登录。
- 媒体库会在连续输入搜索词时合并查询，切换筛选条件会立刻按最新输入刷新。书库分批读取标签，按系列排序时复用入库时间。单本书架归属统一核对可见作品的关联和排除记录，移除多作品共用文件时保留其他卷册。
- [全局搜索](guide/library-and-reading.md#浏览和管理馆藏)按组翻页，突出命中文字并保留笔记上下文。首次打开或切换资料库时，确认可见范围后才显示笔记。正文索引异常单独提示。
- 目录扫描只在同作品、同卷号内比较候选文件的版别。修复日语界面下中断扫描的恢复，扫描结果随界面语言切换。
- 连续阅读随页面卸载释放定位键。打开 ZIP 容器时复用尾部已读字节，在线目录按页阅读会取消无人等待的请求。

本轮沿用原有数据库结构、文档身份和阅读进度格式。自动检查和样本范围见[性能与验证记录](performance-analysis.zh.md)。

## 1.0.0 版本重点（PR #132 & PR #133）
- **正式版体验与启动保护**：新增「设置 → 关于」版本号展示与一键复制诊断信息；启动异常页提供「重新尝试」与安全的「取消待执行恢复并保留原资料」自救入口；统一三端安装包命名与 `User-Agent` 至 `1.0.0`。
- **日语翻译与学习体验升级**：翻译引擎支持单次超时隔离、`Retry-After` 退避、过滤推理模型 `<think>` 内容与截断检测；弹窗内新增未配置直达入口、OCR 失败一键重试、批量复制全部原文/译文、`Cmd/Ctrl+Enter` 快捷保存、API 密钥显隐切换、AI 短语解释 LRU 缓存及生词本防抖优化。
- **在线漫画与全仓稳定性**：拷贝漫画新增国内站与国外站双站点；完成多轮深度代码审查，修复 macOS 原生菜单/Keychain/OAuth 线程、EPUB WebView 释放与路径校验、封面缓存原子写入及离线/账号/本地自动化并发问题。

本文件描述所在代码分支的能力。新改动的合并状态以 GitHub PR 为准，安装包能力以对应 Release 的提交和随包说明为准。旧开发报告中的「Draft」「未合并」「未推送」只描述报告当时，不作为现在的状态依据。

## Android 平板预览

2026-11-21 从主分支 `18d196b` 建立 Android 平板分支。共用漫笺书库、阅读和笔记工作区，并把文件导入、分享、备份与登录凭据接到 Android。构建和已知差异见[预览指南](guide/android-tablet-testing.md)。

- Android 15 平板模拟器用合成资料核验了系统文件与文件夹导入、CBZ 翻页、整页笔记、重启后续读、PNG 保存和完整备份恢复。
- [Android 文档集成测试](../apps/comicnotes/integration_test/android_document_smoke_test.dart)在模拟器通过本地 PDF、分段 PDF、离线日语选区 OCR 和文字 EPUB 章节与位置恢复。
- ARM64 本地签名包核对了安装、冷启动、文字 EPUB 正文、漫画日语 OCR、语言包下载及生成日译中译文。Apple 原生构建、Android 实机及真实网盘账号的验收仍待补充。
- 复核增加了远程 PDF 阻塞时退出并立即打开本地 PDF 的模拟器回归。Android 导入优先使用系统文件身份，遇到不同文件提供者则核对完整文件内容。封面与背景入口在 Android 端限制读取大小，笔记导出按实际传输阶段提供取消或保存状态。

## Windows 桌面预览

Windows 分支从 Android 预览的已提交版本 `75295ac` 开始，复用 Mac 桌面工作区。Windows 宿主处理文件选择、窗口、剪贴板、单实例文件交接与 DPAPI 凭据，PDF、OCR 和文字 EPUB 分别使用 Windows.Data.Pdf、Windows.Media.Ocr 和 WebView2。

- Windows 11 x64 原生验收覆盖中文路径 CBZ、翻页、书签、整库备份恢复、便携文件写入和中文 OCR。测试使用隔离资料库与合成样本。
- PDF 验收覆盖旋转和裁切、更新的交叉引用、远程分段读取、网络故障及再次打开的页身份。文字 EPUB 验收覆盖插图、重排、章节跳转和 CFI 位置恢复。
- 发布前复查在 Windows 11 上覆盖侧栏 11 个工作区、深色设置、阅读与笔记的混排字体、PDF MangaTag 目录和 EPUB 排版，并补上 OneDrive 登录入口、原文件外挂资料、Agent 文件关联设置与 EPUB 的键盘交互。Mac 对照使用 Beta 8 的源码和项目截图。
- 平台限制、运行时前提与安装方式见[Windows 桌面预览](guide/windows-desktop-preview.md)，维护者打包与隔离验收见[Windows 预发行](release/WINDOWS.md)。

## 2026-11-19 开发范围

本轮推进工程检查、远程读取效率、现有设备间的阅读资料同步、书库结构、下载恢复入口、第三方许可和文档维护；接续改进增加前台读取名额、封面校验复用、有条件的下载断点接续、持久显示偏好、笔记选择修正和现有 iPad 文件流程。第三轮继续完成个人评分／短评／阅读时间、生词与人工翻译纠正同步，增加手动开启的本机正文索引，并让系列阅读首页默认优先台版、一次显示一个版本。

macOS Beta 12 修正书库与作品详情全屏时的顶栏留白。系统菜单栏和窗口按钮展开时，内容随之下移，顶栏操作仍可点击。记录文件来源时复用 SQLite 写入语句，减少导入和同步中重复准备语句的开销。
