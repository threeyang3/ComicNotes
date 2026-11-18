# 轻小说 EPUB 兼容与可选模块：验证记录

日期：2026-11-18。在 `codex/epub-reflow-20261118` 分支继续开发，承接 PR #93 的
`83817262cec33327681fdd84a7559992dd761533`。首次文字重排的历史验证见
[原记录](epub-reflow-20261118.md)。本轮更新同一个草稿 PR，使用 `[skip ci]`，
不主动运行 GitHub Actions；没有合并或发布安装包。

## 交付范围

| 部分 | 行为 |
| --- | --- |
| 文字 EPUB | 保留原重排、目录、书签、字号、字体、行距、主题、分页／滚动与 CFI 续读；修复旧字体 MIME，并补充插图适配、放大和弹注 |
| 可选模块 | 设置中启用或停用，默认关闭；侧栏增加轻小说工作区，复用现有「系列 → 卷册 → 文件」关系 |
| 卷册归组 | 新文字 EPUB 使用明确元数据与用户覆盖；补充保守的末尾卷号推断，同系列同卷的唯一普通文字卷可复用，特别篇与歧义记录不误合并 |
| 小说版本 | 每个文件独立保存正文语言、原文／正式译本／民间译本、译者、出版社、文库、修订与特典；换卷使用小说译本信息 |
| 文字笔记 | 原文摘录、评论、标签、章节、CFI 范围与上下文；阅读器高亮，工作区查询、编辑、复制、删除与返回原处 |
| 持久化 | 独立 `light-novel.json`，原子替换后通知内存；完整资料库备份包含模块状态、分类、版本与笔记 |

**首版是随应用发布的内置可选模块，没有独立下载的扩展安装包。** 启用／停用
决定专属入口和笔记能力，停用或移除入口均保留书籍与资料，不减少安装包体积。
基础 EPUB 重排、插图和弹注不依赖模块是否启用。

模块没有接入 iCloud／坚果云的跨设备笔记合并、漫画截图笔记导出或 Eagle 发布。
文字笔记的位置与具体文档 ID 和指纹绑定，不能当作另一个译本或修订版的定位依据。
从工作区回到原文使用查阅模式，保持原续读位置；明确继续阅读后才记录新进度。

## 用户提供的 EPUB

对已授权的《義妹生活10【電子特典付き】》使用临时副本、实际文档层及本地导入器
检查。没有把书籍、字体、插图、正文或注脚文字写入仓库。回归夹具全部为合成内容；
可选真实样本测试从调用方路径读取，运行时提取预期注脚内容。

| 项目 | 检查结果 |
| --- | --- |
| 文件长度 | 7,924,014 字节 |
| EPUB / OPF | EPUB 2.0；`OEBPS/content.opf` |
| 正文与导航 | 28 个 spine / XHTML，21 个 NCX 导航条目 |
| Manifest 资源 | **51 / 51 成功读取** |
| 图片 | 18 个 JPEG、1 个 PNG；**样本不含 WebP** |
| 字体 | 两个 `application/x-font-ttf`，读取时均规范为 `font/ttf` |
| 封面 | 607,960 字节，可读取 |
| 弹注 | 1 个 noteref、1 个语义 footnote；Duokan 类、相对链接和 aside / li 的重复 ID 得到正确处理 |
| 实际导入 | 普通复制和接收导入均得到「义妹生活 → 第 10 卷」，卷号 10；作者及原始文件名保留 |

打开文档阶段读取 68,774 字节，占这份文件约 0.87%。这是本地随机访问文档层的
读取计数，说明打开过程没有扫描全文；**不等于远程 HTTP 传输量或渲染整本书的成本**。

样本的标题与插图字体，以及全部 XHTML，未发现 PUA 字符。正文切换字体只改变
继承值，保留子元素显式字体；选择出版者字体时恢复原书 body 的内联声明和优先级。

## 弹注、图片与文字锚点

- 同 XHTML 的注释直接从当前 DOM 读取；跨 XHTML 的注释复用单资源通道。
  请求发送给原生层前去掉 fragment，资源原点、路径与 manifest 检查仍然生效。
- 重复 `note1` 优先选择语义 footnote 容器；弹层只重建受限的惰性节点，去掉空
  回链、原书 ID、样式、活动链接与事件。关闭按钮、Escape 和遮罩关闭后，迟到
  读取不会重新打开弹层。弹注与插图预览不调用章节跳转。
- 大图适应当前页面，样本使用的独立插图容器在分页中保留完整栏；点击可放大。
  小注释图标保持行内，优先响应弹注。WebP 的文档回归使用实际有效的 2×2 无损
  WebP 字节，验证资源类型与字节传递；此环境未验证 WebKit 解码和显示。
- 正文选区使用实际 EPUB.js CFI，附带原文和最多 128 个 UTF-16 单元的前后文。
  同一 CFI 的多个笔记 ID 共用一个标记；删除其中一条不会清除剩余笔记的标记。
  无效范围不绘制，也不阻断正文加载。
- 正文最多载入最近 2,000 条笔记的高亮；其余已保存笔记仍可浏览、编辑和回跳。
  原文摘录只读，评论和标签可编辑；实际存储失败时保留编辑窗口与草稿供重试。
- 原文回跳先核对实际打开文档的 ID 和指纹；版本不匹配时保留摘录内容，拒绝把
  旧注释套到新文件。历史只有章节路径的笔记仍保留章节级回跳。

## 最终验证结果

环境为 Linux、Flutter 3.44.9、Dart 3.12.2。测试使用内存 SQLite 或每次运行的独立
临时目录，释放文档、UI、后台工作与数据库后再清理。开发环境的 SQLite 动态库
链接和 jsdom 均未作为应用依赖提交。

