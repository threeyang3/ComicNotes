# CI 与发布前检查

自动验证仅响应 main push 和 PR；开发分支 push 不另跑一份。新提交会取消同一分支/PR
尚未完成的验证。本工作流只验证，不发布安装包。

| 改动 | 检查 |
| --- | --- |
| apps/packages 下 lib/test 的 Dart 代码 | Linux：原有全部格式、analyze、Dart 与 Flutter 测试 |
| 原生平台、依赖/锁文件、资源、工具链、工作流或其他未知文件 | 先通过 Linux，再在 macOS 重跑完整测试并执行 Debug 构建 |
| 仅 docs、根 README/CHANGELOG/规则/许可文件 | 轻量范围与差异检查，不安装 Flutter |
| 手动 Run workflow 或 v 开头的版本标签 | Linux 全部检查，再执行 macOS 全部检查和 Debug 构建 |

规则在 [.github/ci_scope.py](../.github/ci_scope.py)，Git 提交范围/重命名/删除/PR
merge-base 的回归测试在 [.github/test_ci_scope.py](../.github/test_ci_scope.py)。
不能读取提交范围时检查失败；未知文件走完整验证。Flutter SDK 和 Pub 下载缓存按平台、
SDK 和依赖文件隔离，依赖解析及测试仍执行。

发布前应对最终提交执行手动完整验证并等待成功；已有同一 SHA 的全量成功结果则复用。
Linux 单独成功不能代替 macOS 构建。当前原有构建检查是 Debug，它不等于发行包完成：
Release 构建、签名、公证、安装包和真实应用验收仍按发布要求单独完成。
不增加自动发布、签名或部署，也不改主分支保护和账号额度。

本地先运行 `python3 .github/test_ci_scope.py`、工作流语法检查，再运行改动相关的
format/analyze/test/build；合并相关修改后一次推送，不使用 CI 调试每个小改动。
