# 书库整理同步与本机 Agent 验收

2026-11-05。本地分支 `codex/library-sync-agent` 从 PR #41 的合并提交 `a116d85b161e063f0f9b83e072dadf6d2a7aefed` 开始。工作区起始干净，已查询 GitHub 确认合并提交和远端 `main`。CI #118 的 996 项是基线记录。

实现提交 `557ed58` 通过完整格式和静态分析、1,010 项自动化测试，以及 1 项原生合成 Keychain 测试。额外的 Node MCP 协议套件通过 2 项。生产 macOS Debug 与 Release 构建退出 0。Release 主程序包含 arm64 和 x86_64，深度签名检查通过，签名包含 `com.apple.security.network.server = true`。原生测试启动时 Flutter 报告前台切换提示，随后实际执行 Keychain 断言并通过。

## 业务路径

| 场景 | 本轮证据 |
| --- | --- |
| 笔记回收站和离线分叉 | 两个独立 SQLite 资料库经 loopback WebDAV 执行 `NoteService` 删除和恢复。内容时间、正文、出处和 PNG 保留。覆盖旧同时间分叉、候选选择、永久删除及可靠别名回源。 |
| 整理数据双向传播 | loopback WebDAV 在独立库间发送和接收 V2，覆盖作品、卷册、版别、书架、欲读、书签、出版参考和 Bangumi。验证独立字段合并、同字段候选、解除或删除后旧快照无法复活。摘要封面以字节校验后在接收库落地。 |
| 跨设备副本 | 隔离库验证百度 fsid 字符串及账号映射。错误账号无法生成可用副本，同账号在另一库以独立 SourceId 建立副本。合成 CBZ 走现有准备、打开和页解码用例。 |
| 旧数据读取 | 固定 V1 样本、旧 SQLite 及既有备份读入。未知版本与损坏清单保留先前数据。测试区分旧客户端严格读入 V2 和新客户端读入 V1。升级和回退边界见[同步与备份格式](../sync-format.md)。 |
| 书库读取量 | 合成 200 卷、16,000 条页定位。在 SQLite 读取测试中，列表、搜索和系列摘要读取 0 条页定位，打开单卷读取该卷的 80 条。原有完整查询仍可读取 16,000 条。 |
| MCP 业务调用 | 真实 MCP SDK 客户端从 stdio 发现工具，经生产 HTTP 服务调用来源查询、预览、提交、任务查询、分页搜索、系列详情、整理和深链。使用合成百度会话和独立 SQLite，打开登记的 CBZ 并解码。 |
| 持久任务与界面 | 业务测试覆盖精确路径核验、重复请求、同库 SQLite 关闭重开、版本变化、部分成功、账号切换、取消和逐项结果写入失败的原子回滚。整理预览和撤销受当前修订检查保护。Flutter 组件测试经 Agent 服务改名后验证已打开的列表和详情更新。 |
| 接入与 Release 沙箱 | 真实 MCP SDK 协议测试覆盖回环鉴权、关闭监听、旧凭据和非法 Host／Origin。隔离 Release Runner 的签名、网络服务权限及合成接入已实测。[传输与设置证据](manjian-agent-transport.md) |

## 复现

以 Flutter 3.44.9、Dart 3.12.2、Node.js 22.23.1、Xcode 27.2 运行。安装测试客户端依赖后，`MANJIAN_MCP_E2E=1` 会在 Flutter 业务测试中启动真实 MCP SDK 客户端。运行器需要本机回环连接。

```sh
npm ci --prefix tools/manjian_mcp
npm --prefix tools/manjian_mcp test
MANJIAN_MCP_E2E=1 bash tools/check_comicnotes.sh --macos
(cd apps/comicnotes && flutter build macos --release)
```

## 真实外部服务证据

真实百度网盘 MCP 成功完成账号状态读取，并按历史已验证作品名执行分页只读检索，返回 CBZ 候选。该连接返回的 fsid 是 JSON 数字，因此使用方在有精度疑问时应传精确网盘路径。验收记录只保留字段形态和文件格式。

真实百度检索与隔离库中的漫笺端到端测试是两段证据。完整实机联调需要一份已连接对应百度账号的隔离漫笺资料库和明确选定的测试目录。双物理 Mac 的收发、真实坚果云网络条件和真实文件变更尚待实测。
