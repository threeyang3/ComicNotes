# 阶段实现记录

> 历史实现过程记录。当前交付、测试结果和限制以 [最终验收](manjian-next-stage.md) 为准。

2026-11-01，工作分支 `codex/manjian-brand`。目标仍为 [下一阶段完整规格](../manjian-next-stage.md)，本文记录增量进度，不作为缩小范围或整体完成的声明。

## 本轮已实现并验证

- 书库与详情通过统一 CoverCache 按需获取首图，生成 440px PNG 缩略图。以 DocumentId 与 fingerprint 区分版本，复用持久缓存，合并并发请求并串行提取；源读取使用现有 OpenDocumentUseCase，保留副本使用租约。
- 真实日常库第 1 卷无需重新导入即显示封面；截图实看书库和详情，完整封面比例可见。
- 缩略图在独立 covers 目录，生成不改变用户数据。升级前备份后，对 series/publications/documents/document_pages/reading_progress/annotations 做逐表比较，完全一致。
- 系统明暗 ThemeData 与语义颜色已接入。书库/卷详情使用主题文字；书库改中文，减少重复导入入口和卡片进度条/徽标。
- 本地 available 副本、尚无下载操作记录时显示“已在此设备 · 离线可读”，不提供下载动作，实机确认。
- 覆盖缓存跨实例命中（源文件已移走也不重新打开）、损坏缓存重建、版本变化、来源失败后恢复。系统亮度切换组件测试通过。
- `bash tools/check_comicnotes.sh`：293 项通过；格式、分析、diff 检查通过。Debug 构建成功，安装副本签名检查通过。
- 安装副本已更新，备份位置 `~/Documents/Manjian Backups/before-covers-20261101-192342`。日志 `/tmp/manjian-stage1-check.log`、`/tmp/manjian-stage1-build.log`。

## 继续执行的工作（未完成）

1. 第一批仍需完整复核浅色运行画面、重启缓存、远程封面边界；完善阅读器中文及主题控制、书库网格/列表/排序等交互。当前为第一批实现进展，非整体 UI 最终验收。
2. 显式封面元信息目前仍待接入；CBZ 使用阅读顺序首图。EPUB 接入时必须优先处理包内 cover 声明。
3. PDF 已接入本地实现，见下方增量；真实样本与完整阅读闭环未验收。图片 EPUB 已接入首轮解析，见下方增量；MOBI 6 已接入，见下方增量。格式枚举不能作为支持证据。
4. PDF 可评估 macOS PDFKit 按需渲染；EPUB 必须按 package manifest/spine 解析，不得按图片文件名拼接。遵循规格先本地闭环，远程新格式链路不能假报支持。
5. 完成真实格式样本、页身份/笔记/重启验证；最终安装及文档更新后，再按完整 AC 审核目标。

参考：Apple PDFKit https://developer.apple.com/documentation/pdfkit ，EPUB 3.3 https://www.w3.org/TR/epub-33/ 。本轮没有推送、创建新 PR 或手动触发 CI。

## 阅读器控件增量

- 阅读布局、方向、单双页、宽页拆分、页面适配、批注按钮和读取错误已中文化，菜单内部状态值及翻页行为保持原有语义。
- 顶部工具栏和底部页码控制跟随主题，漫画画面继续使用独立深色画布；主题切换不重新读取当前图片。
- 阅读器与应用回归测试 111 项通过；新增明暗切换测试所在文件 6 项通过。相关范围静态分析与 diff 检查通过。
- 日志：`/tmp/manjian-reader-theme-tests.log`、`/tmp/manjian-reader-brightness-test.log`、`/tmp/manjian-reader-theme-analyze.log`。
- 此增量尚未重新构建安装或完成实机截图验收；PDF/EPUB/MOBI 及其余待办仍保持未完成。没有推送或触发 CI。

## PDF 本地链路增量

- Mac 原生 `comicnotes/pdf` 通道使用系统 PDFKit：串行打开、按页渲染和释放，明确拒绝损坏、空白文档与需要密码的 PDF。页面渲染限制为 2048×2048 包围尺寸，尊重原始页旋转。
- `LocalDocumentFactory` 为应用接入 PDF；CBZ 沿用现有随机读取实现。文件选择器可选择 CBZ/PDF，PDF 原文件复制到独立受管目录并保留；首图渲染失败时只清除该次导入副本。
- `PdfComicDocument` 使用完整文件 SHA-256 验证内容、原始页序与持久 PageId，按需渲染并保留最多四页缓存。重复读取合并，关闭释放原生文档与数据源；远程数据源明确拒绝 PDF。
- 单元测试 3 项通过：惰性读取与缓存淘汰、重开页身份及内容变化拒绝、失败清理和原文件保留。应用回归 105 项通过。
- 原生 `flutter test integration_test/pdf_smoke_test.dart -d macos` 通过，实际 PDFKit 对两页合成 PDF 的颜色、纵横比、90° 旋转与重开身份作断言；同时完成 macOS Debug 构建。没有把合成样本当作真实漫画样本验收。
- 日志：`/tmp/manjian-pdf-test.log`、`/tmp/manjian-pdf-app-tests.log`、`/tmp/manjian-pdf-native.log`、`/tmp/manjian-pdf-analyze.log`。
- 尚需：真实 PDF 的封面/阅读/批注/进程重启闭环、安装版更新、EPUB/MOBI 和第一批其余交互。原生日常安装未覆盖，日常数据库未修改。没有推送或触发 CI。

