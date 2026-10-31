# ComicNotes 开发状态表

版本：v1｜更新日期：2026-11-01｜维护路径：`docs/development-status.md`

## 基线与证据口径

- 已合并基线：`main`，`19849b3545e8622ab3367cbd8624fad057f0afcf`。
- 当前审查：PR #5，`codex/baidu-adapter-core`，源码提交 `03017f741016c9452892bbd88fbdf8741f4c83d8`。
- 本次为远端源码、测试内容和 PR 报告审查；未在审查环境执行 Dart/Flutter、macOS 构建或真实百度账号请求。
- PR #5 自报：Dart analyze/test 与 sources/documents/application 回归通过；真实 CBZ 为 192 页，首图解码成功，文件大小 186,328,013 字节，10 次 Range 请求，读取 2,565,069 字节，约 1.38%。这些是维护者提供的实验结果，不是本次独立复测。
- 当前 Actions run #50 显示 failure，但 job 的 steps 为空、runner_id=0；不能据此判断代码测试失败，也不能称 CI 通过。具体配额原因未由当前返回信息独立确认。
- F0/F1/F1.5/F2 的“已合并”沿用已合并 PR 的代码/历史验证记录，不等于本次重新测试，也不表示最终产品全部验收。
- **仅以 ComicNotes 仓库为准。旧 Venera-Next PoC 的导出、深链、PDF/EPUB 等实现不计入当前完成度。**

状态定义：**已合并基础版**＝基础代码进入 main；**分支实现待修**＝已编码但审查未放行；**仅实验验证**＝探针/测试可行、尚未产品接入；**部分实现**＝模型或局部功能存在；**计划中**＝未验收实现；**可选后置**＝不属于近期必要范围。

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
| BAIDU-02 | Dart list/stat 与随机读取 adapter | 百度优先 | 分支实现待修 | PR #5，03017f7；见下方 R1–R4 | 修复本轮问题并增加本地可复现测试 |
| BAIDU-03 | 真实 CBZ 首页面读取/解码 | 百度优先 | 仅实验验证 | PR #5 自报 192 页、10 请求、约 1.38% 流量 | 保存脱敏复现命令/结果；真实 use case 与重开测试 |
| BAIDU-04 | 首次授权、自动刷新、Keychain | 百度优先 | 部分实现 | CLI 探针存在；生产仅 StaticBaiduCredentialProvider | F3C：账号状态、刷新互斥、安全存储、注销 |
| BAIDU-05 | Source 配置持久化及重启恢复 | 百度优先 | 计划中 | App 目前仅注册 LocalStorageSource | F3C：来源记录、credential 引用与恢复 |
| BAIDU-06 | 来源浏览器、添加漫画到资料库 | 百度优先 | 计划中 | F3B 明确无 Sources UI | F3D：授权→浏览→加入系列→阅读→批注 |
| BAIDU-07 | fsid 移动/改名后的稳定性与重新关联 | 百度优先 | 计划中 | fsid 为 locator 候选，稳定性实验未结案 | 授权的临时文件实验与失联恢复设计 |
| OFFLINE-01 | 网盘下载队列、暂停/重试、离线副本 | 核心 | 计划中 | 下载状态模型不等于完整 Download Manager | F4：原子下载发布、校验、本地副本、同一 DocumentId |
| OFFLINE-02 | 磁盘缓存、空间预算与清理 | 后续 | 计划中 | 当前 F2 只有内存块缓存 | 区分可驱逐缓存与用户主动保留的下载 |
| SOURCE-01 | WebDAV / SMB / NAS | 后续 | 计划中 | 已按用户要求让位百度网盘 | 各自独立 adapter，复用现有 contract |
| SOURCE-02 | OneDrive / Dropbox / 其他网盘 | 后续 | 计划中 | 尚无已验收 provider | 按实际需求逐个接入 |
| SOURCE-03 | OPDS / Komga / Kavita 等漫画服务 | 后续 | 计划中 | 来源类型按实际 API 语义决定，不强塞文件协议 | 服务发现/目录/内容与存储接口分开 |
| SOURCE-04 | Venera 式在线漫画源与章节下载 | 可选后置 | 计划中 | 不计入近期四条核心主线 | 可替换内容 provider 与下载适配 |
| SYNC-01 | 跨设备进度/笔记同步 | 后续 | 计划中 | 本地持久化和多 Replica 不等于同步 | 冲突、版本、隐私、离线写入方案 |
| PLATFORM-01 | macOS 开发版 | 首要 | 已合并基础版 | 历史 PR 报告 Debug 构建通过；本次未重跑 | 本轮回归与后续签名/发布验收 |
| PLATFORM-02 | iPad 触控/Pencil/文件系统适配 | 第二平台 | 计划中 | 尚无产品验收 | 共享核心，独立触控与安全文件访问体验 |
| PLATFORM-03 | Windows / Android | 后续平台 | 计划中 | Flutter 工程支持不等于平台功能验收 | 构建、存储、输入、凭据与 UI 分别验收 |
| RELEASE-01 | 签名、公证、安装包、更新与许可审计 | 发布前 | 计划中 | Debug 成功不等于发行就绪 | 各目标平台发布清单与依赖来源审计 |
| QUALITY-01 | 本地回归与 CI 覆盖 | 持续 | 部分实现 | 现有 workflow 未纳入 source_baidu；run #50 未执行步骤 | 先本地完整测试；补配置，不要求反复重跑收费 CI |
| OPTIONAL-01 | OCR / AI 辅助笔记 / 图床同步 | 可选后置 | 可选后置 | 不影响核心阅读、批注、本地导出 | 核心闭环稳定后再评估隐私与成本 |
| OPTIONAL-02 | 漫画编辑/制作工作台 | 可选后置 | 可选后置 | 用户明确非强求范围 | 独立模块，不扩大 Reader 核心 |

