# 漫笺原生整理支持

本包提供按需调用的本机 OCR、本机翻译、文字 EPUB 阅读、PDF 渲染和 Apple 平台的原生整理能力。
创建 Dart 对象和注册插件均不会载入图片、预热识别模型或扫描书库。

## 平台和入口约定

通过 `comicnotes/editorial` 平台通道调用 `NativeEditorial`。平台源码使用 Flutter
正式的 `sharedDarwinSource: true`，由 CocoaPods 的生成注册器接入，不需要手工修改 Runner。
当前应用关闭 Swift Package Manager，沿用其 CocoaPods 构建方式。

Android 由 Flutter 生成的插件注册器接入，使用 Android 8.0（API 26）及以上版本。
Windows 也由 Flutter 生成注册器。文字 EPUB 按需加载 Microsoft Edge WebView2 Evergreen
运行时，PDF 和 OCR 使用 Windows 的系统组件。

| 能力 | macOS 12+ | iOS/iPadOS 15+ | Android 8+ | Windows |
| --- | --- | --- | --- | --- |
| 单页／选区 OCR | Apple Vision | Apple Vision | ML Kit 日文、繁体及简体中文 | Windows OCR，使用已安装语言 |
| 库内编辑和章节导航 | 共享应用和数据库实现 | 共用 | 共用 | 共用 |
| PDF 本地和分段渲染 | PDFKit、Core Graphics | PDFKit、Core Graphics | 系统 PdfRenderer，通过可寻址描述符按需读取 | Windows.Data.Pdf，通过 WinRT 随机读取流接入缓存 |
| 文字 EPUB 重排阅读、选择与复制 | 系统 WebKit | 系统 WebKit | Android 系统 WebView | Microsoft Edge WebView2 Evergreen |
| CBZ、PDF、EPUB 写入新副本 | 支持 | 当前不开放 | 当前不开放 | 当前不开放 |
| 整理资料 JSON 另存 | 原生插件 | 原生插件 | 应用的 Android 系统文件选择器，单次最多 4 MiB | 应用的 Windows 系统文件选择器 |

Android PDF 页面最长边为 2048 像素。远程 PDF 通过系统代理文件描述符与现有 Dart 分段缓存读取。
PDF 内嵌大纲由 Apple 本地渲染路径读取。Android 和 Windows 可使用书库内手工或侧车提供的章节。
Android OCR 随包提供日文、中文模型，首次识别即可在本机执行。Android 选区预览的最长边为 3072 像素。

## 文字 EPUB 原生视图

`NativeEpubView` 通过现有插件注册 `comicnotes/epub-view` 平台视图：macOS 使用
`AppKitView`，iPadOS 使用 `UiKitView`，Android 使用 `AndroidView`。打开文字 EPUB 时
创建系统视图，关闭时卸载文档、解除消息处理器并丢弃迟到返回。Windows 用 Flutter
插件将 WebView2 限制在正文区域。Android WebView 和 WebView2 使用独立的合成
HTTPS 源，在资源拦截器中直接读取同一 Dart 归档接口。各端共用 EPUB.js 0.3.93
阅读壳和脚本。

调用方传入已解码的 OPF `packagePath` 和 `readResource(path)`。后者收到的是
**仅 URI 解码一次**的归档路径，由文档层核对 manifest 白名单并返回单个资源。
目录跳转、初始定位以及位置回调里的 `href` 则是 URI 编码后的归档根相对链接，
应原样保存和重新传入，避免文件名中的 `#`、`?`、`%` 混淆。优先使用 `cfi`
恢复文字锚点；`page/pageCount` 仅代表当前排版下本章的页数。

`NativeEpubController` 提供 `next`、`previous`、`display`、`updateSettings`、
`location`、`highlight`、`removeHighlight`、`clearHighlights`、`clearSelection`
和 `dispose`。设置支持字号、行距、边距、系统/衬线/无衬线/出版者字体、
浅色/纸色/深色和分页/滚动。排版更新按顺序执行并用 CFI 恢复位置；启动期间的设置
会留到视图准备完成后应用。父阅读器退出时先查询 `location()`，再等待
`dispose()` 完成后关闭文档租约。

