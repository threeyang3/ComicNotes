# ComicNotes 性能分析

## 2026-12-13 界面交互和隔离回归

自动测试以读取次数、通知次数与界面状态作为断言。下面的数字来自内存数据库、模拟接口或合成文件。

| 操作 | 回归要求 | 测试 |
| --- | --- | --- |
| 1,000 部、10,000 卷连续读取书架快照 100 次 | 首次读取后新增 SQL 书目查询 0 次，释放后重进只查 1 次。事务中的变动在提交前不可见 | [规模测试](../apps/comicnotes/test/library_scale_test.dart)、[书库分区](../apps/comicnotes/test/library_sections_test.dart) |
| 同一校验阶段每秒上报 10 万次 | 只发送起点和 4 次更新，完成与阶段切换立即显示。进度本身不触发队列、书库或离线状态重查 | [节流测试](../packages/comicnotes_application/test/offline_verification_test.dart)、[下载队列](../apps/comicnotes/test/download_queue_panel_test.dart) |
| 阅读器连续收到 500 次边缘事件、连续缩放、双页加载失败 | 显隐计时保持稳定，缩放不重复读取页面，失败后下一帧可以重试 | [交互规则](../packages/comicnotes_reader/test/reader_interaction_policy_test.dart)、[翻页过渡](../packages/comicnotes_reader/test/reader_turn_effects_test.dart)、[阅读器](../packages/comicnotes_reader/test/comic_reader_screen_test.dart) |
| 漫笺账号待发送 501 条，第二批失败 | 第一批 500 条已确认，显示 1 条待确认。重试先核对云端，只补发缺少的 1 条。无法读取时显示未知状态，保留上次成功时间 | [账号测试](../apps/comicnotes/test/cloud_account_test.dart) |

书架缓存只复用已提交的书目行，每次仍按当前隐私权限、书架归属和筛选条件生成视图。手动添加书目只查系列资料。同步页使用最近一次核对产生的计数，退出账号或更换目标后清除对应摘要。待发送量只针对当次交换，附件与封面计数来自同步核对，均不代表实时的完整离线队列。

[设置](../apps/comicnotes/test/settings_page_test.dart)、[首页](../apps/comicnotes/test/library_home_test.dart)和[阅读器](../packages/comicnotes_reader/test/comic_reader_screen_test.dart)使用无界面的 Flutter 测试器覆盖手机、平板、桌面、放大字体及深浅主题。AppKit 通道由测试替身接收。真机触控、屏幕阅读器、持续帧率与在线网盘耗时仍需单独验收。

## 2026-12-13 目录、万卷书库与远程阅读

### 目录与书库

[目录回归](../apps/comicnotes/test/comic_discovery_test.dart)统计扫描模型读取指定目录全部历史记录的次数，不含界面重建和单卷复核。

| 操作 | 改进前 | 本轮 |
| --- | ---: | ---: |
| 1,002 条历史记录，按规则自动加入 48 卷 | 50 | 2 |
| 一组 24 个来源目录，批量确认规则 | 25 | 2 |

部分扫描仍须考虑本次未见的同卷候选，防止误入库。损坏记录保留原样，重试只读本地结果。[启动回归](../apps/comicnotes/test/scan_report_store_test.dart)验证其他目录可以独立恢复。

[万卷基准](../apps/comicnotes/test/library_scale_test.dart)在内存 SQLite 中建立 1,000 部、每部 10 卷的合成书库。每项单独预热一次，取后续五次的中位数。下表是一次本机 Flutter 测试运行的样本。除首行外都已加载条目，搜索前已建立可见文档映射。耗时不含磁盘、封面、笔记与正文查询、界面绘制。测试按结果、顺序和读取次数判断通过。

| 操作 | 中位耗时 | 检查点 |
| --- | ---: | --- |
| 读取 10,000 卷摘要 | 118.55 ms | 生成完整条目列表 |
| 自定义书架筛选 | 3.09 ms | 保留单卷加入和排除，不额外读取全库 |
| 标签与在读筛选 | 0.42 ms | 命中 100 卷 |
| 按书名、最近添加、最近阅读排序并聚合 | 11.06 / 9.65 / 10.43 ms | 每种方式均保留 1,000 部作品 |
| 连续输入 `Atlas 4`、`Atlas 42`、`Atlas 427` | 10.95 / 0.59 / 0.06 ms | 命中 1,000、100、10 卷，内存标签查找 9,000、900、90 次 |
| 同词更改大小写或首尾空格，连续 100 次 | 共 0.009 ms | 复用上一次结果，标签查找 0 次 |

