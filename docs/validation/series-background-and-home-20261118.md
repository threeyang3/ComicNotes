# 系列背景与主页独立性专项复核

日期：2026-11-18（北京时间）。本轮在草稿 PR #92 的 `00d2e38a48c2fc49ced7e14140fe415dbc06cac0` 上继续修改，针对作品背景效果、原主页保留和媒体库独立性进行检查。

## 结论与实际改动

上轮将沉浸详情改成完整漫画封面与紧凑信息区时，没有保留作品图像背景。本轮补回真实图像背景，并保留完整前景封面、自然头部高度及原阅读操作。主页本身无需重写；核对源码与实际导航后，确认它仍是原来的页面，媒体库是独立入口。

| 检查项 | 最终行为与证据 |
| --- | --- |
| 作品背景 | 头部以现有作品封面作为装饰背景，右侧可见图像；横向渐变保护文字区域，底部渐隐融入页面。深浅主题均有实际像素断言和截图 |
| 漫画封面 | 前景继续完整呈现封面，保留原封面管理和用户封面策略；背景可裁切放大。头部高度仍由内容决定，长条图不会撑出巨大横幅 |
| 首次加载 | 前后两层使用同一来源、缓存和解码尺寸；首次缓存缺失测试中，来源打开、读取、关闭各一次，两层自动出现 |
| 缺图与错误 | 背景不显示占位图、准备中文字或错误文字；前景保留原提示。装饰层不接收点击，也不重复进入读屏语义 |
| 默认主页 | 默认启动项仍为 `AppStartupPage.home`，对应原 `LibraryHome`；“继续阅读、欲读清单、最近加入”及主页布局设置保留 |
| 独立媒体库 | 侧栏“媒体库”进入 `MediaLibraryScreen`，侧栏“主页”返回 `LibraryHome`；“全部”继续使用原书库 |
| 偏好隔离 | 实际 App 测试将主页设为续读聚焦、封面宽 128，再将媒体库封面设为 240；返回后主页布局、封面设置和实测卡片宽度保持，原书库宽度仍为 200 |

生产代码只修改了 [SeriesCinematicHero](../../apps/comicnotes/lib/features/library/series_cinematic_hero.dart) 与 [ComicCover](../../apps/comicnotes/lib/features/covers/comic_cover.dart)。后者增加默认开启的 `showPlaceholder` 参数，仅装饰背景将其关闭，其他调用保留原行为。

## 主页源码核对

本轮读取了远端 main、PR 基线和当前工作树中的 `apps/comicnotes/lib/features/library/library_home.dart`。三者内容一致，Git blob SHA 都为：

```text
3eb6a9ba7b62be709737c8d1dc452f9324845eb6
```

| 对照位置 | 提交 |
| --- | --- |
| main | `e3ee3c0b68017980f7a370bfb1a6b9fa8e100224` |
| PR 基线 `codex/opds-client-20261118` | `d347ad00e39d251f7a0c8d4fe2f4971fce5ff39d` |
| 本轮开始时的 PR head | `00d2e38a48c2fc49ced7e14140fe415dbc06cac0` |

[LibraryScreen](../../apps/comicnotes/lib/features/library/library_screen.dart) 仍分别按“主页”和“媒体库”构建不同组件；本轮没有修改该路由、主页、侧栏或偏好生产代码。截图和新增集成测试进一步核对了实际入口及设置隔离，而非仅根据文件名作判断。

## 背景开销与约束

- 背景内部使用与前景相同的有界布局尺寸，再缩放绘制。不会根据整个窗口宽度另申请一张大图。
- 深浅主题、DPR 1/2 的测试均确认前后层的 `ui.Image.isCloneOf` 为真，即共享已解码图像。在该 208 × 312 逻辑像素封面场景中，DPR 1 的解码尺寸不超过 256 × 384，DPR 2 不超过 448 × 640；既有全局解码上限保持不变。
- 不新增专门的背景下载、背景文件生成、在线元资料抓取、模糊滤镜、动态取色或持续动画。
- 实际增加一次背景图绘制、两层静态渐变以及一个图片订阅。这是有界的额外绘制开销，不应描述为零开销。
- 信息区最大宽度为 720 逻辑像素；渐变保护范围按实际封面和文字区域计算。窄窗优先保证文字和阅读操作清晰，背景作为较弱装饰。
- 现有 `cachedOnly` 行为继续生效；缓存缺失时不会为了背景打开漫画正文。

