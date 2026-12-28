# 漫笺开发说明

[说明目录](README.md) · [项目首页](../README.md)

安装应用请先看[开始使用](guide/getting-started.md)。本页面向从源码运行或维护漫笺的开发者。1.0.5（`1.0.5+64`）使用 GitHub Releases 自分发，各端签名和实际验证范围见[发行与验收](release/README.md)。

## 从源码运行

仓库当前锁定的验证环境为 Flutter **3.44.9**（Dart **3.12.2**），macOS 原生开发另需 Xcode 与 CocoaPods。工具链版本见[平台检查工作流](../.github/workflows/comicnotes-checks.yml)。

```sh
git clone https://github.com/threeyang3/ComicNotes.git
cd ComicNotes
flutter pub get
cd apps/comicnotes
flutter run -d macos
```

本地阅读不依赖网盘配置。不要把维护者机器中已存储的账号与签名环境当作新用户都具备的前置条件。原有 `tools/install_manjian_local.sh` 是已配置固定签名身份的本机安装流程，并非普通用户的通用安装器。

### 识别同版本的不同构建

在「设置 → 通用 → 关于」查看当前版本，点「复制信息」可一并取得系统版本。macOS 发布工具、本机 Release 检查和 iPhone / iPad 通用包构建工具会写入 `MANJIAN_VERSION`、`MANJIAN_BUILD` 和 `MANJIAN_REVISION`。界面最多显示 10 位 Git 提交号。维护者本机构建若包含未提交的应用源码、包或依赖清单改动，还会显示「本地修改」。该标记不能区分同一提交上不同的未提交内容。

直接使用 Flutter 时，可在干净的工作区加上 `--dart-define=MANJIAN_REVISION="$(git rev-parse HEAD)"`。自定义 `--build-name` 或 `--build-number` 时，也要把相同的值传给 `--dart-define=MANJIAN_VERSION=…` 和 `--dart-define=MANJIAN_BUILD=…`。未提供提交号时仅显示版本和构建号，不读取运行设备上的 Git 仓库。

### 维护者 Mac 的原位替换

已有固定签名的 `/Applications/漫笺.app` 时，在仓库根目录执行。只验证构建用第一条命令。确实要替换时先退出漫笺，再执行第二条，第二条会重新构建。

```sh
bash tools/install_manjian_local.sh --release --check
bash tools/install_manjian_local.sh --release
```

脚本把工作区中受 Git 跟踪和未忽略的应用、包源码及依赖清单复制到临时目录，用锁定版本和已缓存的 Dart 依赖构建通用 Release。未提交的源码也会进入构建。`--check` 只检验临时产物的正式入口、版本、双架构、签名和权限，完成后删除产物，不接触个人签名文件、安装包或书库。

实际替换会核对现有安装、[固定签名与凭据组件](../tools/keychain_helper/README.md)，并在 Spotlight、常见应用目录、可访问的废纸篓和仓库构建目录检查相同应用标识。发现其他副本、版本倒退、授权模式不一致或应用仍在运行时停止，保留原文件。检查覆盖范围受索引和访问权限限制。

脚本通过系统原子交换替换整个应用包。校验通过后清理旧包，不另存副本，也不启动应用。校验失败时自动换回原包。如果回滚本身失败，保留 `/Applications/.manjian-replace/` 中的原包并报告路径。再次安装前先核对恢复目录，切勿直接删除。日常包存在时，旧 Debug 安装入口会停止，避免再生成 `Manjian-Test.app`。

### iPhone 与 iPad

iPhone 和 iPad 共用 iOS Runner，最低要求为 iOS 15 或 iPadOS 15。iPhone 底部导航包括「在读」「书库」「网盘」「笔记」和「设置」。iPad 可用侧栏和窄窗导航抽屉。真机安装需要签名。

在 `apps/comicnotes` 下选择自己的设备。以下命令沿用正式版的网盘授权范围，请先将 `IPHONE_DEVICE_ID` 和 `IPHONE_SIMULATOR_ID` 替换为 `flutter devices` 列出的真机与模拟器标识。

