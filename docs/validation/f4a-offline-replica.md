# F4A：单本文档下载与离线副本验证

日期：2026-11-01（Asia/Shanghai）。状态：本地实现，待复审，未推送。

## 基线、环境与源码

- 目标仓库URL：`https://github.com/threeyang3/ComicNotes.git`，本机remote名`comicnotes`。`origin`/`fork`为Venera仓库，未使用。
- 开始工作树为`codex/source-browser-library` / `fb33f04`；fetch后从实际`comicnotes/main` / **20e85bc05e97ffd678c8230e337eb3501d05024a**创建`codex/offline-replica`，未强制回退或覆盖改动。
- F3D PR #8已经合并；导航补丁fb33f04与合并前CI #59的239项及额外1项Keychain属于历史证据，不冒充本轮/merge SHA运行。
- 本轮先实际执行`bash tools/check_comicnotes.sh`，退出0，**239 passed / 0 failed / 0 skipped**；日志`/tmp/f4a-baseline.log`。原schema v5、台账v12。
- Flutter **3.41.4 / ff37bef603**，Dart **3.11.1**，macOS **26.6 / 25G72**。未升级SDK、依赖锁定版本、runner或签名。
- 核心提交：`ca61e40`；最终产品及测试源码：**d86fc82e09b31a7a35f27fa533ccefaf484193f4**。此后只更新文档。
- 原有未跟踪`android/ apple/ ios/ linux/ macos/ windows/ packages/rhttp/`保持不动。没有reset/clean/stash/rebase或改remote，没有浏览器步骤。

## 实现与提交协议

详见[ADR 0009](../adr/0009-offline-replica.md)。AppDependencies持有一个OfflineCoordinator，页面只是订阅状态。离开详情/Sources不会取消下载；重复同本返回同一Future，另一本文档明确busy；重试必须等旧任务的句柄和清理完成。

`preparing → transferring → verifying → publishing → completed`，另有cancelled/failed/interrupted/cleanupRequired/deleting/deleted/missing。远端Replica不被标成downloading或因下载失败而missing。原DownloadState枚举保留兼容，不与这套操作状态混用。

1. 选择可用远端Replica（多个时UI选择），捕获SourceBinding、会话和原Document/pageMap。已有有效本地Replica不重复下载。
2. 保存唯一operation UUID与preparing记录，stat和随机源length必须一致且大于0。
3. 默认**1 MiB**上限顺序读取/写入，末块裁剪，短读按实际成功写入字节前进，单次请求一套原有预算，无全书外层重试或Reader LRU。传输增量SHA-256；不分配整本buffer。
4. flush及close成功后再校验。读回SHA按块进行；用原DocumentId、expectedFingerprint与原pageMap从.part数据源打开，严格比较页序/ID/匹配信息，顺序读取所有图片页（解压、长度与CRC），首图真正解码。沿用CBZ每页压缩/解压256 MiB上限，不累计多页，页间让出事件循环。
5. 前后stat核对size/revision。保存publishing意图，然后同卷POSIX **link + unlink** 发布，link原子拒绝已有目标；最终归属先持久化，再移除staging链接。文件操作不伪装成SQLite原子事务。
6. 每个await后检查取消/会话；短SQLite事务再次核对Document fingerprint/pageMap/操作世代，登记同一Document下`local / managedLocal / available`并完成操作。**该事务提交是可用副本的逻辑提交点**。提交之后的取消/断开不删除产物。

传输文件和验证文档各自拥有句柄；取消等待底层操作收尾，不用Future.any丢弃迟到句柄，不关闭账号共享transport。SessionStorageSource新增cancellable读取透传，保留会话检查；普通Reader仍使用现有入口。

## 归属、恢复、删除与离线打开

- 专用目录：Application Support中的`offline/staging/<UUID>.part`及`offline/objects/<UUID>.cbz`。独占创建、内部UUID命名；路径每个组件检查类型并拒绝symlink、越界与非普通文件；不递归扫描/删除目录，不触碰旧导入或未知文件。
- operation ID同时标识该尝试唯一artifact；最终ReplicaId由其派生。v6新表持久化源Replica/SourceId、Document、原fingerprint/page-map前提、长度/revision、written、阶段、SHA、归属标记、安全错误码和更新时间。没有token、dlink或鉴权URL。
- `ownsStage/ownsFinal`只在创建/发布成功后记录。应用恰在文件操作成功、归属落库前中断时，不猜测文件归属：保留cleanupRequired，不删除未知产物、不自动发布；可能需要人工处理冲突文件。此保守状态会阻止该文档再次下载。
- 启动恢复在账号restore之前独立完成，不联网、不等待Keychain。未提交的已归属产物清理为interrupted；完成记录保留；缺失文件标missing；错误长度/不安全路径隔离为不可选。单项失败保留待清理状态；隔离落库失败时使用锁的运行时隔离仍阻止打开该副本。
- 删除只针对操作表明确拥有的artifact，先获取使用锁、事务deleting并禁用Replica，再删除文件，最后事务移除Replica。文件不存在可完成清理；文件/最终SQL失败保留deleting供重启恢复。已有Reader或正在打开的句柄交接窗口拒绝删除，提示先关闭。
- OpenDocumentUseCase在选择后、打开前获取Replica使用租约，直到Reader真正close完成才释放。重复close共享同一个完成Future。健康本地副本不读远端/凭据；仅本地真实ENOENT/ENOTDIR标missing并有限换候选。权限、取消、损坏/fingerprint问题保守报错。
- UI只使用按Document的轻量SQL投影（不取page_map），显示进度/校验/保存/取消/从头重试/删除；不完成后跳页。最后一个已知可用来源被删除时警告，账号断开不自动删下载。

