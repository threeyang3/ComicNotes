# 原生章节与资料整理：2026-11-11 验证记录

本记录只描述 2026-11-11 恢复、接入并修复后的工作树验证。恢复文件中保存的 2026-11-10 历史日志不作为本轮通过证据，也不把本轮 Linux 测试等同于 Apple 平台验收。

## 基线与状态

| 项目 | 本轮记录 |
| --- | --- |
| 项目 | 漫笺 / ComicNotes |
| 代码基线 | `main`，`a7e7b222aa30406cdf85f8b2b5e46cf170b70cb1` |
| 数据库版本 | schema 31 |
| 工作范围 | Apple Vision 通道、章节与候选审核、资料编辑、修订与草稿、现有章节同步接入、JSON 交换、macOS CBZ 新副本 |
| 提交目标 | Draft PR；本记录不代表已合并、已发布安装包或完成真机验收 |
| 本轮测试主机 | Linux；Flutter 3.44.9、Dart 3.12.2、Swift 6.0.3 |
| Apple SDK / 真机 | 未提供，未跑 Apple SDK 类型检查、链接、Mac/iPad 运行或实际 Vision 识别 |

原生代码以共享 Darwin Flutter 插件接入现有 CocoaPods 流程。运行时只使用 Flutter 与系统能力，没有引入 MangaTag 可执行程序、Python、Qt、Tesseract、额外 OCR 模型或 PDFium。Python 仅用于开发阶段的 writer 测试夹具。

用户操作与实际限制见[章节、资料与文字识别](../guide/metadata-and-chapters.md)。原生接口、资源边界和坐标契约见[插件说明](../../packages/comicnotes_editorial_native/README.md)。

## 本轮自动验证结果

| 测试组 | 结果 | 组成与范围 |
| --- | --- | --- |
| 数据库 | **86 通过** | 整理模型 7、整理目录／修订 29、既有数据库回归 50 |
| 同步 | **26 通过** | 坚果云 17、WebDAV 9 |
| 原生 Dart 通道 | **14 通过** | 能力查询、请求参数、边界、取消、旧响应、串行任务与临时副本清理 |
| Swift writer / publisher | **37 通过，0 跳过** | 实际 writer 代码编译执行，包含 1 GiB 合成文件 |
| 阅读器 | **80 通过** | 既有阅读器 75、新增整理接入 5 |
| 应用整理会话 | **23 通过** | 整理会话 13、离线会话 2、导出资料回读专项 8 |
| 应用窗口／入口 widget | **10 通过，0 跳过** | 360 宽 macOS 主题／390 宽 iOS 主题的 widget 测试，非真机运行 |

已确认的前五组共 **243 项通过**；加上会话 23 项与 widget 10 项，本表共 **276 个唯一测试用例通过**。会话组的 13 项、2 项和新增 8 项只计一次；阅读器入口 1 项归入阅读器新增组，不重复计入 widget 组。此处是定向回归集合，不表示仓库全部测试或全部平台构建都已执行。

原生 Dart 文件与应用整理相关文件分析通过。Widget 测试覆盖窄窗口、章节／JSON 路由退出、旧草稿确认、删除书目后的状态、填空保护，以及模拟 OCR 的日语选择、框选、旋转和取消后的迟到结果。`ComicNotesEditorialPlugin.swift` 与 `VisionTextService.swift` 的 Swift 语法解析通过；语法解析不会检查 Apple SDK 符号是否存在，也不能代替 CocoaPods 构建或 Vision 执行。

提交前合跑四个应用整理测试文件共 33 项通过，即上表会话 23 项加 widget 10 项，不额外累计。最终相关分析无问题，33 个变动 Dart 文件的格式检查无需改动，差异检查通过，`pubspec.lock` 未变化。

### 测试数据隔离

验证遵循仓库 [AGENTS.md](../../AGENTS.md)：数据库使用内存或专用临时目录；漫画、输出副本和测试夹具位于临时工作区。文档、数据库及后台任务结束后清理临时文件。测试不使用日常应用支持目录，也不对用户原漫画或真实网盘内容执行写入。

## 可复核的实现与回归点

### 章节身份、修订与保存

[整理模型](../../packages/comicnotes_database/lib/src/editorial_model.dart)和[数据库接入](../../packages/comicnotes_database/lib/src/sqlite_editorial_catalog.dart)复用现有 `DocumentId`、内容指纹、页面身份及章节缓存。人工章节关联稳定页面 ID／资源名，并在保存与导出时解析当前文件页序。不能通过相同标题、相同页数或未经核实的印刷页码绑定新文件。

