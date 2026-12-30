# 漫笺 · Manjian

<img src="assets/brand/Manjian.iconset/icon_128x128@2x.png" alt="漫笺应用图标" width="100" align="right">

## 阅读漫画，留下自己的注脚。

漫笺是一款漫画书库、阅读器与画面笔记工具，支持 **macOS、Windows、iPhone、iPad 和 Android 手机与平板**。

[平台功能对照](docs/guide/features.md#平台功能对照) · [iPhone 与 iPad 指南](docs/guide/ipad-private-testing.md) · [Android 手机和平板指南](docs/guide/android-tablet-testing.md) · [源码构建指南](docs/development.md) · [Windows 桌面说明](docs/guide/windows-desktop-preview.md) · [贡献指南](CONTRIBUTING.md)

把文件夹和网盘中的漫画按系列收纳、管理和阅读，用聚合目录跨卷找章节。整理书目与版别，记下喜欢的分镜，再从笔记回到原页。Mac 和 Windows 还可用本机 MCP 接入 Codex，查询和管理书库。

**[漫笺 1.0.7+66](https://github.com/threeyang3/ComicNotes/releases/tag/v1.0.7) 已在五个平台发布。** Mac 首次安装用通用 DMG，覆盖更新也可用未签名 PKG。Windows 下载 x64 安装程序，Android 下载 ARM64 APK。iPhone 和 iPad 共用未签名的通用 IPA，需自行签名后安装。[安装与更新步骤](docs/guide/getting-started.md#获取正式版)

安装前请核对发行页的 `SHA256SUMS.txt`。Mac 使用 Ad Hoc 签名，未经 Apple 公证。Windows 安装程序未做 Authenticode 签名。Android 沿用构建 64 的开发签名，从 1.0.0 或 1.0.2 升级前请[备份并核对原机签名](docs/guide/android-tablet-testing.md#安装并导入第一本漫画)。[更新日志](CHANGELOG.md) · [安全政策](SECURITY.md)

[在线说明网站](https://manjian.threeyang.top/) · [日本語ガイド](https://manjian.threeyang.top/guide/ja.html) · [下载与安装](docs/guide/getting-started.md) · [完整说明目录](docs/README.md) · [当前开发状态](docs/project-status.md) · [日语阅读辅助](docs/guide/japanese-translation.md) · [MCP 接入](docs/manjian-agent.md)

![漫笺 1.0《葬送的芙莉莲》台版作品详情页，展示 14 卷正篇与东立台版标签](docs/media/frieren-detail-real.jpg)

*macOS 实拍（漫笺 1.0.0，以《葬送的芙莉莲》东立台版演示）。[截图来源与环境](docs/screenshots.md)*

## 功能概览

**1.0.7 改进了日文书目匹配与阅读辅助。** 日文维基百科和 Bangumi 的同号条目分开识别。搜索「ぺん」也能找到「ペン」和「ﾍﾟﾝ」。EPUB 正文搜索跳过振假名，翻译服务切换后需要重新确认发送。[日语阅读辅助](docs/guide/japanese-translation.md) · [正文搜索](docs/guide/content-search.md)

**五个平台都可从[云端漫画库](docs/guide/online-catalogs.md#使用漫笺云端漫画库)按系列加入书库。** 登录后点系列封面即可选卷或续读。部分 CBZ 和图片 EPUB 可按页调整画质。加入书库只保存阅读入口等资料，离线阅读仍需另行下载整册。

**跨设备同步前请先备份。** 若仍有设备使用 1.0.5，建议先只用账号同步阅读进度。新版将 OPDS 数据合入账号书库后，1.0.5 会停止合并该书库。登录云端漫画库无需开启书库同步。[同步范围与旧版兼容性](docs/guide/data-and-sync.md#opds-在线书库同步)

[漫笺账号](docs/guide/data-and-sync.md#漫笺账号)目前仅限邀请注册。账号服务使用 [Cloudflare Workers 与 Durable Objects](cloudflare/account/README.md)，支持手动或自动同步阅读进度，也可单独启用书库与个人资料的自动同步。本地阅读无需登录。

| 你的需要 | 漫笺的处理方式 |
| --- | --- |
| 一个系列有很多卷，又有不同扫描版或电子版 | 按作品和卷册管理版本与副本，沿系列继续阅读 |
| 想从一部作品的几十卷里找到某一话 | 用聚合目录按版别查看全部卷册或单卷，点击章节直达原页 |
| 想补齐卷号、出版社、ISBN 或原书目录 | 从内嵌资料、MangaTag 侧车或在线候选核对元数据，保存到对应系列、卷册或版本 |
| 读到一格好画面，想先留住再慢慢写 | 收藏画面、写笔记或点批注，保留回到原页的出处 |
| 笔记越来越多，希望真正回顾起来 | 图库与列表、标签、待整理状态、保存筛选，以及跨分页连续回顾 |
| 在 Obsidian 或 Eagle 中整理自己的资料 | 导出图片与文字，主动追加到作品随记，并保留回到原页的链接 |
| 想读日文原版漫画或轻小说，同时顺手查词记生词 | 按需框选/整页 OCR 与对照翻译（按平台提供 Apple 或 Google 本机翻译，也可配置 DeepL 或 AI 服务），支持人工修订、短语解释与本机生词本 |
| 习惯使用日语界面与日语书目资料 | 设置中一键切换简体中文 / 日本語（含 macOS 原生菜单与设置窗口），日语界面下新增书目优先查询日文维基百科，可按普通版首卷 ISBN 查找封面。已绑定作品沿用原来源 |
| 想在线读云端漫画或自己的 OPDS 目录 | 在主页点[云端漫画库](docs/guide/online-catalogs.md#使用漫笺云端漫画库)，或从「导入漫画 → 在线书库（OPDS）…」连接自己的目录 |
| 想在线追更或在另一台设备续读 | [在线漫画](docs/guide/features.md#在线漫画与自定义书源)可按作品搜索、收藏与翻章。通过漫笺账号的「同步书库与个人资料…」可接续支持的在线阅读记录 |
| 想在 Codex 里查书库或批量整理卷册 | 在 Mac 或 Windows 启用本机 MCP，查询作品、版本、进度和笔记，预览导入或整理计划 |

## 按系列整理和阅读

书库围绕作品系列组织。卷册下可以放不同文件版本，同一文件又可以有本地、网盘和整册下载副本。**同一文件换个存放位置，仍是原来那本；不同扫描版本，则保留各自的页面与阅读位置。**

在侧栏按漫画、画集或轻小说浏览，用海报上的书签将作品加入欲读清单。要整理文件和版别，可从分区工具栏进入管理视图。自建书架可以折叠。

- **导入前先整理。** 多文件或递归扫描文件夹，预览系列名、卷名与版别。缺失的版别可从文件名和上级目录补出，已有卷册也能批量补齐。
- **看懂资源，而非只看数量。** 同版别统计已入库与本机可读文件；只在可比较的普通卷号之间提示缺口，不把上下册、番外或不同版别混算。
- **出版参考保持独立。** 从中文维基百科或萌娘百科确认日文原版出版范围；封面区只呈现简洁卷数，核对细节放在出版参考面板。
- **个人整理有自己的位置。** 系列备注、卷册备注、评分短评与页面笔记各有用途；网页书签能保存同一网站的不同版本资源页。
- **一批封面，一次整理。** 批量取左半、右半或居中比例裁剪；批量卷名先生成预览，再逐项调整。裁剪不改原漫画，卷名编辑不重命名原文件。

[了解书库、批量整理与阅读](docs/guide/library-and-reading.md)

### 聚合目录与卷册元数据

在作品详情的卷册工具栏点击「聚合目录」。对于有目录的 CBZ 和 EPUB，可在同一面板按版别浏览「全部卷册」或「单卷目录」，再点章节进入指定卷册和页面。

从作品详情卷册列表的「卷册管理」打开「卷册资料…」，选择本卷后可在线匹配或打开「编辑目录与资料」。系列名称和作者由作品共享，卷号和卷名由同卷共享，出版社、ISBN、语言等扩展资料随具体文件版本管理。确认候选、章节起始页和来源后再保存到书库。

[查看聚合目录、元数据和章节整理](docs/guide/metadata-and-chapters.md)

## 阅读器中的画面笔记

![阅读器中框选《葬送的芙莉莲》的一格并撰写画面笔记](docs/media/reader-annotation-real.jpg)

从日漫的右至左双页，到纵向与连续滚动；从封面独立、宽页分半，到卷末继续下一卷，阅读设置可以按系列保存，也可以继承文件夹与全局默认。

读到触动你的地方，可以收藏一格画面、写画面笔记，或用点批注标记原页上的一个细节。草稿保留创建时的出处。阅读器的「导航 → 笔记」可查看本页、本卷和全系列的笔记，定位选区或批注点。画面摘录另存持久图片，原漫画暂时失联时，已经保存的图与文字仍可回顾。

进度条支持悬停和拖动预览；已解码的小图复用缓存，快速移动时合并过时请求，正文可见页优先读取。首次读取仍受文件与网络影响，不以“所有文件秒开”作为承诺。

[了解画面笔记与回源](docs/guide/notes-and-export.md)

## 整理与导出笔记

![笔记工作区中的真实漫画摘录图库与笔记详情](docs/media/notes-workspace-real.jpg)

笔记有一个独立工作区。先把画面放进“待整理”，再按作品、标签和类型慢慢梳理；常用条件可以保存，连续回顾覆盖整组筛选结果，而不止当前一页。保存失败时，编辑内容会保留。

| 出口 | 适合的用法 |
| --- | --- |
| Markdown 与原图快照 | 一次性导出 Markdown、PNG 与清单，便于归档 |
| 增量导出到 Obsidian（桌面、iPhone、iPad） | 同一目录只导出新笔记，保留已有文件和外部编辑 |
| 追加到作品随记（桌面、iPhone、iPad） | 先预览，再向选定 Markdown 文件追加新摘录 |
| 独立 HTML 图文快照 | 图片内嵌，离线阅读或浏览器打印 |
| Eagle（Mac 和 Windows） | 导入当前打开的素材库，同库重复导入跳过已有条目 |
| 复制摘录图片 | 在 macOS 中直接粘贴到正在使用的软件 |

Markdown、作品随记、HTML 和 Eagle 的结果保留稳定的 `manjian://` 来源链接；直接复制仅复制摘录图片，链接需另行复制。**从外部回看某一页，默认不覆盖正常阅读进度；选择“继续阅读”后才恢复记录。** 作品改名不改变链接中的身份。链接本身不传输漫画，目标设备仍需可用书目与来源。

[查看各出口的行为与边界](docs/guide/notes-and-export.md)

## 通过 MCP 操作书库

在 Mac 或 Windows 的「设置 → 数据 → 自动化 → Agent 接入」启用本机接入，按提示配置 Codex 等 MCP 客户端。可以查作品和文件版本、读写笔记或卷册资料、预览网盘入库、查询任务进度，也可以打开漫笺中的原生操作窗口。适配器使用当前资料库及已连接的来源账号。

[查看 MCP 安装与使用](docs/manjian-agent.md)

## 阅读、下载和资料管理

- **欲读清单由你决定。** 开始阅读或读完，不会擅自从清单移除作品。
- **打开设置，留在原来的位置。** macOS 独立设置窗口不切走当前页面，保留编辑流程。
- **选择主页的浏览方式。** 在设置中切换封面书架、续读优先或紧凑列表，下次打开仍使用所选布局。
- **卷名不用反复写作品名。** 导入时识别常见卷号与版别，整理重复标题；之后还能批量修正显示卷名。
- **移除下载，记录仍在。** 本机漫画副本、可清理缓存、持久摘录与书库记录分开管理。
- **重启后，下载安排还在。** 队列保留顺序，点击“继续队列”才重新传输。
- **统计实际读的时间。** 首帧可见后计时；后台、遮挡、加载、批注编辑和长时间无操作时暂停，不从旧页码推算历史时间。
- **笔记删除后还有回收站。** 重启后仍可恢复；清理与永久删除由用户明确执行。
- **资料失联，留下线索。** 保留书目、出处与已保存摘录；重新关联文件时核对版本，避免把同名误当同一本。

完整的实现状态与限制见[功能地图](docs/guide/features.md)。

## 从一本本地漫画开始

1. 在 [漫笺 1.0.7+66](https://github.com/threeyang3/ComicNotes/releases/tag/v1.0.7) 发行页选择对应设备的安装包。首次安装和覆盖更新请看[安装指南](docs/guide/getting-started.md)。
2. 打开「导入漫画」，选择「导入本地文件…」或「导入本地文件夹…」。本地阅读不需要网盘账号。
3. 打开一卷，收藏一格画面，再从侧栏或手机底部导航打开「笔记」，查看、补充感想或导出。

| 格式 | 当前支持范围 |
| --- | --- |
| CBZ | ZIP 容器中的漫画图片 |
| PDF | 原生页面渲染；不处理 DRM |
| EPUB | 图片漫画，以及可重排的 EPUB 2／3 文字书；新增文字阅读能力见[使用范围](docs/guide/epub-reading.md) |
| MOBI | 未加密的经典 MOBI 6 图片漫画；不支持 KF8-only／AZW3、HUFF/CDIC 与 DRM |

Mac 可单卷或[按计划批量整理](docs/guide/editorial-workflow.md#整理计划与续跑)并导出带配套侧车的 CBZ、PDF、EPUB。书库「＋」另有 [CBR 转 CBZ 与 Kindle 书目编辑](docs/guide/metadata-and-chapters.md#独立的本地文件工具)。

Mac 最低支持 macOS 12，Windows 需要 Windows 10 / 11 x64，Android 需要 8.0 以上 ARM64 设备。iPhone 与 iPad 需要 iOS / iPadOS 15 或更新版本，可按文件提供器授权选择复制或直读原件。[签名安装与平台差异](docs/guide/ipad-private-testing.md)

文字 EPUB 可调整字体、行距、页边距、分页或滚动方式，支持目录与文字书签。使用坚果云或 iCloud Drive 完整同步时，可接续精确文字位置、书签和文字笔记。[文字 EPUB 指南](docs/guide/epub-reading.md)

轻小说模块提供系列书架、卷册译本与文字笔记。日文 EPUB 可在「文字与排版」中按需开启阅读辅助，直接选字翻译、查询词句、加入生词本并返回原文；它复用漫画的翻译服务、提示词、密钥与词句资料。[轻小说模块](docs/guide/light-novel-module.md) · [日语阅读辅助](docs/guide/japanese-translation.md#epub-轻小说日语阅读辅助)

## 数据、同步与更新

**升级前先备份资料，并更新所有参与同步的设备。** 书库和应用分开存放，正常覆盖升级会沿用同一应用身份和资料路径。更换签名或应用身份可能影响资料目录与系统凭据访问。旧客户端无法合并含永久删除记录的 V5 账号笔记清单，请保留升级前的备份。

各平台均可用坚果云同步书库、进度、图文笔记和截图。Mac、iPhone 与 iPad 也可选择 iCloud Drive。漫笺账号注册需邀请码，可单独同步进度，也可合并书库与个人资料。原漫画与摘录图片不会随账号上传，各设备需分别导入原件、连接来源或下载。[同步方式对比](docs/guide/data-and-sync.md#如何选择同步方式)

完整资料库备份用于同一设备、相同资料路径恢复。独立笔记备份可带走笔记、图片、出处与回收站，恢复到另一份资料库。两者都不包含系统登录凭据。[数据、同步与备份](docs/guide/data-and-sync.md)

## 说明与反馈

| 想了解什么 | 从这里开始 |
| --- | --- |
| 各平台安装、首次使用、覆盖更新 | [开始使用](docs/guide/getting-started.md) |
| 书库整理、阅读模式、批量操作 | [书库与阅读](docs/guide/library-and-reading.md) |
| EPUB 字体重排、目录、文字位置与书签 | [EPUB 文字阅读](docs/guide/epub-reading.md) |
| 漫画与轻小说的日语翻译、词句学习及生词本 | [日语阅读辅助](docs/guide/japanese-translation.md) |
| 可选的完整封面详情、横向卷册与馆藏筛选 | [媒体库与沉浸详情](docs/guide/media-library-and-cinematic-detail.md) |
| 日文框选／整页识别、原译对照与人工修订 | [日文漫画对照阅读](docs/guide/japanese-translation.md) |
| 聚合目录、章节编辑与卷册元数据 | [聚合目录与卷册元数据](docs/guide/metadata-and-chapters.md) |
| 画面摘录、连续回顾、随记与 Eagle | [笔记与导出](docs/guide/notes-and-export.md) |
| 从 Codex 查询或整理本机书库 | [MCP 与 Agent 接入](docs/manjian-agent.md) |
| 云端漫画库、自动画质、OPDS 目录 | [在线书库](docs/guide/online-catalogs.md) |
| 网盘、离线、同步范围、恢复 | [数据与同步](docs/guide/data-and-sync.md) |
| 平台差异与常见问题 | [FAQ](docs/guide/faq.md) |
| 开发、架构与贡献 | [开发说明](docs/development.md) · [依赖架构](docs/architecture/dependencies.md) · [贡献指南](CONTRIBUTING.md) |
| 替换真实截图、维护网站 | [配图清单](docs/screenshots.md) · [网站维护](website/README.md) |

遇到问题欢迎直接[提交 Issue](https://github.com/threeyang3/ComicNotes/issues)，请附带应用版本、操作系统与芯片型号以及复现步骤（截图与日志请遮挡账号、凭据与个人路径）。安全问题请参考 [SECURITY.md](SECURITY.md)。

工程与仓库名保留 **ComicNotes**，产品名为 **漫笺 · Manjian**。本版通过 GitHub 自分发。各平台实际安装、覆盖升级、跨构建凭据和网盘授权的验证范围见[发行与验收](docs/release/README.md)。历史验收记录只对应当时的设备和构建。

项目级分发许可尚未确定。[代码来源与历史版本](docs/architecture/code-provenance.md)、[第三方许可与素材](docs/third-party-notices.md)和第三方服务的使用范围仍需核查。
