# 系列背景候选选择器 · 2026-11-19

基线：`main` / `8f0ac0ab832c9ab6087761fa649062b485e65f73`。分支：`codex/series-artwork-picker-20261119`。

## 实现范围

本轮在已有独立作品背景功能上补齐候选选择、真实阅读页预览、显示位置及来源保存。

| 部分 | 本轮行为 |
| --- | --- |
| 本地图片 | PNG、JPEG、WebP；选择后先预览，点击「应用背景」才写入；关闭、取消或失败保留原背景 |
| 在线候选 | 展开「查找漫画横图」，明确点击「搜索横幅」后检索 Kitsu 漫画条目；手动核对候选并选择，没有自动匹配或替换 |
| 显示方式 | 自动封面、自选图片、柔和渐变；图片支持铺满裁切、完整横幅及水平／垂直位置 |
| 超宽图 | 新选图片宽高比达到 2.6 时，默认完整显示并靠上；用户仍可切换模式 |
| 预览一致性 | 预览和阅读首页共用 `SeriesDetailHeader`、简介及 `SeriesCinematicHero`，按实际内容宽度布局后等比例缩小；自动封面与渐变有真实区别 |
| 本机保存 | 独立受管图片；显示设置不改写图片，来源只保存提供方、标题、条目标识和公开链接 |
| 原有数据 | 背景与作品／卷册封面、作品资料、阅读进度、笔记分别保存；不因背景选择改动这些记录 |
| 兼容及备份 | 读取原 v1 背景清单，写入 v2 显示／来源清单；继续使用整库备份 v3，支持图片、位置、来源和无图片的渐变设置 |

没有增加第三方运行依赖。没有引入常驻后台任务、定时抓取、动态取色或新的模糊效果。AniList、自动借用动画图片及批量图片采集未纳入本轮。

## 性能与失败处理

| 边界 | 实现 |
| --- | --- |
| 搜索时机 | 打开详情、打开编辑器、展开检索及输入文字不发起 Kitsu 请求 |
| 搜索范围 | 最多 12 个候选；只使用漫画横幅，不把普通封面当作在线横幅结果 |
| 网络体积 | JSON 最多 512 KiB；单个缩略图最多 2 MiB；选中的在线背景最多 8 MiB |
| 网络并发与超时 | 最多 3 个请求；预览队列限制并发，给选中图片留出位置；15 秒总期限涵盖连接、跳转和流式正文 |
| 缓存与取消 | 候选缩略图仅在编辑器生命周期中缓存；暂时忙碌时保留已完成缩略图；更换检索、切换背景意图或关闭编辑器会取消过时任务 |
| 持久图像 | 本地输入最多 40 MiB；原图边长／像素有界；保存最长边不超过 1600 像素的静态 PNG；显示及草稿解码限制为 1024 × 768 |
| 预览加载 | 预览的漫画封面使用缓存模式，不为装饰打开尚未缓存的漫画正文；缓存缺失时保留占位 |
| 路由初始化 | 打开设置前等待已存背景加载，避免慢磁盘下把原设置误当作自动背景 |
| 写入及恢复 | 新图片与清单成功提交后才清理旧图片；无效来源、输入错误及取消操作保留原记录 |

在线候选完成下载后，如果用户已切换为渐变、自动封面或本地图片，旧结果不会重新覆盖新的选择。无效 `Retry-After` 日期按短暂冷却处理，不启动自动重试。

损坏的可选背景清单，包括无效 UTF-8，不会阻断其余书库的备份。真实文件 IO 错误仍报告失败。备份时再次比对背景清单的原始字节，发现并发变化则要求重试，避免保存互不对应的图片和设置。

## 已完成的验证

环境：Linux 上的 Flutter **3.44.9**、Dart **3.12.2**；测试使用隔离临时目录、内存资料库、合成图片及可控网络传输，不访问日常书库。

