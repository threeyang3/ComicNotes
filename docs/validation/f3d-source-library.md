# F3D 来源浏览、远程入库与阅读笔记验证

后续收口：F3D PR #8已合并为`20e85bc`；导航补丁`fb33f04`及合并前CI #59通过（239项、额外1项Keychain）。以下本地/待推送表述保留为当时验证时点，当前状态以开发台账为准。F4A证据另见[f4a-offline-replica.md](f4a-offline-replica.md)，不与F3D只读授权混用。


日期：2026-11-01。状态：本地实现与自动化验证完成，待复审，未推送。

## 基线与执行边界

- 仓库 remote `comicnotes`：`https://github.com/threeyang3/ComicNotes.git`。旧 origin/fork 指向 Venera 系列仓库，未用于本轮提交。
- 实际开工 main/远端 main 均为 `c3a12a2fe459b3b84ce4a64a5d8df409aa6e5038`；F3C merge `69b578b`，台账 v9。
- 新分支 `codex/source-browser-library`；核心/存储提交 `e395266`，App/测试提交与最终验证源码 `ba9091411216ed3d80536e87684170aaeb85a7cc`。
- Flutter 3.41.4（ff37bef603）、Dart 3.11.1、macOS 26.6（25G72）。没有批量升级依赖；App 测试显式声明已锁定的 archive 依赖，锁文件未变化。
- 原有未跟踪 android/、apple/、ios/、linux/、macos/、windows/、packages/rhttp/ 保留。未 reset/clean/stash/rebase，未更改 remote。
- 首次本地交付时：仅本地提交；未 push、创建/合并 PR、手动 rerun/dispatch Actions，未读取真实凭据或执行百度请求。之后用户明确授权的真实只读验证见下文；仍未 push/触发 CI。

## 可操作流程与实现边界

App 共用既有 CNSidebar，资料库、书架、来源和账号入口均可到达。已有百度来源从 composition 提供的根 locator 开始浏览；目录列表采用虚拟 ListView。用户可打开目录、返回上级、点击 breadcrumb、刷新、查看大小和已入库状态。目录栈保存访问过的 opaque locator，UI 不解析百度路径或 fsid，也不执行协议分页。

CBZ 提供明确的加入按钮，确认 sheet 选择已有系列或填写新系列、修改卷册标题，并说明联网和不下载整本。成功后进入既有系列详情，再按 DocumentId 使用同一 ReaderLauncher/OpenDocumentUseCase 阅读、保存区域笔记。已入库文件可定位既有系列，不重复生成卷册或暗中搬到另一系列。非支持格式不能走远程添加路径。

SourcesController 以 request generation、注册的 runtime identity、SourceSession 和取消 token 抑制迟到结果；离开、切源、刷新和断开取消旧操作。Registry 事件负责更新视图，不通过定时 restore 撤销健康 Reader。恢复中、无来源、需重授、Keychain 不可用和网络错误分别显示；错误不是空目录。

[ADR 0008](../adr/0008-source-browser-remote-import.md) 记录职责与提交点：

- 浏览不创建资料库实体，也不读取 CBZ 页图。
- DocumentInspector 与现有 DocumentFactory 共用同一格式分派和 CBZ parser，不构造 pageCount=1 的假 Document。
- 导入先在事务外完成 stat、bounded cache、ZIP 索引/页映射、首图读取及真实解码、关闭检查文档，再核对 size/revision 和取消/会话。
- 幂等键是 SourceId + adapter 给出的 canonical opaque locator。SQLite 查询全部 Replica，支持非首选副本；多 publication 关联等歧义显式失败。
- schema 仍为 v5：已有 source_id/location 唯一约束，无需迁移或删除旧数据。旧 schema 回归继续运行。
- BEGIN IMMEDIATE 内再查重，并提交 Series/Publication/Document/PublicationDocument/Replica/document_pages。复用私有写入方法，无嵌套 BEGIN；选择已有 Series 只用 ID，并在事务内读取当前元数据，跳过旧快照 upsert。
- 重复/并发/重启后添加返回原关联；fingerprint 改变不会覆盖旧 page map、进度或笔记。不同账号/不同 locator 不自动按同名合并。
- 提交前取消或会话变化不写库；同步短事务不能与 Dart 事件交错，仍在 COMMIT 前检查。提交成功后返回权威结果，离开页面只抑制导航，不删除条目或伪称未提交。
- 检查中的迟到 source/document 仍等待并关闭；不通过 Future.any 丢弃资源。Reader 页面拥有已交接的文档，未交接而上下文销毁的打开结果由 Launcher 回收；不销毁账号来源。
- 继续阅读优先 PageId，缺少映射才回退 index；metadata-only 条目不再模拟翻页。SQLite 海报墙/详情关联使用 PublicationId + DocumentId，不依赖对象引用。
- Reader 错误显示改为脱敏分类，不将原异常/URL插入页面；未更改阅读布局或 F3C 的 Q1 等待修复。