## O01–O22 回归对应

新增测试使用有效合成PNG/CBZ、可控Source、真实临时目录和磁盘SQLite；不访问真实账号。测试中的readAsBytes只用于比对合成fixture，产品复制/校验没有全书内存读取。

`offline_replica_test.dart`（App测试目录，34项）与`offline_lifecycle_test.dart`（12项）对应如下：

| 编号 | 本轮实际证据 |
| --- | --- |
| O01 | 下载后精确比较Series、Publication、Document、publication_documents、完整page map、progress、annotations各行；只新增本地Replica，删除后原行仍相同 |
| O02 | 997字节短读、64 KiB末块、提前EOF、超长返回、length不一致；错误无发布 |
| O03 | 单次read上限65536，最大同时读取数1；实际写盘并逐字节对比；算法无预取/全书buffer，不以RSS波动作断言 |
| O04 | 第二页压缩数据位翻转，中央目录不改；全页读取阻止发布 |
| O05 | 真实磁盘读回变化触发SHA不一致；revision变化、页数/fingerprint/映射变化及提交前SQL页映射改变均拒绝，不覆盖原行 |
| O06 | 写入ENOSPC/EACCES、flush/close、发布失败注入均不发布；另有真实临时文件chmod后的读取拒绝分类；不故意耗尽用户磁盘 |
| O07 | SQLite发布失败后已移动文件清理；目标碰撞保留unknown内容，转待清理，不覆盖 |
| O08 | 同本Future完全相同，另一本busy；已有旧managedLocal不重复下载 |
| O09 | Completer屏障置于迟到open、write、首图验证、移动后；取消后无可用Replica，资源关闭后才可新尝试 |
| O10 | 在SQL提交完成后注入cancel和session revoke，completed文件保留且可打开 |
| O11 | 同SourceId注销并注册新session，旧尝试取消不复活，句柄关闭次数正确 |
| O12 | 取消/发布失败/初始stat失败后的新operation ID，从0重试成功；不会重用旧完成回调 |
| O13 | preparing/transferring/verifying/publishing的part，linked final未提交、归属不确定、completed无UI通知、完成后丢失/错误长度；真实DB关闭重开、重复recover，无网络 |
| O14 | registry只保留Local，旧session撤销；无账号/Keychain对象可依赖，本地页面仍解码；remote open计数不增加 |
| O15 | 成功下载后丢失、及选中后临时删除：确认missing，仅回退到remote一次 |
| O16 | unavailable/cancelled不回退；真实权限拒绝不标missing；损坏本地CBZ不换源，打开失败释放租约 |
| O17 | 文件删除失败/删除后DB失败保持deleting且Replica不可选；重开恢复及再次恢复完成，所有原实体行保留 |
| O18 | 真实本地open句柄尚未返回时拒绝删除；Reader持有时也拒绝，真正close完成后允许 |
| O19 | 越界、symlink目录、未知目标碰撞、旧managedLocal导入都不误删/覆盖 |
| O20 | 磁盘v5→v6重开前后原实体逐行不变；原v1/v2/v3/v4迁移测试保留并更新真实旧schema夹具 |
| O21 | 真实ComicNotesApp详情启动下载→返回→Sources→回详情任务继续→取消→写入失败→重试成功→不自动打开/抢页→确认删除 |
| O22 | 卸载Widget，重建registry、使用锁、file adapter、Coordinator、SQLite/catalog/store；Local-only打开同一本第2页和原区域笔记，删除后条目/笔记保留 |

关键时序由屏障或已完成Future驱动。Widget测试显式推进fake clock并让真实文件I/O执行，以完成逐页校验的事件循环yield；不靠sleep猜测事务时间。图像等待复用现有解码辅助函数。这里的恢复是关闭重开磁盘数据库和完整依赖重建，不冒充实际断电测试或本轮另做跨进程真实账号验收。

## 命令与结果

最终源码质量检查：