| 测试范围 | 最终通过数 |
| --- | ---: |
| Kitsu 适配器和搜索组件 | 41 |
| 背景存储和图像绘制 | 27 |
| 整库备份及恢复 | 24 |
| 选择器、实际详情集成、深浅主题和页面布局 | 67 |
| **合计：11 个测试文件，不重复累计复跑** | **159** |

另已完成：

- `dart analyze apps/comicnotes`：**No issues found**。
- 18 个修改／新增 Dart 文件的格式检查：**0 changes**。
- `git diff --check`：通过。
- 深浅主题、窄窗口及较大字号布局检查；实际页面与预览均保留原阅读操作，装饰不拦截输入。
- 导出并人工检查下方两张 Flutter 组件截图。截图使用合成作品资料和图片，不依赖真实 Kitsu 返回内容。

最初执行备份测试时，宿主缺少 `libsqlite3.so` 的无版本文件名。测试环境通过临时目录链接到现有系统 `libsqlite3.so.0` 解决；没有修改项目依赖或系统库。初次回归发现并修复无效 UTF-8、无效限流日期及一处视觉测试的异步等待问题，相关失败用例已定向复跑通过。

### 可复用的定向命令

已通过的纯逻辑和组件回归无需在本机反复全量执行；需要复核本轮时可用：

```sh
cd apps/comicnotes
flutter test --no-pub \
  test/series_artwork_catalog_test.dart \
  test/series_artwork_search_test.dart \
  test/series_background_store_test.dart \
  test/series_background_artwork_test.dart \
  test/library_backup_test.dart \
  test/series_background_picker_test.dart \
  test/series_cinematic_background_test.dart \
  test/series_cinematic_hero_test.dart \
  test/media_library_integration_test.dart \
  test/media_library_visual_test.dart \
  test/series_workspace_metadata_test.dart
```

## Flutter 组件实绘

通过测试宿主运行真实应用组件，使用合成馆藏资料，并从 `RenderRepaintBoundary` 导出。它们展示本次代码的界面，不是 macOS 或 iPad 的原生系统实机截图。

### 深色：从阅读首页打开背景选择器

![深色背景选择器及真实阅读首页预览](series-artwork-picker-20261119/artwork-picker-dark.png)

### 浅色：从作品资料页打开同一选择器

![浅色背景选择器及真实阅读首页预览](series-artwork-picker-20261119/artwork-picker-light.png)

## 仍需真实环境验证

本轮未执行 macOS／iPadOS 原生构建，也未把新功能合并或发布为安装包。Kitsu 接口结构已对照官方文档和服务端源码；当前环境无法完成真实 Kitsu API 及 CDN 的端到端访问，因此不将离线适配器测试表述为线上联调成功。

本机只需补以下实际环境项目：

1. Mac 原生构建一次；用系统文件选择器选择 PNG、JPEG、WebP，确认取消及文件访问行为。iPad 安装验收时补触控和系统文件选择器。
2. 在实际网络下搜索少量有横幅的漫画，核对结果、缩略图、选中预览、应用及来源链接；没有结果或离线时确认本地图片和渐变入口可用。
3. 原生应用重启后检查显示方式和位置；抽查一次包含背景设置的整库备份／恢复。

PR 保持 Draft，并使用 `[skip ci]` 提交；沿用仓库既有 Draft 跳过质量作业规则，不修改工作流或手动触发 Actions。

## 接口依据

- [Kitsu JSON:API 官方文档](https://hummingbird-me.github.io/api-docs/)：公共读取、漫画检索、分页和稀疏字段。
- [Kitsu 横幅派生图实现](https://github.com/hummingbird-me/kitsu-server/blob/the-future/app/uploaders/cover_image_uploader.rb)：`tiny`、`small` 等派生图。
- [Kitsu 图片存储配置](https://github.com/hummingbird-me/kitsu-server/blob/the-future/config/initializers/shrine.rb)：当前图片域名。

[使用说明](../guide/media-library-and-cinematic-detail.md) · [已有系列工作区验证](series-workspace-20261118.md)
