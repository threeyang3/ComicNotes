# ComicNotes 性能分析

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
fixture_dir=$(mktemp -d "$HOME/Library/Containers/com.example.comicnotes/Data/tmp/reader-perf.XXXXXX")
python3 tools/generate_reader_performance_fixtures.py "$fixture_dir"
(
  cd apps/comicnotes
  flutter test -d macos integration_test/manual/reader_performance.dart \
    --dart-define="READER_PERF_FIXTURES=$fixture_dir" --reporter expanded
)
```

测量使用内存书库、笔记和阅读偏好，结果写入本次新建目录的
`reader-perf-results-*.json`。每 20 ms 采样进程 RSS，同时记录末页稳定值、
关闭后缓存字节数和源读取计数。复测时对齐 JSON 中的实际窗口尺寸和像素比例，
并避免与其他测试并发。A3 可用同一脚本比较结果，再补充真实网络及 Profile 读数。

## 下一步

接下来需要通过可运行的 macOS profile/release 构建对真实 198 页漫画测量：冷启动到首屏、连续翻页、
反复跳页、放大/缩小、峰值 RSS、Dart heap、UI/raster P95/P99 和图片缓存。
记录导入索引和首屏图片的时间分布，并对比优化前后。Debug 构建及单次
`/usr/bin/time` 数据不替代原生 profile 结论。
