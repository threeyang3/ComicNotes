# ComicNotes 开发状态表

版本：v5｜更新日期：2026-11-01｜维护路径：`docs/development-status.md`

## F3C 当前进展（本地分支，待复审）

- 基线 `4d5231b78e83335dd995012d05e810f388f068b3`；分支 `codex/baidu-auth-sources`；源码提交 `077a0dcab0c5bb789d925d66551220091b8287de`。目标 remote 为 `comicnotes`（threeyang3/ComicNotes），未 push、未创建 PR、未触发 Actions。
- 自动化链路已验证，真实账号验收待完成。201 项单元/组件测试通过，另有 1 项真实 macOS Keychain bridge 测试及六步跨进程合成烟测通过；format/analyze/Debug build 通过。Release 构建因 Flutter framework 架构校验失败，未通过发行验收。
- Debug＋显式运行时启用才读取开发配置；Release/Profile 默认不读取 Secret 配置，公开发行认证仍未完成。Keychain、刷新、SQLite v5、重启恢复、缓存外会话撤销与最小账号页已接入 App。
- N1/N2 在本地源码中落实，待复审；F3D 来源浏览与 F4 下载仍未开始。完整证据见 [F3C 验证记录](validation/f3c-auth-sources.md) 和 [ADR 0007](adr/0007-development-auth-and-source-lifecycle.md)。

## F3B 历史基线与证据口径

- 已合并基线：`main`，PR #5 的实际 merge SHA `c774cebddf02936ab2802cba1de019e4b7a58fcb`（2026-11-01）。F3B Adapter Core 已收口；合并前基线为 `19849b3545e8622ab3367cbd8624fad057f0afcf`。
- 本次复审：PR #5，`codex/baidu-adapter-core`，远端快照 `fbc29df12bc053a32a7fe50fc06c6e0228797384`；复审后连同 v3 文档提交 `3190a3f05fc81693fc59e98b91b739c927f1b282` 一起合并。
- hardening 源码提交：`fbc17d0fd2b26c164a852bfe593faadebe5eeb16`。与 fbc29df 的差异仅为状态表和验证文档，源码与本机验证记录对应。此前 v2 的“未 push”是本地执行时记录，现已由远端 PR 状态更新。
- v3 独立复审工作是远端源码、测试实现、验证记录和 CI 元数据复审；审查环境无 Dart/Flutter，未独立执行测试、macOS 构建或真实百度请求。
- 维护者在 [F3B Hardening 验证记录](validation/f3b-hardening.md) 中报告：format/analyze 通过，**131 passed / 0 failed / 0 skipped**，macOS Debug build 成功；百度包为 59 项。此处标明证据来源，不把报告视为本次独立复跑。
- 131 项分布：core 4、sources 11、application 8、annotations 3、library 4、documents 7、database 12、source_baidu 59、reader 9、design 7、app 7。
- 历史账号报告：192 页、186,328,013 字节、10 次 Range、2,565,069 字节（约 1.38%）；hardening 与本次复审均未重跑真实账号。合成 PNG 实验为 789,358 字节 archive、4 次 Range、199,534 字节（约 25.28%），不作为通用性能阈值。
- v3 复审读取 Actions run #51（41225087603）：failure、steps=[]、runner_id=0。没有实际测试步骤证据，不能称 CI 通过，也不能认定代码测试失败；确切阻塞原因未由当前响应确认。本次未 rerun/dispatch。
- 复审结论：**R1–R4/Q1 原阻塞项关闭；F3B Adapter Core 范围内 Approve with nits，已按用户本轮指示合并 PR #5。** 产品账号、安全持久化、来源 UI、下载和完整 UI 取消仍未完成。
- 合并收尾仅更新状态表，提交使用 `[skip ci]`；没有重跑测试、构建、真实账号或手动 rerun/dispatch。合并可能触发 main 自动 workflow，其结果未在本次核验，仍不称 CI 通过。
- F0/F1/F1.5/F2 的“已合并”沿用历史已合并 PR，不等于本次重新测试或最终产品验收。
- **仅以 ComicNotes 仓库为准。旧 Venera-Next PoC 的导出、深链、PDF/EPUB 等实现不计入当前完成度。**

状态定义：**已合并基础版**＝基础代码进入 main；**分支已实现 / 待复审**＝本地实现与验证完成、尚未审查合并；**分支实现待修**＝存在审查阻塞；**分支已修复 / 待复审**＝本机验证完成、待审查；**分支复审通过 / 待合并**＝源码审查通过但未进入 main；**仅实验验证**＝探针/测试可行、尚未产品接入；**部分实现**＝模型或局部功能存在；**计划中**＝未验收实现；**可选后置**＝非近期必要范围。