schema 31 增加 `document_editorial_state` 与 `document_editorial_drafts`，按文档与内容指纹保存正式状态和草稿。正式保存校验修订和共享资料的预期值，再在现有书库事务中写入；过期会话不能覆盖新修订。并发版本保留到用户比较并明确确认，不按到达顺序丢弃另一份人工编辑。

测试覆盖模型往返、字段校验、草稿、明确清空、冲突、旧内容保留、页面锚点核验、目录投影和既有书库回归。用户缺少本地页面映射时可以改资料，但不能借编辑入口制造未验证章节。已有完整数据库备份路径会保留新增表及草稿；这不等于已经用真实旧书库完成 Mac 升级验收。

### 资料作用范围与来源

系列名、原文名、作者和系列简介更新现有系列字段；卷册名称与卷号更新现有卷册；版本标记更新当前文档。补充别名及其他扩展资料保存在当前文档的内容修订中，**补充别名不改写全系列别名集合**。日版出版社／ISBN／单行本日期与当前版本字段分开保存。

[入口来源映射](../../apps/comicnotes/lib/features/editorial/editorial_entry.dart)只提供已关联并缓存的 Bangumi 系列资料，再与文件内嵌资料一起供用户比较。补全只写空缺项，明确编辑或清空的值优先。来源是系列时，不把其出版社、日期或 ISBN 当作当前卷册版本的事实。本轮没有新增自动 NDL 查询或后台资料抓取。

### 同步与阅读器

CBZ／EPUB 的人工目录和整理修订继续使用现有坚果云／WebDAV 路径，没有另建同步服务。旧 `manjian-chapters-$device.json` 保留六元组格式；新增可选伴随文件 `manjian-chapter-edits-$device.json` 承载整理修订。旧载荷不应抹掉人工目录，损坏载荷应被原子拒绝，同内容修订按因果关系合并并保留并发分支。

PDF 等其他格式的扩展资料与人工目录目前只保存在本机和完整 JSON；系列、卷册、版本字段仍沿用现有组织同步。草稿不参加章节同步，完整数据库备份保留草稿。

[阅读器整理接入测试](../../packages/comicnotes_reader/test/reader_editorial_integration_test.dart)核对保存后的目录导航、内容身份和原生目录的优先规则。未设置人工覆盖时使用当前打开文件的目录，不能让过期导入缓存遮蔽新文件目录。此类目录更新不重建笔记或阅读进度身份。

### OCR 与候选审核

[原生 Vision 服务](../../packages/comicnotes_editorial_native/darwin/Classes/VisionTextService.swift)按需执行单页／选区识别，查询系统实际语言和 revision，每次使用一个明确支持的语言。输入编码上限 32 MiB，源图上限 64 Mi 像素、单边 65536，ImageIO 下采样最长边 2400。Dart／Swift 单任务串行，取消后丢弃已取消结果。

坐标经过 EXIF 方向标准化、用户顺时针旋转和选区裁切，再把 Vision 的选区内左下角坐标转回**完整旋转预览的左上角归一化坐标**。`coordinateSpace` 为 `normalized-top-left-displayed-page`，不是笔记的永久页面锚点。Dart 测试验证传参和返回值校验；实际像素对齐仍待 Apple 设备测试。

[章节候选逻辑](../../apps/comicnotes/lib/features/editorial/chapter_candidates.dart)把识别文本和文件名转为待审核候选。带印刷页码的目录候选必须人工指定文件起始页，才允许加入。没有全书 OCR、自动页码偏移推断或自动覆盖人工目录。

### CBZ 新副本

[CBZCopyWriter](../../packages/comicnotes_editorial_native/darwin/Classes/CBZCopyWriter.swift)的本轮测试直接编译并运行 Swift 实现，覆盖：

- 原图字节、资源顺序、未知 ComicInfo 节点以及封面、DoublePage 等页面属性保留。
- 字段省略／明确清空、目录保留／明确清空、损坏归档与 XML、重复路径、数据描述符、ZIP64 扩展拒绝。
- 源文件只读、不跟随符号链接、打开后 inode 核验及纳秒级 mtime/ctime 变化检测。
- 输出独占创建、多个任务争用同一目标时不覆盖或误删获胜文件。
- 暂存写入、发布取消、读回校验与失败清理。

