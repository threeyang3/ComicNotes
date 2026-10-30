# ComicNotes 性能分析

## 结论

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

Reader、app widget 测试和 `flutter analyze` 均已通过。`flutter build macos --release`
在 Flutter 3.41.4 的 `release_unpack_macos` 阶段误判 universal FlutterMacOS 架构
（`lipo` 同时报告 `x86_64 arm64`），因此本轮没有得到可运行的 release 包或 idle CPU 结论。

## 下一步

接下来需要通过可运行的 macOS profile/release 构建对真实 198 页漫画测量：冷启动到首屏、连续翻页、
反复跳页、放大/缩小、峰值 RSS、Dart heap、UI/raster P95/P99 和图片缓存。
记录导入索引和首屏图片的时间分布，并对比优化前后。Debug 构建及单次
`/usr/bin/time` 数据不替代原生 profile 结论。
