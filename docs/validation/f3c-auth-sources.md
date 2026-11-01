# F3C 账号生命周期与来源持久化验证

日期：2026-11-01。下文保留各次本机实施记录的原始时点；最新结论如下。

## 最终合并验收

PR #6 已合并，merge SHA `69b578bd24a4e081194c42eab6c272b02a29b72a`，最终复审head `35cd86ddca65f44e95c71218ce5fb3966fbcd16d`。用户最终聚焦复审Approve，R1/R2/N1/Q1全部关闭。

[CI #56](https://github.com/threeyang3/ComicNotes/actions/runs/41271283350) 实际验证最终head：format/analyze通过，八个纯Dart包175项（百度126）、Reader9、Design7、App18，合计209项通过；macOS Debug构建及额外1项原生Keychain集成测试通过。已读取对应实际日志，不沿用旧CI结果。

合并收尾不改变产品源码，不重跑本机或真实账号测试，不手动dispatch/rerun。main合并事件可能自动运行CI；该运行不与#56混称。F3C仅冻结开发版基础实现，真实授权/轮换/账号重启链路、Release及公开发行认证仍未验收；F3D/F4未开始。

## 历史本机实施记录

## 基线、环境与范围

- 仓库：`https://github.com/threeyang3/ComicNotes.git`，remote `comicnotes`；`origin` 为旧 Venera 仓库，未用于提交推送。
- 起点：`4d5231b78e83335dd995012d05e810f388f068b3`，F3B 已冻结。
- 分支：`codex/baidu-auth-sources`；验证源码：`077a0dcab0c5bb789d925d66551220091b8287de`。
- Flutter 3.41.4、Dart 3.11.1、macOS 26.6（25G72）。未升级既有依赖；新增 SDK integration_test 及其六项锁文件依赖。
- 仅本地开发、验证与提交；未 push、未创建/合并 PR、未 rerun/dispatch Actions。
- 原有未跟踪 `android/ apple/ ios/ linux/ macos/ windows/ packages/rhttp/` 保留，没有 reset/clean/stash。测试显式限定产品目录。
- 未读取真实凭据、未执行真实百度请求、未启动浏览器。所有凭据 fixture 和原生 Keychain 项均为合成数据。

## 实现与恢复边界

认证决策及官方依据见 [ADR 0007](../adr/0007-development-auth-and-source-lifecycle.md)。Debug 且进程环境 `COMICNOTES_DEVELOPMENT_AUTH=1` 才采用开发直连；开发者提供 `BAIDU_CLIENT_ID`、`BAIDU_CLIENT_SECRET`、`BAIDU_SCOPE`。Secret 只用于内存中的 exchange，不经 dart-define、assets、plist、数据库或生成源码保存。Release/Profile 默认装配不读取此配置，授权入口关闭。无 broker/PKCE 能力假设。

SourceId 由产品生成，以 provider、官方 uinfo 的 uk 字符串和 auth profile 绑定；同绑定重授复用 ID，对 A 重授却登录 B 在写入前拒绝。每个来源拥有独立 provider、transport、dlink 和会话，旧固定测试 SourceId 不迁移到真实账号。

SQLite 从 schema 4 顺序迁移到 5，新增显式白名单 `source_accounts`；不保存 token、Secret、设备码或 dlink。Keychain 使用原生 Security generic password，service `com.example.comicnotes.credentials.v1`，版本化 bundle 整体替换；使用 login Keychain，禁止隐式交互，无 access group、iCloud 同步、deleteAll 或明文 fallback。Bundle ID、签名和 sandbox 保持不变；DebugProfile/Release 均增加必要的出站网络 entitlement。

| 边界 | 实际行为 |
| --- | --- |
| 首次连接 | pending → Keychain bundle → configured → runtime；pending 无记录报 missing，不冒充连接；存在有效匹配记录可完成恢复 |
| 刷新 | 每来源单飞，十个等待者共享；独立取消；安全窗口不超过 TTL/4；新 bundle 保存成功后才发布 |
| 轮换保存失败 | 内存保留新 bundle，重试只保存；刷新前持久化 repair intent，崩溃后禁止重放旧 refresh token |
| 响应丢失/不确定 | 保留凭据和独立网络错误；不无限重放可能已轮换的 token，重启呈修复/重授状态。不是承诺自动离线重试一定恢复 |
| invalid_client / 配置缺失 | 配置状态，不当作用户失效，不删除有效旧凭据；invalid_grant 为 needsReauth |
| 断开 | 立即撤销 session，再串行记录 disabled/disconnecting、新 generation，删除专属项，最后 disconnected；写/删竞争经过短提交队列，无网络长期持锁 |
| 删除失败 | 保留禁用和清理意图，重启重试；残留 token 不能使来源复活 |
| 资料与缓存 | 不删 Document/Page/Replica/进度/批注/书架；Document wrapper 位于缓存外，旧文档命中缓存也不能继续取页 |
| 可信请求 | 固定 OAuth/API origin、HTTPS CDN allowlist、逐跳校验；OAuth redirect 拒绝；Authorization/Cookie 不跨跳；已有 token 查询或 fragment 拒绝 |
| 总预算 | API 仅 errno 110/111 触发一次凭据刷新；CDN 403 不直接刷新 OAuth；一次读取最多一次凭据刷新、一次 dlink 更新、六个共享 HTTP 尝试 |

App 已实际装配新服务：Local 先注册，恢复不依赖百度网络、不自动弹浏览器；资料库的账号入口打开现有设计体系的 sheet，提供连接、设备码/倒计时、主动打开授权地址、取消、重授、本地断开和重试。ViewModel 只含脱敏显示信息与命令。没有来源文件列表、加入系列或下载功能。

N1 helper 只容忍已知客户端断连 SocketException，其他异常和断言可见；N2 条件失效进入 provider contract，移除了具体实现类型判断。

## 自动化测试与命令

基线先执行产品 format/analyze、各包测试和 Debug build：131 passed / 0 failed / 0 skipped，退出码均 0。本轮最终结果如下；没有删除或 skip 测试。

| 范围 | passed | failed / skipped | 退出码 |
| --- | ---: | --- | ---: |
| core | 4 | 0 / 0 | 0 |
| sources | 11 | 0 / 0 | 0 |
| application | 8 | 0 / 0 | 0 |
| annotations | 3 | 0 / 0 | 0 |
| library | 4 | 0 / 0 | 0 |
| documents | 7 | 0 / 0 | 0 |
| database | 12 | 0 / 0 | 0 |
| source_baidu | 118 | 0 / 0 | 0 |
| reader | 9 | 0 / 0 | 0 |
| design | 7 | 0 / 0 | 0 |
| app（test 目录） | 18 | 0 / 0 | 0 |
| **合计** | **201** | **0 / 0** | **0** |

最终使用显式 11 个产品路径执行 analyze，以及各 lib/test 和 app/integration_test 的 format（105 文件，0 改动），均退出 0；`git diff --check` 为 0。纯 Dart 八包逐包 `dart test --reporter expanded`；reader/design 用 `flutter test`，App 显式 `flutter test apps/comicnotes/test --reporter expanded`，防止普通 widget runner 错跑原生 integration test。

等价可复现的 fail-fast 入口已提交：

```bash
bash tools/check_comicnotes.sh
# 明确需要原生宿主验证时（操作随机合成 Keychain 项）：
bash tools/check_comicnotes.sh --macos
```

脚本首先 `flutter pub get`，然后 format/analyze、八个纯 Dart 包、三个 Flutter 测试目录；`--macos` 额外 Debug build 和原生集成测试。本次实际分步运行同一检查范围，逐项记录退出码；临时运行日志在 `/tmp/comicnotes-f3c/`（非持久交付物），本记录保存结果和源码对应关系。

| 用户矩阵 | 测试入口与证据 |
| --- | --- |
| C01–C02 | auth_lifecycle：pending/slow_down/expiry/denied、重复启动/取消/迟到成功；account_ui：关闭 sheet 取消 |
| C03 | oauth_transport：本地真实 HTTP 非 2xx JSON、字段缺失、非法 TTL；严格 opaque token |
| C04–C09 | auth_lifecycle：注入 Clock、十等待者单飞、轮换/重开、错误分类、保存失败仅重试保存、断开竞态 |
| C10–C12 | source_accounts + api_concurrency：身份/profile 隔离、同 fsid 双账号、错账号重授、旧 revision；read_budget：跨层总预算；真实 API errno111 有界重放 |
| C13–C17 | source_accounts + account_ui/controller：pending 中间态、禁用清理失败重启、v4→v5/重开身份保留、锁定/拒绝/缺失/损坏；本地来源仍可用、不打开浏览器 |
| C18–C19 | oauth_transport/baidu_adapter：redirect、非法 origin、降级和查询边界；source_accounts：Application→CBZ→缓存后撤销，资料身份保留 |
| C20–C22 | account_ui/controller：实际装配及命令、发行门禁；HTTP helper 意外异常传播；fake 与真实 provider 条件失效语义 |

迁移回归中修正了历史 fixture：从当前库降版本模拟旧库前先移除 v5 新表，再运行迁移，避免错误地模拟“旧版本已含新表”。最终全部迁移测试通过。

## 独立原生宿主验收

1. **真实 Flutter macOS bridge：通过**。命令（在 apps/comicnotes）：

```bash
flutter test integration_test/keychain_smoke_test.dart -d macos --reporter expanded
```

退出 0，1 passed / 0 failed / 0 skipped；在实际 sandbox App 内验证随机合成项写、读、覆盖、删除。日志有 `Failed to foreground app; open returned 1`，随后原生测试执行并全部通过；不是 Memory store 替代。

2. **跨进程 login Keychain：通过**。使用同一生产 Swift helper 编译宿主：

```bash
swiftc -parse-as-library apps/comicnotes/macos/Runner/ComicNotesKeychain.swift tools/keychain_smoke/main.swift -o /tmp/comicnotes-keychain-smoke
smoke_key="comicnotes/smoke/$(uuidgen)"
for mode in write read1 overwrite read2 delete missing; do
  /tmp/comicnotes-keychain-smoke "$smoke_key" "$mode" || exit 1
done
```

六次独立进程均输出 status=0、退出 0；read1/read2 证明持久化读取，最后验证删除后缺失。只操作随机合成记录，不读真实凭据。该 CLI 证据与 sandbox App bridge 证据分开，不声称已对完整 App 重启进行真实账号测试。

## 构建、CI 和剩余验收

- `flutter build macos --debug`（apps/comicnotes）：退出 0。CoreSimulator 版本 1174.9.2/1174.21.0 警告未阻止 macOS 构建；原生测试构建还包含 sqlite CocoaPods 编译警告。
- `flutter build macos --release`：退出 1。`release_unpack_macos` 报 FlutterMacOS.framework 不包含要求的 `arm64 x86_64` 架构；`lipo -info` 却列出这两种架构，尚未解决工具链校验矛盾。未改 SDK、签名、证书或关闭 sandbox 绕过。**Release 未通过，不能宣称发行 Keychain 或认证已验收。**
- CI 配置保留完整 format/analyze/test 与 fail-fast；增加相关路径过滤、依赖缓存、同 ref 过时验证取消，macOS build/native smoke 仅平台/依赖等相关变更或显式手动请求。没有部署任务。配置已本地检查，但远端执行未验证，历史 #51 不作为本轮结果。
- 真实百度授权 smoke：**未执行**。未获本轮外部授权请求许可；没有真实账号、真实权限兼容性或真实 CDN 范围的通过声明。
- **自动化链路已验证，真实账号验收待完成。** 公开发行认证仍受控关闭。Source 浏览/加入系列为 F3D，下载离线为 F4；本轮到此停止。


## 复审收尾补充（2026-11-01）

本节补充前文的原始执行时点，不覆盖历史事实。PR #6 后已推送；CI #53（41268501152）实际执行：纯 Dart 167过，Reader 8过/1失败，后续Design/App因fail-fast未执行；macOS Debug及Keychain集成通过。旧文“未push/未CI”不代表当前状态。

收尾基线为复审文档提交 `9205d1d`，源码为 `9ac8aec67b81771f07513def1caa6c8f1679b6b9`。

| 问题 | 修复及回归证据 |
| --- | --- |
| R1 | `_shared()` 统一检查 session、调用者取消与 uncertain。两请求持同 revision；A 的受控 refresh Future 分别失败 timeout/needsReauth，B 随后拒绝旧 revision，均断言 exchange.refreshes=1。保留 lease 门禁与新 token 保存失败后的仅保存重试。 |
| R2 | restore 在第一次 await 前保存整批 epoch；每行开始及读凭据后核对。A读取暂停→disconnect(B)→放行A→C读取暂停，断言中间窗口B未注册，而不是只检查最终删除。 |
| N1 | 只对 AccountProblem.corrupt 放弃旧回滚快照；验证同账号新授权覆盖后 SourceId 不变；locked/denied 不被吞掉且不增加写入次数。 |
| Q1 | #53栈指向布局 helper 的最后一次 pumpAndSettle。main与75a037c的Reader代码/测试完全相同。普通Image.memory无加载spinner，切换拆页的自定义图片使用spinner等待引擎解码；fake-clock settle不能替代引擎完成事件。helper现在用runAsync+precacheImage等待实际可见Image provider，解码错误显式失败、真实时间5秒有界，再切布局；新增2a→2b及无spinner断言。未改产品Reader、未增加settle超时、未skip。 |

先只加 R1/R2/N1 回归，旧实现得到31过/4失败；实现修复后同组35项全部通过。再执行 `flutter test packages/comicnotes_reader/test --reporter expanded`：9过，退出0。

最终 `bash tools/check_comicnotes.sh` 退出0；format/analyze/diff check通过；共207过/0失败/0跳过：core4、sources11、application8、annotations3、library4、documents7、database12、source_baidu124、reader9、design7、app18。完整日志暂存在 `/tmp/f3c-closeout-checks.log`。

本机没有Linux容器运行时，未声称在本机Linux重现原超时；上述解码等待问题由调用链及CI失败位置定位，修复在macOS通过，新Linux结果仍须本次PR CI验证。仅本机绿色不足以关闭Q1。计划将代码和本记录一次性推送，不反复rerun旧失败；没有新的原生实现修改，不重复本机Keychain烟测，保留#53真实macOS成功证据。新CI结果以PR checks为准。

Release框架架构失败、真实百度授权未验证、公开发行认证关闭均保持原边界；本次不扩大处理。


## R2 入队等待窗口补丁（2026-11-01）

基于 `a6d327c`。CI #54（https://github.com/threeyang3/ComicNotes/actions/runs/41270079784）已在上一轮实际通过：Linux207项、format/analyze、macOS Debug和1项原生Keychain测试；用户聚焦复审关闭R1/N1/Q1。本节只处理R2，不更改CI平台策略。

新增确定性测试复用A的save回调占住提交队列：等待写入开始→restore入队（尚未执行）→disconnect(B)立即撤销→放行写→restore读取C暂停→记录B是否注册→放行C并完成清理。旧实现单跑此测试退出1，`Expected false / Actual true`；修复后通过。原“restore已经读取A时断开B”测试继续保留。

修复只把epoch map的复制移到restore调用时、入队之前，行列表仍在队列内读取最新持久化状态。行开始和凭据读取后检查同一调用时快照。disconnect的同步epoch增量会失效所有先前已调用的restore，无论是否开始执行；之后调用的restore按FIFO排在禁用/删除后，遵守持久化生命周期。没有新增需要复位的revoking状态。

删除失败依然保留disconnecting/disabled；后续restore仅重试清理而不注册。显式同账号新授权仍可覆盖凭据并配置，SourceId不变；新增第二条回归验证删除失败→restore仍禁用→显式重授→再次restore可用，避免永久锁死。未改CommitQueue、SourceSession或其他已关闭问题。

`bash tools/check_comicnotes.sh`：退出0，209 passed / 0 failed / 0 skipped（百度126，其余83）；format/analyze/diff check均通过。临时日志 `/tmp/f3c-r2-queued-checks.log`。代码/两项回归/文档一起提交，同一PR一次推送；写此记录时新CI未执行，结果以PR checks后续记录为准。#54不冒充本补丁CI证据。