## 本次审查结论与关闭条件

**PR #5：架构方向保留，暂缓合并；完成一次有边界的 F3B hardening。没有必要重写 Reader、数据模型或设计系统。**

| 编号 | 级别 | 定位 | 可复现问题 / 缺口 | 关闭条件 |
| --- | --- | --- | --- | --- |
| R1 | P1 | `baidu_http_transport.dart` | timeout 只覆盖建立请求/等待响应头；正文 moveNext 和 redirect drain 无超时。取消只在 chunk 到达后检查；服务器停发正文时无法及时取消。redirect drain 不受 Range maxBytes 限制，JSON 正文也无限制。 | 本地 HttpServer 测试 headers 后 stall、取消、超时、大 redirect body；配置正文/总体 deadline 与 JSON/redirect 上限，正确停止订阅/请求。HttpClient 自有与外部注入的释放边界明确。 |
| R2 | P1 | `baidu_api_client.dart:listDirectory` | 仅请求一次 method=list/dir，没有 start/limit 或分页循环；大目录会返回部分结果且调用方无法知道。不合法 list 响应被当作空目录。 | 分页或明确返回 continuation；空目录与协议错误分开。覆盖多页、恰好整页、重复页、取消与错误响应；不要简单提高 limit。 |
| R3 | P1 | `baidu_download_link_provider.dart:link/invalidate` | 同 fsid 的共享 Future 使用首个调用者的 cancellation；A 取消会连带影响 B。invalidate 只删 _cached，不处理仍在运行的旧 _inFlight。 | 独立 waiter 取消与共享请求生命周期；generation/等价失效方案。A 取消/B 成功且仅一次上游；旧请求完成不重新污染失效后的缓存。 |
| R4 | P1 | `comicnotes_documents/src/cbz_document.dart:openSource/_readPage` | 非 ComicDocumentException 被转换成字符串式 ComicDocumentException；真实传输的 SourceException.offline/timeout/cancelled 等经过 CBZ 后丢失类型。是既有集成边界问题，不是百度协议应入侵 Reader 的理由。 | 保留 SourceException 或结构化 cause；Application 全链路测试在打开/翻页阶段保持 kind，并保留文件损坏/fingerprint mismatch 的独立语义。 |
| Q1 | 验收缺口 | `baidu_adapter_test.dart` 与 workflow | 当前 5 个测试全部用 fake transport，没有运行真实 HttpBaiduHttpTransport；CBZ fixture 是随机字节加 jpg 名称，不是图像解码验证；未通过 OpenDocumentUseCase 测重开与 PageId。新 package 未进入 format/analyze/test 列表。 | 增加本地真实 HTTP transport tests、Application+持久化 pageMap 测试和可解码图像 fixture；新 package 加质量入口；实际本地命令结果与源码 SHA 一起记录。 |

