# 漫笺 Windows 桌面版

[平台功能对照](features.md#平台功能对照) · [安装与更新](getting-started.md) · [数据与同步](data-and-sync.md)

Windows 10 / 11 x64 用户可下载 [1.0.2 正式版](https://github.com/threeyang3/ComicNotes/releases/tag/v1.0.2)。下文按 `1.0.4+62` 同源本地构建介绍功能，该构建尚未公开发布。使用 1.0.2 时请以对应发行说明为准。

Windows 版沿用桌面书库、侧栏、作品详情和阅读工具栏。文件选择、窗口按钮和全屏由 Windows 处理。界面使用 Windows 自带的 Segoe UI 和微软雅黑 UI。

## 安装并开始阅读

1. 下载 `Manjian-1.0.2+60-windows-x64-setup.exe`，核对 `SHA256SUMS.txt` 后安装，从开始菜单打开「漫笺」。若使用历史[预览 4](https://github.com/threeyang3/ComicNotes/releases/tag/v0.1.0-windows-preview.4) 的便携 ZIP，请先解压完整目录再双击 `manjian.exe`。[安装、更新和卸载](../release/WINDOWS.md)
2. 点击窗口顶部「导入漫画」，选择「导入本地文件…」或「导入本地文件夹…」。支持 CBZ、PDF、图片或可重排文字 EPUB，以及无 DRM 的经典图片 MOBI。选「复制到漫笺」会保存离线副本，选「直接读取原文件」需保持原路径可访问。
3. 打开一卷，用方向键或 Page Up / Page Down 翻页。在「添加笔记」中保存书签、画面或点批注，之后可从侧栏「笔记」回到原页。右键漫画页可导出原页 PNG 或添加笔记。
4. 使用 Ctrl+O 导入、Ctrl+F 搜索、Ctrl+, 打开设置。「设置 → 通用」可以切换深浅色、皮肤、侧栏和书库布局。

本机资料库和默认缓存位于 `%LOCALAPPDATA%\Manjian\Library`。登录信息由当前 Windows 用户的 DPAPI 加密，不随备份复制。升级前在「设置 → 数据」备份资料，关闭漫笺，再运行新版安装器并选择原目录。完整恢复需保留原设备和资料路径。

从「笔记」可增量导出到 Obsidian、追加到作品随记、导入 Eagle，或生成 Markdown 与原图、独立 HTML 图文快照。需要转移笔记时可单独备份和恢复。[笔记与导出](notes-and-export.md)

如果要让资源管理器直接打开漫画，在文件的「打开方式」中选择 `manjian.exe`。Windows 会启动漫笺，或将文件送给已打开的窗口。在「设置 → 通用 → 漫画文件的默认打开方式」启用笔记回源链接后，可从 Markdown、HTML 或 Eagle 回到相应原页。

## 在线漫画与跨设备续读

在 `1.0.4+62` 的「导入漫画 → 漫画网站…」里，选包子漫画或拷贝漫画（国内、海外），搜索作品后点章节。阅读器会预读相邻页，翻过末页可接读下一章。网站阅读和文字 EPUB 都需要 WebView2。自有 OPDS 目录请使用[在线书库](online-catalogs.md)。

跨设备同步笔记和截图可用坚果云。每台设备需自行授权网盘来源，原漫画需另行连接或下载。`1.0.4+62` 测试构建还支持漫笺账号，注册需邀请码。可单独同步进度，或在「同步书库与个人资料…」手动合并、开启自动同步。

## 近期更新

- 作品详情使用单行窗口顶栏。左侧是返回和页面操作，中间可拖动窗口，右侧保留最小化、最大化和关闭。
- 只有一份本机漫画文件、没有作品资料和明确卷号时，作品详情使用精简布局。封面和阅读入口集中展示，点「文件详情」可查看原文件名与路径。
- 主工作区顶栏左侧是侧栏开关、导入和搜索，右侧保留最小化、最大化和关闭。媒体库和题材标签从侧栏进入，阅读统计和网盘来源在侧栏底部的设置上方。
- 漫画页的搜索框与阅读状态筛选并排，状态筛选与上方操作组右对齐。笔记工作区的标题、搜索、已保存视图和笔记操作在侧栏右边，窗口较窄时会分行显示。
- 主页集中展示续读和近期活动。媒体库可按题材、作者等条件筛选。沉浸详情提供阅读、卷册与资源、资料、笔记四页，并按窗口宽度调整布局。[媒体库与作品详情](media-library-and-cinematic-detail.md)
- 漫画阅读器的「画面」工具可调整背景、旋转和线条增强。从支持的远程来源导入时，漫笺会尝试恢复同目录或登记的外挂资料。[外挂资料](portable-companions.md)
- 在作品详情将作品移入隐私空间，在主页用 `Ctrl+Shift+P` 解锁。Windows 锁屏或断开当前会话时，漫笺会锁定隐私空间。[隐私空间](library-and-reading.md#隐藏作品并锁定隐私空间)

## PDF、EPUB 与日语辅助

- PDF 由 Windows 自带的 PDF 引擎逐页绘制，可从支持分段读取的来源打开。目录可从书库中已保存的章节和外挂资料恢复。
- 文字 EPUB 使用 Microsoft Edge WebView2 重排。可调整字号、行距与主题，并在再次打开时回到文字位置。如果系统缺少 WebView2，安装微软的 Evergreen Runtime 后重新打开漫笺。[微软 WebView2 下载](https://developer.microsoft.com/microsoft-edge/webview2/#download)
- 漫画 OCR 在设备上执行，支持 Windows 已安装的日语、简体中文和繁体中文 OCR 语言组件。识别语言缺失时，从 Windows「设置 → 时间和语言 → 语言和区域」管理相应语言功能。翻译使用用户配置的 DeepL 或在线 AI 服务，由用户发起；人工修订和词句收藏仍在资料库内。[日语阅读辅助](japanese-translation.md)

## 与 Mac 的差异

| 场景 | Windows 桌面版 |
| --- | --- |
| 窗口与设置 | 使用紧凑工具栏、圆角菜单和实色面板。Windows 11 的原生标题栏跟随漫笺皮肤，系统高对比度启用后使用系统配色。窗口按钮与系统文件对话框由 Windows 管理。 |
| 同步与授权 | 支持漫笺账号和坚果云同步。可连接 WebDAV，OneDrive 可在默认浏览器中打开设备授权页。iCloud Drive 直接同步仅在 Apple 设备提供。 |
| 编辑原书目录 | 可在书库中编辑章节、导出外挂资料。将目录写入新的 PDF、CBZ 或 EPUB 副本需使用 Mac。 |
| Kindle | 可转换并发送漫画。使用 QQ 邮箱的 SMTP 授权码和 Amazon 提供的 Kindle 收件地址。[Kindle 设置](kindle-delivery.md) |
| 本机 Agent | 可在「设置 → 数据 → 自动化」开启，查询书库、处理导入与导出。Codex MCP 适配器另需 Node.js 20.3 及以上。[Agent 接入](../manjian-agent.md) |

源码构建和隔离验收命令见[开发说明](../development.md#windows-桌面构建)。
