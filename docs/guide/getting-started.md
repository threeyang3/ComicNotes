# 快速上手与安装更新

[说明目录](../README.md) · [书库与阅读](library-and-reading.md) · [笔记与导出](notes-and-export.md) · [数据、网盘与同步](data-and-sync.md)

漫笺将漫画书库、阅读和画面笔记放在同一个地方。第一次使用，可以先导入一本本地漫画，读几页、收藏一个画面，再去笔记工作区找到它。这个过程不需要连接网盘、Bangumi 或其他账号。

已经安装漫笺时，在「设置 → 通用 → 关于」查看版本和构建号。在「设置 → 帮助」打开「应用内使用说明」，可离线搜索操作步骤，也可以打开「说明网站」查看图文指南。

## 获取正式版

2026-12-29 仅更新 Mac。请按设备选择安装包，并在对应版本的发行页核对文件名和 SHA-256 校验值。

- **Mac**　[1.0.6+65](https://github.com/threeyang3/ComicNotes/releases/tag/v1.0.6) · [校验值](https://github.com/threeyang3/ComicNotes/releases/download/v1.0.6/SHA256SUMS.txt) · [发行清单](https://github.com/threeyang3/ComicNotes/releases/download/v1.0.6/release-manifest.json)
- **Windows、Android、iPhone 和 iPad**　[1.0.5+64](https://github.com/threeyang3/ComicNotes/releases/tag/v1.0.5) · [校验值](https://github.com/threeyang3/ComicNotes/releases/download/v1.0.5/SHA256SUMS.txt) · [发行清单](https://github.com/threeyang3/ComicNotes/releases/download/v1.0.5/release-manifest.json)

| 设备 | 系统要求 | 安装包 |
| --- | --- | --- |
| Mac | macOS 12 及以上，Apple Silicon 或 Intel | [通用 DMG](https://github.com/threeyang3/ComicNotes/releases/download/v1.0.6/Manjian-1.0.6%2B65-macOS-universal.dmg) · [覆盖更新用未签名 PKG](https://github.com/threeyang3/ComicNotes/releases/download/v1.0.6/Manjian-1.0.6%2B65-macOS-universal.pkg) · [首次打开](#在-mac-安装并首次打开) |
| Windows 电脑 | Windows 10 / 11 x64 | [`Manjian-1.0.5+64-windows-x64-setup.exe`](https://github.com/threeyang3/ComicNotes/releases/download/v1.0.5/Manjian-1.0.5%2B64-windows-x64-setup.exe) · [安装指南](windows-desktop-preview.md) |
| Android 手机与平板 | Android 8.0 及以上，ARM64 | [`Manjian-1.0.5+64-android-arm64.apk`](https://github.com/threeyang3/ComicNotes/releases/download/v1.0.5/Manjian-1.0.5%2B64-android-arm64.apk) · [安装指南](android-tablet-testing.md) |
| iPhone | iOS 15 及以上，arm64 | [下载未签名 IPA](https://github.com/threeyang3/ComicNotes/releases/download/v1.0.5/Manjian-1.0.5%2B64-iOS-iPadOS-arm64-unsigned.ipa)（与 iPad 共用） · [签名安装](#在-iphone-与-ipad-安装) |
| iPad | iPadOS 15 及以上，arm64 | [下载未签名 IPA](https://github.com/threeyang3/ComicNotes/releases/download/v1.0.5/Manjian-1.0.5%2B64-iOS-iPadOS-arm64-unsigned.ipa)（与 iPhone 共用） · [签名安装](#在-iphone-与-ipad-安装) |

**升级 Mac 前请先建立完整资料库备份。** 1.0.6 会升级本机数据库。如果其他设备仍在使用 1.0.5，建议暂时只同步账号阅读进度。Mac 一旦把 OPDS 数据合入账号书库，1.0.5 会停止合并该书库。更早的版本也可能无法合并含永久删除记录的 V5 账号笔记清单。[同步兼容性](data-and-sync.md#opds-在线书库同步) · [覆盖更新步骤](#覆盖安装新版会不会覆盖我的数据) · [平台功能对照](features.md#平台功能对照)

## 在 Mac 安装并首次打开

1. 打开 DMG，把漫笺拖入「应用程序」。Mac 安装包使用 Ad Hoc 签名，未经 Apple 公证。
2. 从「应用程序」启动漫笺。不要长期在 DMG 内直接运行应用。
3. 如果提示无法验证开发者，先确认文件来自维护者，再按 Apple 的说明进入「系统设置 → 隐私与安全性」，找到刚才被阻止的应用并选择「仍要打开」。系统名称随 macOS 版本略有不同。[Apple：在 Mac 上安全地打开 App](https://support.apple.com/zh-cn/102445)
4. 若提示应用已损坏、无法运行，或没有出现相应允许入口，把完整提示和系统版本反馈给维护者，重新取得匹配的安装包。

首次打开后的空书库是正常状态。若你是覆盖更新后突然看到空书库，请先查看下文的[更新后找不到原书库](#更新后找不到原书库)，不要急着重新导入全部文件。

## 在 Windows 与 Android 安装和升级

- **Windows** 安装程序未做 Authenticode 签名。先[核对校验值](../release/WINDOWS.md)，再退出漫笺并运行安装程序。升级时选原安装目录，书库、进度和笔记与应用程序分开存放。
- **Android** 用户下载 `*-android-arm64.apk`，首次侧载时按系统提示允许当前来源安装。本版沿用构建 62 的开发签名。若从 1.0.0 或 1.0.2 升级，请先[备份并核对原机签名](android-tablet-testing.md#安装并导入第一本漫画)，无法确认时保留原应用和资料。

## 在 iPhone 与 iPad 安装

从 [1.0.5 发行页](https://github.com/threeyang3/ComicNotes/releases/tag/v1.0.5) 下载 `Manjian-1.0.5+64-iOS-iPadOS-arm64-unsigned.ipa`，核对 `SHA256SUMS.txt`。通用 IPA 需要个人 Apple 开发签名和匹配设备的描述文件，签名后再安装。按设备提示开启开发者模式并信任开发者证书。[签名安装步骤](../release/IPADOS.md#安装)

两种设备都可以从「文件」选漫画。文件提供器允许授权时，可选择「直接读取原文件」保留原位置。要稳定离线阅读，先下载原件或选「复制到漫笺」。iPad 还可通过局域网从电脑接收漫画。[iPhone 与 iPad 操作指南](ipad-private-testing.md)

![平板横屏阅读界面显示《葬送的芙莉莲》的页码与悬浮工具栏](../media/ipad-reader-real.jpg)

*iPadOS 模拟器中的阅读器。*

### iPadOS 私有测试

历史 iPad Beta 5（`0.1.0+22`）是仅供 iPad 的未签名 IPA。新安装请使用[通用 IPA](#在-iphone-与-ipad-安装)，原有测试设备请先备份并核对签名和应用身份。

## 用一本漫画走完完整流程

### 1. 导入你自己的漫画

在桌面窗口或移动端页面顶部打开「导入漫画 → 导入本地文件…」，选一本 CBZ。也可以选择多个文件，或用「导入本地文件夹…」扫描文件夹。Android 会保存应用内副本。Windows 可直接读取原路径，Mac、iPhone 和 iPad 在文件授权允许时也能保留原位置。

批量导入前可以核对系列名、卷册名与卷号。漫笺会尝试从文件名识别这些信息；遇到特殊命名时，先在预览中调整。已导入的条目、失败的文件与未处理的项目会分开提示，便于补导。

还可以导入 PDF、图片 EPUB、无 DRM 的可重排文字 EPUB 2 / 3 和经典图片 MOBI。文字书使用独立阅读器，见[文字阅读指南](epub-reading.md)与[格式说明](library-and-reading.md)。

想先读网站上的作品，可从导入菜单选择「漫画网站…」，打开拷贝漫画或包子漫画，搜索作品并选章。阅读时会按需加载图片，翻过末页可以接读下一章。

在 Mac 主页右上角点「云端漫画库」，登录漫笺账号后按系列选卷阅读，或点「加入我的书库」。其他设备可从「＋ → 在线书库（OPDS）… → 连接」进入。自己的 OPDS 目录也可从这里添加。支持按页取图的卷册可以在「阅读 → 在线画质（仅本卷）」切换画质。[在线书库指南](online-catalogs.md#内置书库的在线画质)

### 2. 调整一次阅读习惯

打开系列，再打开卷册。根据漫画选择单页或双页、从左到右或从右到左、横向翻页或连续滚动。在「阅读」调整翻页和跨页设置，到「画面」调整适配、缩放和亮度。

单独调整过阅读设置的系列会沿用自己的设置。在电脑上，默认按 `F` 隐藏或显示阅读控件，按 `G` 打开「导航」。触屏上轻点画面中央可唤出工具栏。拖动底部进度条时先看预览，松开后跳转。

macOS 26 或更新版本可在「设置 → 通用 → 外观与启动」开启 **液态玻璃背景**。主页、资料库、作品详情和设置窗口共用阅读页留白区的窗后玻璃材质，底色略浓一点，方便看清文字。它和「液态玻璃」控件材质可分别设置。系统限制透明效果时，漫笺会使用实色背景。

### 3. 收藏一个画面

从「添加笔记」菜单选择「收藏画面」，框选想保存的区域。它会直接保存图片与出处，不要求先写标题、感想或标签。

想当场记录想法时，选择「画面笔记」。想指出一个具体细节时，选择「点批注」并在页面上点一下。也可以使用「整页笔记」或「页面书签」。写笔记期间继续翻页，草稿仍属于创建时的原页与位置。

### 4. 在笔记工作区找回来

从侧栏或手机底部导航打开「笔记」，查看刚才的摘录，补充标题、正文和标签。点击「回到漫画」可查看原页与选区。这种查阅默认保留原来的正常阅读进度，需要接着读时再选择「继续阅读」。

有了几则笔记后，可以试试按作品筛选、保存常用视图，或导出 Markdown 与图片。详见[笔记与导出](notes-and-export.md)。

## 再连接网盘和同步

根据需要选择服务。本地阅读和笔记无需登录。换设备前，先备份重要资料，并确认两端版本都支持想同步的内容。

- **漫画文件放在网盘**时，在「设置 → 账号 → 管理网盘账号…」添加来源，导入后按需读取或整册下载。每台设备都需要单独授权。
- **跨设备续读**可以用[漫笺账号](data-and-sync.md#漫笺账号)，注册需邀请码。登录后可单独开启进度同步，也可进入「同步书库与个人资料…」手动合并、启用自动同步。账号不上传漫画原件和笔记截图。
- **连同笔记截图一起同步**可选坚果云。Mac、iPhone 和 iPad 还可选 iCloud Drive。两种文件夹同步在同一设备上择一启用。
- **恢复某个时点的书库**请创建完整资料库备份，并保留原设备与原资料路径。单独带走笔记可用独立笔记备份。

全平台可连接坚果云、WebDAV 或 OneDrive。Apple 设备还可在应用内登录夸克。正式版不提供百度和 115 的私测网页快捷授权，Mac 可使用本机单独配置的百度应用授权。[查看各网盘连接条件](data-and-sync.md#连接自己的网盘)

## 覆盖安装新版，会不会覆盖我的数据？

**应用程序与个人资料分开存放。** 沿用相同应用身份和资料路径时，新版会读取原书库。书库数据库、受管漫画、默认目录中的下载副本和笔记图片位于应用资料目录。外部原件和自选下载目录请另行备份。

为保留原资料，建议按以下顺序更新。

1. 在「设置 → 数据 → 备份与恢复」创建一份资料库备份。重要笔记也可以单独导出或备份。
2. 完成或取消正在传输的任务，保存当前笔记，完全退出所有漫笺实例。
3. 按本次分发说明替换原应用，保持同一发行渠道与应用身份。若从「网盘试用」「夸克实验」等隔离版本转到日常版，先按维护者提供的迁移步骤操作。
4. 打开新版，检查原系列、最近阅读位置和笔记。网盘需要重新授权时，优先更新原连接，保留它对应的书库来源。

更新通常不需要卸载资料、清理容器或重新导入漫画。数据库升级后，旧版程序未必能继续打开；确需降级时，应与升级前的备份配套恢复。

### 在漫笺内检查更新

**从 1.0.5 升级的 Mac 需要手动更新一次。** 先按上面的步骤备份并退出漫笺，再打开[新版 DMG](#获取正式版)，将「漫笺.app」拖到原安装位置并确认替换。若原应用就在 `/Applications/漫笺.app`，也可以打开未签名 PKG，按系统安装器提示确认覆盖。两种方式任选一种。

**Mac 1.0.6 起**，在「设置 → 通用 → 关于 → 软件更新」点「检查更新…」。发现新版后点「下载更新」，可以查看进度或取消下载。漫笺会按 GitHub 发布页提供的 SHA-256 校验值核对安装包。校验值和安装包来自同一发布渠道，校验无法替代独立的代码签名。

校验完成后，请先保存笔记、结束传输并备份。

应用位于 `/Applications/漫笺.app` 且新版提供 PKG 时，点「退出并安装」，按系统安装器提示确认。当前 PKG 未签名、未经公证。若系统阻止安装、原应用位于其他目录或新版仅提供 DMG，请改用 DMG 手动替换。

Windows 和 Android 目前仍按[手动升级步骤](#在-windows-与-android-安装和升级)安装 1.0.5。iPhone、iPad 仍需自行[签名安装](#在-iphone-与-ipad-安装)。

### 更新后找不到原书库

先退出应用，确认是否误开了另一份隔离测试版，或安装包的应用身份发生了变化。Windows 默认资料路径为 `%LOCALAPPDATA%\Manjian\Library`。Mac 主线默认资料路径如下。

```text
~/Library/Containers/com.example.comicnotes/Data/Library/Application Support/com.example.comicnotes
```

隔离测试包可以使用其他容器。手机和平板请保留原应用，避免卸载或清除应用数据。把旧版与新版名称、版本和现象反馈给维护者，保留现有资料目录和备份，便于核对。

Apple 设备签名身份变化后，系统可能重新询问钥匙串访问权限，网盘也可能需要重新授权。登录状态和阅读记录分开保存。数据库升级前的恢复点只保护数据库，漫画和笔记附件仍需单独备份。[发行验收记录](../release/README.md)

## 提交一次有用的反馈

在「设置 → 通用 → 关于」的「当前版本」旁点「复制信息」，即可复制应用版本与系统信息（例如 `漫笺 1.0.6 (65)`）。反馈时附上该信息、文件格式和来源、预期结果、实际现象及最短复现步骤。截图请遮挡账号、个人路径和登录凭据。若遇到启动恢复异常，可先在启动界面点击「重新尝试」或「取消待执行恢复并保留原资料」。

---

### 文档依据

本文对应 Mac `1.0.6+65` 和其他平台 `1.0.5+64`，旧版请参考对应版本的发行说明。

- [应用初始化与资料路径](../../apps/comicnotes/lib/app/app_dependencies.dart)、[应用身份](../../apps/comicnotes/macos/Runner/Configs/AppInfo.xcconfig)
- [资料库备份实现](../../apps/comicnotes/lib/features/backup/library_backup.dart)、[平台格式边界](../../apps/comicnotes/lib/features/documents/document_capabilities.dart)
- [macOS 通用构建记录](../validation/macos-universal-build.md)、[网盘与 iPad 试用记录](../validation/cloud-auth-ipad.md)
- [发行保护 PR #49](https://github.com/threeyang3/ComicNotes/pull/49)及[发行准备与验收说明](../release/README.md)
