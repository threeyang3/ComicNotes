# 系列详情四页工作区与 OPDS 馆藏入口

日期：2026-11-18。以 PR #92 的 `e4bc1696a732d6319ad98effc624b3aad826bcc3` 为应用基线，依据已确认网页预览的页面分工实现；继续原分支，不合并或发布应用安装包。

## 实际实现

原有可选「沉浸详情」升级为四页作品工作区，不新增第三种详情偏好。经典详情仍是默认值；主页、独立媒体库、全部书库、书架和阅读器仍走原入口。

| 页面 | 实现 |
| --- | --- |
| 阅读首页 | 静态自动／自定义背景，完整封面，缓存作者、出版社、评分，短简介，原阅读／续读、欲读与书架操作，横向卷册，个人感受和最近3条笔记 |
| 卷册与资源 | 原资源概览、版别、排序、分页、列表／画廊、多选和管理操作；阅读页用「管理卷册」进入 |
| 作品资料 | 本机资料与来源资料分开，完整简介，原系列编辑器、出版参考及标签面板，封面和背景操作 |
| 笔记与记录 | 当前系列的笔记／书签、搜索和分页，以及原个人评价、备注、该作品阅读统计入口 |

左栏沿用 CN 侧栏组件，可折叠；窄窗改为横向导航。每次只挂载当前页，其他页的组件、控制器和监听释放；独立滚动位置通过 PageStorage 保留。阅读首页与资源页共用原版别筛选、排序和卷册锚点，资源管理多选离页后重置。

`library_screen.dart` 原系列详情抽至同一 Dart library 下的 `series_detail_screen.dart` part，保留原私有管理回调，避免复制一套操作与持久化逻辑。新增独立 shell、notes、metadata 组件，没有第三方依赖或数据库迁移。

### 兼容性与阅读身份

- 经典详情的原栏位、简介／资源位置、卷册列表／画廊及批处理路径保留。已保存「隐藏简介」在新版阅读首页继续生效。
- 阅读首页的横排封面尺寸继续单独保存；资源页沿用经典卷册布局偏好。设置说明已同步澄清适用页面。
- 元资料编辑调用原 `editSeries`，保存后留在资料页；不复制另一套编辑模型。
- 点击笔记传递原 `Annotation`，使用现有 `lookupOnly` 查阅语义，不同时传入互斥页码参数，不改写续读位置。回归以原第7页进度、目标第12页验证。
- 当前作品笔记响应既有 agent、Nutstore、iCloud 变更信号；不覆盖 SQLite AnnotationStore 的单一 `onChanged` 回调。
- 没有文件的作品仍能访问资料和笔记页；空文档范围不执行无范围查询。

### OPDS

当前所选版本已加入馆藏、宿主支持导航时，在线条目详情更多菜单增加「查看所属作品」。菜单点击、对话框返回和宿主导航分别核验当前精确 DocumentId 的入藏状态。

入口打开原所属系列，沉浸详情直接定位资源页；经典偏好仍打开经典详情。来源断连且没有离线正文时仍可管理本机已登记资料。原「打开已有馆藏」继续阅读；两种结果与回调分开，不调用阅读准备，不新建版本，不重新入藏，不迁移笔记或进度。

在线浏览、收藏、最近阅读与正式馆藏的现有边界保持；未经整理的在线条目没有自动合并或凭标题补全资料。当前版本未入藏时，不因同条目的另一版本已入藏而显示该入口。

## 开销边界

