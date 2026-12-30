# 漫笺 Windows 安装包

Windows 10 和 Windows 11 x64 用户可从 [漫笺 1.0.7+66](https://github.com/threeyang3/ComicNotes/releases/tag/v1.0.7) 发行页下载 `Manjian-1.0.7+66-windows-x64-setup.exe`。安装程序未做 Authenticode 签名。在安装包所在目录运行以下 PowerShell 命令，将输出与同页 [SHA256SUMS.txt](https://github.com/threeyang3/ComicNotes/releases/download/v1.0.7/SHA256SUMS.txt) 中的记录核对。

```powershell
Get-FileHash -Algorithm SHA256 -LiteralPath '.\Manjian-1.0.7+66-windows-x64-setup.exe'
```

确认一致后运行安装程序，从开始菜单打开「漫笺」。安装器为当前用户安装，默认程序目录是 `%LOCALAPPDATA%\Programs\Manjian`。更新前先备份，关闭漫笺后选择同一个目录安装。卸载前也请先关闭漫笺。安装 1.0.7 后，可在「设置 → 通用 → 关于 → 软件更新」检查后续版本，下载并校验后点「退出并安装」。

可在 Windows「设置 → 应用 → 已安装的应用」卸载「漫笺 (Manjian)」。安装和卸载保留程序目录之外的书库、登录凭据及 WebView2 用户配置。在线漫画网站和文字 EPUB 需要 Windows 上的 Microsoft Edge WebView2 Evergreen Runtime。 [阅读与资料说明](../guide/windows-desktop-preview.md)

在线漫画从 1.0.4 起将返回、标题和常用操作合入窗口标题栏，右侧保留系统窗口按钮。窗口变窄时可以收起侧栏或用图标切换页面。详见[Windows 使用指南](../guide/windows-desktop-preview.md#在线漫画与跨设备续读)与[当前开发状态](../project-status.md)。

自 1.0.5 起，[在线书库](../guide/online-catalogs.md#内置书库的在线画质)可按网速提前准备页面。1.0.7 可在内置书库中为支持按页取图的 CBZ 和图片 EPUB 切换阅读图和原图。

## 维护者构建

先按开发说明生成 Windows x64 Release 目录。保留 `manjian.exe`、DLL、`data` 和 `licenses`。安装包只打包这些运行文件。 [Windows 桌面构建](../development.md#windows-桌面构建)

从 `apps/comicnotes` 运行 `flutter build windows --release`，默认采用 `pubspec.yaml` 的版本名和构建号。

打包使用官方 Inno Setup 7.1.1 x64。其安装文件 `innosetup-7.1.1-x64.exe` 的 SHA-256 为 `8a5a6711c3766a6e5fb74f280ba0e3551e719ce94538d901fdbd1f8f9920b3f0`，Authenticode 签名发布者为 `Pyrsys B.V.`。核验下载后可用 `/PORTABLE=1 /CURRENTUSER /DIR="D:\ManjianDev\windows-tools\InnoSetup-7.1.1"` 将工具放在开发盘。打包脚本还会核对已安装 `ISCC.exe` 的版本、签名和哈希。 [官方 7.1.1 下载](https://github.com/jrsoftware/issrc/releases/tag/is-7_1_1) · [官方验证说明](https://jrsoftware.org/inno-setup/downloads/verify) · [便携工具模式](https://jrsoftware.org/inno-setup/documentation/topic_technotes.htm)

在仓库根目录打开 Windows PowerShell 5.1 或 PowerShell 7，使用一个新的输出目录构建。

```powershell
$bundle = 'apps/comicnotes/build/windows/x64/runner/Release'
$output = 'D:/ManjianDev/artifacts/windows-installer'
$compiler = 'D:/ManjianDev/windows-tools/InnoSetup-7.1.1/ISCC.exe'
./tools/release/build_windows_preview.ps1 -BundleDirectory $bundle `
  -OutputDirectory $output -CompilerPath $compiler
```

维护更新时保留 `Manjian.iss` 的 `AppId`。该标识关联同一 Windows 用户的已安装应用记录和卸载器。 [Inno Setup AppId](https://jrsoftware.org/inno-setup/documentation/topic_setup_appid.htm)

## 验收安装包

验收脚本需要 PowerShell 7 或更高版本。请在尚未安装漫笺的 Windows 测试用户下，关闭运行中的 `manjian.exe` 后执行。测试把程序装到临时目录，逐一比对发行文件哈希，用覆盖安装修复一个故意损坏的程序文件，从已安装的程序启动独立书库，再卸载并检查合成资料保留。脚本使用临时安装目录且不创建开始菜单入口，执行结束后清理临时文件。

```powershell
$setup = Get-ChildItem -LiteralPath $output -Filter '*-setup.exe' | Select-Object -First 1
./tools/release/windows/test_windows_setup.ps1 -SetupPath $setup.FullName `
  -BundleDirectory $bundle
```
