# 漫笺代码来源与发布核查

2026-12-12 核查，从 ComicNotes `ea116a48` 开始。审查对象为当前工作树、随包资源、依赖锁文件和在线加载路径。旧版安装包、所有历史提交和每个外部服务的发行授权仍须分别核对。

## 本次定位和处理

| 部分 | 证据 | 当前处理 |
| --- | --- | --- |
| 笔记导出 | `05a1815e` 引入的文件注明改编自旧 PoC 的 `annotation_export_service.dart`。该文件由 `threeyang` 在参考基线之后新增。提交署名不足以单独确认权属。 | 依据漫笺现有数据约定和测试重写[快照写入](../../apps/comicnotes/lib/features/notes/note_export_service.dart)、[目录发布](../../apps/comicnotes/lib/features/notes/note_export_directory.dart)和[图片处理](../../apps/comicnotes/lib/features/notes/note_export_image.dart)。保留 v2 清单、增量去重、Markdown 标记、来源链接与 HTML 导出。 |
| MangaDex | `fb2e97ca` 引入的内置目录曾在首次打开时从 [venera-configs](https://github.com/venera-app/venera-configs/tree/a04e05591f7832f7166d6660546613c114d6738a) 下载并缓存脚本。仅检查随包资源会漏掉这条路径。 | [原生适配器](../../apps/comicnotes/lib/features/web_comics/mangadex_source.dart)直接读取[官方 API](https://api.mangadex.org/docs/)。沿用作品和章节 UUID、书源标识及原图和压缩画质的存储值。旧缓存只按固定摘要识别，跳过执行，用户仍可手动移除。 |
| 星海社 ツイ４、KADOKAWA コミックエッセイ劇場 | 原本是项目内按旧脚本接口实现的两个站点。 | 改为[独立的 HTML 解析与目录读取](../../apps/comicnotes/lib/features/web_comics/publisher_source.dart)，保留目录、搜索、章节顺序、页图和阅读方向。 |
| 自定义书源 | 历史宿主将用户脚本、内置书源和 MangaDex 响应补丁放在同一运行环境。 | 由[书源会话](../../apps/comicnotes/lib/features/web_comics/web_source_session.dart)隔离内置适配器和用户脚本。新脚本使用 [Manjian.register](web-sources.md)。旧式类名和字段仅用于用户脚本兼容，适配器按需加载，不带上游站点脚本或脚本订阅地址。 |
| 原型验收材料 | 旧版 `docs/comicnotes-mvp-audit.zh.md` 与 PoC 分支中的审计文件一致。 | 以[历史摘要和原件定位](../comicnotes-mvp-audit.zh.md)代替整份旧记录。保留历史验证文档中的对照出处，防止把旧原型结果当成漫笺的验收结论。 |

早期 F0/F1 包中的核心模型、批注、阅读器由 ComicNotes 管理。文件、归档、目录索引分别通过 Dart 文件接口、archive 和 SQLite 适配。各包用途见[依赖方向](dependencies.md)，实际许可和再分发材料见[第三方记录](../third-party-notices.md)。

## 比对范围与复查方法

- 本地参考为 [Venera-Next](https://github.com/CyrilPeng/Venera-Next) 的 `087147a7810039398f4eed3bcc794b576f92c46b`、本机保留的 fork 主线 `729c9cc3784cd0dc69458fedabc2489d77e290e6` 和批注实验分支 `768e1257280cd9d01adfc6d712f7aeade71dd705`。三者与 ComicNotes 主线没有共同 Git 祖先。本地 Git 配置仍保留参考远端，构建漫笺无需这些引用。
- 使用 Git 对象摘要比对完整文件，包括图像。另对 [Venera](https://github.com/venera-app/venera) `a0eba914`、[Venera-Plus](https://github.com/Venera-Works/Venera-Plus) `14b0bae9`、[Venera-OpenList-Core](https://github.com/Venera-Works/Venera-OpenList-Core) `36e90ae4` 和上述书源仓库的公开文件树做了基线摘要比对。前两者命中平台工程文件，后两者没有相同文件。对 Plus 的网盘登录、夸克登录和远程 EPUB 三处另做了连续行抽查，未命中。这些远端版本未做全量逐行审查。
- 当前树与三份本地参考共有 23 种相同的文件内容，均属平台工程配置、启动占位图和 Flutter 脚手架。其中 17 种与 Flutter 3.44.9 模板逐字相同。按连续 8 条有效行筛查，剩余片段为 Windows 工程模板及剪贴板模拟测试。按连续 4 条有效行复核，原笔记导出与旧 PoC 导出文件中相同的四行片段从 56 组降至 0。短窗口仍会匹配通用 Flutter 布局和测试代码。
- macOS 目标的 Flutter 调试资源包中，网页脚本为 `source_runtime.js`、`legacy_source.js`、`website_home.js`、`website_browse.js`。核查了文件名、内容、解压后的依赖通知和独立 QuickJS 通知。没有在资源包中发现旧宿主或上游书源下载地址。此检查未覆盖签名安装包。

在持有相应 Git 对象的工作目录运行以下命令。脚本读取 Git 已跟踪文件和未忽略的新文件，不拉取上游，不修改索引。独立克隆缺少历史对象时，可传入已有的本地参考提交。缺少引用会报错退出。报告列出匹配项，退出成功仅表示完成比对。

```sh
python3 tools/check_reference_overlap.py --lines 8 --limit 0
python3 tools/check_reference_overlap.py --lines 4 --limit 0 768e1257
python3 -B tools/tests/test_reference_overlap.py
```

[比对脚本](../../tools/check_reference_overlap.py)对支持的源码类型忽略常见注释、导入、空白和短行，按连续行窗口匹配。它会漏掉拆散、改名、翻译或结构变化的实现，也可能命中通用写法。结果应结合提交来源、代码审查和授权文件使用。

## 保留的服务边界

- 百度网盘和 115 的快捷授权继续使用 OpenList。入口为 [Apple 网页授权流程](../../apps/comicnotes/apple/OpenListWebFlow.swift)和 [Dart 回调处理](../../apps/comicnotes/lib/platform/openlist_web_authorization.dart)。[百度续期](../../packages/comicnotes_source_baidu/lib/src/baidu_openlist_auth.dart)使用 `api.oplist.org`，[115 续期](../../packages/comicnotes_source_115/lib/src/pan115_api.dart)直连 115。保留现有构建开关和能力检查。未发现随包集成 Venera-OpenList-Core 的证据。
- [OpenList 百度说明](https://doc.oplist.org/guide/drivers/baidu)与 [115 说明](https://doc.oplist.org/guide/drivers/115_open)描述驱动如何使用服务。公开客户端的授权范围、令牌中转告知和服务配额仍需确认。
- MangaDex 目录显示站点和返回的翻译组署名。上线前需要按[使用政策](https://gitlab.com/mangadex-pub/mangadex-api-docs/-/blob/main/index.md)核对广告、收费和翻译组下架请求处理，按[图片节点说明](https://api.mangadex.org/docs/04-chapter/retrieving-chapter/)确认报告要求及隐私告知。当前未新增包含临时页图地址的上报。其他站点的在线访问与离线保存也应逐站确认。

## 公开范围

历史参考基线的 LICENSE 为 GPL v3，参见[原仓库](https://github.com/CyrilPeng/Venera-Next/blob/087147a7810039398f4eed3bcc794b576f92c46b/LICENSE)及[条款](https://spdx.org/licenses/GPL-3.0-only.html)。本次没有改动 Git 历史或旧发行物。若公开现有仓库，历史提交中仍可取回旧实现。应核实该部分的权利和适用义务，分别确定源码、历史和安装包的发布范围。保留必要的署名及许可文本。

项目根目录仍未选择分发许可。素材、站点与网盘授权、实际发行包及升级验证的待办见[发行验收](../release/ACCEPTANCE.md)。本记录是技术核查，无法替代权属和授权审查。
