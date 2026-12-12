# 第三方代码与资源出处

更新于 2026-12-12。本文记录随应用及仓库工具使用的代码、素材和许可文本位置。项目自身的分发许可尚未确定。参考实现的核查范围与遗留事项见[代码来源核查](architecture/code-provenance.md)。

## 在应用中查看

打开「设置 → 通用 → 关于 → 第三方许可」，可以按组件或来源名称搜索，打开并复制完整文本。macOS 原生设置与应用内设置使用同一入口；关闭许可页后，原生设置窗口恢复显示。

[许可页实现](../apps/comicnotes/lib/app/third_party_licenses.dart)只在打开页面时读取 Flutter 的 `LicenseRegistry` 和下表中的随包文本。启动应用、生成设置快照、浏览书库和输入搜索词都不会重新收集许可，不访问网络。随包文本直接读取现有文件，保留原文；读取失败显示重试入口，不把不完整列表当作成功。

## 已保存的代码与素材记录

| 内容 | 来源与版本 | 现有文本、打包方式 |
| --- | --- | --- |
| EPUB.js 浏览器分发 | [EPUB.js 0.3.93](https://github.com/futurepress/epub.js/tree/v0.3.93)，[官方 npm 压缩包](https://registry.npmjs.org/epubjs/-/epubjs-0.3.93.tgz) | 未改动的脚本和 [EPUBJS-LICENSE.txt](../packages/comicnotes_editorial_native/assets/epub/EPUBJS-LICENSE.txt) 均由原生编辑包的 [Flutter assets](../packages/comicnotes_editorial_native/pubspec.yaml) 声明。来源、归档完整性值与文件摘要见 [资源 README](../packages/comicnotes_editorial_native/assets/epub/README.md)。 |
| EPUB.js 分发中内含的组件 | 现有清单记录 `@xmldom/xmldom 0.7.5`、`core-js 3.18.3`、`d 1.0.0`、`es5-ext 0.10.24`、`event-emitter 0.3.5`、`localforage 1.10.0`、`lodash 4.17.21`、`marks-pane 1.0.9`、`path-webpack 0.0.3`、`lie 3.1.1`、`immediate 3.0.6` | [THIRD-PARTY-NOTICES.txt](../packages/comicnotes_editorial_native/assets/epub/THIRD-PARTY-NOTICES.txt) 保存逐项来源 URL、已有署名与许可文本，并作为 Flutter asset 打包。清单来源是上游锁文件和源码映射；`lie`、`immediate` 属于内含的 localforage 分发。JSZip 未随该浏览器分发打包。 |
| MangaTag 的 Apple Vision 集成设计参考 | [固定提交 db85c442](https://github.com/threeyang3/MangaTag/tree/db85c44289dcdde2153a96256fd5950fd7bb951f)，[参考 Swift 文件](https://github.com/threeyang3/MangaTag/blob/db85c44289dcdde2153a96256fd5950fd7bb951f/comicapi/book/vision_ocr.swift) | [MangaTag-NOTICE.txt](../packages/comicnotes_editorial_native/darwin/Resources/MangaTag-NOTICE.txt)、[MangaTag-LICENSE.txt](../packages/comicnotes_editorial_native/darwin/Resources/MangaTag-LICENSE.txt) 和包级 [NOTICE](../packages/comicnotes_editorial_native/NOTICE) 已保存。前两份由 [CocoaPods resource bundle](../packages/comicnotes_editorial_native/darwin/comicnotes_editorial_native.podspec) 及 Flutter assets 引用；许可页读取同一源文件。应用没有打包 MangaTag 的 Python／Qt 运行时。 |
| 用户书源脚本运行环境 | [flutter_qjs_next 1.5.2](https://pub.dev/packages/flutter_qjs_next/versions/1.5.2)，内含 [QuickJS](https://bellard.org/quickjs/) 2026-06-04 | 插件 MIT 许可由 Flutter 依赖通知收集。另将锁定包 `cxx/quickjs` 文件头的版权行与许可原文保存在 [QuickJS-NOTICE.txt](../apps/comicnotes/assets/licenses/QuickJS-NOTICE.txt)，供许可页展示。 |
| 系列名称检索 | OpenCC 和 Unihan 字符数据 | [汉字映射来源、转换与许可](../apps/comicnotes/assets/series_artwork/NOTICE.txt)和映射表随包提供。 |
| 阅读器超分辨率 | Waifu2x 模型及转换项目 | [来源和许可](../apps/comicnotes/assets/reader/WAIFU2X-NOTICE.txt)随包提供，模型由 macOS 阅读器按需下载。 |
| 网盘服务图标 | 百度网盘、坚果云、OneDrive、夸克、115 的服务方 App Store 页面 | [图标来源 README](../apps/comicnotes/assets/cloud_providers/README.md) 保存具体来源链接，与五份 PNG 一并声明为应用资源。许可页显示原始出处记录。 |
| 系列外部链接图标 | Bangumi、COMICORES、Kmoe 的 favicon | [系列链接图标 README](../apps/comicnotes/assets/series_links/README.md) 保存主页、图标 URL 和转换说明，与三份 PNG 一并声明为应用资源。许可页显示原始出处记录。 |
| 漫笺应用图标 | [品牌资源 README](../assets/brand/README.md) 记录用户选定的原始 PNG、母版和尺寸转换过程 | 原图、生成尺寸及平台图标保存在品牌资源与 Asset Catalog 中。现有记录描述制作过程，没有为该素材增加新的第三方许可或权利人授权声明。 |

Apple 系统框架和系统 zlib 的链接声明见上述 podspec；它们没有作为另一个 OCR 模型或浏览器引擎复制进此原生包。运行时按用户操作检索的作品背景与书库原文件也不是本仓库统一授予许可的素材。背景的来源记录由 [SeriesBackgroundSelection](../apps/comicnotes/lib/features/library/series_background_selection.dart) 保存，检索入口及 API 来源见 [SeriesArtworkCatalog](../apps/comicnotes/lib/features/library/series_artwork_catalog.dart)。

## 在线漫画与网盘授权

内置书源使用 [MangaDex](https://mangadex.org/)、[ツイ４](https://sai-zen-sen.jp/comics/twi4/) 和 [コミックエッセイ劇場](https://www.comic-essay.com/) 的在线内容。MangaDex 章节显示接口返回的翻译组署名。使用范围见[官方使用政策](https://gitlab.com/mangadex-pub/mangadex-api-docs/-/blob/main/index.md)。导入脚本由用户选取，脚本与站点内容各自的许可仍需单独核实。

部分构建保留 OpenList 提供的百度网盘和 115 快捷授权入口。服务交互与待核实事项见[代码来源核查](architecture/code-provenance.md)。项目许可不涵盖第三方账号、接口额度或漫画内容。

## Android 文档与语言能力

Android 版的 PDF 和文字 EPUB 分别由设备提供的 PdfRenderer 和 Android System WebView 处理。APK 包含 Google ML Kit 的日文和中文文字识别，再使用同系列本机翻译 SDK 下载日语与中文模型。识别和已安装模型的翻译在设备执行。译文提供方说明保存在应用的「第三方许可」。[文字识别](https://developers.google.com/ml-kit/vision/text-recognition/v2/android) · [本机翻译用法](https://developers.google.com/ml-kit/language/translation/android) · [Google 本机翻译使用指南](https://developers.google.com/ml-kit/language/translation/translation-terms)

## Windows 文档与语言能力

Windows 使用系统 PDF 渲染和 OCR 组件。文字 EPUB 使用 Microsoft Edge WebView2 Evergreen 运行时。构建只链接 Microsoft 官方 SDK 的 WebView2 Loader，发行包的 `licenses/WebView2` 目录保存 SDK 的原版许可与通知。运行时由 Windows 或用户安装。[Microsoft.Web.WebView2 1.0.2903.40](https://www.nuget.org/packages/Microsoft.Web.WebView2/1.0.2903.40)

## Dart、Flutter 与工具依赖

当前各工作区成员直接声明的外部运行时 pub 包包括 `archive`、`crypto`、`cupertino_icons`、`ffi`、`file_selector`、`flutter_inappwebview`、`flutter_qjs_next`、`html`、`image`、`mailer`、`meta`、`path`、`path_provider`、`sqlite3`、`sqlite3_flutter_libs`、`xml`；另使用 Flutter SDK。实际解析版本以 [pubspec.lock](../pubspec.lock) 为准，应用声明见 [pubspec.yaml](../apps/comicnotes/pubspec.yaml)。本文不再手工维护一份容易过期的传递依赖许可副本。

Flutter 工具会从包的许可文件收集文本到资产包的 `NOTICES`／`NOTICES.Z`，运行时通过 `LicenseRegistry` 提供读取。仓库锁定的 Flutter 3.44.9 收集器优先读取包根目录 `NOTICES`，再读取 `LICENSE`，也处理清单显式声明的额外许可。依据：[Flutter LicenseRegistry 文档](https://api.flutter.dev/flutter/foundation/LicenseRegistry-class.html)、[3.44.9 收集器源码](https://github.com/flutter/flutter/blob/3.44.9/packages/flutter_tools/lib/src/license_collector.dart)。本次许可页复用这个机制，并单独加载表中命名不同的资产文本，避免把“已声明为 asset”误当成“已自动进入许可证注册表”。

两个 Node 工作区另有用途：

- [本机 MCP 适配器](../tools/manjian_mcp/package.json)使用单独安装的 MCP SDK 与 Zod，固定解析记录在旁边的 `package-lock.json`。安装方式见 [MCP 说明](manjian-agent.md)。这套 Node 安装没有合并到 Flutter 许可页。
- [EPUB DOM 测试](../packages/comicnotes_editorial_native/test/dom/package.json)使用固定版本的开发依赖 jsdom；[测试脚本](../packages/comicnotes_editorial_native/test/run_epub_dom_tests.sh)在临时目录安装并清理，不将其作为应用资产打包。

## 仍需保留的明确边界

1. **素材授权记录。** 两组服务／站点图标已有出处链接，但仓库没有附带相应权利人的再分发授权记录；品牌图标记录同样只描述用户选择和转换过程。[网站与说明截图](screenshots.md)包含真实漫画封面、内页及译文，须在公开分发前核实权利范围。本页与应用内展示不会补写不存在的授权。
2. **上游分发缺项。** 现有 EPUB 通知注明 `marks-pane 1.0.9`、`path-webpack 0.0.3` 的 npm 分发没有单独许可文件，保存的是其元数据声明、作者信息和 MIT 文本。本次保留原记录，没有虚构新的版权署名。
3. **发行产物。** 本轮检查了源文件、资源声明及 Flutter 测试资产，未进行 Mac／iPad 安装包、CocoaPods 最终致谢文件或独立 Node 分发包的逐项核对。实际发行产物核对随本轮暂缓的验收继续后移，本文不将其标为完成。

自动化已核对九份随包文本能通过 Flutter asset bundle 读取并逐字匹配源文件。许可页按需加载，搜索不重载，失败后只在点击时重试。共用设置和 macOS 方法通道均能分发许可入口。已有 EPUB 资源预检继续核对固定脚本摘要、宿主语法及许可文件存在性。
