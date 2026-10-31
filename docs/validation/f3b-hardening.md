# F3B Hardening 本机验证

日期：2026-11-01（Asia/Shanghai）。结论：**分支已修复 / 待复审**，仅本地提交；没有 push、创建/合并 PR、rerun 或 dispatch Actions。

## 基线与范围

- 产品远端：`https://github.com/threeyang3/ComicNotes`，本机 remote 名为 `comicnotes`。当前目录名仍为 `MangaReader`，`origin` 是历史 Venera-Next 上游；未更改任何 remote。
- 分支：`codex/baidu-adapter-core`。进入时 HEAD `03017f741016c9452892bbd88fbdf8741f4c83d8`；读取 PR #5 元数据确认 open / 未合并，fetch 后安全 fast-forward 至 `7e0a00aefacef65fcb1612652f3f3964536fe47f`，只增加既有状态表。
- 最新已读取 main：`19849b3545e8622ab3367cbd8624fad057f0afcf`；本次没有合并 main 或改写历史。
- 本轮源码与测试提交：`fbc17d0fd2b26c164a852bfe593faadebe5eeb16`。后续状态表提交仅修改文档。
- 初始无 tracked 修改；已有 untracked `android/ apple/ ios/ linux/ macos/ windows/ packages/rhttp/` 全部保留，未纳入提交。相邻 `Develop/ComicNotes` 是不同历史的仓库，未修改。
- 环境：macOS 26.6 / 25G72，Flutter 3.41.4（ff37bef603），Dart 3.11.1，DevTools 2.54.1。
- 基线实际执行：`flutter pub get`、下述 11 路径 analyze、8 个纯 Dart 包测试，全部退出 0。基线测试数依次为 4、11、8、3、4、7、12、5，共 54；无基线失败。基线未单独运行 Flutter widget tests 或 macOS build，二者在修复后运行。

## 修复与回归证据

测试位置均在 `packages/comicnotes_source_baidu/test/`，可直接 `dart test` 重现。

| 编号 | 根因与实现 | 捕捉旧行为的测试 | 结果 / 剩余边界 |
| --- | --- | --- | --- |
| R1 | `baidu_http_transport.dart` 原来只限请求/响应头，正文与 redirect drain 无界。新增连接/响应头 60 秒、正文空闲 30 秒、整条请求及重定向链 2 分钟（均可配置）；JSON 默认 4 MiB；Range 按调用上限读取，200 在响应头阶段拒绝；重定向正文零字节消费，立即取消。 | `http_transport_test.dart`：`header stall times out and disconnects underlying socket`、`body first chunk/partial stall times out`、3 种阶段取消、`endless large redirect body...`、`total deadline...`、redirect hop cap、200/JSON/Range 超限、`late request creation is aborted after timeout`、共享 datasource/adapter 与 client ownership | 18 项真实 `dart:io HttpServer` 测试通过；本地 socket 观察 EOF/reset，确认取消/超时并非只结束 Future。Client 新建前的连接操作不能由 request.abort 中断，但迟到 request 会被 abort；迟到 Future 异常有观察者。 |
| R2 | `baidu_api_client.dart` 原来一次请求且非法 list 当空目录。按 entry offset 请求 start/limit，稳定 name 升序，短页结束；fsid 去重保留首见顺序；无进展或 maxPages 耗尽显式 protocol；stat 用 start=0/limit=1 单次验证。 | `api_concurrency_test.dart`：空/单页/多页/整页后空页/跨页重复、repeated full page、page budget、4 种 malformed list、中途 errno/取消、`directory stat requests just one entry and preserves errors` | 14 项分页测试通过。最大页数默认 1000；达到上限不返回部分结果。API 不提供快照一致性，目录同时被外部修改时不能承诺快照；fsid rename/move 稳定性仍未验证。 |
| R3 | `baidu_download_link_provider.dart` 不再把首个 waiter token 给共享请求；每个 waiter 用可注销取消监听独立等待。Future identity 作为 generation；invalidate 同时移除缓存和当前任务引用，旧完成/清理只作用于自己的 generation。`invalidateRejected` 只使被拒绝的当前缓存失效，避免多个旧 403 破坏新请求。 | `api_concurrency_test.dart`：两种 waiter 独立取消、两种旧/新完成顺序、shared failure retry、取消后 cache hit、concurrent rejected old links；adapter `forbidden` 断言最多 2 次请求 | 6 项并发测试通过，加 adapter 有限重试回归。无人等待的共享请求可继续完成，受真实 transport deadline 约束；未实现 OAuth refresh 或持久化 dlink。 |
| R4 | `cbz_document.dart` 对 SourceException rethrow，保留对象和 stack；openSource 负责失败时一次 close，清理失败不覆盖业务异常；open(path) 移除重复 close；factory unsupported 分支同样保留原错误。 | `application_errors_test.dart`：3 种 SourceErrorKind × directory/page，经 registry/resolver/use case/default factory/cache/CBZ；断言原对象及注入 stack。另有 bad ZIP、CRC、fingerprint mismatch、unsupported format 与 close 失败测试。 | 10 项通过。翻页失败不销毁会话，恢复源后可重试；打开失败 close 恰好一次。此处 cancelled 注入只证明错误传播，不代表 UI token 全链路主动取消。 |
| Q1 | 保留原 adapter 回归，并新增真实 transport、并发和 Application 层；`fixtures.dart` 离线生成有种子的 RGB PNG，代替随机字节伪 jpg。SQLite 保存 page map 后关闭文档和数据库，重新打开数据库与 use case。workflow 新增 source_baidu 的 format/analyze/test，循环 `|| exit 1`。 | `baidu_adapter_test.dart`：完整 Application + Baidu + Cache + CBZ、SQLite 重开身份、PNG 256×128 解码、wrong bounds/total、short/long、ignored Range、forbidden 最大两次、共享关闭 | adapter 11 项通过；百度包合计 59，所有产品回归合计 131。CI 配置已修，远端 CI 未验证；未运行真实账号 smoke。 |