这里的首图与索引检查不等于逐页完整验收。fingerprint 沿用现有一致性信号，不做全文件新 hash；revision 缺失时只能依赖可用 size 与 fingerprint，不能承诺网盘目录/文件快照。没有下载队列、managed-storage 整本副本、跨账号内容去重或远端修改操作。

## 本机测试与宿主结果

开工前 `bash tools/check_comicnotes.sh`：退出0，209 passed / 0 failed / 0 skipped。此为本轮实际基线运行，不借用 CI #56。

最终命令：

```bash
bash tools/check_comicnotes.sh --macos
git diff --check
```

最终脚本退出0；显式产品路径 format 114文件、0改动，analyze无问题，diff check通过。计数：

| 范围 | passed | failed / skipped |
| --- | ---: | --- |
| core | 4 | 0 / 0 |
| sources | 11 | 0 / 0 |
| application | 8 | 0 / 0 |
| annotations | 3 | 0 / 0 |
| library | 4 | 0 / 0 |
| documents | 7 | 0 / 0 |
| database | 12 | 0 / 0 |
| source_baidu（含 F3B/F3C 回归） | 126 | 0 / 0 |
| reader | 9 | 0 / 0 |
| design | 7 | 0 / 0 |
| app（含 F3D 自动化） | 44 | 0 / 0 |
| **单元/组件总计** | **235** | **0 / 0** |
| **macOS 原生 Keychain 集成（额外）** | **1** | **0 / 0** |

新增26项测试主要位于 `apps/comicnotes/test/remote_library_test.dart`（21项）和 `source_ui_test.dart`（5项）。它们实走 Application、SQLite 和生产 SourcesController/ReaderLauncher；只替换平台/远端为合成 fixture。现有 widget 测试迁移到 DocumentId 注入，并将“假进度”断言改为不写进度、将冲突 PageId/index 断言改为稳定 PageId 优先。没有删除、skip 或放宽等待超时。

macOS Debug build退出0。`flutter test integration_test/keychain_smoke_test.dart -d macos --reporter expanded` 在实际 macOS App 宿主执行，退出0；仅随机合成 Keychain 项，不代替真实账号验收。已有 CoreSimulator 1174.9.2/1174.21.0 版本警告及 `Failed to foreground app; open returned 1` 仍出现，后续原生测试实际执行且通过。没有修改SDK、签名、系统权限或 sandbox。

临时原始日志：`/tmp/f3d-baseline.log`、`/tmp/f3d-final-validation.log`。本记录保存命令、源码与结果，临时日志不是仓库交付依赖。

## D01–D19 证据索引