写入以 512 KiB 块复制原 ZIP 本地记录，再改写相应中央目录元数据，不解码或重编码图片。它支持小于 4 GiB 的 ZIP32、stored/deflate，以及不超过 1 MiB 的受支持 ComicInfo XML。ZIP64、加密、多磁盘、自定义根命名空间等不受支持。章节最多 4096 个且要求平面结构。

最终发布通过目标目录中的临时副本、分块回读校验及不覆盖目标的硬链接原子提交完成。**目标文件系统不支持硬链接时会失败**，没有覆盖式回退。新文件不会自动替换书库来源、原文件、笔记锚点，也不会自动上传网盘。

[应用会话](../../apps/comicnotes/lib/features/editorial/editorial_session.dart)还负责重新打开新副本，核对指纹、页面身份和目录，并检查预览之后来源或编辑内容是否发生变化。[导出资料回读专项](../../apps/comicnotes/test/editorial_copy_metadata_test.dart)验证显式编辑字段、GTIN、日期、Manga／阅读方向、单个来源链接及明确清空的语义，允许 XML 的 CRLF 规范化；字段丢失、清空未生效或整段 ComicInfo 缺失时丢弃副本。

## 1 GiB 合成文件的本次结果

| 指标 | 结果 |
| --- | --- |
| 源文件字节数 | 1,073,788,950 |
| 输出文件字节数 | 1,073,789,230 |
| writer 用时 | 3.955 秒 |
| writer 进程峰值 RSS | 25,984 KiB |
| 取样方式 | `os.wait4` 获取实际 writer 子进程的资源统计 |

该数值只对应本轮 Linux 主机上的一个合成 CBZ 与这次运行。RSS 排除了 Swift 编译器、Python 夹具和其他并行任务；它是 **writer 进程**的峰值，不能代表 Flutter 应用、Vision OCR、真实漫画或 Mac/iPad 的内存表现。时间受文件系统、缓存和主机负载影响，不作为性能承诺。

原始本轮 JSON 日志保留在执行工作区，没有作为产品数据或仓库固定基准提交。历史恢复日志中的 1 GiB 时间／内存数据不引用为本轮结果。

## 复跑入口

先在仓库根目录准备锁定依赖与匹配工具链。Flutter 命令使用 `CI=true FLUTTER_SUPPRESS_ANALYTICS=true`。下表的命令应在指定工作目录执行；`flutter` 与 `swiftc` 需位于 `PATH`。

| 工作目录 | 命令 |
| --- | --- |
| 仓库根目录 | `flutter pub get --enforce-lockfile` |
| `packages/comicnotes_database` | 下方列出的 8 个 Dart 测试文件 |
| `apps/comicnotes` | `flutter test --no-pub test/nutstore_sync_test.dart` |
| `packages/comicnotes_sources` | `dart test test/webdav_storage_source_test.dart` |
| `packages/comicnotes_editorial_native` | `flutter test --no-pub test/native_editorial_test.dart` |
| `packages/comicnotes_reader` 与 `apps/comicnotes` | 下方列出的阅读器 80 项定向集合 |
| 仓库根目录 | `python3 tools/test_native_editorial_writer.py --large` |
| `apps/comicnotes` | `flutter test --no-pub test/editorial_copy_metadata_test.dart test/editorial_session_test.dart test/editorial_offline_session_test.dart --reporter expanded` |
| `apps/comicnotes` | `flutter test --no-pub test/editorial_dialog_test.dart --reporter expanded` |

数据库的 86 项来自以下定向集合，不是整个数据库包的全部测试：

```sh
dart test \
  test/editorial_model_test.dart \
  test/editorial_catalog_test.dart \
  test/sqlite_library_catalog_test.dart \
  test/sqlite_library_sync_test.dart \
  test/schema_migration_test.dart \
  test/publication_title_test.dart \
  test/series_publication_status_test.dart \
  test/sqlite_library_summary_queries_test.dart \
  --reporter expanded
```

本轮 Linux 的系统 SQLite 库缺少 `libsqlite3.so` 名称，测试运行器在工具链临时目录提供指向系统库的链接，再以 `LD_LIBRARY_PATH` 指向该目录。正常安装 SQLite 开发库的环境通常不需要此设置；它不是新增产品运行依赖。

阅读器的 80 项由以下四次定向运行组成，不能用单个包的全量测试命令代表本轮实际范围。在 `packages/comicnotes_reader` 执行既有导航相关 8 项及新增接入 4 项：

