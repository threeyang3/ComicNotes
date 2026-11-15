# 远端漫画重复打开：缓存修复、验证与同类实现调研

日期：2026-11-13。接续 `remote-open-performance-20261113.md`，工作基于 main `73dea039f1ea95a8171729a422fdb6cb0f70454b` 和 PR #60 的前一提交 `4f64a27e8f28063a2aa60b9f0925afd25016103a`。

## 1. 为什么已有缓存，重复打开仍然慢

此前 CBZ／EPUB 阅读路径缺少跨打开的内容缓存：

| 缓存 | 原来的用途和生命周期 | 对关闭后重开的作用 |
| --- | --- | --- |
| `ReaderPageCache` | 单次阅读会话中的页图字节与相邻页预读；32 MiB／12 页，最多 3 个读取、1 个推测预读 | reader dispose 清空，不能复用 |
| `CachedRandomAccessDataSource` | 单个打开句柄中的归档字节块；256 KiB 块、32 MiB 内存 | close 清空，ZIP 尾部、目录和页图所在块都丢失 |
| Flutter 解码图缓存／预览缓存 | 当前 reader 的解码和缩略图工作集 | 关闭时释放，以控制内存 |
| 封面磁盘缓存 | 书库封面 | 不能替代正文、归档目录或 EPUB 结构 |
| `remote-pdf-cache` | 旧指纹 PDF 与 MOBI 的兼容路径 | 通常的 CBZ、EPUB、新 Range PDF 不经过该持久缓存 |

因此原来的缓存对同一次阅读中的翻页、回翻和重复范围读取有用，但用户退出再点开时仍会重复访问归档数据。保留书目、页 ID、阅读进度或章节信息，也不等于保留图片与归档字节。

本轮没有增加页预读数量，没有保留已关闭 reader 的大幅解码图，也没有为了校验缓存而下载整本漫画。

## 2. 已实现的变化

### 2.1 有预算的持久 Range 缓存

新增 `packages/comicnotes_sources/lib/src/persistent_range_cache.dart`，接入 `CachedRandomAccessDataSource`，并由 app 共享注入普通 `OpenDocumentUseCase` 和首次 `AddRemotePublication`。首次准备时读过的块也能供后续普通打开使用。

- 只保存正常读取路径已经取得的源字节块；原始压缩数据在解析器下方复用，因此同时覆盖归档目录、EPUB 元数据与已读页所在区间。
- 默认全局磁盘预算 **128 MiB**、最多 **4,096 个块文件**；待写数据最多 **4 MiB**，不能因磁盘慢无限积压。原有 32 MiB 内存块预算保持。
- 使用 LRU 淘汰。命中块不访问内容源；相邻缺块继续合并读取，不因增加磁盘层退化为逐块 HTTP 请求。
- 原子发布完整块，保存长度与 SHA-256 校验信息；截断、损坏、磁盘不可写等情况回退到正常源读取。
- 每个阅读会话持有清理 lease；close 等待接受的写入完成后释放。手动清理递增 generation，后续打开不能继续使用旧的内存索引。
- 版本初始化可随关闭取消；磁盘查找结束后再检查关闭状态，避免退出过程中因 miss 新发远端读取。

设置新增“**网盘漫画阅读缓存**”，可单独统计、清理。启动时的可丢弃目录识别和升级数据审计同步更新；缓存不进入书库备份，升级审计仍核对漫画、笔记等持久资料。

128 MiB 是本项目本轮选择的保守预算，不是某个外部项目推荐的固定标准。块被淘汰、清理或损坏后，下次读取会重新访问来源，不能保证所有看过的漫画永久命中。

### 2.2 内容版本与下载地址分开

新增显式能力 `InitialSourceRevision.initialContentRevision()`。只有它返回本次打开确认的可靠内容版本，才允许跨打开命中磁盘缓存；旧的通用 `contentRevision()` 可能只有 mtime，不能作为后备。

缓存身份结构包含来源／账号隔离、稳定文件定位符、数据表示、内容版本、长度与块布局，再散列成磁盘键。签名下载地址、令牌和凭据不写入缓存键或文件名。账号重连仍受既有 account/provider/auth-profile 绑定校验约束。

