# 远端漫画首屏性能审查与修复（2026-11-13）

## 基线与结论

基于 `main` 的 `73dea039f1ea95a8171729a422fdb6cb0f70454b`（已合并 PR #59）。开始审查时无开放 PR。本轮只处理远端打开、首屏前置工作以及由并行复用引出的资源生命周期，不调整 UI 风格、数据库格式、网盘授权方式或依赖版本。

已确认的等待不仅来自图片传输：未解析条目会在准备完成后关闭文档，再由阅读器重新打开；侧车文件查找、元数据查询、ZIP 文件头和 EPUB 页面描述还会增加重复或串行往返。已有稳定页 ID 的笔记附件检查也放在阅读路由创建前。

本轮消除这些可由代码和请求计数确认的重复。没有实际登录用户网盘、没有运行 macOS 安装包，因此不能据此给出真实首屏提速百分比或秒数。

## 改动及可验证收益

| 路径 | 原行为 | 本轮行为与验证 | 适用范围 |
| --- | --- | --- | --- |
| 前台首次准备 | `prepare → close → openRaw`，同一本漫画打开两次 | `prepareForReading` 在版本检查和书库提交后交接同一文档；测试中只打开一次，读取已准备首图新增 0 次源读取 | 前台自己发起的未解析条目准备；已运行的后台准备仍共享其完成结果，阅读器另持独立句柄 |
| 首次准备的侧车定位 | before、读取、after 三次定位 | 读取阶段复用本次 before 已核验的位置或不存在结果，仅 before／after 两次定位 | 只有可形成有效版本戳时启用；统计的是 `siblingWithSuffix`，不是整个打开流程的全部 HTTP 请求 |
| 普通远端打开 | 获得随机读取源后才启动侧车查找 | 侧车查找与原书源获取同时开始，结果仍等待并应用 | CBZ／EPUB；失败、取消及副本回退会取消对应侧车工作 |
| 115／夸克元数据 | 三个同时进行的 stat／open／sibling 调用分别查询 | 同一探针中 3 次查询降为 1 次 | 仅合并在途请求；完成即移除，后续修订检查重新查询 |
| 夸克直链 | 并行取链／过期续签可以重复 | 同句柄共享在途取链和续签；迟到旧 403 不会使新链接失效 | 主要改善并行读取及续签；正常 CBZ 冷开常先串行读 ZIP 尾部，不能把此项当成每次冷开固定收益 |
| 约 2 MiB CBZ 大页 | 256 KiB + 768 KiB + 1 MiB，3 次源读取 | 1 MiB + 1 MiB，2 次源读取；总字节仍为 2 MiB | 对齐和偏移 123 的测试均成立；缓存容量与最大请求批次不增大 |
| 原始源 ZIP 目录 | 已在尾部中的目录／ZIP64 数据仍再取一次 | 1 GiB 稀疏 CBZ 目录 2 次读降为 1 次、共 65,557 字节；ZIP64 样本 4 次降为 1 次 | 未经过块缓存的原始读取路径；正常阅读已有尾部缓存时不一定再减少 HTTP 请求 |
| EPUB spine 描述 | 逐份串行读取 XHTML／SVG | 每批最多 3 份，7 份 XML 对照最大并发 1 → 3 | 顺序和完整验证不变；每批声明的 XML 原文总量不超过既有 8 MiB 限制 |
| 笔记附件检查 | 所有附件逐个检查后才创建阅读路由 | 已有稳定页 ID 的附件检查在首个可见页面完成后执行 | `legacy-<index>` 仍同步核验附件，不能仅凭旧页码猜测稳定锚点 |

大页后续正文按最多 1 MiB 的临时缓冲拼装，避免把整个剩余正文和最终页面同时保留。EPUB 每批出错时先等待本批任务结束，再关闭归档，不继续启动后面的批次。

## 正确性与生命周期

