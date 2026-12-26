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

## GitHub Actions 的检查范围

[入口工作流](../.github/workflows/comicnotes-quality.yml)比较本次检出的代码和基线，按[路径规则](ci_quality.py)调用[验证工作流](../.github/workflows/comicnotes-checks.yml)。草稿 PR 暂不运行检查。普通文档和网站改动无需启动 Flutter，打包进应用的 Markdown 资源仍计入变更。混合提交同时执行各自对应的检查。

| 变更 | 自动验证 |
| --- | --- |
| 网站源码、指南、站点配图、其他收录页面和应用版本文件 | 使用 Node.js 22 检查脚本语法、构建[静态网站](../website/README.md)并检查链接和锚点。产物留在执行器内，不部署网站 |
| 应用代码、资源或测试 | 全工作区格式和分析，应用测试分两组并行执行 |
| 包的实现 | 同上，并测试该包和直接、间接依赖它的工作区成员 |
| 仅包内的 `test/` | 保留格式、分析、包及下游测试，省去应用分组 |
| 平台代码、授权入口、原生依赖、集成测试等 | 在对应检查之外保留 macOS 构建、百度和 115 授权回归、钥匙串验证 |
| 依赖清单、锁文件、检查流程变更或缺少比较基线 | 全工作区测试、两组应用测试和 macOS 检查 |

包的依赖关系取自 `flutter pub get` 生成的 `.dart_tool/package_graph.json`，包含开发依赖。图不完整或路径无法对应工作区时运行全部包测试。应用分组对 `apps/comicnotes/test` 中的 `*_test.dart` 文件按路径排序后交替分配。新增测试自动归组，单个文件仅在一台执行器中加载。

普通合并提交和 PR 的预合并提交使用 Git 文件树、两个父提交、执行器配置和检查范围生成同一标识。若 PR 检查仍在执行，主分支的对应任务排队等待。主分支只读取同仓库最近一次匹配的 PR 工作流记录，核对成功状态、各项任务和检出标识。命中时在 Actions 摘要链接到原记录。变基或压缩合并、外部仓库 PR、验证失败或记录不全时按本次范围独立验证。手动执行始终跑完整 Dart 和 Flutter 检查，勾选 macOS 时还会构建 Profile 和 Release。

本地默认入口保持不变。维护检查脚本时可在仓库根目录单独运行这些命令。后面三条需要先完成依赖解析，单独一条只覆盖部分验证。

```sh
python3 -B tools/tests/test_ci_quality.py
python3 -B tools/tests/test_workspace_checks.py
bash tools/check_comicnotes.sh --no-pub --ci-workspace --changed-packages packages/comicnotes_database
python3 tools/ci_quality.py app-0
python3 tools/ci_quality.py app-1
```