| 编号 | 实际验证 |
| --- | --- |
| D01 | source_ui：真实 Sources 导航入口，恢复中/无来源/不可用需重授分开；原本地 App/Reader 回归通过 |
| D02 | remote_library：opaque 根/子目录/返回/刷新栈；source_ui：长名、1100→760窗口、Escape取消确认，未读取文件或入库 |
| D03 | controller：2000项列表、完整结果、empty与offline分开；原百度完整分页/预算失败回归保留 |
| D04 | controller：旧目录慢于新请求、切换来源、离开、断开后的迟到结果被丢弃；不会保留前账号条目 |
| D05 | 浏览时 opens=0、目录不写库；非CBZ提交在打开流前拒绝 |
| D06 | 实际导入新系列及第二卷；真实SQLite海报墙一张卡、详情两行 |
| D07 | 添加前修改目标Series作者/描述；按SeriesId添加第二卷后保留当前元数据 |
| D08 | 坏ZIP、无图片、坏首图、timeout、检查期间revision变化，所有库实体计数为0且source关闭 |
| D09 | 两个并发添加仅一个created；重复选择不同系列仍返回原关联；重开后幂等；保留page map/进度/笔记；内容替换报fingerprint不匹配 |
| D10 | 非preferred remote replica仍查重；不同账号相同locator独立；同名不同locator第二卷不合并 |
| D11 | SQLite trigger注入page写失败，全部六类实体回滚；现有旧schema测试12项保留；历史多publication关联歧义不删数据 |
| D12 | 打开流/检查文档暂停期间取消或断开不入库；事务precommit抛错回滚；提交成功后controller离开保留created结果和条目。本实现没有异步提交队列，提交前检查覆盖入口 |
| D13 | 迟到raw/document关闭一次；图片错误不被清理错误替换；打开后widget销毁关闭；正常Reader关闭的open/close数量相等 |
| D14 | 实际App：Browse→确认标题→Add→SQLite系列详情→OpenDocumentUseCase→Reader，无UI CBZ路径旁路 |
| D15 | App拖选第2页区域并保存笔记，销毁UI/运行时并关闭SQLite，再创建依赖重开恢复页/笔记；文件数据库测试另实走SqliteSourceAccountStore + SourceAccounts恢复新runtime，Source/Document/Page身份保持 |
| D16 | OpenDocumentUseCase读取后断开SourceAccounts，缓存再次取页失败；库条目、进度与笔记保留；本地副本回归通过 |
| D17 | SQLite返回新对象仍显示系列；同系列两卷计数正确；系列详情和继续阅读可达 |
| D18 | 真实合成PNG组成大CBZ；导入和首次打开各自解码首图并统计传输，读取量小于整本的一半，无整本复制 |
| D19 | 原F3C R1/R2/N1/Q1、F3B本地HTTP、数据库迁移、local/Reader/design/app均进入同一完整脚本并通过 |

## 读取指标（合成，非真实百度）

Fixture：12张256×256合成RGB PNG，像素采用固定随机种子，不使用无关填充。CBZ为2,366,290字节；测试cache block 32KiB、容量256KiB。

| 阶段 | 随机读取次数 | 读取字节 | 占archive |
| --- | ---: | ---: | ---: |
| 目录浏览 | 0 | 0 | 0% |
| 添加检查（ZIP索引＋首图解码） | 10 | 301,906 | 约12.76% |
| 入库后首次打开＋首图解码（新的缓存实例） | 10 | 301,906 | 约12.76% |

上述为独立阶段，不把缓存命中与网络成本混算。重启恢复验证身份/进度/笔记，本轮没有单独报告重开读取量。测试断言显著少于整本，不将12.76%或历史F3A/F3B比例固定为性能承诺。生产默认cache配置不同，实际请求比例可能不同。

## 未执行与停止条件

- F3D CI：未执行；没有推送或手动触发。F3C #56是历史结果，不代表本分支。
- 新设备授权、真实 token 刷新/轮换：未执行。既有有效账号的单 CBZ 只读验证已执行，范围见下文。
- Release本轮未重试；保留F3C已有framework架构失败与公开发行认证关闭边界。未验证Windows/Android/iPad。
- 结论：**开发版自动化闭环通过，既有真实账号的限定只读 smoke 通过。** 本地分支待复审，不合并，不进入F4/批量同步/其他网盘。


## 用户授权后的真实只读验证（2026-11-01）

用户明确授权使用现有百度账号，自选 CBZ 验证浏览、入库、阅读及重启恢复；不得修改网盘文件或下载整本。本次在 macOS 原生 Flutter integration test 宿主执行，生产源码仍为 `ba90914`，只新增显式 opt-in 的 `apps/comicnotes/integration_test/baidu_readonly_smoke_test.dart`，没有修改产品代码或 CI。