| 来源 | 启用缓存的版本依据 | 重开时仍做的工作 |
| --- | --- | --- |
| 115 | 本次 metadata 的 SHA1，另以长度隔离 | fresh metadata；缓存命中不再获取下载直链，不发内容 Range |
| 百度 | 本次 fresh metadata 的有效 MD5 | open 阶段核验一次，缓存初始化复用结果；保留 notFound 时尝试其他 replica 的行为 |
| 夸克原档 | 本次下载信息的有效 MD5 | stat 与取链仍需要；首次 miss 复用已经取得的链 |
| OneDrive | 本次 Graph 返回的非空、非弱 cTag／eTag | fresh metadata；缓存命中不再解析下载 URL |
| WebDAV／坚果云 | 本次 PROPFIND 的强 ETag | fresh PROPFIND；只有 mtime／弱 ETag 时不启用跨打开复用 |
| 夸克 PDF 预览 | 未确认摘要字段能代表转码 PDF 本体 | 保守停用该表示的持久 Range 缓存 |

夸克没有 MD5 的文件也会回源。这一限制需要明确：不能宣称所有来源、所有文件都能获得相同收益。

115 取链延迟到真正需要远端字节时，并共享首次取链任务。百度避免“先取旧链，缓存初始化再重新取一次”的额外开销；其版本固定后，再核验发现变化会报完整性错误。夸克续链不能丢失或改变已固定的摘要。

命中缓存之后仍经过 `SessionDocument`／`SourceBinding`。退出账号、移除来源或文件版本变化不会被旧块绕过。首次打开依然构建并校验真实的文档指纹与页映射；没有把缓存键当成书目身份。

### 2.3 诊断

保留上一轮的 `Reader open ... document_ms=... reader_ms=... first_frame_ms=...`，并在数据源关闭时输出：

```text
Remote range cache versioned=true disk_hit_bytes=... source_read_ranges=... source_read_bytes=...
```

`disk_hit_bytes` 表示命中的原始块字节，`source_read_bytes` 表示成功从源取得的原始字节。`source_read_ranges` 统计合并后的 `readExact` 段数，不等于真实 HTTP 次数：短读、重试可能产生更多 HTTP 请求。metadata、取链与外置 MangaTag 文件读取不计入该内容统计。日志不包含漫画路径、下载地址或凭据。

`versioned=false` 表示本句柄没有建立可跨打开复用的版本缓存，常见原因是来源未提供可靠校验值；未进入实际读取的句柄也可能如此。

## 3. 已完成验证

测试使用内存目录库、专用临时目录和原锁定依赖。没有使用真实网盘账号、用户书库或整本下载来验证缓存。

### 3.1 真实格式解析与重开

`packages/comicnotes_application/test/remote_range_cache_test.dart` 使用真实 CBZ／EPUB 结构和合法 PNG，经过 `OpenDocumentUseCase`、`DefaultDocumentFactory`、`LeasedDocument` 与 `SessionDocument`。生产默认参数：256 KiB 块／32 MiB 内存／128 MiB 磁盘。

| 场景 | 归档大小 | 冷开索引和首图字节 | 关闭后新建 manager／source／use case 再开 |
| --- | ---: | ---: | ---: |
| CBZ | 4,723,278 B | 2 次上游读取／1,053,262 B | 0 次／0 B |
| EPUB | 4,727,500 B | 10 次上游读取／2,630,348 B | 0 次／0 B |
| CBZ 首次 `prepareForReading` 后改走普通 opener | 4,723,278 B | 2 次上游读取／1,053,262 B | 0 次／0 B |

这是可控上游的实际读取次数和字节计数，覆盖解析索引与取得首图字节；不包含真实公网等待、Flutter 图像解码与屏幕呈现。新建 manager 模拟进程重启后的磁盘重建，不等于已经进行真实 Mac 进程重启测试。

同样覆盖了未读中间页仍按需回源、同长度换版拒绝旧指纹、缺强版本不复用旧块、页 ID／定位信息不变、注销会话后不能读缓存，以及成功／失败／重复关闭后的资源释放。

### 3.2 真实 provider 逻辑中的请求计数

