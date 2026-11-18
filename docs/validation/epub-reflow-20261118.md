# EPUB 文字重排：实现与验证记录

此文保留首次重排实现的验证结果和当时的资源体积。后续的字体兼容、弹注、插图、
轻小说可选模块与文字笔记见[轻小说兼容与模块验证记录](light-novel-20261118.md)。

日期：2026-11-18。基线为 `main` 的 `8f0ac0ab832c9ab6087761fa649062b485e65f73`，开发分支为 `codex/epub-reflow-20261118`。

本次新增可重排 EPUB 2／3 的文字阅读路径，保留原图片 EPUB 身份与漫画阅读路径。未合并、未发布安装包；按本轮约定使用草稿 PR 与 `[skip ci]`，不主动运行 GitHub Actions。

## 实现范围

| 层次 | 实现 |
| --- | --- |
| 格式与资源 | `EpubDocument` 分流图片／文字；读取 OPF、EPUB 3 导航、EPUB 2 NCX、元数据、阅读方向与全部 spine 索引；按需读取正文、CSS、图片和字体 |
| 来源 | 复用随机访问数据源、ZIP 索引与缓存；`SessionDocument`、租约、MangaTag、准备中的远程文档转发可选文字能力，保留来源撤销检查 |
| 原生 | 现有插件注册按需创建的 WKWebView；不打包浏览器、额外字体或 JSZip；EPUB.js 0.3.93 与完整许可随应用离线提供 |
| 阅读界面 | 目录、分页／滚动、字体、字号、行距、页边距、三种主题、书签、重试、退出、查阅模式与换卷 |
| 位置与数据 | 以文档 ID 与内容指纹隔离 CFI／章节后备位置、文字书签；使用现有偏好文件原子持久化和完整备份，不新增数据库迁移 |
| 既有功能 | 文字 EPUB 跳过图片首屏预热和图片解码；书库显示节数；进入最后一节不自动标已读；书目资料可编辑，漫画页码目录改写、页面 OCR、漫画 Kindle 转换与前两页图片核验明确限制 |

文字位置与书签本阶段是本机能力，未接入跨设备精确位置同步或全局笔记工作区。重排页码只描述当前章节和当前布局；没有建立全书页数索引。固定文字版式、DRM、书内脚本、外部资源和音视频不在支持范围。

### 资源与生命周期

XML／CSS 解压资源上限 8 MiB，图片／字体上限 32 MiB；原生桥最多同时读取 4 项、排队 64 项。资源使用当前视图随机会话主机和 manifest 白名单，路径只 URI 解码一次。文档层清理活动内容，书籍 iframe 禁止脚本，原生 WebKit 内容规则拦截网络子资源。

退出时先保存最近文字位置，再卸载视图、取消排队读取，等待已开始的资源请求结束，最后释放文档租约。保存偏好失败不会阻止书库进度回调或资源释放。设置更新防抖并串行应用，以避免连续调整字号与位置恢复相互覆盖。

EPUB.js 的 URL 辅助类对自定义协议会获得 `origin = "null"`，而 spine 跳转索引使用 manifest 相对路径。阅读壳为每本书单独修正原点，并把核对后的归档路径映射回原始 manifest href，解决首次 OPF 加载与仅有 href 的首次打开／目录跳转。第三方主脚本保持原始字节，未全局改写 URL 或放宽来源检查；有专门的实际引擎回归覆盖这两个问题。

## 已运行的验证

环境：Linux、Flutter 3.44.9、Dart 3.12.2。测试使用内存数据库或单次测试临时目录，先释放 UI、文档、后台任务与数据库，再清理目录。系统提供 SQLite `.so.0`，本轮通过临时链接暴露测试所需的 `libsqlite3.so`；未把这个环境适配提交进仓库。

