# 本轮验证记录

基线为远端 main `0c9d1537bf64994fa12a4ba998fecc08b7a32204`（已合并 PR #48）。新分支为 `codex/macos-beta-release-safety`。执行环境 Linux x86_64、Python 3.13.5；没有 Flutter、Dart、Xcode、macOS Keychain 或用户 Mac 访问能力。

## 已实现

- 普通 macOS 启动接入资料库保护。拒绝用新空库掩盖历史数据库缺失、空文件或未来 schema；schema 升级前生成 WAL-aware 数据库恢复点，沿用既有事务迁移。
- 启动页显示不包含原始 SQL／秘密的具体保护提示，保留原有其他错误提示。
- 无开发者账号的候选构建与 DMG 工具；不安装、不改变 Bundle ID、不读取个人签名目录、不自动发布。
- 只读的升级前后数据摘要与比较工具，保留重复行数量、原列值、持久文件字节；覆盖 WAL 与新增 schema 的比较规则。
- 发行身份策略、安装／更新文档、数据清单、维护者步骤和实机验收关卡。

## 实际运行结果

`python3 -m unittest discover -s tools/release/tests -v`：**36 项通过**。

其中 18 项检查真实临时 SQLite／文件的只读摘要与差异识别；18 项检查构建参数、应用包策略、私有文件排除、错误清理及本机调用的模拟结果。codesign／lipo 的模拟结果只验证控制逻辑，**不是 Apple 原生验收**。

Python 文件编译检查通过。Linux 上调用发行命令按预期拒绝，未生成任何 DMG。变更文件的 `git diff --check` 通过。修改的原始 app_dependencies、app_bootstrap 和应用 README 在本地复原时均核对了上游 Git blob SHA，避免夹带无关改动。

## 未运行、不标通过

- 新增的 `library_startup_test.dart` 及原有 Flutter／数据库迁移／备份测试。
- Dart 格式与静态分析：本环境没有 SDK，需按 BUILD.md 命令在仓库指定版本验证。
- macOS Release 编译、实际 codesign／沙盒／架构、DMG 创建和挂载。
- 下载隔离属性下的干净首启；真实 A → B 拖拽替换。
- Keychain 跨构建访问、拒绝授权和重授后来源身份保留。
- 真正历史版本完整样本升级、故障注入与恢复；新增 Dart 的最小 v29 SQL 夹具只测试恢复点机制，不能替代历史样本。
- Intel／最低系统、真实网盘授权与续期、完整备份同步设置缺项、依赖与资源许可。

因此本轮状态是 **实现待原生与 Dart 复核的发行准备 PR**，而非“可以公开分发”。没有生成虚构的安装包、没有进行真实个人资料迁移、没有修改 CI 配置或触发收费的原生 CI。