115 测试经过实际 provider 实现与磁盘缓存，使用可控传输：

| 场景 | 新增 metadata | 新增直链请求 | 新增内容字节 | 磁盘命中字节 |
| --- | ---: | ---: | ---: | ---: |
| 首次读 8 字节 | 1 | 1 | 8 | 0 |
| 同版本关闭后重开 | 1 | 0 | 0 | 8 |
| 同大小但 SHA1 改变 | 1 | 1 | 8 | 0 |

### 3.3 回归范围

本轮共 **315 个独立测试通过**：

| 范围 | 数量 |
| --- | ---: |
| 内存／持久 Range 缓存、合并读取、关闭生命周期 | 29 |
| application 包全部测试，含真实格式与首次准备重开 | 58 |
| Session、115、百度、夸克、OneDrive、WebDAV 相关套件 | 155 |
| app 远端准备、格式与旧缓存 activity | 27 |
| 本地存储分类、清理、generation 与写入 lease | 8 |
| 书库启动与残留缓存识别 | 20 |
| Python 升级数据审计 | 18 |

相关 Dart 静态分析、格式化与 `git diff --check` 通过。未完成真实 Mac／iPad、真实网盘端到端首屏延迟测量，不能据此宣称“秒开”或某个耗时下降百分比。

## 4. 其他阅读器和播放器的机制

以下只引用官方文档与官方源码。借鉴建议是对本项目的推论，不表示外部项目采用了本项目的方案。

| 项目 | 核实的实际机制 | 对漫笺的启示与边界 |
| --- | --- | --- |
| Mihon v0.21.3 | `ChapterCache` 使用 100 MiB DiskLruCache 保存页面列表和图片；`HttpPageLoader` 先查缓存，离开时保存列表。[1][2] | 退出 reader 后仍保留可复用内容。云盘临时 URL 会轮换，不能照搬 URL 作为稳定文件身份。 |
| Mihon v0.21.0 更新记录 | 并行页面加载、预读后续页面及下一章、仅 Wi-Fi 预读选项。[3] | 可借鉴有界调度和网络策略；漫笺已有当前页优先及相邻页预读，本轮先补跨打开复用。 |
| KOReader | CoolReader 引擎使用磁盘缓存加快重新打开，默认 64 MiB，并淘汰较少使用的数据。[4] | 支持后续缓存昂贵的解析结果；该实现不是云盘 CBZ Range 缓存，不能混称。 |
| Komga | 加入或更新文件后做媒体分析；API 能按 book/page 返回图像。[5][6] | 服务端预分析＋按页读取能减少客户端归档工作；需要对应服务端，普通网盘直链并不提供此能力。 |
| Kavita | 文档明确有保存在磁盘上的已提取阅读文件，并提供清理入口以避免改包后仍显示旧图片。[7] | 解析／提取结果复用有效，但更新和淘汰是必要部分；文档不足以证明每次会提取全本。 |
| Media3／ExoPlayer | 将已加载字节存磁盘用于重播和回退，使用 SimpleCache、LRU 驱逐与 CacheDataSource；同一资源不同区间应共享资源 key。[8][9] | 最接近本轮原始 Range 字节缓存。内容身份与位置、临时获取地址应分开；128 MiB 是本项目预算。 |
| mpv | 预读受时间和字节预算约束，可在缓冲降到阈值后分批补充。`cache-on-disk` 存的是临时 packet，播放关闭后删除。[10] | 借鉴预读预算、批量补充和启动等待的取舍；不能把这个选项当作跨关闭持久缓存的先例。 |
| AVFoundation | 下载同时播放时建议复用创建下载任务时的 AVURLAsset，以利用匹配媒体变体的缓存片段。[11] | 与上一轮 prepareForReading 交接同一文档的方向相符。AVAssetDownloadTask 面向媒体资产，不能直接当作漫画归档下载器。 |

Mihon main 的缓存 TTL 策略属于 Unreleased，未将其作为 v0.21.3 已发布行为。漫画的随机页读取也没有固定播放时间轴，预读不能简单照抄“缓冲 N 秒”。HLS／CMAF 通过清单提供初始化片段和媒体段；CBZ、EPUB、PDF 则分别需要 ZIP 目录、package／spine、xref／对象定位。[12]