```sh
flutter test --no-pub test/comic_reader_screen_test.dart \
  --name 'navigator|chapter|pop|volume|dismiss|layout menu' \
  --reporter expanded
flutter test --no-pub test/reader_editorial_integration_test.dart \
  --reporter expanded
```

在 `apps/comicnotes` 执行既有应用 67 项及新增入口 1 项：

```sh
flutter test --no-pub \
  test/reader_volume_transition_test.dart \
  test/reader_volume_sequence_test.dart \
  test/reader_source_test.dart \
  test/book_metadata_test.dart \
  test/ipad_document_capabilities_test.dart \
  --reporter expanded
flutter test --no-pub test/reader_editorial_launcher_test.dart \
  --reporter expanded
```

Swift writer 夹具与 Linux 支撑文件在 [tools/test_native_editorial_writer.py](../../tools/test_native_editorial_writer.py) 和 [tools/native_editorial_test_support](../../tools/native_editorial_test_support/)。不带 `--large` 时会跳过 1 GiB 样例，不能把这种运行写成“37 项，0 跳过”。

Swift 语法检查可在仓库根目录运行：

```sh
swiftc -frontend -parse \
  packages/comicnotes_editorial_native/darwin/Classes/ComicNotesEditorialPlugin.swift \
  packages/comicnotes_editorial_native/darwin/Classes/VisionTextService.swift
```

本轮同步更新了 `tools/check_comicnotes.sh` 的原生包格式、分析、测试接线，以及既有 macOS workflow 的原生包路径过滤；没有增加 job、trigger 或改变 Draft 跳过条件。本轮提交 Draft PR，不运行 CI，也没有主动派发或重跑 GitHub Actions。此状态不补足以下平台验证。

## 未执行与未实现的边界

### Apple 设备与发行验证：尚未执行

- 使用 Apple SDK 的 CocoaPods／Swift 类型检查、链接、macOS／iPadOS 应用构建。
- Mac/iPad 上实际 Vision 的语言列表、识别质量、EXIF／四方向旋转／选区与像素坐标一致性。
- 真实系统上的沙箱授权、另存对话框、系统分享、取消和关闭后的资源释放。
- 实际漫画的长时间使用、闲置 RSS、OCR 峰值与完成后的回落。
- Release 包体积、签名、公证、设备安装及真实旧书库升级／恢复流程。原需求要求 Release 增量 **≤ 15 MiB**，仍需在同一 Mac、相同配置下分别构建基线和本分支并实测；不能从源码体积、依赖声明或 Linux writer 内存推断已经达标。

### 本轮产品范围：没有实现

- iPad CBZ 写出；iPad 当前使用库内整理、OCR 与 JSON 分享。
- EPUB 原生文件导出或 PDF/PDFKit 书签与元数据重写；这些格式仅库内整理及符合条件的 JSON 侧车。
- 生成副本后自动采用新文件、自动替换原件或自动上传远端。
- 全书 OCR、后台常驻扫描、自动核定目录页印刷页码与文件页的偏移。
- 将不受支持的 CBZ 结构强制转换后写出，或在不支持硬链接的目标上改用覆盖操作。

## 参考项目与授权核对

2026-11-11 通过 GitHub 只读核对 MangaTag。默认分支 `mangatag/develop` 仍是旧 CLI 实现；原生宿主集成说明位于开放 PR #1 的 `codex/stabilize-mangatag-20261109`，当时 HEAD 为 `db85c44289dcdde2153a96256fd5950fd7bb951f`。

- [原生集成说明](https://github.com/threeyang3/MangaTag/blob/db85c44289dcdde2153a96256fd5950fd7bb951f/docs/manjian-native-integration.md)
- [Vision 参考实现](https://github.com/threeyang3/MangaTag/blob/db85c44289dcdde2153a96256fd5950fd7bb951f/comicapi/book/vision_ocr.swift)，核对 blob 为 `64ed2530286027828badd149091a38d60fa1469d`
- [MangaTag Apache-2.0 许可证](https://github.com/threeyang3/MangaTag/blob/db85c44289dcdde2153a96256fd5950fd7bb951f/LICENSE)

本轮参考能力查询、ImageIO 下采样和宿主职责划分，补充漫笺所需的明确语言选择、取消、旋转／选区及完整预览坐标映射。来源说明、许可证和 NOTICE 保存在原生插件与 Apple 资源中，不将漫笺主项目改为 Apache-2.0，也未修改、运行或合并 MangaTag 项目。