## 功能总表

| ID | 模块 / 预期功能 | 优先级 | 实现状态 | 证据与边界 | 下一完成条件 |
| --- | --- | --- | --- | --- | --- |
| ARCH-01 | 独立 Flutter/Dart 工程与模块边界 | 基础 | 已合并基础版 | F0/F1、F2；不是持续依赖原 fork 的产品 | 新 adapter 保持依赖单向，避免 UI 直接访问协议 |
| DATA-01 | Series / Publication / Document / Replica | 基础 | 已合并基础版 | F0/F1；逻辑作品、卷册、文件版本、副本分离 | 扩展来源不能复制阅读进度与批注 |
| DATA-02 | 页面身份、来源映射、SQLite 迁移 | 基础 | 已合并基础版 | F0/F1；PageId 与 locator 分离 | 新来源重开与副本切换继续保留页面身份 |
| UI-01 | 统一桌面视觉与 Design System | 核心 | 已合并基础版 | F1.5；深色 tokens、组件、Reader chrome | 新页面复用，非最终品牌/像素验收 |
| UI-02 | 浅色主题、最终图标与视觉精修 | 后续 | 计划中 | 当前为深色基础版 | 核心流程稳定后统一实施 |
| LIB-01 | 系列级海报墙与作品详情 | 核心 | 已合并基础版 | F1/F1.5；一系列一卡，包含卷册/文档入口 | 真实封面、元数据与更多状态接入 |
| LIB-02 | 手动书架 Shelf | 核心 | 已合并基础版 | 创建/删除、系列加入/移出；多对多 | 增强排序与管理体验 |
| LIB-03 | 继续阅读与阅读进度恢复 | 核心 | 已合并基础版 | Document 级进度、Series 聚合 | 真实远端/本地副本切换回归 |
| LIB-04 | 真实封面提取、缩略图与裁切 | 核心 | 计划中 | 海报当前仍有确定性占位；未验收完整封面链路 | 有界封面缓存与真实 CBZ 封面显示 |
| LIB-05 | 全局搜索、标签与智能书架 | 后续 | 部分实现 | 基础模型/筛选不等于完整搜索或智能规则 | 查询、编辑、筛选和规则 UI 闭环 |
| LIB-06 | Home / 最近添加 / 继续阅读首页 | 后续 | 计划中 | 不能把已有继续阅读按钮算成完整 Home | 独立首页工作流 |
| LIB-07 | 在线元数据、别名匹配、系列合并 | 后续 | 计划中 | 简单标题归组不等于完整识别或刮削 | 人工纠错优先，外部 metadata 不覆盖用户修改 |
| READ-01 | 本地 CBZ 导入与阅读 | 核心 | 已合并基础版 | README、F0/F1；随机访问 ZIP 索引 | 持续进行大文件与异常文件回归 |
| READ-02 | 单页/双页、LTR/RTL、分页/连续、宽页拆分、缩放 | 核心 | 已合并基础版 | README 与既有 Reader 测试 | 远端延迟/取消不能破坏导航与坐标 |
| READ-03 | 图片目录阅读 | 核心 | 计划中 | enum/扩展点不等于可用 adapter | 目录顺序、页面身份、导入和阅读闭环 |
| READ-04 | PDF 阅读与区域裁剪 | 核心 | 计划中 | 当前独立仓库未验收 PDF adapter | 页面几何、渲染、批注坐标及导出测试 |
| READ-05 | 图片型 EPUB 阅读 | 核心 | 计划中 | 不把可重排文本 EPUB 与图片漫画混同 | spine/resource 映射、页序与批注锚点 |
| READ-06 | CBR/RAR/7Z 等额外压缩格式 | 后续 | 计划中 | CBZ 支持不代表任意压缩包支持 | 库选择、许可证、安全与性能验收 |
| NOTE-01 | 矩形区域 + 文本笔记 | 核心 | 已合并基础版 | README；归一化坐标、SQLite 保存/恢复 | 编辑/删除/选择等完整交互继续完善 |
| NOTE-02 | 批注颜色、线宽、标签等完整编辑 UI | 核心 | 部分实现 | style/坐标版本等数据已存在，不代表工具 UI 齐全 | 用户可编辑且持久化，缩放/拆页无偏移 |
| NOTE-03 | Reader Inspector 与全局 Notes Workspace | 核心 | 计划中 | 完整 inspector 在 README 列为未来工作 | 本页/本卷/系列/全库筛选与编辑 |
| NOTE-04 | 笔记回到原页/区域、外部深链接 | 核心 | 部分实现 | 稳定锚点具备；完整 Zotero 式跳转未验收 | 冷启动 deep link、定位、区域聚焦和失联提示 |
| NOTE-05 | Markdown + 截图 + 出处导出 | 核心 | 计划中 | 旧 PoC 有参考，不计为独立版已实现 | 本地 assets、相对链接、稳定 ID、可回源 |
| NOTE-06 | 可移植备份/恢复、可选嵌入批注 | 后续 | 计划中 | SQLite 存储不等于可移植备份或写回源文件 | 先备份/sidecar；嵌入按格式单独决策 |
| REMOTE-01 | Source/Replica/Application 打开链路 | 基础 | 已合并基础版 | F2；Local + Fake Remote | 真实 provider 通过同一 use case 验收 |
| REMOTE-02 | 有界内存块缓存、LRU、同块请求去重 | 基础 | 已合并基础版 | F2；非磁盘离线缓存 | 真实网络异常与取消回归 |
| BAIDU-01 | 官方 dlink 与多位置 Range 可行性 | 百度优先 | 仅实验验证 | F3A/PR #4 已合并，12/12 探测成功 | 结论限于已测账号/文件/条件，不是全服务保证 |
| BAIDU-02 | Dart list/stat 与随机读取 adapter | 百度优先 | 已合并基础版 | fbc17d0 修复；fbc29df 为复审快照；R1–R4/Q1 源码及测试内容复核通过，维护者报告百度包 59 项通过 | 已合并于 c774ceb；F3C 接入授权与来源持久化，不等于账号/UI 可用 |
| BAIDU-03 | 真实 CBZ 首页面读取/解码 | 百度优先 | 仅实验验证 | 历史账号 192 页/约 1.38% 为维护者报告；hardening 使用合成 PNG、完整 use case、SQLite 重开，未复测真实账号 | 后续授权 smoke 分开记录；不把合成测试当账号复测 |
| BAIDU-04 | 首次授权、自动刷新、Keychain | 百度优先 | 分支已实现 / 待复审 | 开发设备授权、最小账号 UI、刷新互斥、原生 Keychain 已装配；自动化及合成宿主通过 | 真实账号 smoke 待授权执行；公开发行认证待定，不计完成 |
| BAIDU-05 | Source 配置持久化及重启恢复 | 百度优先 | 分支已实现 / 待复审 | schema 4→5，稳定身份、双存储恢复、断开防复活及缓存外 guard；Local 优先 | F3C 复审、真实账号端到端验收；尚未合并 |
| BAIDU-06 | 来源浏览器、添加漫画到资料库 | 百度优先 | 计划中 | 仅有 F3C 账号 sheet，没有来源文件浏览 UI | F3D：授权→浏览→加入系列→阅读→批注 |
| BAIDU-07 | fsid 移动/改名后的稳定性与重新关联 | 百度优先 | 计划中 | fsid 为 locator 候选，稳定性实验未结案 | 授权的临时文件实验与失联恢复设计 |
| OFFLINE-01 | 网盘下载队列、暂停/重试、离线副本 | 核心 | 计划中 | 下载状态模型不等于完整 Download Manager | F4：原子下载发布、校验、本地副本、同一 DocumentId |
| OFFLINE-02 | 磁盘缓存、空间预算与清理 | 后续 | 计划中 | 当前 F2 只有内存块缓存 | 区分可驱逐缓存与用户主动保留的下载 |
| SOURCE-01 | WebDAV / SMB / NAS | 后续 | 计划中 | 已按用户要求让位百度网盘 | 各自独立 adapter，复用现有 contract |
| SOURCE-02 | OneDrive / Dropbox / 其他网盘 | 后续 | 计划中 | 尚无已验收 provider | 按实际需求逐个接入 |
| SOURCE-03 | OPDS / Komga / Kavita 等漫画服务 | 后续 | 计划中 | 来源类型按实际 API 语义决定，不强塞文件协议 | 服务发现/目录/内容与存储接口分开 |
| SOURCE-04 | Venera 式在线漫画源与章节下载 | 可选后置 | 计划中 | 不计入近期四条核心主线 | 可替换内容 provider 与下载适配 |
| SYNC-01 | 跨设备进度/笔记同步 | 后续 | 计划中 | 本地持久化和多 Replica 不等于同步 | 冲突、版本、隐私、离线写入方案 |
| PLATFORM-01 | macOS 开发版 | 首要 | 已合并基础版 | 维护者记录 hardening 分支 Debug build 退出 0；本次审查未独立构建 | 签名/发布另行验收；不证明 iOS 可构建 |
| PLATFORM-02 | iPad 触控/Pencil/文件系统适配 | 第二平台 | 计划中 | 尚无产品验收 | 共享核心，独立触控与安全文件访问体验 |
| PLATFORM-03 | Windows / Android | 后续平台 | 计划中 | Flutter 工程支持不等于平台功能验收 | 构建、存储、输入、凭据与 UI 分别验收 |
| RELEASE-01 | 签名、公证、安装包、更新与许可审计 | 发布前 | 计划中 | Debug 成功不等于发行就绪 | 各目标平台发布清单与依赖来源审计 |
| QUALITY-01 | 本地回归与 CI 覆盖 | 持续 | 已合并基础版；F3C 增量待复审 | 本轮201/0/0，另1项原生宿主测试；新增本地脚本、CI 路径过滤/缓存/按需 macOS；远端未运行 | 本机结果不能替代 CI；获授权后再推送并验证 |
| OPTIONAL-01 | OCR / AI 辅助笔记 / 图床同步 | 可选后置 | 可选后置 | 不影响核心阅读、批注、本地导出 | 核心闭环稳定后再评估隐私与成本 |
| OPTIONAL-02 | 漫画编辑/制作工作台 | 可选后置 | 可选后置 | 用户明确非强求范围 | 独立模块，不扩大 Reader 核心 |