```sh
bash tools/check_comicnotes.sh --macos
```

| 检查 | 通过 | 失败 / 跳过 |
| --- | ---: | ---: |
| core | 4 | 0 / 0 |
| sources | 11 | 0 / 0 |
| application | 8 | 0 / 0 |
| annotations | 3 | 0 / 0 |
| library | 4 | 0 / 0 |
| documents | 7 | 0 / 0 |
| database | 12 | 0 / 0 |
| source_baidu | 126 | 0 / 0 |
| Reader | 9 | 0 / 0 |
| Design | 7 | 0 / 0 |
| App（含46项F4A） | 94 | 0 / 0 |
| **合计** | **285** | **0 / 0** |
| **macOS原生Keychain（额外）** | **1** | **0 / 0** |

Format 124文件0改动；Analyze无问题；macOS Debug build成功；git diff check通过。完整脚本退出0，日志`/tmp/f4a-final-head-validation.log`。Keychain测试仅随机合成项，非离线真实账号验收；既有CoreSimulator1174.9.2/1174.21.0与foreground警告仍出现，实际宿主测试完成，未改SDK/权限。

过程中先修正新测试的const用法与fixture注册方式、Widget fake clock等待和使用锁关闭等待；完整检查发现旧迁移测试降版本却遗留v6表，调整旧schema夹具后通过，没有删除/skip测试或让迁移忽略错误。定向日志`/tmp/f4a-focused.log`（46 passed）、`/tmp/f4a-final-app.log`（94 passed）、`/tmp/f4a-final-lifecycle.log`（12 passed）保留。最终完整验证包含上述修正。

## 真实下载、CI和剩余边界

- **真实完整下载未获单独许可，未执行。** 没读取真实凭据、没有百度请求，不沿用F3D的8 MiB只读授权。真实流量/重试流量/本地校验I/O实测未报告；合成离线打开的远端调用计数为0。
- 初次本地交付时未push/CI；随后创建PR #9，head d9f7885的CI #61全部通过（285项与额外1项Keychain、Debug）。PR未合并；后续修复证据见下节。
- 本地SHA证明写盘与本次读取字节一致；无可信远端预期hash，不独立证明服务器原始内容。stat/revision不提供并发修改快照。
- 只保证应用中断与进程重建的协议语义，未验证任意断电（例如目录元数据持久化）或用户并发恶意改动受管目录的无竞态防护。
- 单活动任务，退出即停止；失败从头重试。无暂停/续传/后台/队列/自动预取、无F3D-N2整库优化、无OFFLINE-02磁盘Reader缓存。
- Release、首次设备授权、真实token轮换与公开发行认证不在本轮验收。未新增Windows/移动平台支持；非覆盖发布依赖POSIX，macOS已验证，Linux路径可用于既有CI纯测试。
- 完成F4A本地实现后停止，交付复审；不开始F4B、封面或Notes Workspace。

## PR #9 聚焦修复：F4A-R1 / N1（2026-11-01）

在原head `d9f7885`上先新增回归并分别执行，均退出1：

- `flutter test apps/comicnotes/test/offline_replica_test.dart --plain-name 'R1 quarantined' --reporter expanded`：一次最终文件检查错误后重开SQLite、恢复两次，读原文件报PathNotFoundException。日志`/tmp/f4a-r1-red.log`。
- `flutter test apps/comicnotes/test/offline_replica_test.dart --plain-name 'N1 explicit' --reporter expanded`：删除成功后staging仍为591,589字节（期望不存在）。日志`/tmp/f4a-n1-red.log`。

修复将已发布隔离状态持久化为quarantined；保留文件与不可读状态，不将长度正常误当成重新校验通过。当前处理方式为显式删除后重新下载，不新增修复/重校验功能。旧cleanupRequired记录若对应Replica已登记也保留。missing不自动删除后来出现的文件。phase列原为TEXT，无schema或索引变更，quarantined继续受现有活动任务唯一索引保护。

显式删除清理所有确认归属的staging/final路径，只有两者删除成功或不存在才finishDelete；中途失败保留deleting和归属，重启幂等继续，不扫描目录。四项新增回归验证原内容保留、恢复零远端open/stat、身份/进度/笔记不变、旧隔离状态兼容，以及删除第二条路径失败后重启收尾。原有未完成清理、未知归属不删、租约与删除测试保留。

本次最终本机命令`bash tools/check_comicnotes.sh`退出0，日志`/tmp/f4a-review-full.log`：format 124文件0改动、analyze无问题、八个纯Dart包175项、Reader9、Design7、App98，合计**289 passed / 0 failed / 0 skipped**。本次未改原生代码或依赖，未重复本机macOS构建/Keychain；初始285+1和CI #61仅为原head证据。新head Actions结果记录在PR描述，不冒充已执行。真实百度整本下载仍未执行。