- 已准备文档由发起前台准备的一个调用者独占；其他等待者只等待提交，然后打开独立句柄。关闭其中一个读者不影响另一个。
- 保留原文件的 before／after 检查、页面 ID／指纹／副本匹配，以及侧车读取后的独立版本检查。侧车在操作中新增或变更会拒绝不一致的前台交接。
- 不在跨打开缓存“没有侧车”。before 查询失败或版本信息不足时，读取阶段继续进行正常查找。
- 首图复用位于来源会话检查之内；应用层首屏预热缓存也检查会话，登出后不能通过缓存继续读取。
- 控制器销毁后拒绝新打开，并关闭晚到的文档。首次取链或续链期间取消下载，也会关闭拥有共享请求的句柄。
- 元数据查询的一个等待者取消不会影响其他等待者；最后一个等待者退出会取消实际 IO。关书和登出会取消对应共享取链。
- 稳定笔记附件修复不阻塞首屏；编辑某则笔记前仍对其附件进行定点协调。旧锚点与 `source.json` 冲突时不会提前映射到当前文件。
- 未引入整本漫画下载进行身份验证，没有增大现有缓存。原有不超过文件体积 25%、不超过 8 MiB、最多 64 次请求的身份核验边界由相关测试继续验证。

## 本地验证

使用 Flutter **3.44.9**、配套 Dart **3.12.2**，以仓库原始 `pubspec.lock` 执行 `flutter pub get --enforce-lockfile`；没有升级依赖。测试资料使用内存库或专用临时目录。

| 测试范围 | 通过数 |
| --- | ---: |
| `comicnotes_application/test` 全包 | 51 |
| `comicnotes_documents/test` 全包 + 3 个随机读取缓存测试文件 | 58 |
| 115 与夸克完整来源测试文件 | 78 |
| 阅读来源、首屏准备生命周期、换卷三个 widget／单元测试文件 | 57 |
| 远端准备 + 有界身份核验两个测试文件 | 28 |
| **合计（不同测试，不重复累计复跑）** | **272** |

涉及的 application、documents、115、夸克包，以及本轮应用层修改文件的静态分析均无问题。格式检查与 `git diff --check` 通过。并发请求及归档请求计数还用固定基线的原实现作了隔离对照。

关键测试命令：

```bash
flutter pub get --enforce-lockfile
dart test packages/comicnotes_application/test --reporter expanded
dart test packages/comicnotes_documents/test \
  packages/comicnotes_sources/test/cached_random_access_data_source_test.dart \
  packages/comicnotes_sources/test/cached_range_coalescing_test.dart \
  packages/comicnotes_sources/test/cached_source_close_test.dart --reporter expanded
dart test packages/comicnotes_source_quark/test/quark_source_test.dart \
  packages/comicnotes_source_115/test/pan115_source_test.dart --reporter expanded
cd apps/comicnotes
flutter test --no-pub test/reader_source_test.dart \
  test/prepared_volume_lifecycle_test.dart \
  test/reader_volume_transition_test.dart --reporter expanded
flutter test --no-pub test/remote_preparation_test.dart \
  test/bounded_companion_test.dart --reporter expanded
```

Linux 测试宿主需要能加载 `libsqlite3.so`；本轮用临时运行目录链接宿主已有 `libsqlite3.so.0`，未修改产品依赖或目标平台配置。该检查不等于 Linux 产品构建。

## Mac 真机还需验证的部分

本轮未运行 GitHub CI、macOS 构建、真实网盘认证或真实网络首屏计时。提交为 Draft PR，沿用仓库现有草稿跳过 runner 的规则。

本机只需重点验证真实环境部分：

1. 构建 macOS 测试版，分别选择一册未解析的测试 CBZ／EPUB和一册已有阅读进度的远端漫画。
2. 比较第一次打开、关闭后再打开，以及恢复到中间页的实际首屏时间；保持来源、账号和网络条件可比。
3. 观察双页、换卷和退出阅读，确认前一卷没有继续占用下载任务。
4. 提供打开阶段日志即可继续定位真实瓶颈，无需重复上述自动化套件。

所有远端来源现在都能输出一行不包含文件名、路径、Cookie 或直链的诊断：

```text
Reader open format=cbz document_ms=... reader_ms=... first_frame_ms=...
```

三个数均从本次 `_prepareVolume` 开始累计计时：

- `document_ms`：取得已打开文档的时刻，包括可能需要的首次准备、源请求和侧车处理。
- `reader_ms`：阅读器参数、目标页、必要旧锚点核验及路由前准备完成的时刻。
- `first_frame_ms`：首个目标页实际报告显示完成的时刻；不是仅出现加载界面的时间。

`reader_ms - document_ms` 反映文档就绪后的路由前工作；`first_frame_ms - reader_ms` 包括路由显示和页面读取／解码。已有夸克预览专用统计仍保留。

后续仍需用真实日志判断的成本包括网盘响应／限速、父目录枚举、侧车版本复查和首图解码。请求数下降能减少必要往返，但不能直接等同于相同比例的总耗时下降。