## F3B 审查项关闭状态

**基于 fbc29df 的静态复审，原 R1–R4/Q1 已关闭，当前 Adapter Core 已通过 PR #5 合并于 c774ceb。此结论不是独立运行测试、CI 绿灯或面向用户的百度功能完整验收。**

| 编号 | 复审状态 | 实现与测试证据 | 保留边界 |
| --- | --- | --- | --- |
| R1 | 原阻塞关闭 | 连接/响应头、正文空闲、跨重定向总 deadline；取消通知主动 abort；JSON/Range 上限；redirect 不读取正文；自有与注入 client 分开释放。18 项本地 HttpServer 测试包含 socket 断连、迟到 request 清理、共享 transport。 | 连接 Future 在 request 产生前不能靠 request.abort 中断，迟到对象仍清理。HTTP 层取消不等于完整 UI/CBZ 取消贯通。 |
| R2 | 原阻塞关闭 | start/limit 分页，保持首见顺序、去重、无进展/页预算显式失败；非法 list 不当空目录；目录 stat 只请求 limit=1。14 项分页测试。 | 未独立验证真实大目录；外部目录并发变更不承诺快照一致性；fsid 改名/移动未证明。 |
| R3 | 原阻塞关闭 | 共享加载不绑定首个 waiter token；每个 waiter 独立取消；Future identity 充当 generation；invalidate 隔离旧结果/旧 finally；invalidateRejected 不使新缓存再次失效。6 项并发测试加有限重试回归。 | 无等待者的请求可继续至 transport deadline；账号隔离、缓存预算、OAuth 刷新后置。 |
| R4 | 原阻塞关闭 | CBZ 原样 rethrow SourceException，保留对象/stack；失败只 close 一次且清理异常不覆盖业务错误。Application+factory+cache+CBZ 的打开/翻页错误测试保留 ZIP/CRC/fingerprint/unsupported 分类。10 项。 | 注入 cancelled 只证明类型传播；Reader 主动取消是独立功能。 |
| Q1 | 原验收缺口关闭 | 真实 transport 测试；合成可解码 PNG 256×128；SQLite 保存 page map、关闭数据库重开后身份一致；完整 Application 链路；负例；workflow 纳入百度包并 fail-fast。维护者记录百度包59项、合计131项通过。 | 本次未独立复跑；真实账号未复测；远端CI未验证。 |