## 5. 后续最值得尝试的方向

按本轮代码和调研证据判断，建议依次验证以下方向；这些尚未作为本轮已实现功能发布。

1. **先分开测内容命中与其他等待。** 同一本书依次做冷开、关阅读器重开、退出应用重开、改包重开。缓存内容读取接近零但首屏仍慢时，继续拆分 metadata、取链、MangaTag 同目录查找、解析和渲染时间。当前外置目录查找仍可能列举较大的父目录，新的正文缓存没有消除它。
2. **保护归档索引与恢复页的缓存价值。** 当前是统一 LRU；长时间顺序阅读会逐渐淘汰最初的索引块。可试验给打开阶段必需的目录块和上次阅读位置一个小的独立保留预算，避免读完大量页面就冲掉重开必需数据；总预算仍需固定。
3. **解析结果缓存。** 如果热开主要消耗在 CPU，保存 ZIP entry offset、页面顺序和 EPUB spine 映射。键必须包含强内容版本与解析器／schema 版本，且恢复后仍验证页映射；重打包后不能沿用旧偏移。
4. **外置目录定位缓存。** 优先复用同一次浏览已经得到的 sibling 定位信息，或以可信父目录版本校验已知 companion。不要用漫画内容摘要证明旁边的 JSON 没变，也不要把“上次不存在”无限期缓存。需要单独评估是否允许目录信息稍后刷新，不能无声改变章节语义。
5. **更有针对性的预读。** 根据阅读方向、网络往返、压缩页大小和快速跳页行为调整小窗口；当前页抢占预读，退出／跳转取消旧任务。跨打开命中尚未量化前，继续扩大并发或预读页数可能只增加争抢与流量。
6. **可选服务端 provider。** 对有 NAS／家庭服务端的用户，Komga 等按页接口值得作为新来源类型评估；这与直接读取网盘归档是不同的产品能力，应单独设计。

PDF 如需缓存渲染图，还必须将页号、目标尺寸、缩放／旋转／裁剪和渲染器版本纳入键。CBZ／EPUB 也可试验单独的编码页缓存，但应先确认能节省足够的解压时间，避免原始 Range 和页图各占一大套预算。

## 官方来源

1. [Mihon v0.21.3 ChapterCache.kt](https://github.com/mihonapp/mihon/blob/v0.21.3/app/src/main/java/eu/kanade/tachiyomi/data/cache/ChapterCache.kt)
2. [Mihon v0.21.3 HttpPageLoader.kt](https://github.com/mihonapp/mihon/blob/v0.21.3/app/src/main/java/eu/kanade/tachiyomi/ui/reader/loader/HttpPageLoader.kt)
3. [Mihon CHANGELOG，v0.21.0 与 Unreleased 分节](https://github.com/mihonapp/mihon/blob/main/CHANGELOG.md)
4. [KOReader CreDocument.cacheInit](https://github.com/koreader/koreader/blob/master/frontend/document/credocument.lua)
5. [Komga：扫描、分析和刷新](https://komga.org/docs/guides/scan-analysis-refresh/)
6. [Komga：Get book page image](https://komga.org/docs/openapi/get-book-page-by-number/)
7. [Kavita：Tasks／Clear Reading Cache](https://wiki.kavitareader.com/guides/admin-settings/tasks/)
8. [Media3：Network stacks／Caching media](https://developer.android.com/media/media3/exoplayer/network-stacks)
9. [Media3：CacheKeyFactory](https://developer.android.com/reference/androidx/media3/datasource/cache/CacheKeyFactory)
10. [mpv 官方稳定版手册：Cache、demuxer hysteresis](https://mpv.io/manual/stable/)
11. [Apple：AVAssetDownloadTask](https://developer.apple.com/documentation/avfoundation/avassetdownloadtask)
12. [Apple：CMAF with HLS](https://developer.apple.com/documentation/http-live-streaming/about-the-common-media-application-format-with-http-live-streaming-hls)

Mihon 的两份固定 tag 源码已通过官方 raw 地址读取核对。其余来源在本轮通过官方页面核对；未将第三方性能宣传或未测量的时间估计写成收益。
