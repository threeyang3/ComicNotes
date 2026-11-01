# 控件与系列识别修订 · 2026-11-01

> 本文记录前次Flutter玻璃风格版本。当前原生材质和手动系列管理见 [后续验收](manjian-native-glass-and-series.md)。

用户反馈上一版只改善书库布局，阅读器按钮、菜单仍有明显 Material 风格，且完整文件名被误作系列名。本轮范围为控件体系、原生菜单和导入元信息，不改变阅读引擎或文档身份。

## 实现

- 共用 CNGlass 控件表面：局部模糊、低对比渐变、细高光边缘；书库工具组、返回按钮、阅读工具组及居中页码条共用。高对比模式用不透明背景。属于 Flutter 玻璃风格实现，**不是 Apple 原生 Liquid Glass 光学材质**。
- Cupertino 细线图标、34px 控件、统一圆角/hover/focus；桌面勾选菜单30px行高，保留阅读布局、阅读方向、双页、分半、适配和批注功能。工具栏显示系列名，替代原始图片文件名。
- AppKit 原生菜单保留编辑/窗口/全屏标准行为；移除无功能设置、空帮助及模板子菜单。新增「文件 → 导入漫画…」及 ⌘O，连到现有导入流程。不是用 Flutter 仿画系统菜单。
- ImportTitle 分离系列、版本、卷号，支持明确的中文卷册标记、中文/阿拉伯/全角数字及 Vol./Volume/V 标记。版本位于卷号前后均可。不同卷自动复用同名系列，卷册仍有独立 DocumentId 和 PublicationId。含数字的书名或不明确命名不猜测拆分；不做作品别名映射。
- 例如 `我内心的糟糕念头（台版）第01卷.cbz` → 系列 `我内心的糟糕念头`，卷册 `台版 · 第 1 卷`。网盘添加对话框对可识别卷名使用同样的系列建议，仍可编辑。

## 日常资料修正

先退出应用并将 SQLite 一致性备份写入 `~/Documents/Manjian Backups/before-glass-series-20261101-201613`。本次只修正已有 series.title、publication.title/number/sort_order，未改 Document/Page/Replica、阅读进度、笔记或漫画文件。逐表断言通过，integrity_check 为 ok。保留用户当前第10/160页（不是恢复为上一轮第6页）。

## 验证

- 应用、Reader、design 的128项相关测试通过。包括明暗、800px书库、阅读布局与键盘、批注及生命周期。
- 新增导入解析边界测试，以及真实 SqliteLibraryCatalog 上连续导入两卷的界面测试：共用一个 SeriesId、两个独立 DocumentId、卷序1/2与版本文字保留。
- 后续补充版本后置和 `Rev2` 不误拆回归；解析与应用组件11项复测通过。
- 静态分析通过，macOS正常入口 Debug 构建、安装副本签名检查通过。未触发 CI 或推送。
- 最终安装版原生实机核验：文件菜单实际打开系统选择器并取消；系列详情显示修正卷册名；阅读器第10页、分组玻璃工具栏、紧凑阅读菜单均已观察。关闭菜单后留在第10页，复核阅读身份和记录未变化。
- 设计参考：[Apple Materials](https://developer.apple.com/design/human-interface-guidelines/materials)，将玻璃用于控制/导航层，漫画图像保持原色。

本轮临时证据日志：`/tmp/manjian-glass-final-tests.log`、`/tmp/manjian-series-final.log`、`/tmp/manjian-glass-analyze.log`、`/tmp/manjian-glass-build.log`。此前阶段验收记录为历史快照。
