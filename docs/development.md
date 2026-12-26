# 漫笺开发说明

[说明目录](README.md) · [项目首页](../README.md)

用户安装请先看[开始使用](guide/getting-started.md)。本页面向具有仓库权限的开发者与维护者。

## 从源码运行

仓库当前锁定的验证环境为 Flutter **3.44.9**（Dart **3.12.2**），macOS 原生开发另需 Xcode 与 CocoaPods。工具链版本见[质量工作流](../.github/workflows/comicnotes-quality.yml)。

```sh
git clone https://github.com/threeyang3/ComicNotes.git
cd ComicNotes
flutter pub get
cd apps/comicnotes
flutter run -d macos
```

本地阅读不依赖网盘配置。不要把维护者机器中已存储的账号与签名环境当作新用户都具备的前置条件。原有 `tools/install_manjian_local.sh` 是已配置固定签名身份的本机安装流程，并非普通用户的通用安装器。

### 识别同版本的不同构建

在「设置 → 通用 → 关于」查看当前版本，点「复制信息」可一并取得系统版本。macOS 发布工具、本机 Release 检查和 iPad 预览打包工具会写入 `MANJIAN_VERSION`、`MANJIAN_BUILD` 和 `MANJIAN_REVISION`。界面最多显示 10 位 Git 提交号。维护者本机构建若包含未提交的应用源码、包或依赖清单改动，还会显示「本地修改」。该标记不能区分同一提交上不同的未提交内容。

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

### iPhone 预览

iPhone 和 iPad 共用 iOS Runner，维护者可生成[两端通用的未签名 IPA](release/IPADOS.md)。iPhone 使用底部的「在读」「书库」「网盘」「笔记」「设置」标签，阅读与网盘来源沿用现有资料模型。系统版本下限为 iOS 15，连接真机时需配置签名。

```sh
cd apps/comicnotes
flutter run -d <iphone-device-id> --dart-define=MANJIAN_IPAD_PRIVATE_TEST=true
flutter test -d <iphone-simulator-id> --dart-define=MANJIAN_IPAD_PRIVATE_TEST=true integration_test/iphone_workspace_smoke_test.dart
```

### Android 构建

使用同一 Flutter SDK、JDK 17、Android SDK 平台 36 和 Flutter 声明的 NDK。Android 最低系统为 API 26。已有 Android 设备或模拟器可用于调试，横屏和窄窗都需要验收。Windows 可用 `ANDROID_HOME`、`GRADLE_USER_HOME` 和 `PUB_CACHE` 将 SDK 与缓存放在空间充足的磁盘。

Windows 上建议将工程与 `PUB_CACHE` 放在同一盘符。当前 Kotlin 增量编译遇到跨盘符路径错误时，可在 `GRADLE_USER_HOME` 下的 `gradle.properties` 中设置 `kotlin.incremental=false`，再重试本地构建。

```sh
flutter pub get
cd apps/comicnotes
flutter devices
flutter run -d <android-device-id>
flutter test integration_test/android_document_smoke_test.dart -d <android-device-id>
flutter build apk --release --target-platform android-arm64 --split-per-abi
```

沿用应用清单中的共享版本名和构建号。ARM64 分包会在构建号上加 2000，例如 `1.0.4+62` 对应 Android `versionCode=2062`。正式发布需要单独配置签名。测试用 APK 可用本机开发密钥签名，升级安装须继续使用同一签名。交付前通过 Android SDK 的 `apksigner verify --print-certs` 核对签名和证书指纹。Android Runner 位于 `apps/comicnotes/android`，文档桥接位于 `packages/comicnotes_editorial_native/android`。模拟器的测试资料使用一次性路径，完成后移除测试样本和临时包。[Android 预览指南](guide/android-tablet-testing.md)

发布构建保留默认的依赖解析步骤，以便 Flutter 重新生成适用于发布模式的插件注册代码。产物位于 `apps/comicnotes/build/app/outputs/flutter-apk/app-arm64-v8a-release.apk`。仓库的常规质量检查覆盖 Dart 与桥接资源，Android 原生构建和设备验收使用上面的本地命令。

### Windows 桌面构建

使用 Flutter 3.44.9 与微软的独立 Visual Studio Build Tools 2022。编译需要 MSVC x64/x86、C++ CMake 工具和 Windows SDK，完整 Visual Studio IDE 可省略。使用 `flutter doctor -v` 验证工具链。在干净的开发机上，Flutter 插件链接需要 Windows 开发人员模式或相应的符号链接权限。

```powershell
flutter pub get
Set-Location apps/comicnotes
flutter run -d windows
flutter build windows --release
```

把 `apps/comicnotes/build/windows/x64/runner/Release` 中的应用文件放在一起分发。第一次编译下载 SQLite 源码和 WebView2 SDK。文字 EPUB 运行时使用系统安装的 WebView2，漫画 OCR 使用系统已安装的语言能力。使用独立临时资料库验收时，从仓库根运行 `powershell -ExecutionPolicy Bypass -File tools/run_manjian_windows_acceptance.ps1`。[Windows 桌面预览指南](guide/windows-desktop-preview.md)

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

**纯文档和静态网站更新不需要重新跑 Flutter 全量测试或 macOS 构建。** 网站执行 `node website/build.mjs`，再检查内部链接、图片、窄屏与主要交互即可。草稿 PR 会跳过原有 quality jobs，可避免文档迭代消耗托管 CI 配额。没有为网站新增自动工作流。

## 维护能力与历史证据

1. 用户能力写入对应 `docs/guide`；状态、限制与源码依据更新到[功能地图](guide/features.md)。
   [当前开发状态](project-status.md)维护统一基线；[第三方说明](third-party-notices.md)维护随包许可和来源。
2. README 保留定位、价值与入口，避免重新堆成长列表。
3. 历史验收保留原日期，不把旧阶段的“未完成”当作最新结论，也不把方案提前写成实现。
4. 生成网站并检查，随文档一次提交；静态产物不进入应用包。

主分支已经包含资料库启动保护、数据库升级恢复点以及 macOS 和 iPad 私有测试打包工具。签名、构建、测试包与公开发布验收见[发行说明](release/README.md)。