| 范围 | 约束与验证 |
| --- | --- |
| 页面挂载 | 单页 builder，无 IndexedStack 或 Offstage 常驻；切页释放旧组件，测试覆盖释放和独立滚动恢复 |
| 笔记查询 | 明确当前系列 DocumentIds；首页limit=3，完整页limit=31显示30；不调用全库count或逐文档遍历；搜索防抖180ms |
| 笔记展示 | 纯文本，不读漫画正文、图片附件或全库来源目录；父级普通重建不重复查询；删除末页最多额外一次有范围查询 |
| 资料页 | 本机资料与缓存封面；未缓存的个人Bangumi标签／状态必须显式加载；匹配和出版参考由用户主动进入 |
| 背景 | 沿用已有受管横图，最长边1600，显示解码1024×768边界；自动背景共用前景封面来源与解码，无新增模糊、取色、动画或轮询 |
| 卷册 | 原分页和懒构建保留；横排和资源列表均只构建当前页可见范围 |
| OPDS管理入口 | 精确本地文档身份查询；进入管理期间暂停目录请求兴趣；原封面缓存对OPDS/remotePages缺失正文的保护继续有效 |

这些是实现约束和测试中的调用边界，不是 macOS/iPad 真机 CPU、峰值内存或帧时间测量。原封面首次加载、主动阅读和联网匹配仍按原流程执行。

## 验证结果

- 13个相关测试文件统一运行，**118个测试全部通过**。覆盖新组件、实际集成、OPDS UI、真实截图、经典显示偏好、阅读感受、背景、Hero和偏好存储。
- 实际截图发现的浅色标题对比度已修复；最终再次运行 **9个视觉／布局测试全部通过**，覆盖四页、深浅主题、自定义背景恢复、窄窗、大字号、原主页和媒体库。这9项属于上述118项，不重复累计。
- **14个变更 Dart 文件**格式检查通过，0个文件需要再次格式化；同文件静态分析 `No issues found!`；`git diff --check` 通过。
- **Linux debug Flutter bundle 构建成功**：`flutter build bundle --debug --no-pub --target-platform linux-x64 --target lib/main.dart`。
- 四页实际路由截图逐页验证正文打开次数、在线资料服务调用次数均为0；资料编辑、原阅读跳转、版本切换有独立行为回归。

只做本地验证，提交使用 `[skip ci]`，不主动启动 GitHub Actions。该bundle不是 macOS/iOS 原生签名或发布安装包；本轮未完成真实 OPDS 服务器账号、macOS/iPad 实机性能与原生端到端验收。

### 测试文件

`series_workspace_shell_test.dart`、`series_workspace_notes_test.dart`、`series_workspace_metadata_test.dart`、`media_library_integration_test.dart`、`online_catalog_ui_test.dart`、`media_library_visual_test.dart`、`library_display_preferences_test.dart`、`library_reading_activity_test.dart`、`series_cinematic_hero_test.dart`、`series_cinematic_background_test.dart`、`app_preferences_test.dart`、`series_background_store_test.dart`、`series_background_picker_test.dart`。

数据使用内存数据库或单次测试专用临时目录。先卸载UI，关闭缓存、数据库与后台对象，再清理夹具；未接触日常书库或账号凭据。以下只保留审阅截图，不保存测试漫画副本、数据库或凭据。

## 实际 Flutter 界面

图片来自本轮应用路由，使用虚构作品、原创几何封面和隔离数据。桌面截图为Linux测试引擎中的macOS主题；窄窗为520px、字号1.5倍。用于核对布局，不冒充设备截图或性能数据。

### 阅读首页：横图、完整封面和阅读内容

![深色阅读首页](series-workspace-20261118/reading-dark.png)

![浅色阅读首页](series-workspace-20261118/reading-light.png)

### 卷册与资源

![卷册与资源](series-workspace-20261118/resources-light.png)

### 作品资料与背景设置

![作品资料](series-workspace-20261118/metadata-light.png)

### 笔记与记录

![笔记与记录](series-workspace-20261118/activity-light.png)

### 窄窗与大字号

![窄窗阅读首页](series-workspace-20261118/reading-narrow-large-text.png)

[使用说明](../guide/media-library-and-cinematic-detail.md) · [原背景与备份实现](custom-series-background-20261118.md) · [原网页参考](https://manjian-series-workspace-20261118.threeyang9.chatgpt.site/)