## 图片漫画 EPUB 增量

- EPUB 使用 container.xml → package manifest → spine 的阅读顺序，支持每页一张栅格图片的 XHTML/SVG 包装页及直接图片资源；解析包内相对路径，不按图片文件名排序。
- 支持 EPUB 3 cover-image 和 EPUB 2 cover meta 显式封面；封面独立于阅读页序。解析 page-progression-direction，阅读器初始方向可为 RTL；来源会话和副本租约包装保留这些展示信息。
- 复用现有 CBZ 中央目录及按需解压/CRC 校验代码，不整包解压。EPUB 图像内容按页读取；目录和页面包装 XML 在打开时解析。CBZ 原有身份规则不变。
- 本地选择器和导入工厂接入 EPUB；受管副本保留原文件格式，失败清除该次副本。远程 EPUB 仍明确不开放。
- 明确边界：当前支持图片漫画页，不提供重排文字或复合文字/矢量版面渲染。检测到正文、多图页、脚本、矢量绘图等会拒绝导入；复杂 CSS 布局仍需真实样本技术验证，不能宣称任意固定版式 EPUB 都正确显示。
- 文档包 10 项测试通过，包括既有 CBZ 回归及 EPUB spine 顺序、显式封面、RTL、重开页身份、拒绝正文和外部资源。测试图片使用标记字节验证资源选择，不作为真实图像解码或 UI 验收证据。
- 本轮仍未安装新版本，真实 EPUB 封面/阅读/笔记/进程重启闭环未完成。完整阶段目标保持不变。
- 参考规范：https://www.w3.org/TR/epub-33/ 。验证日志 `/tmp/manjian-epub-tests.log`、`/tmp/manjian-epub-check.log`。

本轮完整本地检查 `bash tools/check_comicnotes.sh` 通过：300 项测试，格式、静态分析及 diff 检查通过。未推送、未触发 CI。

## 显式封面与真实格式样本

- CBZ 支持根目录 ComicInfo.xml 的 FrontCover 页面索引及 YesAndRightToLeft。坏 XML、越界索引回退首图；元信息读取最多 1 MiB，不改变既有 document fingerprint/page ID 或阅读页序。封面缓存版本升级为 cover-v2，既有首图缓存可重新生成显式封面。
- 文档测试新增元信息选封面、RTL、重开身份和坏元信息回退；封面缓存 3 项测试通过。
- 经百度 MCP 只读检索，下载三份用户网盘真实样本至 `~/Documents/Manjian Format Samples`：薰香花朵凛然绽放第 141 话 PDF（5,233,456 字节）、150–152 话 EPUB（24,001,166 字节）、第 1 卷 MOBI（44,787,891 字节）。本地 manifest.json 记录 SHA-256；未加入日常库、未提交样本和凭据。
- 真实 EPUB 为 Calibre 生成的 EPUB 2，一个 XHTML 内含多个独立段落图片页。已扩展解析以 DOM 顺序处理每块一图的连续漫画，保持 spine 顺序；不依据文件名或 manifest 顺序拼接。
- `inspect_image_book.dart` 对真实 EPUB 的全部 66 页执行按需读取和 CRC 校验，读取图像字节总计 25,425,846，显式封面 114,730 字节。该 EPUB 未声明 RTL，不擅自推断；此工具尚不证明 Flutter 图像解码/笔记/重启验收。
- MOBI 样本已验证 PalmDB BOOKMOBI、MOBI 6、PalmDOC 压缩（2）、6 个文本记录、253 个总记录、未加密；下一步直接解析原始阅读结构，不以记录号排序全部图片作为替代。
- PDF/MOBI 仅完成样本取得与结构初查，完整阅读和身份验收仍待继续。参考 ComicInfo 文档：https://anansi-project.github.io/docs/comicinfo/documentation 。

## MOBI 6 与三格式原生解码验收

