# 菜单恢复、卷册资料入口与打开路径优化：开发验证记录

基线：PR #57，`f4cd67ae8a659510a58c647f4cd803516b5b6a4c`。本轮是增量开发，不合并、不安装、不使用日常书库数据、不派发 GitHub Actions。

## 实现与审阅范围

### 输入恢复

`showLibraryContextMenu` 被主页、全部、单本、书架及部分列表菜单共用。过去只有笔记页改为 Flutter 菜单，其他入口仍可能进入 `NSMenu` 的嵌套事件循环；`CNNativeGlass` 和笔记筛选还存在独立的原生菜单转换路径。

本轮让通用应用菜单使用 Flutter 路由；玻璃组合中包含菜单时整体回退到 Flutter，笔记筛选复用同一个 popup 组件。系统菜单栏、原生设置窗口和纯按钮/滑杆保持原有机制。此选择规避的是跨事件循环、指针释放和原生跟踪状态这一风险类别，**不是已在用户机器抓到故障栈的结论**。

菜单的重入锁按 Navigator 隔离，并在选择、取消及异常的 finally 中释放；macOS 菜单取消不保留淡出动画屏障。回调与打开时的条目一起固定，背景重建不把旧菜单值交给另一个卷册的新回调。菜单动作执行前释放呈现锁，不使用延迟定时器抢回焦点。

### 卷册资料

新增显式 `EditorialAccessScope` 和顶栏「卷册资料」入口。通过一个可搜索的卷册选择器进入在线匹配或完整整理器。在线匹配采用现有稳定书库身份的快照，不调用漫画打开函数；没有身份/页数时明确拒绝并提示先正常打开一次。

抽取原离线整理所用的 catalog document，完整整理入口也复用它，避免两套快照模型。匹配采用后另行确认保存，失败保持草稿。复用既有 EditorialSession 修订与字段保护，没有改写原漫画、数据库 schema 或同步协议。

### 打开路径性能

1. 随机访问缓存对部分命中的请求按连续缺块合并，不再因为一个块已命中，就让其余连续块分别请求。保持最多四块一批、原 256 KiB 块和 32 MiB 总量，取消调用者不破坏共享请求；文件长度查询加入同请求合并和失败可重试。
2. 远端 EPUB 的外挂查找与文件解析并行，沿用 CBZ 已有并行方式。最终仍等待并校验外挂，不因慢网而静默丢掉目录或元数据；严格目录刷新继续执行前后版本校验。
3. 快捷在线资料匹配不再经过漫画读取/解码，仅点击检索后访问书目 API。

没有加入整本预下载、跨文档共享原始字节或更大的缓存。远端身份抽样模块及其硬限额未改。**ReaderLauncher 中原有的旧笔记附件迁移、进度恢复和首屏准备流程仍保留，本轮没有宣称已移除这些等待。**

## 验证状态与合并阻断项

当前执行环境没有 Dart、Flutter 和 Apple SDK。**没有运行 formatter、analyzer、Dart/Flutter 测试、macOS 构建或真实百度/其他网盘计时**；不能沿用 #56 的 1186 项通过数，也不报告任何提速百分比。本轮完成的是源代码审阅、接口核对及远端提交准备。

新增/更新测试覆盖：
- 主页/全部反复右键后立即导航，搜索输入和后续编辑对话框的焦点；
- 菜单重入、取消、重复标签、disabled、类型值、背景重建与原生玻璃回退；
- 390/1000px 卷册入口、零漫画打开、明确保存、保存失败重试及身份保留；
- 部分命中、并发重叠、有限批量、短范围、失败重试、取消和关闭；
- EPUB/CBZ 解析与外挂的并行起点、显式禁用外挂、取消后的资源释放。

**仍需完整迁移/核对旧原生菜单模拟测试。** 部分已有 Mac 专项测试用 `comicnotes/context-menu` 的模拟索引回复选中菜单；新策略不会调用该通道，这些测试必须改为点击实际菜单路由，不应简单删除断言或跳过测试。重点检查：

- `packages/comicnotes_reader/test/reader_turn_effects_test.dart`
- `packages/comicnotes_reader/test/reader_rotation_widget_test.dart`
- `packages/comicnotes_reader/test/comic_reader_screen_test.dart`
- `apps/comicnotes/test/reader_volume_transition_test.dart`
- `apps/comicnotes/test/library_home_test.dart`
- `apps/comicnotes/test/saved_note_views_test.dart`
- 其他仍模拟 native menu 索引或查找菜单 AppKitView 的 fixture。

设计包的 `apple_surfaces_test.dart`、`native_glass_test.dart` 和 `dropdown_state_test.dart` 已随策略改写；未执行这些测试。因此本 PR 必须保持 Draft，不能直接当作绿色可合并版本。

## 本机定向验证

在隔离工作树按仓库要求安装依赖后：

```sh
(cd packages/comicnotes_design && flutter test \
  test/apple_surfaces_test.dart test/native_glass_test.dart test/dropdown_state_test.dart)
(cd packages/comicnotes_sources && dart test \
  test/cached_random_access_data_source_test.dart test/cached_range_coalescing_test.dart)
(cd packages/comicnotes_application && dart test \
  test/parallel_companion_open_test.dart test/chapter_source_version_test.dart)
(cd apps/comicnotes && flutter test \
  test/context_menu_recovery_test.dart test/editorial_quick_access_test.dart)
bash tools/check_comicnotes.sh
```

先迁移不再符合菜单架构的旧 fixture，再运行全量回归和 macOS 构建，不把旧 mock 失效误认为真实鼠标验证已通过。不要触发远端 CI。

## 真实 Mac 必须核对

主页、全部、单本列表、书架、列表列头、外链、笔记筛选和阅读布局菜单：分别选择、Esc 取消、外点取消，再立即点按钮、输入搜索、使用 Cmd+F/Cmd+,、重命名、切换视图。重复快速右键，并在菜单后打开新对话框，确认焦点不被抢走。兼顾原生玻璃可用/不可用、深浅色、全屏和不同缩放显示器。

冷缓存和热缓存使用同一份 CBZ/EPUB 对照，分别记录点击到阅读界面、点击到首帧、正文 Range 请求数和正文传输量。慢网/取消/换账号/文件更新须同时回归。没有真实计时前，不能把减少请求等同于已测出的加速比例。
