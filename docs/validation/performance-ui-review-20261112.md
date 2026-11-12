# PR #58 性能与 UI 一致性复审（2026-11-12）

复审基线：`e5b874a72373cb01773f0cadc74c5c4d92fc9878`。本轮继续更新 PR #58，不再创建叠加分支，不合并、不安装、不主动运行 GitHub Actions。

## 本轮实际审阅范围

首屏准备/预读包装、随机访问缓存生命周期、公共菜单与工具栏表面、元数据快捷入口及候选审核、数据库摘要分页接口，以及相关测试。不是全仓每一行代码或所有 Mac 原生窗口的完成验收声明。

### 性能与可靠性

1. **换卷首屏验证串行等待**：`prepareVolumeFirstScreen` 原来依次读取并解码每页。现在仅对当前可见的一页/两页并行，最多两项，不提前读其他页面。异常和取消采用非 eager-error 汇合，必须等所有已启动读取结束，调用者才能安全关闭文档。
2. **预读关闭竞态**：原 `PreparedVolumeDocument.close` 清空预读表后直接关闭底层文档，消费后的在途读取也不再被记录。现在保存共享在途任务，重复页读取复用一次操作；关闭后拒绝新请求，等待既有任务结束再释放底层。所有 close 调用共享同一清理 Future，包括清理失败结果。读取可以同步抛错或返回同步 Future，登记仍先于调用。
3. **避免包装器重建整页列表**：显式委托 `pageCount` 和 `pageAt`，不通过继承的 `pages.length`/`pages[index]` 间接物化页面列表。
4. **缓存关闭语义不完整**：随机访问缓存现在也让重复 close 等待同一任务，并等待在途长度查询和区间读取后关闭上游；不能因第二次 close 提前返回而误认为资源已释放。
5. **卷册选择器全量取回**：改用现有 `searchSummaries(query, limit, offset)`。每页 50 条加一条哨兵，输入 150ms 防抖；点击行不查库，翻页只查询目标页。原 `browseEntries`/`browseDocument` 已经使用摘要，因此这不是“移除原先每次加载页面映射”的优化，而是减少全量摘要物化、重复过滤和逐次选择查询。
6. **陈旧选择**：搜索条件一改变即清除选择，未完成筛选期间禁用操作；库内组织变更重新加载并清除选择。最后一页被删除时回到第一页。查询失败提供重试，不保留旧书目的选中状态。
7. **无效刷新和删除时重建**：仅实际保存后触发快捷入口的外部刷新，不在浏览/取消后重建整个应用。保存确认使用进入时的书目标题，避免并发删除后 build 读取 `session.entry` 抛错；保存仍执行既有身份、修订与字段重检，不能恢复已删除条目。

初次打开的远端 warming 在上一版已并行，本轮没有把它描述为新引入。`ReaderLauncher` 中旧附件迁移、进度恢复和路由创建时机保持原样；没有宣称已经消除点击到首帧的全部等待，也没有真实网络提速百分比。

### UI 一致性

- 公共桌面菜单的普通项、勾选项采用一致的紧凑最小行高和字号；保留禁用、回调、原始类型值及自定义条目。较长标签有有限宽度，字体放大允许行高增长。
- 混合工具栏的 Flutter fallback 改用统一语义色板的轻量表面，不再叠加实时 BackdropFilter。高对比度使用不透明表面和边界；原生纯控件及系统菜单/设置仍保留原策略。
- 元数据来源、目标版本与复选项改用 `CNDropdownButtonFormField`、`CNCheckboxListTile`；与应用/设置中的同类控件一致。
- 无结果/资料不足显示为中性状态，实际查询失败和身份冲突保留错误提示与阻断。没有降低字段保护或把匹配分数当自动写入依据。
- 候选列表使用同一选中色板，不再另套一层不同样式的 Material 卡片。
- 窄窗改为“候选 → 详情 → 返回候选”，详情阶段收起查询控件，减少键盘弹出后的挤压；回到同一候选保留手选字段。宽窗仍并排显示。
- 使用 `CNDialog(scrollable:false)` 给列表真实有限空间；不把固定屏幕高度放入另一层外部滚动区域。底部操作固定，空状态、错误与重试有明确位置。
- 顶栏资料入口、翻页小按钮、复制来源按钮复用现有紧凑工具栏样式与 Cupertino 图标，不改用户的主题或专属阅读偏好。

