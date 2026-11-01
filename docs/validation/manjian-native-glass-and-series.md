# 原生 Liquid Glass 与手动系列管理

2026-11-01。本机 macOS 26.6 / Xcode 27.2；仍为 0.1.0+1 arm64 Debug。当前版本已安装至 `~/Applications/Manjian-Test.app`，未提交或推送。

## 用户入口

- 打开系列 → 右上角铅笔「编辑系列」：修改名称、作者和简介，保存或取消。
- 系列详情中，卷册右侧文件夹「更改所属系列」：选择已有系列，或选择「新建系列…」后填写名称。移动的是卷册及其所有文档版本，不复制文件或重新导入。
- 自动文件名识别仍是导入默认；手动设置不会被启动时自动覆盖。重命名不自动合并同名系列，不做作品别名推断。移走最后一卷后，原系列不在书库网格显示，但不删除数据库记录/书架关系。

## 原生与兼容边界

- macOS 26+ 由公共 AppKit `NSGlassEffectView` 承载 `NSButton`、SF Symbols、`NSMenu`、`NSSlider`；通过 Flutter `AppKitView` 与独立 method channel 连接原有动作。此次不是再调整 Flutter 模糊/渐变以模拟材质。
- 覆盖：书库工具组、返回按钮、系列编辑按钮、阅读工具组和页码滑块。排序、尺寸、阅读布局、方向、单双页、分半、页面适配菜单由系统绘制。
- 系列编辑与移动使用 AppKit 原生 sheet、文本框及下拉选框；空的新系列名不保存。系统亮度及材质由 AppKit 控制。
- 书库主体、漫画渲染、侧栏和其他尚未替换的对话框仍为 Flutter；没有声称整个软件已重写为 SwiftUI/AppKit。旧于 macOS26 的系统走原有兼容控件和编辑表单，未做旧系统实机验证。
- macOS27 专有的 interactive glass 属性未调用，本机26.6不支持。只使用已验证的26.0公共材质接口。
- API 依据：[NSGlassEffectView](https://developer.apple.com/documentation/appkit/nsglasseffectview)、[contentView](https://developer.apple.com/documentation/appkit/nsglasseffectview/contentview) 与本机 SDK 公共头文件。真实原生材质的深色表现取决于其下方内容，不人为增加蓝色高光。

## 数据和实现

- LibraryCatalog 增加 saveSeries / movePublication。SQLite 重命名只更新系列信息；移动在事务中建立目标系列并更改 publications.series_id；不改 DocumentId、PublicationId、PageId、原文件、replica、进度或笔记。
- 编辑入口重读最新系列并刷新详情；移动完成返回书库。旧系统表单同样调用这两项操作。
- 备份：`~/Documents/Manjian Backups/before-native-glass-20261101-202948/comicnotes.sqlite`。
- 日常库核验：未保存测试性的名称/作者/简介或移动现有卷册；原生翻页测试10→11→10后，除最后阅读时间外，series/publications/documents/document_pages/reading_progress/annotations/document_replicas与备份逐行一致。integrity_check为ok。

## 验证证据

- 146项 app/design/reader/database/library 测试通过；另新增原生桥接回归1项，验证菜单文字、勾选、禁用状态。系列编辑界面与SQLite跨重开回归证明用户可保存/取消编辑，以及移动后进度、页映射和已有笔记逐行不变。
- 原生菜单最初遇到文字包装层提取失败，已修复 Builder→DefaultTextStyle 的解析，并用桥接回归及实机排序/阅读菜单验证。
- 静态分析、Debug正常入口构建、ad-hoc签名及完整性校验通过；CoreSimulator版本告警不影响本次macOS构建。
- CUA实际窗口观察：原生书库工具组、排序菜单、系列编辑sheet、移动sheet、阅读工具组、原生滑块；原生按钮真实翻页并返回原位置。编辑/移动sheet取消后原信息不变。
- 本轮日志：`/tmp/manjian-native-tests.log`、`/tmp/manjian-native-focused.log`、`/tmp/manjian-native-analyze.log`、`/tmp/manjian-native-build.log`。单元测试默认运行兼容控件，原生控件另以平台桥接回归和真实Mac窗口核验，不能把兼容控件测试冒充全部原生测试。
