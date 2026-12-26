# 漫笺 Windows 安装包

Windows 10 和 Windows 11 x64 用户可从 [GitHub Releases 1.0.2](https://github.com/threeyang3/ComicNotes/releases/tag/v1.0.2) 下载 `Manjian-1.0.2+60-windows-x64-setup.exe`。安装后从开始菜单打开「漫笺」。安装器为当前用户安装，默认程序目录是 `%LOCALAPPDATA%\Programs\Manjian`。选择同一个目录再次安装即可更新。关闭漫笺窗口后再安装更新或卸载。

可在 Windows「设置 → 应用 → 已安装的应用」卸载「漫笺 (Manjian)」。安装和卸载保留程序目录之外的书库、登录凭据及 WebView2 用户配置。在线漫画网站和文字 EPUB 需要 Windows 上的 Microsoft Edge WebView2 Evergreen Runtime。 [阅读与资料说明](../guide/windows-desktop-preview.md)

`1.0.4+62` 测试安装包尚未公开发布。在线阅读器的集成标题栏和窄窗口导航在此之后加入源码，详见[当前开发状态](../project-status.md)。

预览安装器未做 Authenticode 签名。下载后可用 `Get-FileHash -Algorithm SHA256` 对照该版本提供的校验值。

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
