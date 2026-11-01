# F3D 来源浏览、远程入库与阅读笔记验证

日期：2026-11-01。状态：本地实现与自动化验证完成，待复审，未推送。

## 基线与执行边界

- 仓库 remote `comicnotes`：`https://github.com/threeyang3/ComicNotes.git`。旧 origin/fork 指向 Venera 系列仓库，未用于本轮提交。
- 实际开工 main/远端 main 均为 `c3a12a2fe459b3b84ce4a64a5d8df409aa6e5038`；F3C merge `69b578b`，台账 v9。
- 新分支 `codex/source-browser-library`；核心/存储提交 `e395266`，App/测试提交与最终验证源码 `ba9091411216ed3d80536e87684170aaeb85a7cc`。
- Flutter 3.41.4（ff37bef603）、Dart 3.11.1、macOS 26.6（25G72）。没有批量升级依赖；App 测试显式声明已锁定的 archive 依赖，锁文件未变化。
- 原有未跟踪 android/、apple/、ios/、linux/、macos/、windows/、packages/rhttp/ 保留。未 reset/clean/stash/rebase，未更改 remote。
- 仅本地提交；未 push、创建/合并 PR、手动 rerun/dispatch Actions。未读取 probe token、用户真实 Keychain 凭据，未启动浏览器或执行真实百度请求。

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
- 真实百度授权、目录、单本导入、真实token刷新、退出重启闭环：未执行，需用户另行授权并指定测试目录/文件。
- Release本轮未重试；保留F3C已有framework架构失败与公开发行认证关闭边界。未验证Windows/Android/iPad。
- 结论：**开发版自动化闭环通过，真实账号待验收。** 本地分支待复审，不合并，不进入F4/批量同步/其他网盘。