| 验证组 | 结果 | 重点 |
| --- | --- | --- |
| 最终应用集成组合 | **221 / 221 通过** | 模块状态、版本、笔记、真实导入、重复文件复用、特别篇隔离、阅读器、换卷、备份、设置和原有入口 |
| 文档层定向回归 | **31 / 31 通过** | 文字与图片 EPUB、并发、旧字体 MIME、IDPF 混淆字体、真实 WebP 字节和合成 Duokan 结构 |
| 原生包 Dart 测试 | **39 / 39 通过** | 原插件、资源边界、关闭、选区事件、高亮命令与输入验证 |
| 实际 EPUB.js 桥接回归 | 通过 | Book / Spine / XML、首次 OPF、仅 href 定位、路径与原点、CFI 交接 |
| DOM 交互检查 | **9 组通过** | 真正的 DOM / Selection / Range / EPUB.js CFI；同／跨文档弹注、重复 ID、迟到响应、插图交互、上下文、高亮和字体恢复；含实际样本 |
| 静态分析与资源检查 | 无问题 | App 与相关 packages 的 Dart 分析、格式、JS 语法、固定 vendor 摘要、许可证及 `git diff --check` |
| Flutter 组件布局检查 | 完成 | 360 与 1080 宽度的系列、卷册、版本编辑、文字笔记与选区操作；使用原生阅读视图替身 |

导入及标题的 59 项回归、工作流新增的 3 项回归已经包含在上面的 221 项组合中，
不再重复累计。工作流回归实际制造原子文件替换失败，并验证失败不改内存／磁盘、
草稿保留与恢复存储路径后重试成功。

### 复跑命令

从 `apps/comicnotes` 运行，需 Flutter 和可用的 SQLite 测试动态库：

```sh
flutter test --no-pub --reporter expanded --concurrency=4 \
  test/light_novel_store_test.dart \
  test/light_novel_module_ui_test.dart \
  test/light_novel_volumes_test.dart \
  test/light_novel_workflow_regression_test.dart \
  test/epub_reader_screen_test.dart \
  test/reader_volume_sequence_test.dart \
  test/reader_volume_transition_test.dart \
  test/library_backup_test.dart \
  test/settings_page_test.dart \
  test/native_settings_test.dart \
  test/settings_search_navigation_test.dart \
  test/library_import_entrypoints_test.dart \
  test/epub_import_title_test.dart \
  test/local_comic_import_test.dart \
  test/import_title_test.dart \
  test/epub_reader_state_test.dart \
  test/reader_preferences_store_test.dart \
  test/text_epub_capabilities_test.dart
```

从仓库根目录运行：

```sh
flutter test --no-pub --reporter expanded \
  packages/comicnotes_documents/test/epub_text_document_test.dart \
  packages/comicnotes_documents/test/epub_document_test.dart \
  packages/comicnotes_documents/test/epub_open_concurrency_test.dart
flutter test --no-pub packages/comicnotes_editorial_native/test
dart analyze apps/comicnotes packages/comicnotes_core packages/comicnotes_library \
  packages/comicnotes_documents packages/comicnotes_application \
  packages/comicnotes_editorial_native
node packages/comicnotes_editorial_native/test/epub_bridge_test.cjs
node packages/comicnotes_editorial_native/test/epub_browser_test.cjs --preflight
bash packages/comicnotes_editorial_native/test/run_epub_dom_tests.sh
dart run tools/verify_epub_resources.dart '/absolute/path/authorized-book.epub'
git diff --check
```

DOM 脚本将固定测试依赖安装到临时目录，禁止安装脚本，并在退出时清理。可设置
`EPUB_SAMPLE='/absolute/path/book.epub'` 检查本次样本的 Duokan 注脚结构，或在
已有测试依赖时使用 `EPUB_DOM_MODULES` 直接运行 `test/epub_interactions_test.cjs`。

## 体积与待设备验收

| 打包静态资源 | 字节 |
| --- | ---: |
| 原样 EPUB.js 0.3.93 | 223,875 |
| HTML、宿主和交互 JavaScript | 42,111 |
| 许可文件 | 27,160 |
| **合计** | **293,146（约 286 KiB）** |

相对首次重排 PR 的 265,035 字节，新增交互静态资源增加 28,111 字节，约 27.5 KiB。
另有模块 Dart／Swift 代码；没有新浏览器内核、附带中文字库或新的应用运行时依赖。
以上是未压缩静态资源量，不能代替同架构 Release 包的实际增量测量。

当前环境没有 Apple SDK 或 Swift 编译器。Chromium 本轮再次因启动时 `socket()`
受限而未进入页面。jsdom 没有排版引擎；**本轮没有把 Apple 编译、原生 WebKit
分页、字形、图片解码或触控行为记录为已通过**。

合并前在 Mac／iPad 构建中检查：

1. 插件编译与首次打开；上传样本的目录、正文、标题字体、彩插、宽图及后记弹注。
2. 一份实际含 WebP 的 EPUB；透明图片、页面缩放与离线图片解码。
3. 字号、行距、字体、分页／滚动、窗口缩放和 iPad 分屏后的定位与重开续读。
4. 鼠标／触控选字、系统复制、摘录、评论、高亮重绘与从工作区回跳；弹层关闭及焦点。
5. 设置中的模块启停、不同译本换卷、完整备份恢复，以及普通漫画的翻页与图片笔记。
6. 加载中退出、网盘来源断开与已下载副本；同架构 Release 体积与真实内存峰值。

[使用指南](../guide/light-novel-module.md) · [EPUB 阅读](../guide/epub-reading.md) ·
[阅读器资产与许可](../../packages/comicnotes_editorial_native/assets/epub/README.md)
