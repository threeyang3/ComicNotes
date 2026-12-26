# 漫笺 iPhone 与 iPad 版

[平台功能对照](features.md#平台功能对照) · [安装与更新](getting-started.md) · [签名安装步骤](../release/IPADOS.md)

**先核对设备和版本。** iOS 15 或 iPadOS 15 及以上的 arm64 设备可使用 [1.0.2 正式版](https://github.com/threeyang3/ComicNotes/releases/tag/v1.0.2)。两种设备共用 `Manjian-1.0.2+60-iOS-iPadOS-arm64-unsigned.ipa`。核对 `SHA256SUMS.txt` 后，用自己的 Apple 开发签名和匹配设备的描述文件签名，再安装到设备上。按系统提示开启开发者模式并信任开发者证书。

历史 iPad Beta 5（`0.1.0+22`）是仅供 iPad 的未签名 IPA。下文按 `1.0.4+62` 同源本地构建介绍功能，该构建尚未公开发布。使用 1.0.2 时请以对应发行说明为准。

## 先在手机或平板上读一本

1. 从页面顶部的「导入漫画」打开「文件」，选择一本 CBZ、PDF、图片 EPUB、可重排文字 EPUB 或无 DRM 的经典图片 MOBI。需要密码的 PDF 请先解锁。
2. 文件提供器允许保留授权时，可选「直接读取原文件」。原件留在原位置，授权只在这台设备有效。需要离线阅读时，可在「文件」中提前下载原件，或选「复制到漫笺」保存本机副本。
3. 打开作品并选择卷册。轻点画面中央显示工具栏，在「添加笔记」中选「收藏画面」并框选一处。回到「笔记」，点「回到漫画」核对原页。

在 `1.0.4+62` 中，打开「导入漫画 → 漫画网站…」，选择包子漫画或拷贝漫画（国内、海外），搜索作品并选章。图片按需加载，翻过末页可接读下一章。自有 OPDS 目录请使用[在线书库](online-catalogs.md)。

## iPhone 功能范围

底部导航可切换「在读」「书库」「网盘」「笔记」和「设置」。从「在读」继续上次阅读，或用顶栏搜索、导入。从「书库」打开「书库分类」切换分区与书架。传书可用「文件」或网盘，「从电脑接收…」入口仅在 iPad 提供。

## iPad 功能范围

- 宽窗用侧栏切换书库、网盘和笔记，分屏变窄时可从顶栏打开导航抽屉。局域网传书可从「＋ → 从电脑接收…」开始。
- 作品详情可查看已有作者、简介、标签、版本、出版参考与网页书签，链接可直接打开原文。
- 页漫支持触控翻页、双指缩放，以及在默认比例下拉关闭阅读器。屏幕旋转或分屏时，导航随可用宽度调整。

![平板横屏阅读器显示《葬送的芙莉莲》的阅读工具栏与进度条](../media/ipad-reader-real.jpg)

*iPadOS 模拟器中的阅读器，画面上的蓝点为点批注。*

## 核心变化

iPhone 与 iPad 都支持系列和单本阅读、搜索、书架、阅读统计、书签、图文笔记、点批注、系统分享及回到原页。iPad 还可在宽窗查看卷册资料和章节。早期设备与验证范围见[iPad 工作区验证](../validation/ipad-workspace-20261113.md)。

在沉浸式「阅读首页」，宽窗口的返回键并入作品侧栏，窄窗口的返回键与页签同排。更多菜单固定在作品背景的右上角。

iPad 窗口窄于 760 逻辑像素时，侧栏会变为导航抽屉。旋转或分屏时书库和已保存的侧栏偏好保持不变。

搜索、导航和导入并入工作区的页面工具栏。全局搜索始终在工具栏最左边，窄分屏中可通过导航按钮打开抽屉。依赖悬停的卷册信息操作和封面标题在触摸设备上保持可见。原有长按菜单、笔记多选、外接鼠标和键盘交互继续复用公共实现。

iOS 26 或 iPadOS 26 及以上可在「设置 → 通用 → 外观与启动」打开「液态玻璃」。支持的工具栏和进度控件会采用系统材质。关闭开关、打开系统的「降低透明度」或使用高对比度时，控件会使用实色背景。

漫画可在本机识别文字。Apple 系统翻译需要 iOS 18 或 iPadOS 18 及以上，并需备好对应语言包。也可以自行配置 DeepL 或在线 AI 服务。[日语阅读辅助](japanese-translation.md)

## 网盘

在「设置 → 账号 → 管理网盘账号…」连接来源，导入后可按需读取，或从支持的网盘整册下载。下载期间请保持漫笺在前台。百度和 115 快捷网页授权取决于构建选项，夸克使用应用内网页登录。实际授权、限流和离线可用性取决于账号、设备和服务端。

iPhone 和 iPad 的私测发行脚本均启用以下选项。

```sh
--dart-define=MANJIAN_IPAD_PRIVATE_TEST=true
```

`MANJIAN_CLOUD_AUTH_PREVIEW` 和 `MANJIAN_QUARK_EXPERIMENT` 用于历史隔离工作区，私测构建请保持关闭。凭据不随资料库备份复制。

## 同步、备份与笔记导出

- **跨设备续读**在 `1.0.4+62` 测试构建中还可用漫笺账号，注册需邀请码。在每台设备的「同步书库与个人资料…」手动合并或开启自动同步。仅登录或开启进度同步不会自动传递整份书库。使用新版同步前先确认各端版本兼容。
- **连同笔记截图一起同步**可选 iCloud Drive 或坚果云，同一设备择一。与 Windows 或 Android 交换截图时选坚果云。网盘授权和漫画原件需在各端分别准备。[同步设置](data-and-sync.md#如何选择同步方式)
- **导出笔记**可通过「文件」保存 Markdown 与原图或 HTML 图文快照。增量导出到 Obsidian 和追加到作品随记，需要文件提供器允许读写目标目录。[笔记与导出](notes-and-export.md)
- **带走笔记**可在「笔记」中选「独立备份全部笔记」，通过「文件」保存。恢复时选择笔记备份目录，确认后合并新笔记并保留冲突中的已有内容。
- **完整资料库备份**先在临时目录生成，再通过「文件」导出。完整恢复只适用于原设备、原应用资料路径。直接读取的外部漫画仍需自行保留，避免为测试卸载原应用或删除原书库。

## iPad 原生操作

- 从「文件」也可选择文件夹导入。直接读取的原件移动后，可重新选择同一版本的文件。[本地文件导入](../local-import-and-organization.md#文件夹扫描与导入)
- 从电脑传书时，让两台设备连接同一局域网。在 iPad 点「＋ → 从电脑接收…」，用电脑浏览器打开显示的网址并上传漫画。回到 iPad 点「检查并导入」确认入库，漫画会保存在 iPad 上，可离线阅读。
- 可将图片复制到系统剪贴板，或通过系统分享面板发送阅读器中的图片与文字。
- 保存到相册只请求添加权限，拒绝授权时可改用分享。
- 从笔记打开来源链接，可回到对应文档和页面。
- 「默认打开方式」显示「文件」导入指导。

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

这里保留的是 iPad 专项测试流程，早期记录使用 Flutter 3.44.9。[iPad 工作区验证](../validation/ipad-workspace-20261113.md)只对应当时的测试设备与构建。当前通用 IPA 的构建与签名请参阅[iPhone 与 iPad 私有测试发行](../release/IPADOS.md)。

## 平台限制

两种设备均以触控阅读和笔记为主。Apple Pencil 自由手写暂不可用。本机 Agent / MCP 和 Eagle 需要 Mac 或 Windows。将章节嵌入新的 CBZ、PDF 或 EPUB 副本需使用 Mac。

历史 iPad Beta 3 已提供「文件」中的独立笔记备份与恢复，并改进 Obsidian 增量导出和作品随记的目录授权。实际读写取决于所选文件提供器授予的权限。[接续改进记录](../improvements-20261119-followup.md#现有-ipad-文件流程)

## 真机验收重点

以下是真机检查清单。请使用隔离测试书库与本次专用样本，分别在 iPhone、iPad 上导入 CBZ、PDF 和图片 EPUB，建立笔记与章节，检查旋转、软键盘输入和 iPad 分屏。搜索、筛选、修改书架和资料后重开。对网盘检查读取、换卷、取消、离线恢复和切后台。从 Mac 同步后核对文档、页面与个人记录。

系统操作需覆盖分享取消后立即重试、相册拒绝授权、文件提供器取消、存储不足、备份校验失败，以及冷/热启动链接。发布性能结论前记录真实首帧时间和峰值内存，不能用源代码接线替代实测。