| 验证组 | 结果 | 关键覆盖 |
| --- | --- | --- |
| 文档与应用数据流 | 59 / 59 通过 | 17 项新文字 EPUB、2 项资源转发／会话撤销，以及 40 项原图片 EPUB、并发、范围缓存和远程准备回归 |
| 原生包 Dart 测试 | 36 / 36 通过 | 资源会话隔离、路径转义、大小与 MIME、并发队列、关闭等待、设置边界，以及原插件回归 |
| 阅读器与持久化最终组合 | 37 / 37 通过 | 12 项新状态、13 项新界面／应用集成、11 项原偏好与1项真实文字 EPUB 能力约束测试 |
| 既有应用定向回归 | 139 / 139 通过 | 原阅读来源、目录入口、离线副本、远程格式、书库界面、资料整理、Kindle 和文件菜单 |
| 实际远程文字 EPUB 与离线重开 | `remote_formats_test.dart` 6 / 6 通过 | 新增真实 EPUB 从远程注册、准备、资源读取、整册下载到禁用远程后本地重开的完整链路 |
| 最后四项定向断言 | 4 / 4 通过 | 文字书能力约束、外挂核验零读取、存储失败仍更新进度、设置防抖；其中部分属于上面的最终组合，未重复累计 |
| Dart 静态分析 | 无问题 | App、core、library、documents、application、editorial_native |
| JavaScript 语法与固定资源摘要 | 通过 | 自有 host 与开发测试脚本的语法；官方 EPUB.js 原始文件摘要及许可资源 |
| 实际 EPUB.js 包的无浏览器桥接回归 | 通过 | 真正的 Book／Spine／XML 解析；首次 OPF、href 定位、Unicode／转义路径、内部链接、CFI 设置交接与外部原点拒绝；布局使用替身 |

这些分组中存在重复测试，**不相加宣称唯一测试总数**。

远程文字测试的 EPUB 包含两章 XHTML、导航、CSS、插图，以及 4 MiB 未压缩的无引用资源。在线准备与资源读取传输量小于整书 50%；图片校验回调次数为零。完整下载成功后禁用远程 `stat/open/read`，使用新文档实例读回同一 fingerprint、PageId、正文、CSS 和图片，远程计数保持不变。

### 可复跑的应用检查

在已有 Flutter 与系统 SQLite 测试依赖的环境，从 `apps/comicnotes` 执行：

```sh
flutter test --no-pub --reporter expanded \
  test/epub_reader_state_test.dart \
  test/reader_preferences_store_test.dart \
  test/epub_reader_screen_test.dart \
  test/text_epub_capabilities_test.dart

flutter test --no-pub --reporter expanded test/remote_formats_test.dart

flutter test --no-pub --reporter expanded \
  test/reader_editorial_launcher_test.dart \
  test/reader_source_test.dart \
  test/offline_replica_test.dart \
  test/remote_formats_test.dart \
  test/library_views_test.dart \
  test/editorial_guidance_test.dart \
  test/editorial_dialog_test.dart \
  test/editorial_session_test.dart \
  test/editorial_offline_session_test.dart \
  test/kindle_epub_test.dart \
  test/library_file_actions_test.dart
```

139 项回归完成后又给远程格式文件新增了一项端到端测试，所以之后重新运行最后一个组合的测试数会增加一项。

从仓库根目录执行静态检查：

```sh
dart analyze packages/comicnotes_core packages/comicnotes_library \
  packages/comicnotes_documents packages/comicnotes_application \
  packages/comicnotes_editorial_native apps/comicnotes
node packages/comicnotes_editorial_native/test/epub_browser_test.cjs --preflight
node packages/comicnotes_editorial_native/test/epub_bridge_test.cjs
git diff --check
```

## 体积与尚未完成的设备验收

官方 EPUB.js 原始压缩脚本为 **223,875 字节**，SHA-256 为 `06eae15745107b4aa508c95538275251f69bfb9f1175621fc458d9f42ed082d4`。加上阅读壳和许可证，打包的静态阅读资产共 **265,035 字节（约 259 KiB）**，另有少量 Dart／Swift 桥接代码。没有新增 Dart 运行时依赖、浏览器内核或中文字体。静态资产大小不能替代同架构 Release 构建的实际安装包增量。

当前环境没有 Apple SDK 或 Swift 编译器。可选 Chromium 渲染测试也因环境拒绝浏览器启动所需的 socket，未进入测试页面。这两项均未记为通过。Dart 界面测试使用原生视图替身；JavaScript 路径检查不等于实际排版验收。

合并前需要在包含本次代码的 Mac／iPad 构建中检查：

1. 原生编译、插件注册和首次加载；本地与网盘的章节、CSS、图片、普通字体及 IDPF 混淆字体。
2. 字号、行距、页边距、分页／滚动切换、Mac 窗口缩放和 iPad 分屏后的文字位置恢复。
3. 目录锚点、书签、重新启动续读、系统选择与复制、键盘和触控；有从右向左阅读顺序的样书。
4. 加载中退出、来源断开、断网读已下载副本，以及 WebKit 进程回收后的重试。
5. 普通图片 EPUB 的漫画翻页、笔记和稳定页面标识；同架构 Release 安装包增量与实际峰值内存。

[使用指南](../guide/epub-reading.md) · [第三方资产来源与许可](../../packages/comicnotes_editorial_native/assets/epub/README.md)
