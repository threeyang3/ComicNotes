# 维护者：生成未经公证的 Beta 候选

仅在 macOS 维护者环境执行。需要仓库已锁定的 Flutter 3.44.9、Xcode／命令行工具、CocoaPods 和 Python 3.9+；普通使用者不需要这些工具。不要使用个人日常库做验收。

## 构建前

先提交分支，保持工作区干净。检查 `tools/release/policy.json`：Bundle ID、Keychain service、最低系统版本、Flutter 版本均有明确记录，本轮保持既有身份。工具不会创建证书、修改系统信任、读取个人签名目录或把个人凭据 helper 放入包内。

运行必要检查：

```sh
python3 -m unittest discover -s tools/release/tests -v
# 使用仓库指定 Flutter/Dart，不能将 Python 检查算成 Dart 验证：
dart format --output=none --set-exit-if-changed \
  apps/comicnotes/lib/app/library_startup.dart \
  apps/comicnotes/lib/app/app_bootstrap.dart \
  apps/comicnotes/lib/app/app_dependencies.dart \
  apps/comicnotes/test/library_startup_test.dart
flutter analyze apps/comicnotes
(cd apps/comicnotes && flutter test test/library_startup_test.dart \
  test/app_bootstrap_test.dart test/library_backup_test.dart)
(cd packages/comicnotes_database && dart test test/schema_migration_test.dart)
```

通过上述检查后再进入本机发行验收。实际结果记录在 VALIDATION.md。

## 构建

```sh
python3 tools/release/build_macos_beta.py --version 0.1.0+2
# 私有仓库小规模试用，启用百度与 115 的 OpenList 网页快捷授权：
# python3 tools/release/build_macos_beta.py --version 0.1.0+5 --cloud-quick-auth
# 首发只承诺 Apple Silicon 时可显式选择：
# python3 tools/release/build_macos_beta.py --version 0.1.0+3 --arch arm64
```

启用快捷授权只设置已签名包内的能力标记。夸克网页授权和其他来源维持正常发行配置。不会打包维护者的网盘密钥、账号凭据或本机 Keychain helper；百度和 115 试用通过现有 OpenList 网页流程，需要测试者登录并同意授权。

版本参数是本次构建的唯一版本输入，通过 Flutter 的 build-name/build-number 写入包；发布前将 pubspec 的版本和发行记录对齐。以上数字只是示例，不表示已经发布。不同内容使用不同构建号，不覆盖既有候选目录。

工具从当前已提交 HEAD 创建临时 detached worktree，并拒绝依赖安装悄悄更改 pubspec.lock，执行正式 `lib/main.dart` Release 构建。强制本次构建采用 ad-hoc 签名，不加载 `ManjianSigning`。`--no-tree-shake-icons` 沿用项目已记录的原生动态图标兼容处理，不改变阅读器代码。

构建、`.app` 复制、校验、DMG 制作、只读挂载和再次校验均在仓库 `build/deliverables/` 下的独立暂存区完成。不会启动候选应用、安装到 Applications、覆盖日常 Debug 产物或写入用户资料目录。无法卸载磁盘映像时保留暂存区，避免递归删除仍挂载的文件系统。

候选目录包含：

- `Manjian-X.Y.Z+N-macOS-universal-candidate.dmg`（或 arm64）。
- `release-manifest.json`：提交、版本、Bundle ID、实际 Mach-O 架构与摘要、签名权限、DMG 摘要、待验收项目。
- `SHA256SUMS.txt`：DMG 与清单的 SHA-256。

脚本验证入口、Bundle ID、版本、必要沙盒权限、签名完整性、所有 Mach-O 架构和挂载后产物；排查数据库、凭据 helper、私钥、调试内核及已知个人资料。定向检查不能证明任意编译代码中绝无秘密，仍需审查依赖、资源、构建定义和网盘配置。

`spctl` 的本机结果会记录，但 ad-hoc 程序被 Gatekeeper 拒绝并不意味着 `codesign --verify` 失败。二者是不同检查。脚本不会把本机曾批准的结果当成干净 Mac 下载后首启通过。

## 分发关卡

生成文件只表示有一个候选，不代表可以公开发布。清单始终将干净首装、实际 DMG 升级、跨构建 Keychain 和许可审查标为待验证。按 ACCEPTANCE.md 完成实测后，维护者另行批准发布；本轮没有上传命令。

未来付费 Developer ID、公证或不同 Bundle ID 不应通过直接改这一份 policy 来冒充平滑升级。须单独验证资料路径、沙盒访问、指定代码要求、安全书签及钥匙串迁移。尤其不要重新签名现有 `Manjian-Test.app` 来做实验。

参考：Apple TN3127（ad-hoc 的指定代码要求与具体构建绑定）：
https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements
