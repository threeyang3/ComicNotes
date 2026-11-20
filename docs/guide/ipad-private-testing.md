# iPad 完整工作区：个人设备测试

当前 iPad 私有测试版为 Beta 5（`0.1.0+22`），支持从「文件」直接读取原文件、在局域网接收漫画以及阅读 PDF。安装与签名见 [iPad 私有测试发行说明](../release/IPADOS.md)。

私有 IPA 候选的生成和安装步骤见 [iPad 私有测试发行](../release/IPADOS.md)。

## iPad 功能范围

- 阅读与笔记覆盖目录、进度、书签、图文笔记、点批注、回到原页和系统分享。
- 作品详情可查看已有作者、简介、标签、版本、出版参考与网页书签，链接可直接打开原文。
- 页漫支持触控翻页、双指缩放，以及在默认比例下拉关闭阅读器。屏幕旋转或分屏时，导航随可用宽度调整。

![iPad 横屏阅读器显示《雨后书店》的点批注与阅读进度](../media/ipad-reader-real.webp)

*iPadOS 模拟器中的阅读器，画面上的蓝点为点批注。*

## 核心变化

iPad 与 Mac 共用主页、系列与单本视图、搜索筛选、书架、题材、笔记、阅读统计、资料与章节整理、下载、同步和设置。已有设备与验证范围见[iPad 工作区验证](../validation/ipad-workspace-20261113.md)。

在沉浸式「阅读首页」，宽窗口的返回键并入作品侧栏，窄窗口的返回键与页签同排。更多菜单固定在作品背景的右上角。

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

- 从「文件」选漫画或文件夹时，可在提供器允许的情况下选择「直接读取原文件」。原文件与本机授权分别保留。需要离线时，可提前在「文件」中下载或选择「复制到漫笺」。[本地文件导入](../local-import-and-organization.md#文件夹扫描与导入)
- 从电脑传书时，让两台设备连接同一局域网。在 iPad 点「＋ → 从电脑接收…」，用电脑浏览器打开显示的网址并上传漫画。回到 iPad 点「检查并导入」确认入库，漫画会保存在 iPad 上，可离线阅读。
- 每台设备可以在设置中授权同一个 iCloud Drive 专用目录，同步书库、阅读位置与笔记；也可用已有的坚果云同步。[同步设置](data-and-sync.md#icloud-drive-同步)
- 图片复制写入系统剪贴板；不读取剪贴板。
- 阅读器图片/文字通过系统分享表单发送，iPad 弹窗有合法定位锚点。
- 保存到相册只请求添加权限，拒绝授权时可改用分享。
- 书库来源链接继续用稳定文档/页面身份；冷启动先排队，Dart 就绪后再导航。
- 浅色、深色、跟随系统同步到应用自己的 UIKit 窗口，不修改全局系统外观。
- “默认打开方式”在 iPad 上显示 Files 导入指导，不调用 Mac 的 Finder 默认关联接口。
- 完整备份先在临时目录生成，通过系统 Files 导出完整副本；恢复先复制并校验所选备份，沿用现有恢复前副本及修订保护。
- 笔记工作区的「Markdown 与原图」和「HTML 图文快照」通过系统「文件」选择保存位置。Markdown 包含清单和图片文件，HTML 在页面中嵌入图片。
- 「独立备份全部笔记」先生成备份，再通过系统「文件」保存；取消不报告成功并清理临时副本。恢复从「文件」选择笔记备份目录，确认后合并新笔记并保留冲突中的已有内容。
- 增量导出到 Obsidian 和追加到作品随记通过「文件」选择可写目录；访问授权保持到扫描、预览与写入结束，退出后释放。目录需由支持相应读写权限的文件提供器提供。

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

## 平台限制

iPad 支持 CBZ、PDF、图片与文字 EPUB，以及经典图片 MOBI。PDF 可以从「文件」导入、从电脑接收，也可以从支持的网盘下载整册。需要密码的 PDF 须先解锁。下载需要保持应用在前台。Apple Pencil 自由手写与桌面 Agent/MCP 暂不可用。

Beta 3 包含通过「文件」独立备份和恢复笔记的功能，以及 Obsidian 增量导出和作品随记的目录授权改进。实际读写取决于所选文件提供器及其授予的权限。 [接续改进记录](../improvements-20261119-followup.md#现有-ipad-文件流程)

Eagle 依赖电脑端本机接口，iPad 隐藏该入口，直接命令也会说明可用的快照导出方式。原生 CBZ／PDF／EPUB 副本整理仍受现有 macOS 能力约束，iPad 不开放相应控件；本轮没有新增该原生后端。原有 JSON 分享、库内编辑、图片分享各自保留既有范围。

## 真机验收重点

使用隔离测试书库或确认已有备份的小样本：导入 CBZ、PDF 和图片 EPUB，建立笔记与章节，旋转/分屏/软键盘输入，搜索、筛选、书架和资料修改后重开；登录各网盘，读取冷/热缓存，换卷、取消、离线恢复和切后台；从 Mac 同步后核对文档 ID、页面锚点与个人记录。

系统操作需覆盖分享取消后立即重试、相册拒绝授权、文件提供器取消、存储不足、备份校验失败，以及冷/热启动链接。发布性能结论前记录真实首帧时间和峰值内存，不能用源代码接线替代实测。