[管理视图组件测试](../apps/comicnotes/test/library_home_test.dart)实际切换排序并调整窗口，断言无需再读整库，事务提交后显示新书名。[搜索测试](../apps/comicnotes/test/search_library_snapshot_test.dart)覆盖范围切换、退格、命中字段变化、标签独立存库和回滚。[隐私回归](../apps/comicnotes/test/privacy_surfaces_test.dart)确认只同步文档别名也会刷新可见笔记。

### 阅读器与网盘

- [首次打开](../packages/comicnotes_reader/test/reader_loading_lifecycle_test.dart)失败后允许重试。画面就绪才记录进度，已翻走的页面不补记。
- [双页缓存](../packages/comicnotes_reader/test/reader_page_cache_test.dart)在 1,024 次前进和后退中周期性触发内存回收，逐次检查页数与字节预算、当前双页和销毁后的释放。双并发下，被取消但尚未结束的预览仍计入后台用量。
- [模拟范围读取](../packages/comicnotes_sources/test/cached_range_coalescing_test.dart)使用 256 KiB 块和 1 MiB 内存缓存，先读 30 字节文件头再读完 1.25 MiB 文件。上游请求从 3 次降到 2 次，合计读取 1.25 MiB。[持久缓存](../packages/comicnotes_sources/test/persistent_range_cache_test.dart)命中的块先返回，相邻网盘请求失败或取消不影响它。
- [断点续传](../packages/comicnotes_application/test/offline_resume_test.dart)分段计算原格式摘要，逐块核对末尾短块及已有断点。以上通过内存、临时文件和模拟来源验证，未测真实网盘延迟、整机峰值内存或设备帧率。

### 回归范围

应用全量测试通过 2,667 项，其中包含用锁定版本的本地 QuickJS 动态库执行的 10 项脚本回归。另有 5 项需要授权开关的测试，单独启用后均通过，使用模拟回调。受影响的 9 个基础包共通过 1,177 项测试，应用和这 9 个包的静态分析通过。

