# ComicNotes 开发状态表

版本：v33｜更新日期：2026-11-02｜维护路径：`docs/development-status.md`

## 百度登录、导入与阅读器整批同步

本批汇总个人 Mac 百度登录持久化、网盘浏览/批量登记、schema v7 后台准备、分页缓存与预加载，以及页面/笔记导航、缩放、调暗和专注模式。通过 PR 合并到 main，以下“本地/未推送”描述保留为各阶段验收记录，实际合并状态以 GitHub PR 为准。本机配置与签名私钥不进入仓库。首次远程打开性能及真实 refresh-token 轮换仍未作为完成项。

## 阅读器导航与工具（本地）

- 参考 [可达阅读器更新记录](https://blog.kedareader.com/posts/kedamanga-changelog/) 的目录与阅读操作，以及 [VeneraNext](https://github.com/CyrilPeng/Venera-Next) 的阅读器调暗设计；保留现有单双页、连续阅读、宽页分半、预加载与预览。
- 新增页面与笔记导航：按已有页码/文件名、输入页码跳转，按稳定页面 ID 定位笔记。打开导航不读取整本远程图片，不推断章节。
- 新增阅读工具：1–4 倍缩放、重置、双击缩放、画面调暗、专注模式。缩放时暂停手势翻页以便拖动画面；翻页及切换布局/适配重置缩放。
- 快捷键：G 导航，+ / - 缩放，0 重置，F 专注，Esc 显示工具栏；方向键与 PageUp / PageDown 保留。设置仅在本次阅读会话生效。
- 阅读器与应用共 150 项测试通过，静态分析通过；macOS Debug 构建及固定签名安装成功，凭据 helper 保持不变。窗口自动化启动超时，新增工具的真机视觉体验待用户确认。
- 远程首次打开性能按用户要求留待后续；本轮未推送 GitHub。

## 网盘快速登记与后台准备（本地）

- 生产导入入口先只写本地书目/远端副本/文件版本快照，零 stat、链接获取或 CBZ 读取。单本、批量、重复项保留原有 ID 和系列规则；加入书库后显示准备状态。
- schema v7 使用 page_count=0 明确表示尚未解析，fingerprint/page map 仍为空；保存预期远端大小/版本及解析失败信息。后台逐本执行已有版本前后检查、索引解析与首页解码，成功后原子补齐元数据和页面映射，再生成封面。不伪造页数，也不重新创建 Publication/Replica。
- 待解析任务随数据库持久保存，在账号恢复后继续；失败条目保留并等待用户点击重试。显式重试尚未建立页面身份的条目可接受远端当前版本，已解析书目的指纹保护不变。
- 打开某本漫画时越过后台队列；同一卷正在解析则共享该任务。阅读期间停止启动新的后台解析，已有请求允许收尾。封面仍采用既有缓存，解析/封面准备是两步，未实现整本自动下载。
- 新增5项验证覆盖零网络登记、SQLite重开、后台恢复、前台优先/暂停、失败重试及远端版本变化。既有本地检查套件通过范围保留，旧schema测试的显式列名和UI导航进度动画等待已修正并针对性复验；最终分析/构建与安装见本轮记录。
- 在日常库的独立副本上验证v6→v7，已有8类数据逐字段保持一致，integrity_check=ok，foreign_key_check为空。已安装并启动：正式库升级到v7，4本书/589条页面映射、2条进度、系列与卷册数据保持不变；integrity_check=ok、foreign_key_check为空。备份在 `~/Library/Application Support/ManjianBackups/before-quick-import-20261101-235652/comicnotes.sqlite`。凭据组件哈希保持不变。用户实测确认条目能很快出现，入库等待明显缩短；首次打开仍感觉偏慢。按用户要求，首次打开性能优化留待后续，本轮不继续调整。未推送GitHub。

## 网盘来源页面重排（本地）

- 按 Finder 文件列表组织网盘页：26pt标题、紧凑账号入口、34pt搜索框、可滚动路径和上一级按钮，44pt文件行配文件夹/文档图标及可读文件大小。
- 取消每个目录行重复的「目录/打开目录」文字与按钮；整行进入文件夹。批量选择和导入集中于底部操作栏，说明收进帮助提示。来源账号/刷新使用明确图标，避免旧原生工具条显示两个省略号。
- 保留现有搜索、单本/批量导入、已入库跳转、错误、取消和导航逻辑；来源UI6项测试、静态分析、Debug构建及签名验证通过。
- 已安装，凭据组件更新前后SHA-256一致，未重新签署/编译组件；用户已接受当前网盘页；跨本次更新的登录恢复没有收到异常反馈。未推送GitHub。

## 本机登录持久性修订（迁移及重启验证通过）

- 用户已确认预加载明显减少等待；当前优先解决更新后反复读取 Keychain 的问题。
- 查明 ad-hoc designated requirement 绑定构建 cdhash。单独换成固定自签名仍无法跨构建读取合成凭据（系统返回 -25293），不将此方案标成修复。
- 个人本机版使用固定自签名应用与保持二进制不变的 ManjianCredentials 组件。组件继承应用沙盒，校验运行中父进程的有效签名、Bundle ID 和与自身相同的签名证书后，才从 stdin 接收凭据操作，通过私有管道返回结果。不修改 Keychain service、条目引用、系统信任或数据库。
- 两个不同构建的沙盒测试应用经同一组件读写同一合成条目成功，第二次读取无需确认；相同证书、错误应用 ID 的调用被拒绝（77）。组件自身被更新时仍可能需要一次新的访问确认。
- 安装脚本 `tools/install_manjian_local.sh` 复用本机组件并验证签名，不在普通安装时重编译它。私钥已导入登录 Keychain，生成用明文临时私钥已移除；证书/组件在工作区外。
- 连接动作自动请求 ASWebAuthenticationSession，继续使用已有 device flow；成功或取消后关闭网页会话。正常已连接账号隐藏恢复操作，配置访问失败显示明确操作，恢复失败不再写成「恢复完成」。
- 应用与百度授权生命周期141项测试通过，Debug构建、签名检查通过；新版已安装启动。用户已完成现有凭据向组件迁移并确认可浏览真实网盘；用户进一步确认完整退出/重启后，无需恢复或登录操作即可浏览真实目录。新授权窗口待实机确认，真实刷新轮换未强制执行。未推送。

## 本机个人登录与真实导入验证

- 已从机主之前保存的终端配置记录恢复百度应用身份；真实 device-code 请求被百度接受，令牌接口返回 `authorization_pending`，尚不等于用户已完成授权。
- 个人应用配置单独存入 Keychain，启动不依赖开发环境；无共享 Secret 写入源码/资源/plist。保留既有 auth profile 字符串以兼容账号来源身份。此方式只针对机主的这台 Mac，公开分发仍需独立方案。
- 实机发现临时签名重建后 Keychain ACL/partition 拒绝。修复静默读取可能等待系统 UI 导致启动空白的问题；新增用户主动重试时的系统访问确认，并区分读取失败与未配置文案。
- 配置已安装；用户完成 macOS 访问确认后，实机显示「已配置本机百度登录」且连接按钮可用。123 项应用测试、静态分析、Debug 构建/签名及六步跨进程合成 Keychain 读写检查通过。真实账号随后授权成功，完整退出/重启后恢复并浏览真实目录。用户批量导入台版第2、3卷，各162页、两个remote副本；第1卷原始进度记录（index43）逐字段哈希一致，批注记录未变。

- 真实阅读验收发现慢网络翻页时沿用上一页图像。新增不同图片/延迟读取回归先失败，随后取消共享外层Future快照，每个viewport独立加载对应页面；程序跳页不再动画经过中间页，避免触发中间页回调/读取。
- Reader 12项及应用联合135项通过，新增Keychain账号访问恢复用例另通过；分析、Debug构建、安装签名通过。修复版已安装，用户复验第3/10/64页后确认出现不同的正确内容；仍反馈网络加载较慢，继续实现下述预加载。

## 阅读缓存与预加载（本地）

- 正文、双页和进度条预览共享单次阅读的图片字节 LRU 缓存，最多64 MiB/32页；同页并发请求合并，失败不永久缓存，可按需重试。
- 当前可见页优先完成，再沿阅读方向串行预读6页、反向2页；回翻调整方向，跳页替换未开始的预取队列，前台读取不等待后台队列。关闭阅读器停止后续预取并释放缓存。
- 本轮不含跨重启磁盘缓存；现有整本下载继续承担长期离线保存。图片解码缓存和底层32 MiB远端块缓存独立计算，64 MiB不是应用总内存上限。
- Reader17项、应用124项、静态分析、Debug构建和安装签名通过。新增覆盖当前页优先、前后台同页合并、跳页丢弃旧队列、容量淘汰、失败重试及关闭停止。新版已安装，真实网盘速度改善待用户体验确认；未推送GitHub。

## 百度登录与资源导入体验（前次本地阶段记录）

- 基线：PR #10 已通过 Actions #64 并合并 main，merge `9d48db7`；本轮在 `codex/baidu-import-flow` 开发，未推送。
- 登录窗口增加清晰的授权步骤、复制授权码、倒计时和过期禁用；关闭空闲窗口不再把成功状态改成取消，迟到的浏览器打开错误不覆盖后续授权状态。
- 来源浏览增加当前目录名称过滤、CBZ 多选和统一系列确认。同名系列唯一匹配时预选已有系列；批量卷册沿用卷号/版本识别。
- 顺序检查并入库，重复项直接跳过（不读远端、不改原系列/进度）；单本失败继续，取消保留已完成项。结果列出新增、已存在、失败与未处理数量，可保留失败选择后重试。批量只处理当前目录所选文件，不递归、不整本下载。
- 应用层 119 项测试、静态分析、macOS Debug 构建及安装签名通过。新增覆盖搜索—多选—确认—结果链路、批量失败/取消/离开、重复项不读远端、授权码复制/过期。安装前完整备份应用数据；自动化工具重连新版原生窗口持续超时，进程仍运行，因此本轮不宣称实机界面验收通过。
- 仍为开发授权方案；未配置的 Finder 启动不获得新授权能力。本轮未执行真实新授权、token 刷新或真实网盘批量入库，远程格式仍仅 CBZ。

## 前次 GitHub 同步：阅读体验与详情页

- 将阅读器 UI、作品详情、原生笔记窗口和进度条缩略图合并为一次 `codex/manjian-brand` 分支提交；下方各阶段「本地/未推送」为历史验收记录。
- 推送前 `bash tools/check_comicnotes.sh` 全部通过：318 项测试、145 个 Dart 文件格式检查、静态分析及 diff 检查。复用最新已验收的 macOS Debug 构建与本机安装，不重复启动平台构建。
- 同步功能分支，不合并 main、不手动触发 CI。

## 作品详情修订

- 详情页收紧标题/封面/继续阅读按钮比例，简介独立成段；卷册增加小封面，阅读进度与离线状态合并到同一行。保留编辑系列、书架归属和移动卷册入口。
- 114 项应用测试、分析、Debug 构建及安装签名通过，实机检查当前单卷详情；日常第44页保留。本轮未推送。

## 前次修订：进度条缩略图（本地）

- 底部进度条支持悬停/拖动缩略图及页码，松开提交跳页；100ms 防抖、单个预览读取、复用有界页面缓存，迟到结果不覆盖当前目标。预览失败不阻塞翻页。
- 底部改为 Flutter 玻璃风格控件以保证指针事件一致；顶部原生 Liquid Glass 保留。原生 NSSlider 方案未保留。
- 19 项 Reader/Design 测试通过，macOS Debug 构建和安装签名通过；实机确认第44页保持不变时显示第95页完整缩略图。验收跳页后已恢复第44页，未推送。

## 前次修订：原生笔记窗口（本地）

- 添加笔记改为 macOS 原生 sheet、NSTextView 多行输入和系统按钮，增加书名/页码上下文、空白禁存及快捷键；既有存储接口不变。
- 10 项应用测试通过（含原生回传模拟后的保存/重开和兼容窗口），分析无问题、Debug 构建/签名通过；实机验证空白按钮禁用、中文多行粘贴、启用保存及 Esc 取消。未向日常库写入测试笔记；原生保存快捷键尚未做实机落库测试。

## 前次修订：阅读器 UI（本地）

- 顶部居中显示书名/卷册，保留布局、适配、批注；翻页/页码/滑块合并为底部原生玻璃工具条。中性灰画布随系统明暗，适配菜单显示当前勾选，批注模式增加提示，笔记输入框收紧排版。
- 131 项 Reader/Design/App 测试、分析及 macOS Debug 构建通过；已安装，实机验证 36→37→36 翻页、适配菜单选择和批注开关，停留用户第36页。此轮未推送，原 GitHub 同步仍为 ede40b9。

## GitHub 同步批次

- 品牌、封面与格式支持、原生控件、系列管理、Books 书库及菜单回调修复整理为 `codex/manjian-brand` 分支提交；下方「仅本地/未推送」为各阶段历史交付记录。
- 推送前 `bash tools/check_comicnotes.sh` 完整通过：316 项测试、145 个 Dart 文件格式检查及静态分析通过。最新菜单修复的 macOS Debug 构建与本机安装已验收。
- 本次仅同步功能分支，不合并 main、不手动触发 CI；当前工作流仅在 main 推送、PR 或手动触发时运行。

## 当前修订：Books 风格书库

- 对照本机 Apple Books 书库重排主界面：内嵌圆角侧栏、分类大标题、左对齐封面网格、轻量书名与进度；显示/排序/封面尺寸收进右上角原生「书库选项」。
- 121 项应用/设计组件测试、分析及 macOS Debug 构建通过，已安装并实机检查主界面及系统菜单，七张日常数据表保持不变。见 [本轮验收](validation/manjian-books-library.md)。

- 菜单回调泛型错误已修复：原生 action 回归测试由失败转通过；10 项针对性测试、分析、Debug 构建通过，重装后实机确认连续切换视图和封面尺寸。

## 前次修订：原生材质与手动系列管理

- macOS26+ 的主要工具组已接入 NSGlassEffectView 及原生按钮、菜单、滑块。新增系统原生系列编辑/卷册移动表单；主体仍为Flutter，旧系统回退兼容UI。
- SQLite跨重开验证设置持久化和阅读记录保持，日常第10页保留；具体证据及未原生化边界见 [本轮验收](validation/manjian-native-glass-and-series.md)。

## 前次修订：控件与系列识别

- 书库/阅读器玻璃风格工具组、桌面紧凑菜单、原生文件导入菜单已接入；系列与卷册识别已修正。日常书目只改元信息，保留用户第10页进度。见 [修订验收](validation/manjian-controls-and-series.md)。

## 漫笺 0.1.0 本机产品化

- F4A [PR #9](https://github.com/threeyang3/ComicNotes/pull/9) 已合并，main 基线 `267ffa7`；品牌接入分支为 `codex/manjian-brand`。
- 用户可见名称、关于窗口、蓝色交互强调色及所选漫画/书签/批注图标已接入；保留 Bundle ID、Keychain service、Dart package、数据库及工程可执行名称。
- arm64 Debug 0.1.0+1 已构建并安装；用户资料目录已备份，SQLite integrity_check 为 ok；未重置数据库。
- 本机检查 289 项通过；图标透明 PNG 母版、原图与 icns 保留在 assets/brand。
- 真实单册下载与离线重启验收见 [本轮验证](validation/manjian-0.1.0.md)。安装、使用及备份恢复说明见 [测试版指南](manjian-internal-test.md)。
- 当前品牌改动仅本地，未推送或创建新 PR；Intel、Release、公证、一键备份与恢复、首次 OAuth/刷新、Phase 3 不标完成。

## 封面、现代书库与漫画格式（本地交付）

- 真实封面缓存、系统明暗、网格/列表、尺寸和排序、中文阅读控制已实现；本地文件明确标注可离线阅读。
- PDF、图片 EPUB、经典 MOBI 6 已完成本地导入、封面、阅读、区域笔记、跨进程进度恢复；新格式远程链路未支持。
- 真实样本分别 22/66/187 页全部解码；日常 CBZ 保留 160 页及第 6 页进度。详细边界与逐项证据见 [阶段验收](validation/manjian-next-stage.md)。
- 当前仍在 `codex/manjian-brand` 本地，未推送。旧节中的测试数及未实现项是相应历史时点，不覆盖本节。

## F4A PR #9 恢复与删除收尾（以下为合并前历史记录）

- 分支`codex/offline-replica`，基线`20e85bc`；核心`ca61e40`，最终源码`d86fc82`。本轮实际基线239项通过，新增46项后最终285项及额外1项原生Keychain通过；format/analyze、macOS Debug通过。
- schema **v6**，v5无损新增操作/归属表。单本完整复制后为同一Document登记受管本地Replica；原Series/Publication/PageId/进度/笔记保留。发布提交点为SQL联合事务，不声称文件移动与SQL共同原子。
- OFFLINE-01子项：单活动下载、有界传输、全页校验/发布、取消与从头重试、启动恢复、删除与打开互斥、Local-only阅读均为**分支实现待复审**；真实整本下载**未获单独许可、未执行**。暂停/续传/多任务队列仍待开发。
- 来源浏览的N2查询成本仍后置；新增离线状态使用按Document的轻量投影，不加载page map。OFFLINE-02、真实封面、Inspector/导出和其他平台不因本轮标完成。
- 证据：[F4A验证与O01–O22](validation/f4a-offline-replica.md)、[ADR 0009](adr/0009-offline-replica.md)。已推送并创建[PR #9](https://github.com/threeyang3/ComicNotes/pull/9)，未合并；原head `d9f7885` 的[CI #61](https://github.com/threeyang3/ComicNotes/actions/runs/41282289511)全部通过（285项及额外1项Keychain、Debug）。此前“未推送/未CI”仅为本地交付时点。

### F4A-R1 / N1 聚焦修复

- R1（P1）：旧实现新增回归已复现再次恢复误删；现持久化quarantined，保留已发布内容并禁用读取，显式删除前不自动清理。旧cleanupRequired且存在已发布Replica的记录兼容保留。
- N1（P2）：旧实现新增回归复现591,589字节staging残留；显式删除使用与恢复相同的归属清理，全部成功后才清空归属。部分失败保留deleting及归属，可重启继续。
- 本次本地完整脚本退出0：289项通过，format/analyze通过；新head CI待推送后检查，不沿用#61作为新head结果。
- 新增四项回归涵盖两条报告路径、旧状态兼容及部分删除失败；真实整本下载仍未授权、未执行。不扩展F4B或账号功能。

## F3D 已合并基础版

- PR #8于`20e85bc05e97ffd678c8230e337eb3501d05024a`合并。最终导航补丁`fb33f04`已合入，R1/N1关闭；不再标为待修或待合并。
- 合并前[CI #59](https://github.com/threeyang3/ComicNotes/actions/runs/41277129874)全绿：239项单元/组件、额外1项原生Keychain、format/analyze、macOS Debug。此为PR head结果，不冒充merge SHA的新运行。
- F3D既有有效token的限定真实只读smoke：192页CBZ，22次Range共5,698,483字节（3.594%），入库/阅读/跨进程恢复已验证；不是本轮完整下载授权或新授权/刷新验收。
- F3D-N2（P2）保留后续项：findRemote空结果短路及定向/轻量加载，用真实SQL查询/页映射加载次数验证，不与F4A混做全库重构。

## F3C 已合并基础版（开发模式）

- [PR #6](https://github.com/threeyang3/ComicNotes/pull/6) 已合并，实际 merge SHA `69b578bd24a4e081194c42eab6c272b02a29b72a`；最终复审 head `35cd86ddca65f44e95c71218ce5fb3966fbcd16d`。F3C 开发版基础实现冻结，不再扩大本分支功能。
- 最后聚焦复审结论 Approve：R1、R2、N1、Q1 均关闭。R2 在 restore 调用时、入队前独立复制 epoch map，覆盖排队中与运行中的恢复；原回归保留，删除失败后显式同账号重授可恢复使用。
- [CI #56](https://github.com/threeyang3/ComicNotes/actions/runs/41271283350) 对应最终 head，scope/dart/macos 全部成功：format/analyze、纯 Dart 175、Reader 9、Design 7、App 18，合计209项；macOS Debug构建及额外1项原生Keychain集成测试通过。原生测试不重复计入209项。
- 本次合并收尾仅同步文档，复用上述源码验证结果，未重跑本机测试、真实百度请求或手动触发Actions。合并触发的main自动检查与PR #56分开，不将后者冒充merge SHA的新运行结果。
- **真实新授权、token轮换仍未验收；既有token的隔离宿主重启恢复已在F3D只读smoke通过。Release框架架构问题和公开发行认证仍未解决。** 已合并开发版不等于百度网盘用户功能全部完成。
- F3C合并时来源浏览尚未开始；F3D现已合并；当前F4A本地进展见上节，F4B仍后置，CI平台配置未改动。

## v6 固定快照复审记录（75a037c，历史事实）

- 已合并基线：`main` 的 F3B merge `c774cebddf02936ab2802cba1de019e4b7a58fcb`，其文档收口 `4d5231b78e83335dd995012d05e810f388f068b3`。
- 当前审查：[PR #6](https://github.com/threeyang3/ComicNotes/pull/6)，`codex/baidu-auth-sources`，固定远端快照 `75a037c67bb7cf14a3b44456ad158ea0bdbc666d`；源码提交 `077a0dcab0c5bb789d925d66551220091b8287de`。两者差异仅为文档。PR 已推送且尚未合并；v5/验证文档的“仅本地、未 push”是先前执行时点事实。
- 本次是源码、测试实现、验证记录与真实 CI 日志审查；当前审查环境没有 Dart/Flutter，未独立运行测试或真实百度请求。下面两条代码问题是可由控制流推导的静态发现，需要本机新增确定性回归；不声称已在用户机器复现。
- 维护者的 [F3C 验证记录](validation/f3c-auth-sources.md) 报告：本机201项单元/组件测试通过，另1项原生 Keychain bridge 与六步跨进程合成测试通过；format/analyze/Debug build 通过。Release 构建因 Flutter framework 架构校验失败；真实百度授权未执行。
- 本次读取 [Actions run #53](https://github.com/threeyang3/ComicNotes/actions/runs/41268501152)：已分配 runner、已实际执行，不再是 F3B 时代的空步骤/配额状态。Linux dart job 的 format/analyze及八个纯Dart包167项测试通过；Reader为8过/1失败，design/app未继续执行。macos job的Debug build与原生Keychain bridge均成功。
- Reader 失败项：`supports vertical paging and toggling wide page split`；日志为 `pumpAndSettle timed out`，位置 `_choose` 第121行、测试第62行。根因未确定，不能断言是F3C业务回归，也不能以本机绿色或历史配额原因忽略。
- 结论：**Request changes / 暂缓合并。关闭 F3C-R1、F3C-R2、F3C-Q1 后复审；不扩大为 F3D/F4。**
- Debug＋显式运行时启用的开发模式、原生Keychain、SQLite v5、缓存外会话guard和最小账号UI已有实现；公开发行认证仍未就绪。真实百度/Release与自动化结果保持分开。
- 本次维护只更新本文件，使用 `[skip ci]`，不改产品源码，不合并或手动触发/重跑 Actions。

## F3C 审查项（历史问题与最终关闭证据）

| 编号 | 优先级 / 状态 | 发现与触发条件 | 修复方向与验收 |
| --- | --- | --- | --- |
| F3C-R1 | P1 / 复审关闭 | `RefreshingBaiduCredentialProvider.lease()` 检查 `_uncertain`，但 `rejectRevision()` 直接进入 `_shared()`/`_refresh()`。两个请求使用同一旧revision：A触发刷新后超时或invalid_grant并进入不确定状态；B随后返回旧token拒绝，revision仍匹配，可再次提交旧refresh token。现有测试只覆盖lease再次调用及刷新成功后的迟到拒绝，未覆盖此组合。 | 所有刷新入口共享相同的终止/不确定状态门禁。新增A失败后B迟到拒绝测试，assert exchange.refreshes仍为1，存储/会话状态一致。不要为恢复体验移除轮换保护；区分明确未发送的可重试故障与结果不确定。 |
| F3C-R2 | P1 / 复审关闭 | a6d327c只修复运行中的恢复批次；前置Keychain写入阻塞队列时，restore入队后disconnect仍可能短暂重新注册B。 | 快照在restore调用时、入队前建立；前置写屏障→restore入队→断开B→放行写→C读屏障，中间窗口B保持未注册；原批次回归及删除失败后重授均保留/通过；CI #56通过，合并于69b578b。 |
| F3C-Q1 | P1 / 复审关闭，CI #54/#56通过 | CI #53 Linux Reader widget test真实失败，`pumpAndSettle timed out`。此前纯Dart测试均通过，macOS原生job成功；design/app因fail-fast尚未执行。 | 在固定Flutter3.41.4的Linux环境定位调度帧、异步图片/布局状态与测试等待策略；必要时同环境对比main。补稳定回归，不skip、不吞断言、不只放宽timeout；修复后一次性验证。 |
| F3C-N1 | P2 / 复审关闭 | 已配置来源Keychain内容损坏时，`restore()`标corrupt，但`connect()`为保存回滚快照先读旧bundle；同一读错误会在新凭据写入前再次抛出，UI建议“重新授权”却仍失败。先断开再连接可作为现有绕行，但不等于重授恢复可用。 | 仅在旧bundle有效可用时保留回滚快照；将corrupt与locked/denied分开。验证损坏记录经同账号新授权可覆盖且SourceId不变，错误账号仍不可覆盖。 |

### 通过部分与保留边界

- 开发认证门禁：生产装配使用Debug与运行时显式启用，不把共享Secret固化进发布客户端。
- 原生Keychain使用独立generic-password service、版本化bundle整体更新、明确读/写/删错误；CI macOS宿主测试已执行成功。跨进程CLI合成测试仍属于维护者本机证据。
- 账号/profile稳定绑定、SQL非敏感配置、Source/Document缓存外会话检查已有实现；两条竞态修复不要求推倒这些边界。
- F3B N1/N2的增量已实现：helper不再吞全部异常，条件dlink失效进入接口；本轮不重新打开F3B原审查项。
- Release失败与公开发行认证不是默认Debug范围的同义阻塞；保持发布不可用的准确声明，不通过硬编码Secret或放宽TLS修复。
- 真正账号新授权、真实token轮换仍未复测；F3D新增既有token下的原生宿主跨进程只读证据，详见验证记录，不能用合成测试代替。

## 历史阶段与证据口径

- F0/F1、F1.5、F2、F3A、F3B已分别通过PR #1–#5进入main。冻结不代表发现bug后禁止小范围修复。
- F3B源码 `fbc17d0`，复审快照 `fbc29df`，文档v3提交 `3190a3f`，merge `c774ceb`，文档v4 `4d5231b`。
- F3B维护者记录131 passed/0 failed/0 skipped；历史真实账号192页、186,328,013字节、10次Range、2,565,069字节（约1.38%）。F3B合成PNG archive789,358字节、4次Range、199,534字节（约25.28%）。均不作为所有文件的性能阈值。
- F3B复审时CI #51无runner/steps，未验证。F3C当前CI #53已真正运行，其失败不可用#51的原因代替。
- **只以独立ComicNotes仓库计完成度，旧Venera-Next PoC的PDF/EPUB/导出/深链不计入。**

状态定义：**已合并基础版**＝代码进入main；**分支已实现/待复审**＝有实现未完成审查；**分支实现待修**＝存在审查阻塞；**分支复审通过/待合并**＝通过但未进入main；**仅实验验证**＝探针或实验可行；**部分实现**＝模型或局部功能；**计划中**＝未验收；**可选后置**＝非近期必要范围。

## 功能总表

| ID | 模块 / 预期功能 | 优先级 | 实现状态 | 证据与边界 | 下一完成条件 |
| --- | --- | --- | --- | --- | --- |
| ARCH-01 | 独立 Flutter/Dart 工程与模块边界 | 基础 | 已合并基础版 | F0/F1、F2；不是持续依赖原 fork 的产品 | 新 adapter 保持依赖单向，避免 UI 直接访问协议 |
| DATA-01 | Series / Publication / Document / Replica | 基础 | 已合并基础版 | F0/F1；逻辑作品、卷册、文件版本、副本分离 | 扩展来源不能复制阅读进度与批注 |
| DATA-02 | 页面身份、来源映射、SQLite 迁移 | 基础 | 已合并基础版 | F0/F1；F3D已合并；F4A本地v5→v6及同Document离线身份逐行回归通过 | 新来源重开与副本切换继续保留页面身份 |
| UI-01 | 统一桌面视觉与 Design System | 核心 | 已合并基础版 | F1.5；深色 tokens、组件、Reader chrome | 新页面复用，非最终品牌/像素验收 |
| UI-02 | 浅色主题、最终图标与视觉精修 | 后续 | 计划中 | 当前为深色基础版 | 核心流程稳定后统一实施 |
| LIB-01 | 系列级海报墙与作品详情 | 核心 | 已合并基础版 | F1/F1.5；F3D/PR #8已合并，SQLite稳定ID筛选及一系列两卷UI通过 | 真实封面、元数据与更多状态接入 |
| LIB-02 | 手动书架 Shelf | 核心 | 已合并基础版 | 创建/删除、系列加入/移出；多对多 | 增强排序与管理体验 |
| LIB-03 | 继续阅读与阅读进度恢复 | 核心 | 已合并基础版 | Document级进度；F3D已合并；F4A本地下载/依赖重建后恢复第2页通过 | 真实远端/本地副本切换回归 |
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
| NOTE-01 | 矩形区域 + 文本笔记 | 核心 | 已合并基础版 | 归一化坐标、SQLite保存/恢复；F3D已合并；F4A本地离线恢复原区域笔记，删下载不删笔记通过 | 编辑/删除/选择等完整交互继续完善 |
| NOTE-02 | 批注颜色、线宽、标签等完整编辑 UI | 核心 | 部分实现 | style/坐标版本等数据已存在，不代表工具 UI 齐全 | 用户可编辑且持久化，缩放/拆页无偏移 |
| NOTE-03 | Reader Inspector 与全局 Notes Workspace | 核心 | 计划中 | 完整 inspector 在 README 列为未来工作 | 本页/本卷/系列/全库筛选与编辑 |
| NOTE-04 | 笔记回到原页/区域、外部深链接 | 核心 | 部分实现 | 稳定锚点具备；完整 Zotero 式跳转未验收 | 冷启动 deep link、定位、区域聚焦和失联提示 |
| NOTE-05 | Markdown + 截图 + 出处导出 | 核心 | 计划中 | 旧 PoC 有参考，不计为独立版已实现 | 本地 assets、相对链接、稳定 ID、可回源 |
| NOTE-06 | 可移植备份/恢复、可选嵌入批注 | 后续 | 计划中 | SQLite 存储不等于可移植备份或写回源文件 | 先备份/sidecar；嵌入按格式单独决策 |
| REMOTE-01 | Source/Replica/Application 打开链路 | 基础 | 已合并基础版 | F2/F3D已合并；F4A本地使用租约、确认missing后的有限回退及Local-only零远端调用通过 | F4A待复审；完整性错误不自动换源 |
| REMOTE-02 | 有界内存块缓存、LRU、同块请求去重 | 基础 | 已合并基础版 | F2；非磁盘离线缓存 | 真实网络异常与取消回归 |
| BAIDU-01 | 官方 dlink 与多位置 Range 可行性 | 百度优先 | 仅实验验证 | F3A/PR #4 已合并，12/12 探测成功 | 结论限于已测账号/文件/条件，不是全服务保证 |
| BAIDU-02 | Dart list/stat 与随机读取 adapter | 百度优先 | 已合并基础版 | F3B/PR #5 已合并于 c774ceb，R1–R4/Q1 已关闭 | F3C 增量独立验收，不等于来源浏览与账号已全部完成 |
| BAIDU-03 | 真实 CBZ 首页面读取/解码 | 百度优先 | 仅实验验证 | 历史账号约1.38%与合成结果分开；F3D授权真实192页CBZ入库/两页/重启合计22次Range、5,698,483字节（3.594%） | 单样本只读通过，不承诺通用读取比例 |
| BAIDU-04 | 首次授权、自动刷新、Keychain | 百度优先 | 已合并基础版（开发模式） | R1/N1复审关闭；PR #6合并69b578b；CI #56原生宿主通过 | 真实账号验收与公开发行认证单独完成 |
| BAIDU-05 | Source 配置持久化及重启恢复 | 百度优先 | 已合并基础版 | R2运行中/入队窗口均复审关闭，合并69b578b；209项及原生测试通过 | F3D既有账号隔离宿主跨进程恢复已通过；新授权/刷新仍独立验收 |
| BAIDU-06 | 来源浏览器、添加漫画到资料库 | 百度优先 | 已合并基础版 | PR #8 merge20e85bc；fb33f04导航修复、CI #59及限定真实只读smoke通过 | N2查询成本后置；新授权/刷新独立验收 |
| BAIDU-07 | fsid 移动/改名后的稳定性与重新关联 | 百度优先 | 计划中 | fsid 为 locator 候选，稳定性实验未结案 | 授权的临时文件实验与失联恢复设计 |
| OFFLINE-01 | 网盘下载队列、暂停/重试、离线副本 | 核心 | 部分实现（F4A修复待复审） | 单本复制/校验/发布、取消/从头重试、恢复、删除、离线打开原46项回归通过；R1/N1新增回归与修复待复审，同Document身份保持 | 真实整本下载未验收；暂停/续传/队列F4B未做 |
| OFFLINE-02 | 磁盘缓存、空间预算与清理 | 后续 | 计划中 | 当前 F2 只有内存块缓存 | 区分可驱逐缓存与用户主动保留的下载 |
| SOURCE-01 | WebDAV / SMB / NAS | 后续 | 计划中 | 已按用户要求让位百度网盘 | 各自独立 adapter，复用现有 contract |
| SOURCE-02 | OneDrive / Dropbox / 其他网盘 | 后续 | 计划中 | 尚无已验收 provider | 按实际需求逐个接入 |
| SOURCE-03 | OPDS / Komga / Kavita 等漫画服务 | 后续 | 计划中 | 来源类型按实际 API 语义决定，不强塞文件协议 | 服务发现/目录/内容与存储接口分开 |
| SOURCE-04 | Venera 式在线漫画源与章节下载 | 可选后置 | 计划中 | 不计入近期四条核心主线 | 可替换内容 provider 与下载适配 |
| SYNC-01 | 跨设备进度/笔记同步 | 后续 | 计划中 | 本地持久化和多 Replica 不等于同步 | 冲突、版本、隐私、离线写入方案 |
| PLATFORM-01 | macOS 开发版 | 首要 | 已合并基础版；F3C 分支构建通过 | CI #53 macOS Debug build 和原生 Keychain bridge 步骤成功 | 不等于 Release、签名发布、真实百度或 iOS 验收 |
| PLATFORM-02 | iPad 触控/Pencil/文件系统适配 | 第二平台 | 计划中 | 尚无产品验收 | 共享核心，独立触控与安全文件访问体验 |
| PLATFORM-03 | Windows / Android | 后续平台 | 计划中 | Flutter 工程支持不等于平台功能验收 | 构建、存储、输入、凭据与 UI 分别验收 |
| RELEASE-01 | 签名、公证、安装包、更新与许可审计 | 发布前 | 计划中 | F3C 本机记录 Release framework 架构校验失败；未由本轮复测；公开发行认证未解决 | 发行前独立处理；不通过嵌入 Secret 或关闭安全检查绕过 |
| QUALITY-01 | 本地回归与 CI 覆盖 | 持续 | 已合并基础版 | F3C CI #56通过；F3D原head8e7b9a3的CI #58通过：235项及额外1项Keychain、Debug | F3D #59通过；F4A本地285项及额外1项Keychain通过，原head F4A CI #61通过；本次修复的新head结果见PR |
| OPTIONAL-01 | OCR / AI 辅助笔记 / 图床同步 | 可选后置 | 可选后置 | 不影响核心阅读、批注、本地导出 | 核心闭环稳定后再评估隐私与成本 |
| OPTIONAL-02 | 漫画编辑/制作工作台 | 可选后置 | 可选后置 | 用户明确非强求范围 | 独立模块，不扩大 Reader 核心 |

## F3B 审查项关闭状态

**F3B 原 R1–R4/Q1 已关闭，并已通过 PR #5 合并于 c774ceb。以下保留 F3B 当时的历史证据，不将它们改写成 F3C 当前验证结果。**

| 编号 | 复审状态 | 实现与测试证据 | 保留边界 |
| --- | --- | --- | --- |
| R1 | 原阻塞关闭 | 连接/响应头、正文空闲、跨重定向总 deadline；取消通知主动 abort；JSON/Range 上限；redirect 不读取正文；自有与注入 client 分开释放。18 项本地 HttpServer 测试包含 socket 断连、迟到 request 清理、共享 transport。 | 连接 Future 在 request 产生前不能靠 request.abort 中断，迟到对象仍清理。HTTP 层取消不等于完整 UI/CBZ 取消贯通。 |
| R2 | 原阻塞关闭 | start/limit 分页，保持首见顺序、去重、无进展/页预算显式失败；非法 list 不当空目录；目录 stat 只请求 limit=1。14 项分页测试。 | 未独立验证真实大目录；外部目录并发变更不承诺快照一致性；fsid 改名/移动未证明。 |
| R3 | 原阻塞关闭 | 共享加载不绑定首个 waiter token；每个 waiter 独立取消；Future identity 充当 generation；invalidate 隔离旧结果/旧 finally；invalidateRejected 不使新缓存再次失效。6 项并发测试加有限重试回归。 | 无等待者的请求可继续至 transport deadline；账号隔离、缓存预算、OAuth 刷新后置。 |
| R4 | 原阻塞关闭 | CBZ 原样 rethrow SourceException，保留对象/stack；失败只 close 一次且清理异常不覆盖业务错误。Application+factory+cache+CBZ 的打开/翻页错误测试保留 ZIP/CRC/fingerprint/unsupported 分类。10 项。 | 注入 cancelled 只证明类型传播；Reader 主动取消是独立功能。 |
| Q1 | 原验收缺口关闭 | 真实 transport 测试；合成可解码 PNG 256×128；SQLite 保存 page map、关闭数据库重开后身份一致；完整 Application 链路；负例；workflow 纳入百度包并 fail-fast。维护者记录百度包59项、合计131项通过。 | 本次未独立复跑；真实账号未复测；远端CI未验证。 |

复现命令、环境和本机执行证据：[F3B Hardening](validation/f3b-hardening.md)。文档中的“仅本地、未 push”描述的是该次执行结束时点，不代表当前 PR 仍未更新。


### F3B 非阻塞增量与后续范围

N1/N2已随PR #6合并，并有实现和测试。账号与dlink隔离、可信HTTPS/重定向、credential revision及总预算已编码，但应继续通过真实账号兼容性验证。最小账号sheet不等于来源浏览器，也不等于下载与离线。

## 下一阶段顺序

1. **F3C已冻结**：PR #6合并于69b578b，R1/R2/N1/Q1关闭；真实账号、Release和发行认证单独保留。
2. **F3D已冻结**：PR #8 merge20e85bc，R1/N1关闭，N2独立后置；新授权/刷新独立验收。
3. **F4A本地待复审**：单本下载与离线副本；本轮停止。F4B队列/续传、Inspector、回源跳转、Markdown/截图导出另行排期。
4. 多格式、真实封面、iPad与后续来源按体验缺口推进；Windows/Android、在线漫画源、编辑器后置。

## 维护规则

- 每次功能PR更新稳定ID的状态、证据、下一完成条件；不得用无依据的整体完成百分比代替。
- 只有进入main才能标已合并；模型/fixture/adapter成功不代表产品UI已经完成。
- 源码审查、测试执行、本机验证、远端CI、真实账号、构建、发行分别记录；未执行就明确写未执行。
- 状态表反映当前PR/CI；历史验证文档保留其执行当时事实，不改写历史。
- 只保存脱敏指标，不提交token、Secret、refresh token、真实fsid/路径或dlink。
- 文档维护可用 `[skip ci]` 节约配额，不能用skip代替代码验收；不自动rerun/dispatch。

## 证据索引

- 已合并基础：[PR #1](https://github.com/threeyang3/ComicNotes/pull/1)、[PR #2](https://github.com/threeyang3/ComicNotes/pull/2)、[PR #3](https://github.com/threeyang3/ComicNotes/pull/3)、[PR #4](https://github.com/threeyang3/ComicNotes/pull/4)、[PR #5](https://github.com/threeyang3/ComicNotes/pull/5)。
- 已合并 [PR #6](https://github.com/threeyang3/ComicNotes/pull/6)，merge `69b578bd24a4e081194c42eab6c272b02a29b72a`；最终复审head `35cd86ddca65f44e95c71218ce5fb3966fbcd16d`。
- [F3C本机验证](validation/f3c-auth-sources.md)、[认证ADR](adr/0007-development-auth-and-source-lifecycle.md)、[F3B历史验证](validation/f3b-hardening.md)。
- [Refresh provider](https://github.com/threeyang3/ComicNotes/blob/69b578bd24a4e081194c42eab6c272b02a29b72a/packages/comicnotes_source_baidu/lib/src/refreshing_baidu_credentials.dart)。
- [SourceAccounts](https://github.com/threeyang3/ComicNotes/blob/69b578bd24a4e081194c42eab6c272b02a29b72a/packages/comicnotes_application/lib/src/source_accounts.dart)。
- [账号控制器](https://github.com/threeyang3/ComicNotes/blob/69b578bd24a4e081194c42eab6c272b02a29b72a/apps/comicnotes/lib/app/account_controller.dart)。
- [CI #53](https://github.com/threeyang3/ComicNotes/actions/runs/41268501152)：Linux dart job `124736219463`失败、macos job `124736248320`成功。本轮只读日志，未触发重跑。
- [Reader失败测试](https://github.com/threeyang3/ComicNotes/blob/69b578bd24a4e081194c42eab6c272b02a29b72a/packages/comicnotes_reader/test/comic_reader_screen_test.dart)，[Flutter pumpAndSettle文档](https://api.flutter.dev/flutter/flutter_test/WidgetTester/pumpAndSettle.html)。

## 更新记录

| 日期 | 文档版本 | 变更 |
| --- | --- | --- |
| 2026-11-01 | v1 | 建立功能台账，记录F3B审查R1–R4/Q1。 |
| 2026-11-01 | v2 | F3B本机hardening，131项与Debug构建通过；CI/账号未复测。 |
| 2026-11-01 | v3 | F3B源码复审关闭原问题，记录N1/N2与CI #51边界。 |
| 2026-11-01 | v4 | PR #5合并c774ceb；BAIDU-02/QUALITY-01标已合并，文档收口4d5231b。 |
| 2026-11-01 | v5 | F3C本地实现、201项与Keychain合成宿主验证；真实账号/Release/发行认证未完成。 |
| 2026-11-01 | v6 | 核对已推送PR #6/75a037c；记录F3C-R1/R2/Q1及P2 N1；CI #53真实Reader失败和macOS成功分开；状态改分支待修，未合并，未触发CI。 |
| 2026-11-01 | v7 | R1/R2/N1先复现后修复；Q1明确等待引擎解码及拆页状态；本机207项通过，准备同PR一次推送，远端结果待检查。 |
| 2026-11-01 | v8 | 同步聚焦复审关闭R1/N1/Q1及CI #54成功；记录R2入队窗口红测与最小修复，本机209项通过；仅R2待复审。 |
| 2026-11-01 | v9 | PR #6合并69b578b；R1/R2/N1/Q1关闭，记录CI #56的209项及独立原生测试；F3C开发版冻结，保留真实账号/Release/发行边界。 |

| 2026-11-01 | v10 | F3D本地实现：来源浏览、原子远程入库、统一阅读与SQLite笔记重开；235项及macOS宿主通过；未推送/未CI/真实账号未验收。 |

| 2026-11-01 | v11 | 用户授权后既有真实账号单CBZ只读smoke：入库、前两页解码、跨进程Keychain/SQLite恢复及Sources/Reader显示通过；22次Range共3.594%，未改网盘/未整本下载/未push或CI；新授权、刷新、Release仍未验收。 |

| 2026-11-01 | v12 | PR #8审查：原CI #58确认通过；本轮聚焦R1/N1导航失效与迟到关闭，4项旧实现失败回归修复通过；N2查询成本后置，未合并。 |

| 2026-11-01 | v13 | 同步F3D PR #8合并20e85bc与CI #59；F4A本地单本离线副本实现、schema v6、46项新增和285项总回归及额外1项Keychain；未push/CI/真实整本下载，F4B后置。 |

| 2026-11-01 | v14 | PR #9原head CI #61通过；R1/N1回归先红后绿，恢复/删除小补丁本机289项通过，待复审；未合并、未真实整本下载。 |