每个视图有独立随机会话主机，仅提供四个可信阅读器资产和当前书籍资源。Dart 最多
同时读取 4 个资源、等待 64 项，每项最多 32 MiB；关闭后不再启动排队读取，并等待
已开始的读取退出。原生 scheme handler 不再回调 WebKit 已停止的请求。
书籍 iframe 保留禁止脚本的 sandbox，文档层清理 XHTML/SVG，阅读壳有 CSP。
WebKit 内容规则、Android WebView 和 WebView2 的拦截器阻止外部图片、CSS、字体等网络请求。
渲染器按章节读取，不遍历全文生成 `locations`，不向 JavaScript 交付整个 ZIP。

`onSelection` 返回文字范围 CFI、章节路径、原文与前后文；应用层据此保存摘录、
评论和标签。高亮使用稳定笔记 ID，同一 CFI 的多条笔记共用标记；每个控制器最多
保留 2,000 个高亮 ID。语义脚注与 Duokan 弹注使用当前资源桥读取，在独立浮层中
显示经过惰性重建的内容，不改变阅读位置。插图适应页面，并可点击放大；小注脚
图标保持行内。字体设置只改变正文继承值，保留标题、插图和特殊字符的显式字体。

2026-11-18 在 Linux 完成本包全部 39 项 Dart 测试、包级静态分析、固定脚本
摘要/许可证资源/JavaScript 语法检查，以及使用真实 EPUB.js Book/Spine/XML
解析器的无浏览器协议回归。后者覆盖首次 OPF 请求、仅有 href 时的初始定位、
Unicode/转义路径、内部链接、设置时传递 CFI、外部/跨会话目标拒绝；排版使用
测试替身，不验证分页。可选 Chromium 冒烟脚本因当前环境禁止其
启动所需的 socket 而未能进入页面；没有将此项记录为通过。此环境也没有 Apple SDK
或 Swift 编译器，尚未验证原生类型检查、链接、实际分页和 WebKit 交互。
合并前应在 Mac/iPad 实际构建并检查章节/CSS/图片/字体加载、字号与窗口重排后的
位置、仅有 href 时的首次打开、重新打开续读、选择复制、RTL、分屏、滚动、离线
以及加载中关闭。
本轮另有 9 组基于真实 DOM、Selection/Range 和 EPUB.js CFI 的交互检查，覆盖弹注、
跨文档资源、重复 ID、迟到响应、插图交互、文字选区、重复高亮和字体恢复；包含对
用户提供 EPUB 的可选注脚检查。jsdom 没有排版引擎，不替代图片解码、原生手势或
WebKit 设备验收。应用模块与本轮验证记录见
[`轻小说模块`](../../docs/guide/light-novel-module.md)及
[`轻小说兼容验证`](../../docs/validation/light-novel-20261118.md)。
资源来源、摘要、完整许可和可复跑命令见 [`assets/epub/README.md`](assets/epub/README.md)。