### 接入与隔离

- 先以官方 `uinfo` GET 核对已有本机 probe 访问令牌，返回 `errno=0`。原 App 数据库尚无账号记录，因此没有宣称已有生产 App 账号已配置。
- 从已有漫画目录选择一个 158,574,225 字节、192 页 CBZ（目录共14项）；文件名、路径、fsid、账号标识、token和dlink不进入仓库记录。选择过程只有目录/身份 GET。
- 用现有令牌建立专用 smoke SourceAccount，通过真正的 macOS Keychain bridge 保存；SQLite、输入与结果位于 App sandbox 内独立的 `f3d-real-smoke/`，不改用户原资料库。临时输入目录权限0700、凭据输入0600，不通过命令参数/dart-define传递token。
- 使用生产 `SourceAccounts`、`SourcesController`、百度 HTTP/Range adapter、`AddRemotePublication`、SQLite catalog、`OpenDocumentUseCase`、图像解码器；缓存维持生产默认256 KiB块。测试 transport 只计数并限额，不伪造任何网络响应。
- 每个读取进程在发请求前预留 Range 最大正文预算，最多8 MiB；仅 GET，成功 Range 均断言206。不建立整本副本。统计是成功 Range 正文字节，不含 HTTP/TLS、JSON或图像解码内存。

### 执行与结果

在 `apps/comicnotes` 运行：

```sh
flutter test integration_test/baidu_readonly_smoke_test.dart -d macos --dart-define=F3D_REAL_PHASE=import --reporter expanded
flutter test integration_test/baidu_readonly_smoke_test.dart -d macos --dart-define=F3D_REAL_PHASE=restart --reporter expanded
flutter test integration_test/baidu_readonly_smoke_test.dart -d macos --dart-define=F3D_REAL_PHASE=cleanup --reporter expanded
```

这是授权后手动准备私有输入的验证入口，默认 phase 为空时跳过，不加入自动 CI。首次运行需要空的隔离库；不要删除已有用户库来满足此前提。`input.json` 的结构为 `token`（原既有token JSON对象）、`directory`、`fsid`字符串、`size`整数；禁止提交真实输入。

- **import：1 passed，退出0。** 身份检查成功，真实目录浏览成功且不读取archive；控制器执行单本入库，新建一个系列/卷，得到192个页面映射；统一DocumentId打开，读取并解码前两页，保存第二页进度。
- **restart：1 passed，退出0。** 首进程PID49696已退出，新进程PID50884重新读取SQLite与真正Keychain，执行restore；SourceId、DocumentId、PageId及第二页进度一致。重新浏览后查到已有入库记录；实际SourcesScreen滚动到该卷显示“已入库”，实际ComicReaderScreen从第二页解码、显示图片，无加载指示器和Flutter异常。
- 重启阶段不再次导入、不沿用旧进程的document/cache，不把同进程关闭数据库称为进程重启。UI由原生integration test驱动；入库确认通过生产控制器调用，并非手工点击完整授权/入库对话框。
- **cleanup：1 passed，退出0。** 原生Keychain删除操作完成，临时input.json不存在；原probe令牌文件仍在，隔离SQLite及无token报告保留。
- 测试脚本最初漏了 sources 包 import，编译失败后修正，未发出读取请求；restart UI断言先因目标行不在首屏失败，再因`.first` finder在空结果上提前求值失败，均修正脚本后通过。这两次restart尝试只有目录请求、0 archive字节，没有改产品代码或放宽断言。
- 原生构建仍出现既有CoreSimulator版本警告和`Failed to foreground app; open returned 1`，实际宿主测试均启动并通过；未更改SDK/签名/sandbox。

