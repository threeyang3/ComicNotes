# iPad 完整工作区：个人设备测试

PR #61 最初基于 main `73dea039` 开发，2026-11-15 在本机同步至 `5dfac510`。目标是用户自己的 iPad；未进行正式分发、商店上架或 TestFlight 准备。

私有 IPA 候选的生成和安装步骤见 [iPad 私有测试发行](../release/IPADOS.md)。

## iPad 功能范围

- 阅读和笔记沿用 macOS 版的功能与界面结构，覆盖页码与进度、目录、书签、图文笔记、批注、回到原页及导出分享。用 iPad 触控操作单独验收翻页、缩放、手势冲突、旋转和分屏下的连续操作。
- 同步到 iPad 的系列和卷册元数据用于查阅。作品详情应展示已有作者、简介、标签、版本、出版参考与相关链接，链接可直接打开原文。
- 列表视图、编辑漫画元数据和发送到 Kindle 属于可选的漫画管理功能。iPad 通过封面和详情页提供浏览、查阅与阅读入口。

## 核心变化

iPad 不再维护独立的“书库／网盘／下载”精简页面。`IPadComicNotesApp` 通过 `buildComicNotesWorkspace` 与 macOS 使用同一个 `ComicNotesApp / LibraryScreen`，共用同一批协调器和数据模型：主页、系列与单本视图、搜索筛选、书架、题材、笔记工作区、阅读统计、个人评价、卷册资料、章节整理、已有网盘、离线下载、坚果云同步和设置入口。

这是共享功能与入口的接线，不是所有 iPad 场景均已真机通过的声明。平台能力差异见下文。

宽窗显示现有侧栏；窄于 760 逻辑像素的窗口改为导航抽屉。旋转、分屏只改变导航呈现，不创建第二份书库，也不改用户保存的侧栏折叠偏好。抽屉关闭不会通过 `Navigator.pop` 意外退出阅读器。外层导航不重复缩减软键盘高度。

搜索、导航和导入并入工作区的页面工具栏。全局搜索始终在工具栏最左边，窄分屏中可通过导航按钮打开抽屉。依赖悬停的卷册信息操作和封面标题在触摸设备上保持可见。原有长按菜单、笔记多选、外接鼠标和键盘交互继续复用公共实现。

在 iPadOS 26 或更新版本上，可在「设置 → 通用 → 外观与启动」打开「液态玻璃」。工作区侧栏、页面工具栏、阅读工具栏和翻页进度条会使用系统材质。关闭开关、打开系统的「降低透明度」或使用高对比度时，这些控件采用实色背景。

## 网盘

私有 iPad 构建使用：

```sh
--dart-define=MANJIAN_IPAD_PRIVATE_TEST=true
```

该开关启用现有百度/115 的便捷网页授权，而不是要求新建一套 iPad 账号系统。夸克继续使用既有登录及核验流程，WebDAV、坚果云等继续使用相同来源管理器。实际登录、令牌更新、限流、离线和网盘侧车发布仍需本人账号真机测试。

不要同时启用 `MANJIAN_CLOUD_AUTH_PREVIEW` 或 `MANJIAN_QUARK_EXPERIMENT` 来运行这套日常个人 iPad 测试；它们属于旧实验工作区，不是本轮的入口。凭据不写入代码、报告或完整备份，不取消 OAuth state/会话核验。

## iPad 原生操作

- 图片复制写入系统剪贴板；不读取剪贴板。
- 阅读器图片/文字通过系统分享表单发送，iPad 弹窗有合法定位锚点。
- 保存到相册只请求添加权限，拒绝授权时可改用分享。
- 书库来源链接继续用稳定文档/页面身份；冷启动先排队，Dart 就绪后再导航。
- 浅色、深色、跟随系统同步到应用自己的 UIKit 窗口，不修改全局系统外观。
- “默认打开方式”在 iPad 上显示 Files 导入指导，不调用 Mac 的 Finder 默认关联接口。
- 完整备份先在临时目录生成，通过系统 Files 导出完整副本；恢复先复制并校验所选备份，沿用现有恢复前副本及修订保护。
- 笔记工作区的「Markdown 与原图」和「HTML 图文快照」通过系统「文件」选择保存位置。Markdown 包含清单和图片文件，HTML 在页面中嵌入图片。

完整备份恢复仍只适用于原应用资料目录。它不是跨设备迁移工具，也不能承诺卸载重装、容器路径变化后直接恢复。跨设备接续继续使用现有同步机制；不要为测试卸载现有应用或删除日常书库。

## 本机检查和运行

在独立工作树中，先检查，再针对自己的明确设备安装。脚本不提交代码、不使用 GitHub Actions、不改 Bundle ID、开发团队、钥匙串或商店配置。

```sh
# Foundation 协议检查，可单独运行
bash tools/check_ipad_workspace.sh policy

# 依赖、定向 Flutter 测试、静态分析
bash tools/check_ipad_workspace.sh check

# 上述检查后，用 Xcode SDK 编译模拟器版本
bash tools/check_ipad_workspace.sh simulator

# 在一次性 iPad 模拟器运行跨进程验收
bash tools/run_manjian_ipad_restart.sh com.apple.CoreSimulator.SimDeviceType.iPad-Pro-13-inch-M5-12GB com.apple.CoreSimulator.SimRuntime.iOS-27-0
bash tools/run_manjian_ipad_restart.sh --interrupt com.apple.CoreSimulator.SimDeviceType.iPad-Pro-13-inch-M5-12GB com.apple.CoreSimulator.SimRuntime.iOS-27-0

# 在一次性 iPad 模拟器验收图文笔记、重启回源、系统文件导出、手势与 Mac 同步资料
bash tools/run_manjian_ipad_reading.sh

# 检查真机目标是否可编译（不签名、不安装）
bash tools/check_ipad_workspace.sh device-build

# 已在 Xcode 配置个人签名后，指定自己的 iPad
flutter devices
bash tools/run_ipad_private.sh <你的iPad设备ID>
```

`flutter pub get` 和 iOS 构建需要按本机环境更新插件注册与 CocoaPods 锁文件；不要手工编造生成文件。验收使用 Flutter 3.44.9。记录见 [iPad 工作区验证](../validation/ipad-workspace-20261113.md)。

## 本轮没有宣称完成的功能

PDF 仍明确限制，不会因为共用 UI 而调用不存在的 iPad PDF 通道。真正后台下载、Apple Pencil 自由手写、桌面 Agent/MCP 服务、Mac 特有系统集成不伪装成可用。iCloud/CloudKit 没有新实现；坚果云等已有同步路径继续保留。

完整备份已适配 Files，但并非所有旧文件夹型导出都已迁移：Eagle、独立笔记备份、发布到指定目录及某些批量副本导出仍有直接调用桌面目录选择器的路径，应在后续使用同一个 Files 传输模块接续，不能把当前页面上的入口当作全部可用的证明。原有 JSON 分享、库内编辑、图片分享不等同于这些完整目录导出。

## 真机验收重点

使用隔离测试书库或确认已有备份的小样本：导入 CBZ/图片 EPUB，建立笔记与章节，旋转/分屏/软键盘输入，搜索、筛选、书架和资料修改后重开；登录各网盘，读取冷/热缓存，换卷、取消、离线恢复和切后台；从 Mac 同步后核对文档 ID、页面锚点与个人记录。

系统操作需覆盖分享取消后立即重试、相册拒绝授权、文件提供器取消、存储不足、备份校验失败，以及冷/热启动链接。发布性能结论前记录真实首帧时间和峰值内存，不能用源代码接线替代实测。