OCR 能力必须以 `capabilities()` 返回值为准。每次请求只使用一个系统实际支持的语言，
不静默降级到英语或其他引擎。用户主动请求后才执行，编码图像最多 32 MiB，原始像素
最多 64 Mi 像素，单边最多 65536。整页 ImageIO 下采样后的最长边为 2400。
选区请求根据选区在正向页面中的大小，最多提高到 4096；每个缩图/旋转缓冲仍限制在
16 Mi 像素以内。此路径先进行有界下采样再裁切，不无条件解码原始巨图。
`configurationVersion: 2` 与 `maximumRegionEdge` 声明这一设置；缺少字段的旧插件
按配置版本 1、最长边 2400 处理。OCR 缓存区分引擎、配置版本、revision 和旋转参数。
这一调整保留了更多选区原始像素，真实日漫识别精度与内存峰值仍需设备验证。
插件只有一个有界串行任务；取消请求后等待该任务释放资源，再接受下一项。
取消令牌会调用当前 OCR 的 [`VNRequest.cancel()`](https://developer.apple.com/documentation/vision/vnrequest/cancel())，
也处理请求绑定前就收到取消的情况；任务完成时解除绑定，旧请求 ID 不会取消后续任务。
底层图像解码或 Vision 的资源释放仍可能需要时间，Dart 和 Swift 都会丢弃已取消的结果。
这条原生取消路径仍需在 Mac/iPad 验证「启动即取消」「识别中取消」以及后续新请求可正常执行；
Dart 通道测试不能代替 Xcode 编译或真机资源释放验证。

## 坐标契约

1. 原生解码器应用 EXIF 方向，得到正向图像。
2. 按 `quarterTurns` 顺时针旋转，形成与阅读编辑浮层一致的完整页面预览。
3. `region: [x, y, width, height]` 是该预览的左上角归一化坐标。
4. 原生按整数像素取选区。Vision 返回选区内左下角坐标，ML Kit 返回选区内左上角像素坐标。
5. 返回的 `OcrLine.box` 已转换回**完整旋转预览**的左上角归一化坐标。

结果的 `coordinateSpace` 固定为 `normalized-top-left-displayed-page`，附有 requestId、
revision、实际语言、预览像素大小和实际取整后的选区。OCR 边框不是原文件的永久页面锚点。
双页/拆页阅读必须先选择实际文档页，编辑面板显示该页完整预览；不能把阅读窗口坐标直接传入。

关闭 OCR 面板或切换页面时，调用方应只取消自己保存的 `requestId`，并用会话/页面代数
丢弃旧结果。不要取消同一 `NativeEditorial` 对象中另一个界面刚发起的文件任务。

## 系统翻译

`NativeTranslation` 使用独立的 `comicnotes/translation` 通道，只传文字和条目 ID。
`availability()` 返回 `installed`（可直接翻译）、`supported`（需要用户准备语言资源）或
`unsupported`。查询不会创建视图或下载模型。只有显式调用 `prepare()` 才准备资源，
由 Apple 展示下载许可；`translate()` 遇到缺少资源时返回 `resources_not_ready`。

该能力需 macOS 15 / iPadOS 18。旧系统、未包含新 TranslationSession 的 SDK，以及
iOS 模拟器会得到明确的不可用状态，原有应用最低系统版本不变。编译使用
`canImport(Translation)`、Xcode 16 对应编译器判断和运行时 `#available`。不使用系统 26
才提供的直接初始化 API，不要求 Apple Intelligence，也没有在线服务回退。

每次操作临时向该 Flutter 引擎的实际原生视图附着一个 SwiftUI 宿主，通过
`translationTask` 获得会话。系统语言下载提示由此宿主呈现。会话只存在于闭包内；
成功、失败、取消、窗口关闭/场景断开时释放宿主，旧返回不能更新已经取消的请求。
每次至多 128 条、单条 8192 UTF-16 单元、合计 32768 单元；返回按 `clientIdentifier`
校验缺失、重复和未知 ID，不依赖返回位置。Swift/Dart 均有输入与输出限制。

调用方必须保存请求 ID，在关闭面板或切换页时取消自己的操作。翻译默认超时 2 分钟，
资源准备 10 分钟；超时会请求原生取消，不继续等待迟到返回。用户可随时主动取消。
SwiftUI 的取消和系统语言下载的实际中断能力最终由 Apple 管理。

2026-11-17 在 Linux 使用固定 Flutter 3.44.9 / Dart 3.12.2 完成本包 28 项测试、
`flutter --no-version-check analyze --no-pub` 和 Dart 格式检查，全部通过。测试包括
原有 14 项、选区配置协议 1 项，以及新增系统翻译通道 13 项。新增测试使用 mock，覆盖
可用性、请求/语言归属、响应 ID 校验、取消、单任务限制、超时与输入边界。
这些测试不能替代 Apple SDK 类型检查、链接和真实设备翻译。
本次 Linux 环境不能进行 macOS/iPad 原生构建。应在 Mac 构建后验证首次下载、拒绝/取消
下载、已有资源离线翻译、关闭窗口与重复打开面板。iOS 模拟器不支持实际系统翻译。

参考：[Apple 翻译示例](https://developer.apple.com/documentation/translation/translating-text-within-your-app)、
[TranslationSession](https://developer.apple.com/documentation/translation/translationsession)、
[LanguageAvailability](https://developer.apple.com/documentation/translation/languageavailability)。

## CBZ 副本的实际边界

写入只接受普通本地文件，不跟随原件符号链接；源文件只读。支持小于 4 GiB 的 ZIP32，
仅 stored/deflate 压缩，ComicInfo 必须是无 DTD/实体声明的有效 UTF-8 XML，最多 1 MiB。
不支持 ZIP64、加密、多磁盘、重复资源路径、特殊压缩或自定义 ComicInfo 根命名空间。
目录最多 4096 个平面书签。配套 MangaTag 侧车保存章节树、同页章节、编号和单行本卷号。

原本地 ZIP 记录逐块复制并逐字节回读校验，不解码或重编码图像。中央目录中的非元数据
记录与资源顺序保持不变；未知 XML 节点、封面、DoublePage 等已有页面属性保留。
明确区分省略 `chapters`（不改书签）与空数组（用户清空书签），以及字段省略与 null（清空）。

每块最多 512 KiB；源身份核对设备/inode/大小及纳秒级 mtime/ctime，打开后再次核验 inode。
写入失败、取消、来源变更、XML/归档不一致均放弃新副本。创建输出使用 O_EXCL，竞争创建
不会覆盖或误删另一任务成功的文件。应用层还要重新打开副本核对内容指纹、页面映射和目录。

`stageCBZ` 只在私有临时目录生成候选，不改变书库、阅读进度或笔记。`publishCBZ` 再由系统
另存对话框选择新文件名；分块复制、回读验证后用不覆盖目标的硬链接原子发布。没有硬链接
能力的目标文件系统会失败，用户可先保存到本机 APFS 再自行复制。临时空间和目标空间都
需要接近源文件大小。已有目标，包括指向其他文件的符号链接，绝不覆盖。

PDF 新副本可增量写入多级书签和常见 Info／XMP 资料。资料写入要求可校验的增量路径。仅修改书签时其他结构可尝试系统写出，但页面比对和书签回读不一致时会拒绝发布。PDF 成品与侧车共享 CBZ 的无覆盖发布路径。

EPUB 新副本由 Dart 核验 OPF 资料，可同时改写多级 Nav 和 NCX。文字 EPUB 按 spine 序号和已有元素 ID 定位，目录资源与正文重合时拒绝修改目录。原生 ZIP32 写入器替换必要的 XML 记录，原样复制并回读其余记录。替换的记录只保留一份，mimetype 保持为第一个且未压缩。应用重新打开副本核对阅读顺序及目录链接，再用同一成对发布路径写出匹配侧车。

## macOS 无界面验证（2026-12-14）

- 使用同一套离线 Release 参数构建 x86_64 和 arm64 通用版。按应用包内普通文件合计大小，排除符号链接，基线 `16e3a5f3` 为 100,361,727 字节，加入整理功能后为 101,164,863 字节，增加 0.77 MiB（约 0.80%）。未增加第三方运行时依赖。
- 使用本地 MangaTag `ec1ce47` 交叉验证 CBZ 侧车双向读写。另用漫笺的 Dart 目录生成逻辑和 Swift 写入器生成文字 EPUB，MangaTag 可读回书名、出版社、父子章节及同一正文节内的元素 ID。
- 原生插件 42 项 Flutter 测试及 ZIP 写入器 40 项测试通过。1 GiB 合成 CBZ 用例中，独立 Swift 写入进程峰值 RSS 为 12,432 KiB。此数字只涵盖写入器，不含应用 UI、OCR 和图片解码。
- PDF 专项检查覆盖元数据、多级书签、页内坐标、读回及拒绝写出。未在运行中的桌面应用验证系统文件选择器、沙箱授权或真实设备阅读。

在仓库根目录复跑原生写入检查。

```sh
bash tools/test_native_pdf_writer.sh
python3 -B tools/test_native_editorial_writer.py --large
```

## 历史验证（2026-11-11）

Linux，Flutter 3.44.9 / Dart 3.12.2 / Swift 6.0.3，所有样本位于自动清理的临时目录。

- Dart 平台通道 14 项通过：实际能力、旋转/选区传递、输入边界、旧响应拒绝、取消后结果
  丢弃、单任务限制、取消作用域、暂存副本清理、显式清空与失败后重试。
- Swift CBZ writer/publisher 37 项通过，0 跳过：包含原图与顺序/属性保真、归档及 XML
  损坏拒绝、重复路径、数据描述符、ZIP64 扩展、符号链接、纳秒修订检测、并发目标争用、
  写入及发布取消，以及 1 GiB 合成文件。writer 的实际代码以 Swift 编译执行。
- 1 GiB 样例：源 1,073,788,950 字节，输出 1,073,789,230 字节；本次 3.955 秒，
  writer 进程峰值 RSS 25,984 KiB。时间随主机与缓存改变，只说明该次合成样例。
  RSS 通过 `wait4` 获取该 writer 进程，排除 Swift 编译器、Python 夹具及其他任务。
- Vision 和 Flutter Apple 插件完成 Swift 语法解析；Linux 没有 Apple SDK，未完成这些
  API 的类型检查、链接、AppKit/UIKit 交互或实际识别。

复跑方式：

```sh
CI=true FLUTTER_SUPPRESS_ANALYTICS=true flutter test --no-pub packages/comicnotes_editorial_native/test
python3 tools/test_native_editorial_writer.py --large
```

Mac/iPad 仍须验证 CocoaPods/Swift 构建、实际语言、EXIF/四方向/选区像素对应、取消与关闭、
沙箱授权、新副本另存/系统分享、真实漫画、Release 包体、闲置 RSS 与 OCR 峰值/回落。
上面的 writer RSS 不能用作 App 或 OCR 内存结论。没有派发或重跑 GitHub Actions。

## MangaTag 参考核对

2026-11-11 只读核对了 MangaTag 的当前仓库和 PR。默认分支 `mangatag/develop` 是旧 CLI
实现；原生宿主集成内容位于开放 PR #1 的 `codex/stabilize-mangatag-20261109`，当时 HEAD
为 `db85c44289dcdde2153a96256fd5950fd7bb951f`，和恢复文件中的参考提交一致。

- [集成说明](https://github.com/threeyang3/MangaTag/blob/db85c44289dcdde2153a96256fd5950fd7bb951f/docs/manjian-native-integration.md)
- [Vision 参考](https://github.com/threeyang3/MangaTag/blob/db85c44289dcdde2153a96256fd5950fd7bb951f/comicapi/book/vision_ocr.swift)，Git blob `64ed2530286027828badd149091a38d60fa1469d`
- [参考项目许可证](https://github.com/threeyang3/MangaTag/blob/db85c44289dcdde2153a96256fd5950fd7bb951f/LICENSE)

参考的能力查询、ImageIO 下采样与原生宿主职责保持一致；漫笺增加单语言明确选择、取消、
裁剪、用户旋转及完整预览坐标映射。来源声明与 Apache-2.0 文本保留在本包和 Apple 资源中，
不改变漫笺主项目授权方式，也没有修改或合并 MangaTag。