[本机替换流程](development.md#维护者-mac-的原位替换)完成 macOS 通用 Release 构建校验。安装及发布工具共通过 50 项测试，其中原位交换使用临时应用包和真实 macOS 目录交换，个人签名及凭据使用模拟数据。验证未执行日常安装。

## 2026-12-12 书库、搜索和阅读

在本机用合成书库、临时压缩包和回环 HTTP 服务验证。表中时间只覆盖书架数据库操作，未计入界面重绘或磁盘同步，读取字节数只计算打开文档时的数据源请求。

| 场景 | 改进前 | 本轮结果 |
| --- | ---: | ---: |
| 读取 1,203 个不同系列的标签 | 1,203 次独立查询 | 3 次查询，每批 500、500、203 个系列 |
| 内存 SQLite 中将一个系列加入 4 个书架，再从其中一个移除一卷 | 153.4 ms | 0.31 ms |
| 打开 10,001 页的合成 CBZ | 2 次读取，共 605,613 字节 | 2 次读取，共 540,078 字节 |

书架用例包含 500 个系列，每个系列 10 卷，取预热后 5 次操作的中位数。耗时随设备和数据分布变化。自动测试检查[标签查询批次](../apps/comicnotes/test/discovery_metadata_snapshot_test.dart)和[书架操作的读取范围、共享文件和排除项](../packages/comicnotes_database/test/shelf_membership_test.dart)，不把本机时间设为测试阈值。

目录遍历改用先进先出队列。扫描时先按作品和卷号归组，再在组内比较版别。对已建立入库规则的目录，[扫描测试](../apps/comicnotes/test/comic_discovery_test.dart)用两个已登记文件、一个重复卷和一个新卷验证了 SQLite 的读取范围。扫描读取 4 个文件摘要，分别为两个候选卷查询目标系列，没有读取整库条目或整库摘要。重复卷仍需人工确认，新卷自动加入。候选卷仍会重新核对当前扫描目录的待处理项，超大目录的端到端耗时有待测量。

打开压缩包时复用已经读过的文件尾部，减少了 65,535 字节的重复读取。[ZIP 回归](../packages/comicnotes_documents/test/large_cbz_test.dart)还涵盖长注释导致 ZIP64 记录跨越读取边界的情况。[在线阅读回归](../packages/comicnotes_catalogs/test/remote_pages_document_test.dart)让 2 页传输、6 页排队，取消排队页后立即请求新页，服务端总共收到 3 次请求。真实网盘的延迟及整机内存占用尚未测量。

搜索页在 840、365 和 320 逻辑像素宽度下做了后台渲染检查，样例涵盖明暗主题、中文、日语及放大字号。[分组翻页与关键词定位](../apps/comicnotes/test/global_search_test.dart)、[正文索引错误](../apps/comicnotes/test/content_search_ui_test.dart)和[切换资料库时的笔记可见范围](../apps/comicnotes/test/privacy_surfaces_test.dart)均有自动回归。以上使用 Flutter 组件测试，未在日常安装包或移动设备上验收。

18 个工作区成员静态分析通过。17 个基础包通过 1,321 项测试。一次全量运行中离线恢复和本地模拟的 Bangumi 请求超时，串行复测通过。最终在应用目录以 `flutter test --no-pub --concurrency=3 test` 复核，2,523 项通过。默认跳过的 5 项授权测试用模拟回调单独启用后全部通过。

## 2026-11-21 iPad 9 翻页响应

iPad 9（iPadOS 18.3.1）横屏，阅读区为 1080 × 810 逻辑点，像素比为 2。两次 Profile 运行使用同一个验收入口，各自从 12 页合成 CBZ 和含 500 条模拟阅读会话的临时 SQLite 书库开始。场景为单页、整页适应和滑动翻页。

| 指标 | 基线 `d7ab322b` | 修改后 `a173ec8e` |
| --- | ---: | ---: |
| 首次移动事件到检测到滑动预览 | 34.3 ms | 30.2 ms |
| 松手到翻页稳定 | 107.1 ms | 113.1 ms |
| 同侧连点被接收 | 1 / 3 | 3 / 3 |
| 斜向起手后转为横滑被接收 | 0 / 1 | 1 / 1 |
| 收尾中连续滑动被接收 | 0 / 2 | 2 / 2 |
| 关闭前阅读会话写入 | 3 | 0 |
| 含关闭在内的阅读会话写入 | 4 | 1 |
| 单次翻页总跨度超过 16.7 ms | 0 / 8 | 0 / 8 |
| 连续操作总跨度超过 16.7 ms | 0 / 26 | 0 / 38 |

输入时间从合成事件分发起算，帧时使用 Flutter 引擎回调。每个版本采集一次，时延和慢帧比例适用于本次合成 CBZ 场景。另一个实际解码回归在 2160 × 1620 物理视口中得到 1066 × 1600 的竖页图像，并验证单页和双页预热都复用正式显示的解码缓存键。邻页预热限于下一阅读步、4 Mi 像素和一个在途解码任务。

复跑入口为 `apps/comicnotes/integration_test/manual/ipad_turn_performance.dart`。使用独立验收应用标识构建并签名 Profile 包。定义 `READER_PERF_REVISION` 记录版本。对基线源码使用同一入口，并设置 `READER_TOUCH_BASELINE=true` 记录旧版接收数。启动时传入 `--disable-vm-service-publication`，应用进入前台后才开始采样。报告写入测试应用的 `tmp/reader-ipad-profile.json`，可在移除验收包之前取回。

## 2026-11-19 正文优先与重复缩略图校验

阅读页面缓存继续使用默认 3 路并发。预览与预读合计最多占用其中 2 路，为正文可见页留出一个名额；同一页的预览转正文时共享已有请求。受控回归中，旧预读与预览仍阻塞时，新正文页已能启动并完成，最大并发保持 3。单并发配置仍串行工作。

封面缓存对最多 128 个已验证缩略图记录文件状态。每次查询仍核对文件类型、大小、修改时间、变更时间和缓存代次；状态未变化时复用校验结果。确定性测试中，同一缩略图连续 5 次查询的完整读取从 5 次降为 1 次，3 个同时查询者合并为 1 次完整读取。同大小损坏、同路径替换、缓存清理跨代次仍会重新校验。该复用只用于可重建的缩略图，不作为漫画原件、侧车或文档身份的验证依据。

PDF 的多个关闭调用共享完整释放过程，等待进行中的渲染、原生句柄关闭和来源清理；原生关闭失败时所有等待者得到相同错误，底层来源仍清理。以上三项共 82 项针对性测试通过，详见[接续改进记录](improvements-20261119-followup.md#阅读与封面)。没有测量真实网盘首屏耗时或整机内存变化，下方历史 Profile 数据保持原范围。

## 2026-11-19 远程并发与取消改进

本轮减少 115、夸克、OneDrive 同一来源中的重叠目录扫描，并让已取消的页面请求及时退出共享长度／范围读取的等待。只有尚未完成的请求可共享；完成后的下一次访问重新读取目录，因此新出现的侧车不会被漫画原件的旧版本信息遮住。未增加缓存预算，也未取消来源会话或文件版本验证。

确定性夹具中，115／夸克的三个同时调用者共享一次两页目录扫描，共发两个分页请求；OneDrive 的四个调用者共享一个目录请求。取消单个调用者不影响其他读者，取消最后一个目录等待者会停止底层请求。这些是指定并发场景下的请求数量，不是首屏时间、真实 HTTP 总流量或整机性能承诺。原有强版本分段缓存的重开行为继续通过回归。

实现、定向检查与仍需真实网络测量的边界见[本轮改进记录](improvements-20261119.md#远程读取)。本轮按用户要求暂缓实机验收和发行，不更新下方历史 Profile 测量值。

## 2026-11-09 阅读与封面调度增量

本轮增加页面读取并发预算、可释放的视口／封面需求、挂载期间复用页面结果、有界封面结果缓存，以及封面阶段的 Timeline 事件。机制、定向回归和适用边界见[作者筛选与阅读资源调度](author-filter-and-reader-scheduling.md)。这轮没有新增 macOS Profile 或 iPad 真机内存测量；下文的历史测量对应各自记录的版本，不代表新代码的整机性能。

## 书库与详情空闲排查（2026-11-02）

用户观察到停在书库或详情时发热。本轮没有复现应用持续占用 CPU，
也没有取得温度或瓦特功耗数据，不能宣称已经消除发热。
完成了两项直接减少资源使用的改动，并改用本机 ARM64 Profile 构建复测。
[Flutter 官方建议使用 Profile 模式测量性能](https://docs.flutter.dev/testing/build-modes)。

### 已实现

- 封面按控件宽度 × 屏幕倍率设置解码尺寸。2 倍屏上 52 点宽的卷册封面
  解码为 104 像素，而不是完整 440 像素缓存图；相同比例下，单张图片的
  最终像素缓冲区约减少 94.4%。详情大封面随布局重新选择尺寸。
  这不是整进程内存或 CPU 降幅，不改变漫画页面、磁盘封面缓存和源文件。
- 无底色 AppKit 控件仅创建按钮容器，不再分配未使用的 `NSGlassEffectView`。
  需要玻璃背景的工具栏保留玻璃效果；SF Symbols、系统菜单和交互保持原样。

### 实际测量

Apple Silicon / arm64 / macOS 26.6；应用窗口截图为 1600×1264 像素。
每个场景每秒抽样一次，共 8 次；Profile 两次采样时编译和测试均已结束。
累计 CPU 时间取自 `ps`，精度为 0.01 秒。

| 实例与场景 | 观测时长 | `ps` CPU 平均值 | 累计 CPU 时间增量 | 末次 RSS |
| --- | --- | --- | --- | --- |
| 改动前 Debug 实例静置 | 约 7 秒 | 0.0% | 0.00 秒 | 223.8 MiB |
| 改动后 Profile：书库 | 7.292 秒 | 0.0% | 0.01 秒 | 121.4 MiB |
| 改动后 Profile：作品详情卷册区 | 7.271 秒 | 0.0% | 0.00 秒 | 162.0 MiB |

不同构建模式、页面和进程生命周期的 RSS 不构成严格 A/B 对比，不据此报告整体内存降幅。
书库的累计 CPU 增量折算约为单核 0.14%，`ps` 的 0.0% 不表示绝对没有执行指令。
改动前 Debug 的 4 秒线程采样中，主线程、raster、I/O 和工作线程均在等待事件，
没有看到空转、持续图片解码或不断重绘的调用栈。

`IOAccelerator` 的 GPU 指标是整机共享统计：应用关闭后的 8 次平均值为 21.0%，
Profile 书库和详情场景分别为 46.25% 和 57.88%。这些不是应用独占 GPU 或功耗，
受系统合成、其他进程、GPU 调频及自动化窗口共享影响，不能推导温降或归因。
重置自动化会话后仍有较高整机 GPU 统计；进一步读取系统共享面板超时，
未能完成明确结束共享后的对照，因此没有确认“共享导致发热”。

本机临时原始记录：`/tmp/manjian-idle-before.json`、
`/tmp/manjian-idle-sample-before.txt`、`/tmp/manjian-idle-app-closed.json`、
`/tmp/manjian-idle-profile-library.json`、`/tmp/manjian-idle-profile-detail.json`。
没有在产品中添加常驻监控或诊断日志。

### 构建、回归与本机验收

- 封面实际解码尺寸、详情与原生菜单专项 18 项通过；完整
  `bash tools/check_comicnotes.sh` 476 项通过（应用层 247 项），
  193 个 Dart 文件格式检查、静态分析、`git diff --check` 通过。
- macOS Debug 构建成功。默认通用 Profile 构建的多架构校验失败，
  复现了与 [Flutter #188346](https://github.com/flutter/flutter/issues/188346)
  一致的 `lipo -verify_arch` 问题；单独验证 arm64、x86_64 均成功。
  使用标准 Xcode 命令限定本机 arm64 后，Profile 构建成功并实际运行。
- 真实深色窗口检查书库、详情、缩略图及原生排序菜单；16 个书库、版本、
  阅读进度、笔记和收藏相关表在验收前后全部不变，`integrity_check=ok`。
  当前运行工作区 Profile 应用，未覆盖安装版。
- 尚未验证：真实温度／功耗变化、结束窗口共享后的 GPU 对照、
  浅色实窗、Intel 性能及通用 Profile／Release 构建。

本机 ARM64 Profile 复现命令（仓库根目录）：

```bash
(cd apps/comicnotes && flutter build macos --profile --config-only)
app_root="$PWD/apps/comicnotes"
xcrun xcodebuild \
  -workspace "$app_root/macos/Runner.xcworkspace" \
  -scheme Runner -configuration Profile \
  -derivedDataPath "$app_root/build/macos" \
  -destination 'platform=macOS,arch=arm64' \
  OBJROOT="$app_root/build/macos/Build/Intermediates.noindex" \
  SYMROOT="$app_root/build/macos/Build/Products" \
  ONLY_ACTIVE_ARCH=YES ARCHS=arm64 COMPILER_INDEX_STORE_ENABLE=NO -quiet
```

只限定这次本机性能构建，没有修改项目发行架构、SDK 或签名配置。
产物为 `apps/comicnotes/build/macos/Build/Products/Profile/comicnotes.app`。

后续独立的[通用构建专项](validation/macos-universal-build.md)使用官方 Flutter 3.44.9
解决了上述工具链阻塞，默认 Profile／Release 均通过双架构构建与产物核对。
这不会补齐本节尚缺的温度、功耗或 Intel 真机性能证据。

## 历史：阅读路径结论

当前最重的路径是图片解码和旧版 CBZ 打开路径。用 Downloads 中的
`薰香花朵凛然綻放-TW_17.cbz`（156 MiB、198 页）运行文档检查工具，进程
报告的最大 RSS 为 250,232,832 字节（约 239 MiB），峰值 memory footprint
为 203,113,168 字节（约 194 MiB）；完成时间约 0.57 秒。这个进程同时包含
Dart VM 和 Flutter package runtime，RSS 不能直接解释为应用独有的增量。
旧实现会把 ZIP 条目的压缩数据挂在归档对象上，使打开阶段内存随 CBZ 文件大小增长。

检查结果：首末页顺序为 `001.jpg` 到 `197.jpg`，共 198 页；只读取第一页时
返回了 1,270,663 字节。换言之，为显示一张约 1.2 MiB 的页面，打开归档时
旧版本已经承担了约 239 MiB 的进程 RSS。

## 已定位热点

1. 旧版 `comicnotes_documents` 使用 `ZipDecoder.decodeStream(InputFileStream)`。
   `archive` 包在构建 ZIP 目录对象时，会把每个条目的压缩内容挂在归档对象上。
   图像虽然延迟解压，压缩后的整本漫画仍会同时保留在内存中。
2. CBZ 导入先打开归档统计页数；开始阅读时又重新打开归档，因此索引和
   压缩数据读取会重复发生。导入过程还会在应用管理目录额外复制一份原文件，
   这是磁盘空间成本，不是同等大小的常驻内存。
3. 页面访问会解压并复制所选页数据。大分辨率页面因此会叠加压缩数据、解压
   后字节和解码后的像素缓冲区。
4. Reader 原先先调用 `instantiateImageCodec` 解码取尺寸，再由
   `Image.memory` 解码同一页一次，造成重复 CPU 解码和瞬时图像内存。
5. 高质量过滤和无限制的原图解码会放大 GPU 上传、光栅化与原生图像内存成本。

SQLite 批注只在打开一本书时按书查询，当前数据量下不是首要热点。书架和
Reader 也没有批量预取所有页面的逻辑。

## 已做的改进

- CBZ 现在只解析 ZIP 中央目录，保留文件名、压缩方式、尺寸和本地头偏移；
  页面访问时才随机读取当前条目，支持 Store/Deflate、普通 UTF-8/Latin-1 文件名和 ZIP64。
  这条路径不再把整本 CBZ 的压缩内容载入归档对象。
- Reader 移除了独立的尺寸探测解码，只通过 Flutter 图片管线解码一次。
- 图片缓存解码宽度按视口宽度约两倍设置，并限制在 1024 到 4096 像素，
  避免 10K 级页面直接分配全尺寸 RGBA 缓冲区。
- 过滤质量由 `high` 调整为 `medium`，降低放大图像的过滤开销。
- 批注层与图片共用 Stack 的自然宽高比例，保持归一化选区与显示图像对齐。
- Reader 增加 Fit page、Fit height、Fit width；支持方向键、PageUp/PageDown、空格、
  Home/End 和页码滑杆。拖动滑杆只更新页码，释放后才读取目标页，避免连续解码。
- 阅读布局增加水平分页、垂直分页和垂直连续流；支持单页/双页、LTR/RTL 方向、
  封面单页规则，以及宽页逐半页切分/合并显示。宽页的前半页和后半页分别参与翻页，
  选区会在显示半页与原始整页坐标之间转换。页面和批注按原始页索引关联，双页模式
  不会复制批注数据；连续流和邻页使用惰性读取。

### F0.6 CBZ 随机读取复测（2026-10-31）

对同一份 156 MiB / 198 页样本运行 `packages/comicnotes_documents/tool/inspect_cbz.dart`：
索引阶段读取 83,180 字节；再读取第一页后累计读取 1,318,451 字节，第一页解压后
1,270,663 字节。页面顺序仍为 `001.jpg` 到 `197.jpg`。索引和首屏只请求了文件中
约 0.8% 的数据，直接确认没有顺序读取或解压整本 CBZ。

同一 `/usr/bin/time -l dart run` 测量中，旧提交 `bdc0053` 最大 RSS 为
253,984,768 字节，新实现最大 RSS 为 255,787,008 字节。该指标没有显示进程 RSS
下降，因此不作为内存改善的证据；Dart/Flutter 工具运行时占用使这次单进程对比无法
分离应用运行时基线。随机读取字节计数才是本次确认 CBZ 压缩内容没有整体驻留的依据。

Reader、app widget 测试和 `flutter analyze` 均已通过。`flutter build macos --release`
在 Flutter 3.41.4 的 `release_unpack_macos` 阶段误判 universal FlutterMacOS 架构
（`lipo` 同时报告 `x86_64 arm64`），因此本轮没有得到可运行的 release 包或 idle CPU 结论。

## A 批次阅读基线（2026-11-03）

在 `1d79424` 用 Apple Silicon、macOS 26.6 和 Flutter 3.44.9 Debug
测了 8 次开卷。测试通过 `ReaderLauncher` 打开合成 CBZ，以目标页面色带在
实际 Flutter macOS 引擎中完成栅格化为终点。16 ms 轮询和像素读回计入耗时。

| 场景 | 首屏 | 翻页或滚动 | 进程 RSS 峰值 / 关闭 1 秒后 |
| --- | --- | --- | --- |
| 本地高清 CBZ，12 张 2048×3072 | 进程首次 437 ms，重开 241／176 ms | 15 次翻页 118–185 ms | 389–409 / 353–370 MiB |
| 模拟远端，每次范围读增加 35 ms | 359／254／339 ms | 15 次翻页 67–174 ms | 389–401 / 307–359 MiB |
| 长图连续流，4 张 1536×8192 | 363／886 ms | 两次滚到下一色带 48／63 ms | 472–526 / 198–313 MiB |

本地首次索引为 47 ms，重开为 9／5 ms。8 次退出后均确认文档数据源已关闭，
退出期间没有新增源读取。本地闭卷后的 Flutter 全局图片缓存约 88 MiB，RSS 也含
Debug 引擎和采样开销。进程内重开复用系统及 Flutter 缓存，固定延迟不代表真实网盘
吞吐，三组数据适用于同条件复测。

从仓库根目录执行以下命令。先启动过一次本机测试版以创建应用容器。

```bash
(
  set -e
  fixture_dir=$(mktemp -d "$HOME/Library/Containers/com.example.comicnotes/Data/tmp/reader-perf.XXXXXX")
  trap 'rm -rf -- "$fixture_dir"' EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM
  python3 tools/generate_reader_performance_fixtures.py "$fixture_dir"
  cd apps/comicnotes
  flutter test -d macos integration_test/manual/reader_performance.dart \
    --dart-define="READER_PERF_FIXTURES=$fixture_dir" --reporter expanded
  cat "$fixture_dir"/reader-perf-results-*.json
)
```

测量使用内存书库、笔记和阅读偏好，结果 JSON 输出到终端。命令退出时清理临时样本和结果文件。每 20 ms 采样进程 RSS，同时记录末页稳定值、
关闭后缓存字节数和源读取计数。复测时对齐 JSON 中的实际窗口尺寸和像素比例，
并避免与其他测试并发。A3 可用同一脚本比较结果，再补充真实网络及 Profile 读数。

## A3 macOS Profile 复测（2026-11-03）

基线 `fa24686`，候选运行时代码 `b52ecb2`。同一台 Mac17,3
（arm64，16 GiB，macOS 26.6 25G72），Flutter 3.44.9 Profile。
测试固定起始逻辑视口为 1000×720、实际 Flutter view 为 1600×1200
像素，像素比为 2。长图路径由测试器驱动视口宽度变化，两个版本使用同一份素材。
每个版本启动独立进程，同一进程内连续重复场景，保留系统与 Flutter 的正常缓存。
本地第一轮是该进程第一次打开漫画，其余数据包含重开和重复读取。

| 路径 | 样本与动作 |
| --- | --- |
| 本地高清 | 12 页 2048×3072 CBZ，首屏、四次翻页、跳末页、退出 |
| 模拟远端 | 同一 CBZ，每次范围读加 35 ms，按本地脚本操作 |
| 长图 | 4 页 1536×8192 CBZ，微调六次宽度后跨档，滚动、布局往返和缩放 |
| 换卷与取消 | 三卷合成漫画，控制旧页和目标首屏请求的返回时刻，另做损坏首屏、取消、重试和退出 |

首屏、翻页和成功换卷以测试器采到目标栅格颜色为结束。读数包括轮询、像素读回和
界面动画。翻页样本记录目标页的读取状态，区分预读已完成、在途和尚未启动。
RSS 每 20 ms 采样，退出后继续记录数据源关闭、活动图片数以及一秒后的 RSS。
换卷的受控等待样本含 180 ms 人工等待，另有直接换卷样本用于观察实际路径。

### 五轮结果

下表为中位数（最小–最大），单位 ms。每版每条路径运行五轮，本地和模拟远端
各包含 20 次预读已完成的顺序翻页及五次预读尚未启动的跳页。

| 动作 | 基线 | A3 |
| --- | ---: | ---: |
| 本地首屏 | 182（170–185） | 184（180–234） |
| 本地顺序翻页 | 133（133–153） | 100（95–135） |
| 本地跳页 | 133（133–25507） | 100（99–148） |
| 模拟远端首屏 | 284（283–293） | 267（250–286） |
| 模拟远端顺序翻页 | 108（99–113） | 83（56–119） |
| 模拟远端跳页 | 248（244–251） | 150（149–183） |
| 长图首屏 | 417（384–453） | 401（382–419） |
| 长图滚动 | 28（24–32） | 33（26–54） |
| 长图调整宽度（含跨档） | 135（102–209） | 43（37–183） |
| 直接换卷至目标像素 | 152（152–152） | 152（102–152） |

基线保留了一次 25.5 s 的本地跳页样本，其余四次约 133 ms，原因未能确认。
表中的耗时受渲染和采样节奏影响，收益判断以可重复的解码和读取次数为主。

- 长图场景每轮解码由 **39 次降至 15 次**。六次 1 点宽度微调中，四张已加载图的
  新解码由 24 次降至 0。跨档时仍解码四张。准备和显示共用向上取整的 64 像素
  宽度档，沿用 1024–4096 的上下限；单页请求宽度最多比原策略多 64 像素，
  解码器继续限制在源图分辨率内。
- 换卷准备期间，已在途页完成后启动的旧卷预读由每轮 **5 页降至 0**。返回后
  新发起的旧页读取也是 **5 → 0**。底层范围读取由 12 次降为 2 次，
  这两次属于退出前已经发起的在途页。整个换卷路径的底层范围读由每轮
  56 次、29,709,141 字节降为 36 次、16,325,435 字节。
- 成功换卷的目标首屏在两版均只读、只解码一次。坏首屏和迟到取消仍保留当前画面。
  换卷每轮五个数据源均各关闭一次；两个版本退出一秒后的活动图片数都是 0。
  页面字节缓存仍使用 64 MiB／32 页预算，Flutter 图片缓存使用原来的限制。

进程 RSS 包含引擎和可保留的图片缓存。长图峰值中位数从 559 到 540 MiB，
退出一秒的中位数从 379 到 385 MiB；换卷峰值中位数从 270 到 262 MiB，
退出一秒从 230 到 214 MiB。两版峰值范围有重叠，这组样本不能证明
所有场景或长期使用的 RSS 都会下降。

[基线原始 JSON](validation/reader-a3/profile-fa24686.json) ·
[A3 原始 JSON](validation/reader-a3/profile-b52ecb2.json) ·
[本次素材校验值](validation/reader-a3/fixture-sha256.txt)

专项测试覆盖普通／分半复用、跨档解码、暂停后恢复以及路由退出前后的读取边界。
仓库完整检查通过 796 项测试，包含 A1 阅读位置与预览、A2 换卷与草稿，以及
笔记、查阅进度和 PDF／EPUB／MOBI 的现有回归。
Profile 验收使用本机引擎与隔离素材，远端仅测固定延迟模拟。真实网盘、正式发布版、
温度与功耗未测。

### 同条件复跑

在合成素材目录内生成一次样本。基线在 `fa24686` 的隔离工作树复制本 PR 的
`reader_performance.dart` 和 `reader_performance_driver.dart`，复用相同样本目录，
并把命令中的版本标签替换为 `fa24686`。每版单独运行，避免其他测试同时占用资源。

```bash
(
  set -e
  fixture_dir=$(mktemp -d "$HOME/Library/Containers/com.example.comicnotes/Data/tmp/reader-a3.XXXXXX")
  trap 'rm -rf -- "$fixture_dir"' EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM
  python3 tools/generate_reader_performance_fixtures.py "$fixture_dir"
  cd apps/comicnotes
  flutter drive --profile -d macos \
    --target integration_test/manual/reader_performance.dart \
    --driver integration_test/manual/reader_performance_driver.dart \
    --dart-define="READER_PERF_FIXTURES=$fixture_dir" \
    --dart-define=READER_PERF_REVISION=b52ecb2 \
    --dart-define=READER_PERF_TRIALS=5
  cat "$fixture_dir"/reader-perf-results-*.json
)
```

命令将原始 JSON 输出到终端，并在退出时清理临时素材目录。测试用内存书库与笔记，数据来自合成 CBZ。
Profile 构建用于观察阅读路径，Debug 历史数据保留在上一节。
[Flutter 性能测量说明](https://docs.flutter.dev/tools/devtools/performance)

## 下一步

接下来需要通过可运行的 macOS profile/release 构建对真实 198 页漫画测量：冷启动到首屏、连续翻页、
反复跳页、放大/缩小、峰值 RSS、Dart heap、UI/raster P95/P99 和图片缓存。
记录导入索引和首屏图片的时间分布，并对比优化前后。Debug 构建及单次
`/usr/bin/time` 数据不替代原生 profile 结论。
