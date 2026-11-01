# 漫笺 0.1.0 · Mac Internal Test

个人本机 Debug 测试版。当前交付为 Apple Silicon（arm64），最低系统版本由构建声明为 macOS 12.0；只在本机运行验证，未做 Intel、Release、公证或 DMG 验收。

## 启动与安装

已安装文件位于 `~/Applications/Manjian-Test.app`，双击即可启动。菜单、窗口和关于面板显示「漫笺」。Finder 中安装文件名保留 Manjian-Test，便于区分测试版本。应用无需保持终端或 Flutter 调试器连接。

从源码构建：

```sh
cd apps/comicnotes
flutter build macos --debug
```

构建输出仍为 `build/macos/Build/Products/Debug/comicnotes.app`，这是保留的工程名称。先退出旧应用并备份数据，再使用 `ditto` 复制至安装位置。不要在应用运行中覆盖安装包。

本次 Flutter Debug 产物的 App.framework 签名不完整；安装副本按以下命令重新做本机 ad-hoc 签名，保留 Debug 所需权限，并通过完整性检查。这不是 Developer ID 签名或公证：

```sh
# 在仓库根目录执行；应用须已退出。
ditto apps/comicnotes/build/macos/Build/Products/Debug/comicnotes.app "$HOME/Applications/Manjian-Test.app"
codesign --force --sign - --preserve-metadata=identifier,entitlements,flags "$HOME/Applications/Manjian-Test.app/Contents/Frameworks/App.framework"
codesign --force --sign - --entitlements apps/comicnotes/macos/Runner/DebugProfile.entitlements "$HOME/Applications/Manjian-Test.app"
codesign --verify --deep --strict "$HOME/Applications/Manjian-Test.app"
```

## 第一轮体验

1. 在「书库」右上角「导入漫画」选择本地 CBZ、PDF、EPUB 或 MOBI。封面自动生成；打开系列和卷，翻页后退出重开，核对阅读位置。
2. 阅读器顶部显示书名与卷册，右侧依次为阅读布局、页面适配和批注。底部玻璃风格工具条集中提供上一页、进度滑块、页码和下一页。鼠标停在进度条上可预览目标页小图，拖动时更新预览，松开才跳转；预览不保存阅读进度。为保证悬停与拖动一致，底部使用 Flutter 控件，顶部继续采用原生 Liquid Glass。点击铅笔后拖动框选区域记录笔记，再次点击可退出；重开同一卷检查笔记。
3. 在「网盘来源」浏览已连接的百度来源，选择 CBZ 入库，在系列详情中打开阅读或下载。
4. 下载完成后关闭并重开应用，确认该卷可离线阅读。当前仅单任务；退出应用不继续下载，不支持暂停和断点续传。

首次百度授权依赖开发配置，未配置时不会提供可用的授权入口；Debug 构建本身不等于已连接真实账号。已有有效凭据可恢复，新授权和令牌刷新仍需单独验收。独立下载验证库不自动成为日常资料库。

macOS 26+ 的书库和阅读器工具组采用原生 Liquid Glass、系统按钮/菜单/滑块；旧系统保留兼容控件。原生「文件 → 导入漫画…」（⌘O）可打开文件选择器。导入会拆分常见版本/卷号，并将同名作品的不同卷归入同一系列。书库跟随系统明暗，可切换网格/列表、调整封面大小、按最近阅读/最近加入/书名排序；右键或更多菜单可直接阅读。右上角「⋯ 书库选项」集中提供网格/列表切换、排序、封面尺寸及「手动添加条目…」；每本封面下的「⋯」可打开系列或继续阅读。视图偏好当前只保留在本次运行中。封面保持完整比例并持久缓存；损坏或不可用时显示占位，不阻止阅读。

日常资料库已导入《我内心的糟糕念头（台版）第01卷》（160 页），后续控件修订保留用户当前第 10 页位置；系列名已修正为「我内心的糟糕念头」，卷册名为「台版 · 第 1 卷」。PDF/EPUB/MOBI 验收使用独立资料库，未混入日常书库。

## 手动管理系列

打开系列后，右上角铅笔「编辑系列」可设置名称、作者和简介。卷册行右侧文件夹「更改所属系列」可移动到已有系列，或选择「新建系列…」建立新归类。无需重新导入，进度和笔记保留；自动识别只用于导入建议。macOS26+使用原生系统表单。

书库内容与阅读引擎仍由 Flutter 实现，原生材质当前覆盖主要控制层。详见 [原生材质与系列管理验收](validation/manjian-native-glass-and-series.md)。

macOS 26+ 的添加笔记窗口采用原生 sheet，多行编辑区显示书名/页码上下文；空白时禁用保存，回车换行，⌘Return 保存，Esc 取消。其他系统沿用兼容输入窗口。

## 格式支持边界

| 格式 | 本地导入、封面、阅读、进度和区域笔记 | 百度远程阅读 / 整册下载 |
| --- | --- | --- |
| CBZ | 支持；识别根目录 ComicInfo.xml 的 FrontCover 与阅读方向 | 支持已连接的开发账号 |
| PDF | 支持未锁定的 PDF；PDFKit 按原页渲染，支持旋转页 | 未支持 |
| EPUB | 图片漫画；按 OPF spine 顺序读取，识别显式封面与 RTL；单图 XHTML/SVG 包装及独立图片块 | 未支持 |
| MOBI | 未加密 MOBI 6 图片漫画，原始/PalmDOC 压缩；兼容双格式文件中的经典 MOBI 部分 | 未支持 |

EPUB 尚不支持文字重排、任意 CSS 复合布局、矢量漫画及 DRM；MOBI 尚不支持 KF8-only/AZW3、HUFF/CDIC、加密及文字书。不支持的内容会给出原因，不以空白页冒充成功。MOBI 直接读取，不依赖额外转换工具。导入保留原文件，并在应用资料目录保存受管副本。

真实样本已验证 PDF 22 页、EPUB 66 页、MOBI 187 页的全部图片解码，以及界面导入、区域笔记和独立进程恢复。完整 Notes Workspace、Markdown 导出、下载队列、文字书与 iPad 适配仍属后续。

## 备份与恢复

先退出所有漫笺 / ComicNotes 实例。当前沙盒中的实际数据目录为：

```text
~/Library/Containers/com.example.comicnotes/Data/Library/Application Support/com.example.comicnotes
```

复制整个目录到带日期的备份位置，包含 SQLite、可能存在的 WAL/SHM、documents 与 offline 子目录；不要只复制一个仍被应用写入的数据库文件。外部导入漫画若仍在原路径，也需要单独保留，备份目录不保证包含它们。

恢复时保持应用退出，先把当前数据目录另存一份，再将所选备份恢复到同一路径。保持原 Bundle ID 和数据库名，不删除容器、不初始化新库来替代恢复。此版提供文件级备份说明，尚无应用内一键备份/恢复界面；完整恢复演练尚待验收。

Keychain 凭据独立于这些文件，不包含在普通文件备份中。迁移到另一台 Mac 可能需要重新连接账号，不要把 token 导出到文档或仓库。

## 品牌资源

见 [品牌资源与颜色](../assets/brand/README.md)。名称接入保留 `com.example.comicnotes`、原 Keychain service 和 Dart package，不进行数据库身份迁移。