分页依据：本轮读取了[百度官方 Go SDK 的 ListParams / ListResponse](https://pkg.go.dev/github.com/baidu-netdisk/baidu-drive-sdk-go/baidudriver/api#ListParams)：start 为起始位置、limit 为返回数量，返回模型只有 list、无 continuation。原[官方接口文档](https://pan.baidu.com/union/doc/nksg0sat9)此次抓取失败，因此使用官方 SDK 定义；短页/空页结束及整页再请求的策略已由明确 fixtures 验证，未声称本轮以真实大目录验证。

## 实际验证命令与结果

为了不扫描/格式化用户已有的非产品包，使用 workflow 同样的显式产品目录，而非 `apps packages` 全目录。以下在仓库根目录执行：

```bash
flutter pub get

paths=(packages/comicnotes_{core,sources,application,annotations,library,documents,database,reader,design,source_baidu} apps/comicnotes)
format_paths=()
for item in "${paths[@]}"; do format_paths+=("$item/lib" "$item/test"); done
dart format --output=none --set-exit-if-changed "${format_paths[@]}"
flutter analyze "${paths[@]}"

for package in core sources application annotations library documents database source_baidu; do
  (cd "packages/comicnotes_${package}" && dart test --reporter expanded) || exit 1
done
flutter test packages/comicnotes_reader --reporter expanded
flutter test packages/comicnotes_design --reporter expanded
flutter test apps/comicnotes --reporter expanded
(cd apps/comicnotes && flutter build macos --debug)
git diff --check
```

| 命令 / 包 | 退出码 | 通过 / 失败 / 跳过 |
| --- | --- | --- |
| flutter pub get | 0 | 成功；现有依赖有新版提示，未升级依赖集 |
| format 显式 11 产品目录的 lib/test | 0 | 84 个文件，无格式差异 |
| flutter analyze 显式 11 产品目录 | 0 | No issues found |
| dart test：core | 0 | 4 / 0 / 0 |
| dart test：sources | 0 | 11 / 0 / 0 |
| dart test：application | 0 | 8 / 0 / 0 |
| dart test：annotations | 0 | 3 / 0 / 0 |
| dart test：library | 0 | 4 / 0 / 0 |
| dart test：documents | 0 | 7 / 0 / 0 |
| dart test：database | 0 | 12 / 0 / 0 |
| dart test：source_baidu | 0 | 59 / 0 / 0 |
| flutter test：reader | 0 | 9 / 0 / 0 |
| flutter test：design | 0 | 7 / 0 / 0 |
| flutter test：app | 0 | 7 / 0 / 0 |
| flutter build macos --debug | 0 | 成功，`apps/comicnotes/build/macos/Build/Products/Debug/comicnotes.app` |
| git diff --check | 0 | 无空白错误 |

总计 **131 passed / 0 failed / 0 skipped**。测试开发过程中曾出现缺少 import 的编译失败及取消后服务端收到预期 connection reset 但测试未观察的失败，均修正后复跑；未删测试、skip、吞业务错误或放宽验收。最终 SQLite 加强只修改测试依赖与 fixture 测试，随后再次运行 pub get、百度包 analyze/test 和 format（14 文件），均退出 0；生产源码与之前完整回归/构建一致。

构建遗留警告：Xcode 的 CoreSimulator 1174.9.2 比其要求的 1174.21.0 旧，模拟器设备支持被禁用；macOS Debug 仍构建成功。没有修改系统 Xcode/模拟器，也不宣称 iOS 构建通过。Flutter 提示 26 个依赖存在与当前 constraints 不兼容的更新，未进行本轮范围外升级。

## 部分读取与隐私

- 本轮合成 archive：8 个真实 PNG 页面，共 **789,358 bytes**；打开并读取第一页为 **4 次 Range / 199,534 bytes（约 25.28%）**，断言严格小于全书；缓存块 64 KiB，缓存容量 256 KiB。全部体积来自图片和 ZIP 本身，没有无关填充。
- PNG 解码断言 256×128。SQLite 存储的是 Document/Page identity 与 opaque locator，未存储 dlink。
- 历史账号报告 192 页、186,328,013 bytes、10 次 Range、2,565,069 bytes、约 1.38% **仅保留为历史参考，不是本轮复测或性能阈值**。
- 自动测试只用 fake transport 或 loopback HttpServer，不访问百度；全部 URL、token 字符串、fsid、图片和路径为合成 fixture。真实账号 smoke **未执行**，未读取本机凭据。
- 网络异常和 API 错误不再保留原始可能含 URL/凭据的 cause、服务端 error_msg 或 JSON 解析原文；仅保留类型、稳定描述及数值错误码。测试输出仅聚合指标；报告不附原始网络日志。
- 超时/取消调用 request.abort，取消 StreamIterator，移除 token 监听和计时器；清理 Future 错误被观察，不替换原始业务错误。自建 HttpClient 由 transport.dispose 关闭；adapter.dispose 只释放自建 transport；外部 client/transport 由调用方管理。单文档关闭不影响共享 transport。

## 实际限制与收尾

- Application 的 token 只贯通 factory 前的来源打开与检查；CBZ 的 readPage 没有 token 参数，缓存共享读仍在上游完成前后检查取消。**未实现完整 Reader/UI 主动取消**，也未改变全局任务管理。
- BAIDU-04/05/06、OFFLINE-01 等保持原状态：账号 UI、Keychain、自动 OAuth refresh、Source 持久化、Sources UI、下载/离线均未实现。临时链接缓存容量/账号隔离、版本变化检测、可信重定向策略仍属既有后续项。
- PR #5 与 main 保持远端原状态。本地代码可提交复审；CI 未验证，不因本机通过而改写为 CI 通过或已合并。
- 知识核对：代码 `changed-and-verified`；运行态仅本地测试/构建 `verified-current`，未做 App 手动验收；状态表/验证文档 `changed-and-verified`；规则为用户提供浏览器禁令及本轮范围，已遵守且未启动浏览器；记忆 `not-applicable`，未修改；用户 untracked 残留 `out-of-scope`、保留。原始本地测试日志位于临时目录，稳定证据是本文件与可复跑测试，不新增竞争状态表。
- 下一步只允许复审本轮变更；后续 F3C → F3D → F4，本轮停止。