P2 后续收敛：临时链接缓存的容量/生命周期与账号隔离；刷新 dlink 后比较 revision/size 防止不同文件版本混读；可信 HTTPS/重定向策略、禁止向不受信目标发送凭据；错误消息和 cause 的日志脱敏。当前未观察到实际凭据泄漏，不把策略缺口写成已发生的安全事件。自动 token refresh 和 Keychain 属于 F3C，不因 F3B 只有静态 provider 而扩大范围。

## 下一阶段顺序

1. **F3B hardening**：关闭 R1–R4、补 Q1 的本地验证后合并。
2. **F3C**：应用账号授权、凭据安全保存/刷新、Source 持久化；不在客户端硬编码 Secret。
3. **F3D**：最小来源界面和添加到系列的闭环；复用 CN 组件，不重做 UI。
4. **F4**：下载与离线；与核心笔记闭环（Inspector、回源跳转、Markdown/截图导出）协调安排，避免所有工作长期停留在网盘底层。
5. 多格式、真实封面、iPad 与后续来源按体验缺口推进；Windows/Android、在线源、编辑器后置。

## 维护规则

- 每次功能 PR 更新对应稳定 ID 的“实现状态 / 证据 / 下一完成条件”，不要只改完成百分比。
- 只有进入 main 后才能从“分支实现”改为“已合并”；API/数据模型/fixture 通过不等于产品界面已完成。
- 分开记录：源码检查、自动测试、真实账号验证、构建、发布。没有运行必须写“未执行”。
- 真实账号实验仅保存脱敏的聚合指标和复现步骤；不提交 token、refresh token、Secret、fsid、真实目录或 dlink。
- 本文档更新不应触发昂贵的完整构建。文档提交可用 `[skip ci]`；源码修复仍需本地测试与按配额安排的 CI，不以 skip 代替验收。
- 阶段冻结不代表已知 bug 永不修复；修复记录使用上述 R/Q ID，关闭后保留证据。

## 证据索引

- 历史基线：[PR #1](https://github.com/threeyang3/ComicNotes/pull/1)、[PR #2](https://github.com/threeyang3/ComicNotes/pull/2)、[PR #3](https://github.com/threeyang3/ComicNotes/pull/3)、[PR #4](https://github.com/threeyang3/ComicNotes/pull/4)。
- 当前实现及维护者测试报告：[PR #5](https://github.com/threeyang3/ComicNotes/pull/5)，审查源码固定为 `03017f741016c9452892bbd88fbdf8741f4c83d8`。
- HTTP transport：[源码](https://github.com/threeyang3/ComicNotes/blob/03017f741016c9452892bbd88fbdf8741f4c83d8/packages/comicnotes_source_baidu/lib/src/baidu_http_transport.dart)。
- API list/stat：[源码](https://github.com/threeyang3/ComicNotes/blob/03017f741016c9452892bbd88fbdf8741f4c83d8/packages/comicnotes_source_baidu/lib/src/baidu_api_client.dart)。
- 临时链接：[源码](https://github.com/threeyang3/ComicNotes/blob/03017f741016c9452892bbd88fbdf8741f4c83d8/packages/comicnotes_source_baidu/lib/src/baidu_download_link_provider.dart)。
- CBZ 异常边界：[源码](https://github.com/threeyang3/ComicNotes/blob/03017f741016c9452892bbd88fbdf8741f4c83d8/packages/comicnotes_documents/lib/src/cbz_document.dart)。
- 本轮测试：[源码](https://github.com/threeyang3/ComicNotes/blob/03017f741016c9452892bbd88fbdf8741f4c83d8/packages/comicnotes_source_baidu/test/baidu_adapter_test.dart)。
- 百度官方 SDK 的 ListParams 文档：[start/limit](https://pkg.go.dev/github.com/baidu-netdisk/baidu-drive-sdk-go/baidudriver/api#ListParams)。
- Dart [Future.timeout](https://api.dart.dev/dart-async/Future/timeout.html)、[StreamIterator.moveNext](https://api.dart.dev/dart-async/StreamIterator/moveNext.html)、[HttpClientRequest.abort](https://api.dart.dev/dart-io/HttpClientRequest/abort.html)。

## 更新记录

| 日期 | 文档版本 | 变更 |
| --- | --- | --- |
| 2026-11-01 | v1 | 建立功能台账；分离 main 与 PR #5 状态；记录 F3B 审查项 R1–R4/Q1 与下一阶段门槛。 |