## 实际验证状态

当前执行容器有 Git/Python，但没有 Dart、Flutter 或 Apple SDK；公开下载端点也无法在容器解析访问。**本轮未执行 `dart format`、`dart analyze`、Dart/Flutter 测试、Mac/iPad 构建、真实网络计时或界面截图验收。** 远端文件/树核对和人工接口复审不能替代这些检查。没有沿用 #56 或其他旧提交的通过数。

本轮新增测试文件：

- `apps/comicnotes/test/prepared_volume_lifecycle_test.dart`：可见页上限、重复读取、取消后汇合、晚到结果、共享关闭、清理错误、连续/封面独页。
- `apps/comicnotes/test/editorial_volume_pager_test.dart`：有界查询、选择零额外查询、防抖、陈旧选择、空末页、异常重试、释放计时器。
- `apps/comicnotes/test/online_metadata_adaptive_test.dart`：深浅色、390px/键盘/字体放大、两步候选审核、人工清空、无结果与错误颜色。
- `packages/comicnotes_design/test/surface_consistency_test.dart`：混合菜单 fallback 无实时模糊、紧凑菜单行、disabled、长标题/大字体、高对比度。
- `packages/comicnotes_sources/test/cached_source_close_test.dart`：长度/区间读取期间关闭、重复关闭、共享清理失败。

`reader_rotation_widget_test.dart` 已改为实际点击菜单，而不是返回假的原生菜单索引；原旋转、稳定页面身份、批注坐标、复制像素和读取次数断言保留。上述测试均为**已提交、未运行**。

## 仍然阻止合并的事项

上轮部分原生菜单测试适配尚未全部收口。本轮已处理旋转测试，下面的旧 Mac fixture 仍需在本机逐个改用真实菜单路由并运行：

- `packages/comicnotes_reader/test/reader_turn_effects_test.dart`
- `packages/comicnotes_reader/test/comic_reader_screen_test.dart`
- `apps/comicnotes/test/reader_volume_transition_test.dart`
- `apps/comicnotes/test/library_home_test.dart`
- `apps/comicnotes/test/saved_note_views_test.dart`
- 以及仍模拟 `comicnotes/context-menu` 或把菜单当 AppKitView 的其他 fixture。

不要以跳过这些测试、删除行为断言或仅通过代码搜索代替适配。前置 #57 修改了竖向翻页与 RTL 的关系，旧动画方向断言也需依据既定行为复核。PR 继续保持 Draft，不能称为可直接合并/发行的稳定版本。

## 本机最小复测

先在隔离工作树使用项目约定的 Flutter/Dart 版本安装依赖，格式化并分析改动；测试数据使用内存或独立临时目录。然后运行：

```sh
(cd apps/comicnotes && flutter test \
  test/prepared_volume_lifecycle_test.dart \
  test/editorial_volume_pager_test.dart \
  test/editorial_quick_access_test.dart \
  test/online_metadata_dialog_test.dart \
  test/online_metadata_adaptive_test.dart \
  test/context_menu_recovery_test.dart)
(cd packages/comicnotes_design && flutter test \
  test/surface_consistency_test.dart test/apple_surfaces_test.dart \
  test/native_glass_test.dart test/dropdown_state_test.dart)
(cd packages/comicnotes_sources && dart test \
  test/cached_source_close_test.dart test/cached_range_coalescing_test.dart \
  test/cached_random_access_data_source_test.dart)
(cd packages/comicnotes_reader && flutter test test/reader_rotation_widget_test.dart)
```

完成旧 fixture 适配后再运行 `bash tools/check_comicnotes.sh` 与 macOS 构建。真实验收重点为：菜单取消后立即操作、资料查找与分页、变更条件/删除后的选择、390px/键盘/大字体布局、换卷取消/快速退出/失败、同一本漫画冷/热缓存点击到首帧的计时。

## 不变的安全边界

没有改动 schema、账号授权、同步协议、原始漫画或个人数据。没有修改身份抽样的字节/请求上限，没有增加整本下载、整库预读、跨书目共享原始字节或更大的缓存。字幕/目录/元数据读取仍遵守原有来源和身份验证，不能为了响应速度静默丢弃。
