# macOS 通用构建验证（2026-11-02）

范围：从 PR #19 合并后的 `main`（`b2a580d`）继续，解决默认 Profile／Release
通用构建失败。书架数据模型沿用 v11，应用及原生交互源码没有变化。

## 原因与修改

原 Flutter 3.41.4 在一次 `lipo -verify_arch` 调用中传入多个架构，
与 Xcode 27 的工具不兼容。Flutter framework 实际包含两种架构，仍会被误报缺失。
[官方问题 #188346](https://github.com/flutter/flutter/issues/188346) 与
[稳定线修复 #189792](https://github.com/flutter/flutter/pull/189792)
将验证改为逐个架构进行。

- 本机及 CI 使用官方 Flutter 3.44.9／Dart 3.12.2；应用声明最低 Flutter 3.44.9。
  SDK 源码版本为 `6b182d2c7585eba26d4edce0f97630effd256c33`，未修改 SDK 源码。
- 保留现有 CocoaPods 集成，项目级设置
  `flutter.config.enable-swift-package-manager: false`，避免 SDK 升级自动迁移原生工程。
  首次试构建产生的 SwiftPM 工程修改及锁文件已撤回。
- `pub get` 只更新 SDK 必需的 `meta`、`test`、`test_api`、`test_core` 四项锁定版本。
- 常规 CI 继续原有检查。手动 quality workflow 选择 `macos: true` 时，
  在 Debug 与合成 Keychain 验证之外增加默认 Profile／Release 构建。
  没有关闭架构检查、限制为单架构、改变签名／沙盒权限或跳过测试。

## 本机构建与产物核对

环境：Apple Silicon，macOS 26.6，Xcode 27.2（27B52）。
使用默认命令，没有传入 `ARCHS` 或 `ONLY_ACTIVE_ARCH`：

```sh
cd apps/comicnotes
flutter build macos --profile
flutter build macos --release
```

| 模式 | 构建 | 主程序及全部内嵌框架 | 签名核对 |
| --- | --- | --- | --- |
| Profile | 通过，退出 0，81.8 MB | 均为 x86_64＋arm64 | 通过 |
| Release | 通过，退出 0，58.9 MB | 均为 x86_64＋arm64 | 通过 |

产物位于 `apps/comicnotes/build/macos/Build/Products/{Profile,Release}/comicnotes.app`。
分别核对主程序，以及 `App`、`FlutterMacOS`、`file_selector_macos`、`objective_c`、
`sqlite3`、`sqlite3_flutter_libs` 六个内嵌框架的 `lipo -archs` 输出。
两种产物均通过 `codesign --verify --deep --strict --all-architectures`，
并核对沙盒、出站网络及用户选择文件权限仍开启。这是本机 ad hoc 签名验证，
不是 Developer ID 签名、公证或公开发行验收。

主程序 SHA-256：

- Profile：`7a3c9f2d03333cc332267479131e83ad8c684181d7880c8db9617f28b9687e0a`
- Release：`637930ab022f5f04e0bf22ea73a2bbadba722c6168d0b50e6f171b4cc89556a5`

## 自动化与本机原生验证

在新 SDK 下执行 `bash tools/check_comicnotes.sh --macos`，退出 0：

- 193 个 Dart 文件格式检查无变更，静态分析无问题，`git diff --check` 通过。
- 484 项既有单元／组件测试通过，其中应用层 255 项；没有新增或跳过测试。
- macOS Debug 构建通过。
- 另 1 项实际 macOS 进程内的合成 Keychain 写入、读取、替换、删除测试通过。
  使用独立随机键及合成凭据，不代表真实账号授权或令牌轮换已验收。
- Workflow YAML 语法解析通过；没有手动触发或重跑远端 CI。

本机临时日志：

- `/tmp/comicnotes-universal-profile-cocoapods-20261102.log`
- `/tmp/comicnotes-universal-release-20261102.log`
- `/tmp/comicnotes-universal-artifacts-20261102.log`
- `/tmp/comicnotes-universal-check-20261102.log`

隔离 SDK 已保存至本机 `~/.local/share/mangareader-sdk/flutter-3.44.9`；
旧 3.41.4 安装保留。运行命令前应选择 3.44.9 的 `bin` 目录。

## 验收边界

Xcode 仍输出 CoreSimulator 版本、Swift 弃用及部分含 `exit code 0` 的编译诊断；
两种构建实际退出 0，产物架构和签名检查通过。原生测试曾提示无法前台激活，
但合成 Keychain 测试实际完成并通过。未屏蔽这些输出，也未修改窗口激活机制。

本轮没有重新进行真实窗口人工操作，没有覆盖已安装应用或发布 Release。
Intel 真机运行、浅色／旧系统原生外观、Developer ID／公证／DMG、
Release 中的真实账号授权与阅读流程仍待独立验收。
发热根因与温度／功耗测量没有由本轮构建结果得到验证。