本轮证明的是来源复用、解码复用、尺寸边界和功能行为；尚未测量 macOS／iPad 真机帧时间或峰值内存，因此没有用测试耗时推断设备性能。

## 验证结果

环境：Flutter 3.44.9、Dart 3.12.2，Linux x64；测试使用内存数据或 `Directory.systemTemp`，先卸载界面、关闭资源，再删除临时目录，没有使用日常书库或应用数据。

**最终一次完整定向运行：83 项测试全部通过，退出码 0。** 以下六个测试文件在同一次运行中完成：

```sh
flutter --suppress-analytics --no-version-check test --no-pub \
  --concurrency=2 --reporter expanded \
  test/series_cinematic_hero_test.dart \
  test/series_cinematic_background_test.dart \
  test/media_library_integration_test.dart \
  test/media_library_visual_test.dart \
  test/cover_cache_test.dart \
  test/library_home_test.dart
```

覆盖内容包括：

- 深浅主题的真实背景像素、文字区域保护、底部渐隐，以及 DPR 1/2 的共享解码。
- 首次缓存缺失的单次来源读取、双层自动显示；无图、准备中和失败状态。
- 360／1100 宽度、普通／两倍文字大小，横图、竖图、长条图和极宽图的有界布局及阅读操作。
- 原主页三种布局、窄窗和大字号；主页、媒体库、“全部”书库之间的真实导航与尺寸偏好隔离。
- 原版别筛选、分页、经典详情切换、同一卷册续读及笔记来源身份。
- 既有封面缓存回归与四张实际 App 渲染截图；最终测试日志没有 Flutter 异常或点击命中警告。

新背景测试最初有一处测试数据构造错误，已修正为项目现有的 `SourcePageLocator` 命名参数；最终上述统一运行通过。该问题不涉及生产加载逻辑。

其他验证：

| 项目 | 结果 |
| --- | --- |
| 本轮六个 Dart 文件静态分析 | `No issues found!`，退出码 0 |
| Dart 格式检查 | 六个文件均已格式化 |
| `git diff --check` | 通过 |
| Linux debug Flutter bundle | 编译成功，退出码 0 |
| 新依赖／数据库迁移 | 无 |

构建命令：

```sh
flutter --suppress-analytics --no-version-check --verbose build bundle \
  --debug --no-pub --target-platform linux-x64 --target lib/main.dart
```

本轮的 83 项是针对最终背景和主页实现重新运行的结果。此前审查的 164 项保留在[第二轮记录](media-library-review-20261118.md)，不与本轮相加作为新的验证总数。

## 实际渲染预览

截图来自真实 `ComicNotesApp` 的隔离测试馆藏，使用原创几何封面及测试中文字体。它们验证布局与主题效果，不是实机性能截图。

### 深色作品详情

![深色作品详情：完整封面、作品图像背景、阅读与卷册操作](series-background-and-home-20261118/series-cinematic-dark.png)

### 浅色作品详情

![浅色作品详情：文字区保护与背景渐隐](series-background-and-home-20261118/series-cinematic-light.png)

### 原主页与独立媒体库入口

![原主页：继续阅读、欲读清单、最近加入；媒体库位于独立侧栏入口](series-background-and-home-20261118/home-light.png)

媒体库界面本轮没有改动，实际重新渲染并核对；保留[第二轮媒体库截图](media-library-review-20261118/media-library-light.png)，避免重复提交相同界面图片。

## 交付范围

继续更新同一个[草稿 PR #92](https://github.com/threeyang3/ComicNotes/pull/92)，基线仍为 `codex/opds-client-20261118`。未运行 GitHub Actions、未合并、未发布、未覆盖日常应用。本轮 Linux bundle 不替代 macOS／iPad 签名构建或真机测试。

[使用说明](../guide/media-library-and-cinematic-detail.md) · [第二轮性能与布局审查](media-library-review-20261118.md)
