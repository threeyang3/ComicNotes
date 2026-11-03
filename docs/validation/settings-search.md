# 全局设置、独立搜索与标签搜索

日期：2026-11-03。开发基线为 N3 提交 `ad326ac`；本记录只描述本轮设置与搜索增量，不改写 [N3 验收](notes-n3-lifecycle.md) 的历史安装、测试或 GitHub 状态。

## 已确认的产品行为

- 「搜索」是独立页面，侧栏位置在「主页」上方；默认同时搜索书库和笔记，可切换「全部／书库／笔记」。
- 用户追加确认设置应符合 Mac 原生体验：macOS 使用单实例独立 AppKit 设置窗口，以工具栏切换「通用／阅读／数据与账号」，使用系统下拉框、复选框和滑块。外观、启动页面、默认阅读及管理入口范围保持；非 macOS 或原生桥不可用时保留 Flutter 兼容页。
- 侧栏设置、macOS 菜单与 ⌘, 激活同一设置窗口；仅打开或关闭窗口不切换主页面，不丢失主界面正在编辑的笔记草稿。
- 题材标签目录的搜索位于标题下方，关键词在进入对应作品列表再返回时保留。笔记标签管理也支持搜索及点选标签，不将作品题材写入笔记标签。

## 实现与验收映射

| 用户结果 | 实现 | 直接验证入口 |
| --- | --- | --- |
| 外观立即同步应用内容与原生窗口，重启后保留选择 | `AppPreferencesStore`、`ComicNotesApp`、`NativeAppearance` 和设置桥 | `app_preferences_test.dart`、`native_appearance_test.dart`；实机核对系统深色外观 |
| 启动页仅在下次启动采用，默认阅读不覆盖系列偏好 | `LibraryScreen` 初始化、`ReaderPreferencesStore` | `settings_page_test.dart`、`reader_preferences_store_test.dart` |
| 书库与笔记分组搜索，分页及范围状态保留 | `GlobalSearchPage`、`GlobalSearchController` | `global_search_test.dart` |
| 点击命中笔记进入该条详情，原作失联也可打开 | `LibraryScreen`、`NotesGalleryState.openAnnotation` | `settings_search_navigation_test.dart` |
| 题材搜索清晰可见，键盘与导航往返可用 | `GenreTagsPage` 的外部查询控制器及页内快捷键 | `genre_tags_page_test.dart` |
| 笔记标签管理可搜索、清除并点选原标签 | `NoteTagManager` | `notes_workspace_test.dart` |
| 全局设置随整库备份，笔记独立备份保持原边界 | `LibraryBackup` 的 `app-preferences.json` 白名单 | `library_backup_test.dart` |
| 设置为独立单实例窗口，打开时保留主页面及草稿；搜索导航遵守未保存保护 | `LibraryScreen`、AppDelegate、MainMenu 及 AppKit 设置桥 | `settings_search_navigation_test.dart`、原生设置桥专项及安装版窗口检查 |

## 原生设置窗口与兼容界面

macOS 的设置使用真正的独立 AppKit 窗口，工具栏切换「通用」「阅读」「数据与账号」，每类使用系统布局与原生控件，不把 Flutter 分组页或原生材质叠层当成 AppKit 设置窗口。侧栏「设置」、系统菜单与 ⌘, 进入相同单实例；重复打开只激活已有窗口。打开／关闭设置本身不切换 LibraryScreen 的当前分区，不触发笔记草稿的丢弃流程。主动进入账号、备份或笔记管理时仍沿用其已有导航及确认规则。

非 macOS 或桥不可用时才显示 Flutter 兼容设置页；该回退页的组件布局测试不能代替原生窗口的视觉证据。原生窗口的实际截图、工具栏切换和控件类型在安装版单独核对；草稿保留及设置写入由集成组件与通道测试覆盖。

## 设置的保存与生效边界

「通用」可选择跟随系统／浅色／深色，以及下次启动打开主页、全部漫画、搜索或笔记。外观在保存成功后同步 Flutter 内容与 NSApp 外观，原生设置窗口及其他 AppKit 控件跟随同一选择；修改启动页面不强行切换当前工作区。配置写入 `app-preferences.json`，坏格式或未知枚举回退到默认值，不改变书库数据库。

原生「阅读」分类中的默认阅读方式提供页面适应、横向／纵向／连续阅读、跟随原作／左至右／右至左方向、双页、封面独立、宽页分半、分半顺序和画面亮度。值仍保存在 `reader-preferences.json`；全局默认与已有系列覆盖值分开，修改默认不会清空系列设置。亮度只作用于漫画画面，不调整系统亮度。

两种偏好存储均先完成临时文件写入与发布，再更新内存状态；失败显示错误，旧值保持。完整资料库备份包含全局设置与阅读设置；旧备份没有新增文件时仍可检查及恢复。独立笔记备份不携带应用设置，也不会改变恢复目标的外观或启动页。此轮没有增加搬移书库、清空全部资料或新的下载队列设置。

## 搜索的内容与导航边界

书库搜索覆盖已登记文件的作品名／原名、作者、卷册、文档标题、版本和题材标签。按 Document ID 去重，以对应文件为打开目标。笔记复用 AnnotationQuery 的标题、正文、标签及出处查询；未删除的孤立笔记继续参与，回收站默认排除。漫画作者等只命中书库的字段，不会让该作品的全部笔记误报为正文命中。