| 独立阶段 | Range次数 | 正文字节 | 占整本 |
| --- | ---: | ---: | ---: |
| 目录浏览 | 0 | 0 | 0% |
| 入库检查（索引+首图） | 9 | 2,336,401 | 1.473% |
| 首次打开、读取前两页（不含入库） | 10 | 2,598,545 | 1.639% |
| 新进程恢复、读取第二页并显示Reader | 3 | 763,537 | 0.482% |
| **完整成功流程合计** | **22** | **5,698,483** | **3.594%** |

两次初期restart UI失败未增加Range数据，故本次已知archive读取合计同上。比例仅描述本样本；不把历史1.38%、合成样本12.76%或此次比例作为通用性能门槛。

### 验收边界与本地证据

既有账号下的目录→入库→读取→跨进程来源/进度恢复通过。未执行新设备OAuth授权、真实refresh token轮换、撤销授权、多账号隔离真实测试、真实账号笔记交互或Release；测试runtime明确使用静态既有访问令牌，不替代F3C生产刷新provider验收。原有235项及合成原生Keychain测试仍为上一轮结果，不因本次smoke而重新宣称全量运行。

本地原始日志：`/tmp/f3d-real-import.log`、`/tmp/f3d-real-restart.log`、`/tmp/f3d-real-cleanup.log`；两次UI脚本失败分别保留在`/tmp/f3d-real-restart-first-attempt.log`与`/tmp/f3d-real-restart-scroll-attempt.log`。隔离库和无token的阶段JSON保留供复核；本次临时Keychain项和输入凭据副本在cleanup移除，原probe令牌文件未修改。没有触发Actions、推送、PR或合并。

本次smoke脚本SHA-256：`d6653fb21944eeffd25645ee2d7fcb82c3e0b9caeaecc445008c13c21d9dbd78`。最终脚本format、定向analyze与diff check通过；未重跑不受影响的235项全量测试。


## PR #8 导航生命周期补丁（2026-11-01，R1 / N1）

审查基线为8e7b9a3，CI #58全绿有效。此次只修改LibraryScreen导航意图与ReaderLauncher迟到结果有效性，未重做账号、入库事务或Reader网络取消机制。N2全库查询成本作为后续项记录于状态表。

- Library统一section切换入口同步递增navigation并对Sources调用leave，早于下一帧dispose；onShow检查捕获的navigation和当前section。
- 新详情/新打开请求也递增generation。ReaderLauncher收到文档后检查mounted及请求有效性，然后才保存页映射和导航；过时结果走既有finally关闭路径。已交给Reader的文档仍由Reader释放。
- 新增navigation_lifecycle_test.dart四项，全部通过真实ComicNotesApp→LibraryScreen事件进入：
  1. 暂停最终stat→点击All titles→确认Sources仍mounted（未pump）→放行stat并idle排空微任务：不入库、不跳详情、只关闭一次。
  2. 真实import事务已经提交后暂停结果交付→同样侧栏离开：条目保留、不跳详情、只关闭一次。
  3. 系列详情打开A未完成→切到Sources，Library仍mounted→A迟到：不push Reader，关闭一次。
  4. A/B依次打开、B先完成→A迟到：仍只有B的Reader，A关闭一次；卸载后全部资源关闭次数等于打开次数。
- 在旧产品实现先执行，**0 passed / 4 failed**，失败分别为错误提交、旧详情导航和迟到文档未回收；修复后**4 passed / 0 failed**。日志 `/tmp/f3d-nav-before.log`、`/tmp/f3d-nav-after.log`。完整检查最初发现一个新增if缺少花括号的lint，修正后重跑。
- 本轮没有再次访问真实百度账号；先前的限定只读结果仍只属于当时的源码/样本，不冒充补丁后真实复测。


补丁最终本机完整验证：`bash tools/check_comicnotes.sh --macos` 退出0（`/tmp/f3d-navigation-validation.log`）。Format 116个文件0改动、analyze无问题；八个纯Dart包175、Reader9、Design7、App48，合计**239 passed / 0 failed / 0 skipped**；macOS Debug构建成功，另**1项原生Keychain测试通过**。保留既有CoreSimulator/foreground警告，不改变SDK/权限。补丁CI将在推送后由PR自动运行；#58仅为旧head结果，新head状态追加到PR描述，不做文档空推送。