- 已直接解析未加密 MOBI 6 图片漫画：PalmDB 记录表、无压缩/PalmDOC、文本记录尾部附加数据、HTML recindex 阅读顺序和 EXTH 201 封面。图片按需读取，原始 `.mobi` 保存在独立受管目录，无外部转换工具依赖。
- 支持双格式文件中的经典 MOBI 6 rendition；不宣称支持 KF8-only/AZW3、HUFF/CDIC、DRM 或文字重排。对应输入有明确失败说明。稳定页身份绑定文档 ID/正文位置，完整 SHA-256 防止内容更换后复用旧笔记。
- 新增 PalmDOC 编码边界、图片引用顺序不同于记录顺序、独立封面、重开身份、正文/加密拒绝和关闭数据源测试。
- 完整本地检查通过：307 项测试，格式、静态分析和 diff 检查通过，日志 `/tmp/manjian-mobi-check.log`。
- `format_samples_smoke_test.dart` 在实际 macOS 应用中执行原生测试：PDF 22 页、EPUB 66 页、MOBI 187 页，所有页及封面均由 Flutter 引擎成功解码；重新打开身份一致，受管原件与输入逐字节一致。三项通过；日志 `/tmp/manjian-formats-native.log`。PDF 使用真实 PDFKit，EPUB/MOBI 使用生产解析器。
- 样本位于独立 format-samples 目录；每个测试的临时导入副本自动清理。原始样本和日常库仍保留，未修改日常书目/进度/笔记。
- 验收界限：本次是实际解码与同进程关闭/重开证据，尚不能替代完整 UI 导入/区域批注/独立进程重启验证。还需完成这些验证及书库交互、最终安装与文档整理；目标保持 active。
- 格式核对参考 libmobi 的原始读取/压缩实现（未引入 libmobi 库或转换程序）：https://github.com/bfabiszewski/libmobi/tree/master/src 。

## 三格式 UI 导入、区域笔记与独立进程恢复

- 新增显式 opt-in `format_library_smoke_test.dart`，使用独立 `format-library-smoke/library.sqlite`，不接触日常 DB。
- create 阶段通过真实导入按钮（注入文件选择结果，其余使用生产导入、复制、解析、数据库和阅读器），逐本打开 PDF/EPUB/MOBI，点击下一页，在实际 AnnotationCanvas 上拖拽并填写中文笔记弹窗保存。三本均验证 pageIndex=1、对应 PageId 与非空区域。
- restart 阶段重新运行 macOS 应用，断言 PID 不同；从磁盘 SQLite 重新构建书库，打开三本都恢复第二页和对应笔记区域。对 series/publications/documents/document_pages/reading_progress/annotations 做逐表快照，重开前后完全一致。
- 两阶段分别通过；日志 `/tmp/manjian-library-create.log`、`/tmp/manjian-library-restart.log`。测试过程中修正了测试本身过早点击页面切换动画、错误重复返回的问题；通过结果来自修正后的完整重新运行。
- 笔记弹窗标题、提示、取消和保存按钮统一中文，相关应用回归 13 项通过，静态分析通过。日志 `/tmp/manjian-note-ui-tests.log`、`/tmp/manjian-library-smoke-analyze.log`。
- 上述证据完成所选真实 PDF/图片 EPUB/MOBI 6 的导入、区域笔记与进程重启链路；格式支持边界仍按上一节说明，不能泛化为所有固定版式/所有 MOBI。
- 仍待书库网格/列表/排序/尺寸、最终真实界面明暗截图复核、安装版本更新和文档收尾。当前 build 输出是 integration_test 入口，最终安装前必须重新 `flutter build macos --debug`，不能直接复制测试构建。

## 书库交互与本机升级

- 书库新增网格/列表切换、最近阅读/最近添加/书名排序、三档封面尺寸。网格右键与列表更多菜单可打开阅读或查看卷册/书架；沿用系列→卷册组织。
- 列表小封面缺失时使用紧凑占位图标，修复原占位布局溢出。新增交互测试验证排序、尺寸、列表/网格、详情菜单与目录身份保持不变；800px 工具栏可点击。新交互与设计组件 9 项测试通过，相关静态分析通过。
- 生产入口 `flutter build macos --debug` 成功，更新 `~/Applications/Manjian-Test.app`，按既有流程重新签署 App.framework 和外层 Debug entitlements；签名验证通过。日志 `/tmp/manjian-next-stage-build.log`。
- 升级前备份日常 SQLite 和受管漫画到 `~/Documents/Manjian Backups/before-formats-20261101-195322`。安装启动后逐表比较，series/publications/documents/document_pages/reading_progress/annotations 完全一致；现有 160 页 CBZ 恢复第 6 页。
- 通过真实安装版界面观察深色书库、列表、详情与 Reader；实际封面、离线状态和阅读进度显示正确。应用目前已可直接试读。浅色实机画面和最终文档/完整验收清单仍待完成。
- 日志 `/tmp/manjian-library-views-focused.log`、`/tmp/manjian-shelf-analyze.log`；未推送或触发 CI。