复现命令、环境和本机执行证据：[F3B Hardening](validation/f3b-hardening.md)。文档中的“仅本地、未 push”描述的是该次执行结束时点，不代表当前 PR 仍未更新。

### 非阻塞收尾与下一阶段边界

- **N1**：F3C 分支 helper 只过滤预期连接关闭 SocketException；断言和其他异常传播，负例已验证，待复审。
- **N2**：F3C 分支将 `invalidateRejected` 与释放操作纳入 provider contract，fake 和实际 provider 均迁移并测试，待复审。
- F3C 已补账号隔离、HTTPS/origin/redirect、credential revision 与读取总预算。真实账号兼容性、CDN allowlist 完整性及公开发行认证仍需独立验收；不宣称发生过凭据泄漏。
- 最小账号页不等于 F3D 来源浏览；F4 下载和完整 Reader 主动取消仍不在本轮交付范围。

## 下一阶段顺序

1. **F3B**：已合并并冻结本轮范围，merge SHA `c774cebddf02936ab2802cba1de019e4b7a58fcb`。BAIDU-02 与 QUALITY-01 已标为“已合并基础版”；N1/N2 已在 F3C 本地增量处理、待复审。
2. **F3C**：本地实现及自动化验证完成，停在复审交付；真实账号验收未执行，公开发行认证未就绪，不提前进入 F3D/F4。
3. **F3D**：最小来源界面和添加到系列闭环，复用 CN 组件；验证真实远端阅读、笔记与重启恢复。
4. **F4**：下载与离线；与 Inspector、笔记回源跳转、Markdown/截图导出协调安排，避免长期只做网盘底层。
5. 多格式、真实封面、iPad 与后续来源按体验缺口推进；Windows/Android、在线源、编辑器后置。

