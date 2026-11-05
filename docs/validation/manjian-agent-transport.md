# 本机 Agent 接入验收

2026-11-05，基线 `a116d85b161e063f0f9b83e072dadf6d2a7aefed`。本机 Apple Silicon macOS 26.6，Xcode 27.2，Node.js 22.23.1。适配器使用 MCP TypeScript SDK 2.4.0。

## 协议与配置

从仓库根目录执行，Dart 已在 PATH 中。

```sh
npm ci --prefix tools/manjian_mcp
npm --prefix tools/manjian_mcp test
```

两项通过。真实 MCP SDK 客户端启动 stdio 适配器，发现 13 个工具，并调用 Dart 生产回环服务。使用合成业务回调，核对 fsid 字符串、SDK 参数校验、结构化业务错误、错误凭据、Host 与 Origin、撤销后的旧凭据、新凭据、监听关闭和错误配置。回调使用隔离的进程内测试资料。

本机 Codex CLI 使用一次性 `-c` 覆盖和合成凭据执行 `mcp get manjian --json`，识别为已启用的 stdio 配置，读取命令、脚本路径、两个环境变量及 180 秒工具超时。本机 Codex 配置文件保持原样。

`flutter test --no-pub apps/comicnotes/test/settings_page_test.dart apps/comicnotes/test/native_settings_test.dart` 共 15 项通过，覆盖侧栏入口、Agent 面板关闭时的配置按钮及原生设置桥接。原生桥接用例由测试消息驱动。

## Release 沙盒监听

在隔离源码副本中将 `Runner/Configs/AppInfo.xcconfig` 的 Bundle ID 改为 `com.example.comicnotes.agent-release-smoke`，并从该副本的 `Runner/Info.plist` 移除 `CFBundleURLTypes`。从副本根目录执行 `flutter pub get --offline`，然后进入其 `apps/comicnotes` 构建。

```sh
flutter build macos --release --no-pub --target=integration_test/manual/agent_release_smoke.dart
```

Release 构建通过。Runner 主程序包含 arm64 与 x86_64。通过 `codesign --verify --deep --strict --all-architectures`，签名权利包含 `com.apple.security.network.server = true`。

从原仓库调用以下命令，将路径指向隔离构建的 Runner 主程序。

```sh
npm --prefix tools/manjian_mcp run smoke:release -- /absolute/path/to/comicnotes.app/Contents/MacOS/comicnotes
```

通过。脚本短时启动 Release Runner，MCP 客户端完成工具发现，并对该 Release 进程的回环地址发出经过鉴权的 `get_library_info` 调用。宿主使用合成资料库响应和内存凭据。证据覆盖沙盒权限、真实进程间协议和鉴权。真实百度账号联调及第二台 Mac 的验证独立记录。
