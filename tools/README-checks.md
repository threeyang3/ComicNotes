# 工作区检查

统一入口：

```sh
bash tools/check_comicnotes.sh
```

脚本从根 `pubspec.yaml` 的 `workspace:` 路径列表发现成员，读取各成员的 `resolution: workspace` 与 Flutter SDK 声明，分别运行 Dart 或 Flutter 测试。新增符合工作区声明的包自动进入格式、分析和测试范围；不再维护另一份包名列表。当前包括 `comicnotes_catalogs`、`comicnotes_translation`、`comicnotes_ipad` 及应用。

常用命令：

```sh
# 查看成员、测试执行器和路径；不需要 Flutter/Dart SDK。
bash tools/check_comicnotes.sh --list

# 只复核受影响的包；可重复传入包名或仓库内路径。
bash tools/check_comicnotes.sh --no-pub \
  --package comicnotes_application \
  --package packages/comicnotes_sources

# 应用测试和分析。
bash tools/check_comicnotes.sh --no-pub --package comicnotes

# 检查发现规则与命令路由；只用临时假工作区和假 SDK。
python3 tools/tests/test_workspace_checks.py
```

`--no-pub` 适用于当前工作区已经完成依赖解析、`pubspec.yaml` 和锁文件没有需要重新解析的变更时。正常模式只在根目录执行一次 `flutter pub get`，后续 Flutter 分析和测试都使用 `--no-pub`，避免每个包重复解析。作用域检查只包含选择的成员；调用方应同时选择受改动影响的下游包，它不会替代依赖关系审查。

格式检查覆盖成员中实际存在并包含 Dart 源码的 `lib`、`test`、`integration_test`、`tool` 和 `bin`。`integration_test` 在正常模式中只做格式检查与静态分析，不启动设备。没有 Dart 测试的成员仍会做格式检查和分析。选择 `comicnotes_editorial_native` 时，同时检查 EPUB 资源完整性、宿主脚本语法和 JavaScript 桥接；这两个既有脚本只需要 Node.js 18 或以上版本，不安装 npm 包、不启动浏览器。DOM 测试继续通过该包的 `test/run_epub_dom_tests.sh` 单独运行。发现与调度脚本使用 Python 3.8 或以上版本的标准库，不增加 Dart 依赖。

根工作区使用 YAML 的普通缩进路径列表，支持当前的 `apps/*`、`packages/*`、明确路径、引号与行尾注释。重复匹配会去重；重复包名、缺失的成员、仓库外路径、缺失的 `resolution: workspace` 或不支持的清单语法会明确失败，避免少检查却返回成功。新增清单语法时，应同步更新入口中的解析规则与夹具测试。

原生 macOS 验证仍需明确指定，并且只支持完整工作区：

```sh
bash tools/check_comicnotes.sh --macos
```

这个选项会运行既有的云授权回归、Keychain 冒烟测试与 Debug 构建，需要 macOS、Xcode 及相应环境。普通检查、`--list` 和包作用域检查都不会启动这些流程，也不会触发 GitHub Actions、发行任务或其他平台构建。