结果按书库与笔记分组，各自每页最多 30 条；笔记由存储层筛选后分页，不把所有笔记正文加载到界面再过滤。输入为空时显示搜索提示，没有匹配时显示明确的无结果状态。关键词、范围、各组页码和滚动位置保留在当前应用会话中；不增加持久搜索历史。搜索页本身不打开原漫画或加载摘录图片。

点击漫画复用已有阅读打开流程；点击笔记切换到笔记工作区并按稳定 Annotation ID 打开详情。来源失联的笔记不需要先读取原作。切换页面仍服从笔记未保存提醒，取消离开时保留草稿。

边界：阅读器存在未保存草稿时，从系统菜单发起搜索会先触发阅读器的退出确认；确认离开后需再次打开搜索。当前保留草稿保护，不在本轮改动阅读器异步退栈协议。

当前搜索不是漫画全文检索、OCR 或语义搜索，也不在线搜索未登记的网盘目录。来源浏览器的当前目录过滤保持原职责。

## 标签与快捷键

题材目录在标题下提供最大 600px 的搜索框，窄窗填满可用宽度；匹配忽略大小写及首尾空白。清除按钮、匹配数量和无结果说明与原有稳定标签颜色、按作品计数保持一致。根页面持有查询控制器，进入某个标签的作品列表再返回时不丢搜索词。页面只管理自己创建的控制器，外部控制器不会被意外销毁。

- 书库页面的 ⌘F／Ctrl+F 打开独立搜索；题材页内的相同组合聚焦标签搜索，聚焦时 Esc 清除查询。
- macOS「文件 → 搜索…」使用 ⌘⇧F，避免抢占页内 ⌘F。
- macOS「漫笺 → 设置…」、侧栏设置与 ⌘, 激活同一原生设置窗口；Flutter 兼容入口也支持 Ctrl+,。
- 笔记标签管理中的搜索只筛选可点选标签，不改变原标签输入或自动应用重命名；必须明确提交后才执行已有批量操作。

## 当前验证与统一验收记录

题材目录专项已实际执行：`genre_tags_page_test.dart` 共 7 项通过，组件静态分析无问题。覆盖明暗 100 标签、340×260 短窄窗口、大小写与空白、键盘聚焦／清除、外部控制器替换／销毁，以及标签筛选往返保留查询。

最终应用、阅读器与设计组件全量 **501 项通过**，含原生设置桥 8 项及外观桥 5 项。随后搜索自动聚焦与导航专项 15 项、笔记标签管理回归 8 项通过；这些是重跑的子集，不重复计数。未改动的纯 Dart 核心包沿用同分支 N3 的 239 项通过证据。252 个文件格式检查无变化，应用／阅读器／设计组件静态分析及 `git diff --check` 通过。

macOS Debug 构建成功，固定签名脚本已更新安装 `/Users/threeyang/Applications/Manjian-Test.app`，严格签名验证通过；安装版 Dart 内核与本次构建一致，凭据 helper 与既有固定签名副本一致。实际窗口确认「漫笺 → 设置…」打开独立 AppKit 窗口，三个工具栏分类正常，系统下拉框／复选框／滑块可见；关闭设置后主窗口保留原页面。未在日常库修改偏好、笔记、阅读进度或账号。

实际主窗口还验证了搜索置于主页上方，`SPY` 返回一部漫画；题材目录输入 `JUMP` 返回 4 个匹配／共 68 个标签。中文匹配、清除及标签往返由组件测试覆盖。CUA 对逗号组合键的输入不受支持，未把菜单入口验证等同于实际按键验证。

本机日志：`/tmp/manjian-settings-native-final-tests.log`、`/tmp/manjian-settings-verified-integration.log`、`/tmp/manjian-settings-tag-manager.log`、`/tmp/manjian-settings-verified-analyze.log`、`/tmp/manjian-settings-verified-format.log`、`/tmp/manjian-settings-verified-build.log` 和 `/tmp/manjian-settings-final-install.log`。实际原生窗口截图为 `/tmp/manjian-native-settings-final.png`；Flutter 明暗／窄窗预览仅证明兼容界面。交付沿用 [PR #22](https://github.com/threeyang3/ComicNotes/pull/22)，远端 CI 结果以该 PR 最新提交为准。

可复跑的专项命令（仓库根目录）：

```sh
flutter test apps/comicnotes/test/app_preferences_test.dart apps/comicnotes/test/reader_preferences_store_test.dart apps/comicnotes/test/settings_page_test.dart apps/comicnotes/test/native_settings_test.dart apps/comicnotes/test/native_appearance_test.dart --reporter expanded
flutter test apps/comicnotes/test/global_search_test.dart apps/comicnotes/test/settings_search_navigation_test.dart apps/comicnotes/test/genre_tags_page_test.dart apps/comicnotes/test/notes_workspace_test.dart apps/comicnotes/test/library_backup_test.dart --reporter expanded
```

## 设计参考

设置分组及阅读控制延续既有 [可达阅读器交互参考](https://blog.kedareader.com/posts/kedamanga-changelog/)；独立搜索入口与书库导航层次参考 [Apple Books Mac 使用手册](https://support.apple.com/en-ie/guide/books/welcome/mac)。本轮只实现用户确认的范围，没有宣称复刻其他阅读器的完整功能或数据格式。
