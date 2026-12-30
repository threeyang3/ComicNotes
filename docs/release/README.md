# 漫笺发行与验收

[漫笺 1.0.7+66](https://github.com/threeyang3/ComicNotes/releases/tag/v1.0.7) 于 2026-12-30 发布，五个平台共用一个发行页。项目通过 GitHub Releases 自行分发，安装包未经应用商店审核。安装前请核对 [SHA256SUMS.txt](https://github.com/threeyang3/ComicNotes/releases/download/v1.0.7/SHA256SUMS.txt) 中的文件名与校验值，并可在[发行清单](https://github.com/threeyang3/ComicNotes/releases/download/v1.0.7/release-manifest.json)查看构建信息。[下载安装与升级](../guide/getting-started.md) · [平台功能对照](../guide/features.md#平台功能对照)

**先备份再升级。** 若还需与 1.0.5 同步，请暂缓将 OPDS 数据合入账号书库。1.0.5 无法合并含 OPDS 的账号书库。[兼容性与过渡办法](../guide/data-and-sync.md#opds-在线书库同步)

## 各平台安装与签名

| 平台 | 当前安装包 | 更新前请确认 |
| --- | --- | --- |
| Mac | 1.0.7 通用 DMG、未签名 PKG，应用采用 Ad Hoc 签名，未经 Apple 公证 | 首次运行可能需要系统手动允许。保留原应用身份和资料路径，升级后可能需要重新授权。[首次打开](../guide/getting-started.md#在-mac-安装并首次打开) |
| Windows | Windows 10 / 11 x64 安装程序，未做 Authenticode 签名 | 先核对校验值，退出应用，再选原目录安装。在线漫画和文字 EPUB 需要 WebView2。[安装与验收](WINDOWS.md) |
| iPhone 与 iPad | iOS / iPadOS 15 及以上的 arm64 通用未签名 IPA | 用个人 Apple 开发签名和匹配设备的描述文件签名后安装。[构建与签名](IPADOS.md) |
| Android | Android 8.0 及以上 ARM64 APK，`versionCode=2066`，沿用构建 64 的开发签名 | 1.0.0 和 1.0.2 发行页的 APK 未通过 `apksigner` 验证。先备份并核对原机签名，遇到冲突时保留原应用和资料。[升级说明](../guide/android-tablet-testing.md#安装并导入第一本漫画) |

正式版关闭了私测包中通过 OpenList 提供的百度和 115 网页快捷授权。登录漫笺账号后仍可使用[内置云端漫画库](../guide/online-catalogs.md#使用漫笺云端漫画库)，无需授权个人百度网盘。切换安装包前，请保留原件和可用的离线副本。升级所有参与同步的设备后再合并书库。旧客户端无法合并含永久删除记录的 V5 账号笔记清单。[网盘、备份与同步](../guide/data-and-sync.md)

## 验收范围与历史记录

发布文件的校验值、签名和构建结果只说明对应产物的状态。实机安装、覆盖升级与资料恢复需要针对相应版本分别验证。[当前开发状态](../project-status.md)列出已有证据。以下保留早期 macOS 候选版的操作和验收记录，请按实际安装版本核对验收范围。

- [安装、更新与数据保护](INSTALL.zh-CN.md)说明 Mac 1.0.7 的安装流程。[维护者构建步骤](BUILD.md)保留早期 macOS Beta 的操作方法，当前正式包的构建入口见[开发说明](../development.md)。
- [数据存储与升级合同](DATA-SAFETY.md)列出持久数据、缓存、凭据与恢复边界。Mac 沿用 `com.example.comicnotes`、现有沙盒和钥匙串服务。更换应用身份、签名或沙盒模式时需单独评估迁移。
- [历史验证记录](VALIDATION.md)保留当时的安装结果，包括升级后旧 Agent 凭据无法读取的情况。升级时请在隔离环境核对钥匙串、外部文件授权、网盘重授和续期，避免碰触日常书库。
- [发行验收表](ACCEPTANCE.md)保留待核查项，包括带正常下载隔离属性的首次启动、真实安装包覆盖升级、跨构建凭据、Intel 和最低系统上的实机运行。其他平台也需按各自的安装方式核对升级前后的书库、进度和附件。
- 项目级分发许可尚未确定。[历史代码来源](../architecture/code-provenance.md)、[依赖与资源许可](../third-party-notices.md)、[截图与配图](../screenshots.md)和第三方服务授权的适用范围仍需逐项核查。请按实际证据更新记录。
