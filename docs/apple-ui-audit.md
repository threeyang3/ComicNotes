# 苹果界面审查与适配

## 本轮发现

之前的主工具栏和设置已有 AppKit 接入，但并非所有局部入口都接入了相同组件。新增的作者选择、评价确认、出版参考、卷末选择等仍直接构造 Material 对话框；右键菜单和部分行内下拉也绕过原生工具栏。另有“更改所属系列”把普通 AppKit 能力与 macOS 26 的 Liquid Glass 开关混在一起，使较旧系统进入兼容路径。

这轮按入口检查了桌面与 iPad 书库、书架、作品详情、个人评价、阅读统计、阅读器、笔记、资料匹配、账号、来源、设置、同步、上传、备份和自动化界面。

## 呈现方式

| 场景 | macOS | iPad |
| --- | --- | --- |
| 普通弹出菜单、右键菜单、下拉选项 | `NSMenu`，不依赖 macOS 26 | Cupertino 操作菜单 |
| 删除、解绑、重读、换卷草稿、卷末等简单确认 | `NSAlert` Sheet，保留取消、默认与破坏性语义 | `CupertinoAlertDialog` |
| 原生设置、账号和已有表单／面板 | 沿用 AppKit 窗口、Sheet 和原生输入 | 适配的应用界面 |
| 搜索、作者多选、添加书架、资料差异、裁剪、目录与选卷 | 统一 `CNDialog` 苹果风格面板 | 同一富内容面板与 Cupertino 选择控件 |
| 单选、复选、开关、单选分段 | Flutter Cupertino 控件 | Flutter Cupertino 控件 |
| 原图缩放预览 | 保留画布专用透明 Dialog | 保留画布专用透明 Dialog |

“苹果风格”与“由 AppKit 绘制”是两件事。复杂列表、裁剪画布、漫画与笔记编辑器仍由 Flutter 绘制；本轮没有把整棵界面替换成原生平台视图。原有惰性列表、草稿保护和操作流程保留。

## 统一入口

- 菜单使用 `CNPopupMenuButton`；右键使用 `cnShowMenu`。原有类型值留在 Dart，只将位置 ID 传给原生侧，重复标题不会混淆。
- 简单决定使用 `cnAlert`／`cnConfirm`，选择、取消、默认按钮和破坏性操作分别声明。
- 简单原生输入沿用 `CNNativeForms`，新增可选 `maxLength` 校验；不静默截断输入。
- 富内容弹窗使用 `CNDialog`，统一明暗背景、字体、边界、标题和操作区。惰性列表使用 `scrollable: false`，由外壳给出有限高度，内容自己滚动。
- 下拉、列表复选／单选／开关和单选分段使用 `CNDropdownButton`、`CNDropdownButtonFormField`、`CNCheckboxListTile`、`CNRadioListTile`、`CNSwitchListTile`、`CNSegmentedButton`。
- 普通 AppKit 表单能力使用 `CNNativeForms.available`；只有玻璃工具栏才使用 `CNNativeGlass.available`。

## 行为与性能

菜单保留禁用、勾选、取消、原值及动作回调。“新建系列”这类值为 null 的下拉项通过位置 ID 区分选择与取消。表单保留校验、父级更新和重置语义；单选控件继续参与 `RadioGroup` 的键盘导航。

原生菜单开启期间暂缓更新原生选项，并使用开启时的回调快照；关闭后再刷新，避免菜单中显示的旧选项对应到新值。菜单取消、异常收尾和控件卸载均释放活动状态。

AppKit 弹层不经过 Flutter 路由，因此新增共享 `CNModalActivity`。阅读器将其与原有路由、窗口、加载等暂停条件共同使用：原生菜单／表单显示时暂停统计并阻止页面快捷键穿透，关闭后按现有规则恢复。Flutter／Cupertino 弹窗仍依赖路由生命周期，不遗留全局原生计数。

菜单在打开时构建；原生菜单按使用创建和释放。搜索、书架、目录及其他长列表继续按需构建，不为每个列表行添加独立 AppKitView，也不增加常驻截图或图像缓存。

## 验证边界

本地定向回归覆盖原生通道选择与取消、重复标题、禁用项、null 选项、表单同步／重置、菜单开启期间更新、阅读暂停、笔记草稿、作者筛选、书架、资料与网盘面板等。对统一富面板检查了浅色／深色渲染、窄窗口、键盘遮挡、列表惰性构建及固定操作区。

这些 Apple 平台组件测试和原生通道模拟，不等于 macOS 真机 AppKit 渲染验收。当前验证环境没有 macOS SDK／Swift 编译器，因此本轮未执行新的 macOS 构建；原生 Sheet 的 Return／Escape、系统菜单真实派发时序、全屏窗口与多屏坐标仍需在 Mac 本机进行一次操作检查。保留草稿 PR 的 CI 门控，不自动启动收费构建。