## 维护规则

- 每次功能 PR 更新稳定 ID 的状态、证据和下一完成条件，不写无依据百分比。
- 只有进入 main 才能标“已合并”；模型/fixture/adapter 成功不等于产品 UI 完成。
- 分开记录源码检查、自动测试、真实账号、构建与发布；未运行就写未执行。
- 真实账号只保留脱敏指标，不提交 token、refresh token、Secret、fsid、真实路径或 dlink。
- 文档维护提交可用 `[skip ci]`，避免消耗 Actions 配额；不得用 skip 代替代码测试。
- 历史验证记录保持原执行时点事实；最新 PR/CI 状态在本表更新。
- 阶段冻结不是不修 bug；原 R/Q ID 关闭后保留证据，不反复扩成新架构阶段。

## 证据索引

- 已合并基础：[PR #1](https://github.com/threeyang3/ComicNotes/pull/1)、[PR #2](https://github.com/threeyang3/ComicNotes/pull/2)、[PR #3](https://github.com/threeyang3/ComicNotes/pull/3)、[PR #4](https://github.com/threeyang3/ComicNotes/pull/4)。
- 当前 [PR #5](https://github.com/threeyang3/ComicNotes/pull/5)：审查快照 `fbc29df12bc053a32a7fe50fc06c6e0228797384`；源码 `fbc17d0fd2b26c164a852bfe593faadebe5eeb16`。
- 本机执行记录：[F3B Hardening](validation/f3b-hardening.md)。
- 当前测试目录：[百度 adapter tests](https://github.com/threeyang3/ComicNotes/tree/fbc29df12bc053a32a7fe50fc06c6e0228797384/packages/comicnotes_source_baidu/test)。
- 当前实现目录：[百度 adapter source](https://github.com/threeyang3/ComicNotes/tree/fbc29df12bc053a32a7fe50fc06c6e0228797384/packages/comicnotes_source_baidu/lib/src)。
- CBZ 边界：[源码](https://github.com/threeyang3/ComicNotes/blob/fbc29df12bc053a32a7fe50fc06c6e0228797384/packages/comicnotes_documents/lib/src/cbz_document.dart)。
- 复审时 CI [run #51](https://github.com/threeyang3/ComicNotes/actions/runs/41225087603)：无 runner/steps，未完成测试验证。
- 历史首次审查源码：`03017f741016c9452892bbd88fbdf8741f4c83d8`，原 R1–R4/Q1 问题保留在历史版本中。
- 分页依据与 Dart 生命周期资料见验证记录及源码注释；本次未增加平台能力保证。

## 更新记录

| 日期 | 文档版本 | 变更 |
| --- | --- | --- |
| 2026-11-01 | v1 | 建立功能台账；分离 main/PR #5；记录 R1–R4/Q1。 |
| 2026-11-01 | v2 | 本机 hardening 完成；记录131项测试及macOS Debug build；CI/账号未复测。 |
| 2026-11-01 | v3 | 核对远端 fbc29df；源码复审关闭R1–R4/Q1，建议合并；状态仍为分支通过未合并；记录CI #51、N1/N2与F3C边界；未重跑测试或真实请求。 |
| 2026-11-01 | v4 | PR #5 已合并，记录实际 merge SHA c774ceb；BAIDU-02/QUALITY-01 改为已合并基础版；保留 N1/N2、CI 未验证及 F3C/F3D/F4 边界；仅文档收尾。 |

| 2026-11-01 | v5 | F3C 本地实现与验证；更新 BAIDU-04/05、QUALITY-01，记录201项回归与原生 Keychain；保留真实账号、Release、发行认证和远端 CI 未验收边界。 |