```sh
flutter devices
flutter run -d "IPHONE_DEVICE_ID"
flutter test -d "IPHONE_SIMULATOR_ID" integration_test/iphone_workspace_smoke_test.dart
```

正式版打包从仓库根目录执行[通用 IPA 构建与核对](release/IPADOS.md#构建与核对)，使用 `--channel release --device-family universal`。两端共用未签名 IPA，安装前另行签名。私测专用的 `MANJIAN_IPAD_PRIVATE_TEST` 和 `MANJIAN_CLOUD_AUTH_PREVIEW` 在正式版均关闭。

### Android 构建

使用同一 Flutter SDK、JDK 17、Android SDK 平台 36 和 Flutter 声明的 NDK。Android 最低系统为 API 26。已有 Android 设备或模拟器可用于调试，横屏和窄窗都需要验收。Windows 可用 `ANDROID_HOME`、`GRADLE_USER_HOME` 和 `PUB_CACHE` 将 SDK 与缓存放在空间充足的磁盘。

Windows 上建议将工程与 `PUB_CACHE` 放在同一盘符。当前 Kotlin 增量编译遇到跨盘符路径错误时，可在 `GRADLE_USER_HOME` 下的 `gradle.properties` 中设置 `kotlin.incremental=false`，再重试本地构建。下列命令在仓库根目录开始，使用 `flutter devices` 列出的目标设备标识替换 `ANDROID_DEVICE_ID`。

```sh
flutter pub get
cd apps/comicnotes
flutter devices
flutter run -d "ANDROID_DEVICE_ID"
flutter test integration_test/android_document_smoke_test.dart -d "ANDROID_DEVICE_ID"
flutter build apk --release --target-platform android-arm64 --split-per-abi
```

ARM64 分包的 Android `versionCode` 为共享构建号加 2000。漫笺 `1.0.5+64` 对应 `versionCode=2064`，沿用构建 62 的开发签名。仓库不提供签名密钥。交付前请对**最终签名后的 APK** 运行 Android SDK 的 `apksigner verify --print-certs <APK路径>`，核对签名和证书指纹。构建命令成功不代表签名已通过验证。

1.0.0 和 1.0.2 的发布 APK 未通过 `apksigner` 验证，不能据此确认已安装应用与 1.0.5 的签名兼容。实机升级前先备份，核对原机包名与签名，遇到冲突时保留原应用和资料。[Android 安装指南](guide/android-tablet-testing.md)

Android Runner 位于 `apps/comicnotes/android`，原生文档桥接位于 `packages/comicnotes_editorial_native/android`。模拟器验收使用一次性路径，完成后移除测试样本和临时包。

发布构建保留默认的依赖解析步骤，以便 Flutter 重新生成适用于发布模式的插件注册代码。产物位于 `apps/comicnotes/build/app/outputs/flutter-apk/app-arm64-v8a-release.apk`。仓库的常规质量检查覆盖 Dart 与桥接资源，Android 原生构建和设备验收使用上面的本地命令。

### Windows 桌面构建

使用 Flutter 3.44.9 与微软的独立 Visual Studio Build Tools 2022。编译需要 MSVC x64/x86、C++ CMake 工具和 Windows SDK，完整 Visual Studio IDE 可省略。使用 `flutter doctor -v` 验证工具链。在干净的开发机上，Flutter 插件链接需要 Windows 开发人员模式或相应的符号链接权限。

```powershell
flutter pub get
Set-Location apps/comicnotes
flutter run -d windows
flutter build windows --release
```

保留 `apps/comicnotes/build/windows/x64/runner/Release` 下完整的运行文件，按 [Windows 安装包说明](release/WINDOWS.md)打包。1.0.5 安装程序未做 Authenticode 签名。首次编译会下载 SQLite 源码和 WebView2 SDK。在线漫画与文字 EPUB 使用系统安装的 WebView2，OCR 需要相应语言组件。从仓库根目录运行 `powershell -ExecutionPolicy Bypass -File tools/run_manjian_windows_acceptance.ps1` 可用独立临时资料库验收。[Windows 桌面指南](guide/windows-desktop-preview.md)

## 代码分工

| 路径 | 职责 |
| --- | --- |
| `apps/comicnotes` | 独立应用、用户流程与平台桥接 |
| `packages/comicnotes_core` | 作品、卷册、文档与稳定身份 |
| `packages/comicnotes_application` | 导入、打开、下载与笔记用例 |
| `packages/comicnotes_documents` | 漫画解析、页面映射与按需读取 |
| `packages/comicnotes_database` | SQLite 数据与迁移 |
| `packages/comicnotes_reader` | 布局、翻页、缓存与画面选区 |
| `packages/comicnotes_annotations` | 笔记模型、查询与导出 |
| `packages/comicnotes_library` | 书目、版别、副本与组织 |
| `packages/comicnotes_design` | 共享组件、主题与原生桥接 |
| `packages/comicnotes_catalogs` | OPDS 目录、外部记录与按需资源读取 |
| `packages/comicnotes_translation` | 按需翻译、日语查词和服务协议 |
| `packages/comicnotes_ipad` | 既有 iPad 文件交接与平台接口 |
| `packages/comicnotes_editorial_native` | 原生资料整理与 EPUB WebKit 桥接 |
| `packages/comicnotes_sources` | 本地、WebDAV、OneDrive 与通用来源接口 |
| `packages/comicnotes_source_baidu` / `comicnotes_source_115` / `comicnotes_source_quark` | 各网盘来源适配 |
| `tools/manjian_mcp` | 本机 MCP 的 stdio 适配器和协议测试 |
| `docs/guide` / `docs/media` | 用户指南、应用截图与关系图 |
| `website` | 静态网站、构建脚本与构建期 Markdown 解析器 |

架构背景见 [ADR](adr/0001-independent-comicnotes-product.md)、[资料模型](adr/0002-series-publication-document-replica.md)与[稳定页面和批注身份](adr/0004-stable-page-annotation-identity.md)。

## 验证按改动范围进行

应用改动使用仓库原有检查流程，按变更与项目要求选择执行范围。

```sh
bash tools/check_comicnotes.sh
# 已解析依赖时，只运行受影响的成员；可重复指定。
bash tools/check_comicnotes.sh --no-pub \
  --package comicnotes_sources --package comicnotes_application
# 不启动 SDK 或测试，查看完整成员范围。
bash tools/check_comicnotes.sh --list
# 涉及 macOS 原生与签名组件时
bash tools/check_comicnotes.sh --macos
```

入口从根 `pubspec.yaml` 自动发现成员，按成员选择 Dart 或 Flutter 测试，避免新包漏检。使用方法与边界见[工作区检查](../tools/README-checks.md)。按包模式只检查明确选中的成员；改变共享接口后应同时选择受影响的下游包。

验收数据使用专用临时目录，遵守 [AGENTS.md](../AGENTS.md)。真机才能验证的授权、签名、安装升级与 UI 行为要单独记录，不用模拟结果替代。

纯文档和静态网站更新通常只需相关检查。改动说明网站及其输入时，在仓库根目录依次执行 `node --check website/site.js`、`node website/build.mjs` 与 `node website/check.mjs`，另行核对窄屏与主要交互。[质量工作流](../.github/workflows/comicnotes-quality.yml)按[变更路径](../tools/ci_quality.py)选择检查，站点检查覆盖指南、静态资源和相关输入。正式发布后按[网站维护说明](../website/README.md)同步记录实际安装包和体积。

## 维护能力与历史证据

1. 用户能力写入对应 `docs/guide`；状态、限制与源码依据更新到[功能地图](guide/features.md)。
   [当前开发状态](project-status.md)维护统一基线；[第三方说明](third-party-notices.md)维护随包许可和来源。
2. README 保留定位、价值与入口，避免重新堆成长列表。
3. 历史验收保留原日期，不把旧阶段的“未完成”当作最新结论，也不把方案提前写成实现。
4. 生成网站并检查，随文档一次提交；静态产物不进入应用包。

## 正式包与发行验收

### 四端使用同一个版本和构建号

先在 `apps/comicnotes/pubspec.yaml` 更新候选版本并提交，再从同一提交构建各端。每个候选使用新的递增构建号。以下用 `1.0.6+65` 演示自定义版本参数。直接执行 Flutter 命令时，分别在对应平台的 `apps/comicnotes` 目录运行，原生构建参数和 Dart 内部版本必须一致。

```sh
flutter build macos --release --build-name=1.0.6 --build-number=65 --dart-define=MANJIAN_VERSION=1.0.6 --dart-define=MANJIAN_BUILD=65
flutter build ios --release --no-codesign --build-name=1.0.6 --build-number=65 --dart-define=MANJIAN_VERSION=1.0.6 --dart-define=MANJIAN_BUILD=65
flutter build windows --release --build-name=1.0.6 --build-number=65 --dart-define=MANJIAN_VERSION=1.0.6 --dart-define=MANJIAN_BUILD=65
flutter build apk --release --target-platform android-arm64 --split-per-abi --build-name=1.0.6 --build-number=65 --dart-define=MANJIAN_VERSION=1.0.6 --dart-define=MANJIAN_BUILD=65
```

Android 的两个构建号参数都填共享值 `65`。ARM64 分包后，最终 APK 的 `versionCode` 为 `2065`，发行清单的顶层 `build` 仍为 `"65"`。按上文验证最终 APK 的签名。Windows 需继续制作安装程序。Apple 平台正式打包直接使用下方工具，脚本会传入相同的 Dart 版本参数和提交号。

### Apple 平台打包

在干净的仓库根目录运行。macOS 正式通用包会从同一个应用生成全新安装用的 DMG 和覆盖更新用的 PKG。应用采用 Ad Hoc 签名，未经 Apple 公证，PKG 安装器本身未签名。正式版不启用私测 OpenList 快捷授权。

```sh
version=$(awk '/^version:/ {print $2}' apps/comicnotes/pubspec.yaml)
python3 tools/release/build_macos_beta.py --channel release --arch universal --version "$version"
python3 tools/release/build_ipad_beta.py --channel release --device-family universal \
  --output "build/deliverables/Manjian-$version-iOS-iPadOS-arm64-unsigned.ipa"
```

### 合并更新包与最终校验值

将同一构建的五个安装文件集中到独立的候选目录 `build/deliverables/Manjian-$version/`。文件名均以 `Manjian-$version-` 开头，后缀依次为 `android-arm64.apk`、`iOS-iPadOS-arm64-unsigned.ipa`、`macOS-universal.dmg`、`macOS-universal.pkg` 和 `windows-x64-setup.exe`。保留 macOS 工具生成的原始构建目录，其中的独立清单用于核对 DMG 与 PKG 是否来自同一构建。

在候选目录中准备本次多平台 `release-manifest.json`，沿用格式 1，填写真实的仓库地址、标签、提交号、Flutter 版本、依赖锁摘要与验收结果。`artifacts` 先列出 `android`、`ios`、`macos` 和 `windows` 四项，包含最终文件名、字节数、SHA-256 和平台身份信息。合并工具会核对这四项、Mac 构建来源和 PKG 摘要，保留各端验收记录，补入 `artifacts.macosUpdate`，再重建包含五个安装文件和最终清单的 `SHA256SUMS.txt`。

```sh
version=$(awk '/^version:/ {print $2}' apps/comicnotes/pubspec.yaml)
candidate="build/deliverables/Manjian-$version"
mac_manifest="${candidate}-macOS-universal/release-manifest.json"
python3 tools/release/finalize_release.py "$candidate" --macos-manifest "$mac_manifest"
python3 tools/release/finalize_release.py "$candidate" --macos-manifest "$mac_manifest" --check
```

两份元数据先在同一文件系统暂存，再逐个原子替换。若第二次替换失败，工具会恢复原清单。中断后重新运行 `--check`，确保校验和对应最终文件。上传前检查这七个附件，勿将单平台清单或旧校验和混入。应用读取最新公开版本的发行清单，再按标签核对清单和安装包摘要。公开发布后才更新[网站的发行记录](../website/README.md)。

上述命令只生成和检查本地产物。发布到 GitHub Releases、在真实设备上全新安装与覆盖升级、验证跨构建凭据，以及核查许可与资源来源，都需分别记录。[发行与验收](release/README.md)保留历史测试证据和待核查事项。
