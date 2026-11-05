# 日版普通单行本出版参考

本轮在 W1 提交 `8777c47` 的基础上收紧口径。W1 的解析器、快照和初次窗口验收有独立记录。 [W1 验证](wikipedia-publication-w1.md) · [W1 PR #34](https://github.com/threeyang3/ComicNotes/pull/34)

## Bangumi 真实 API

2026-11-04 本机用项目 User-Agent 串行访问 Bangumi 官方 `GET /v0/subjects/{subject_id}`，无需登录。四个漫画系列和动画负例均返回 HTTP 200。四个漫画系列均为 `type=1`、`series=true`、`platform=漫画`。 [Bangumi API](https://bangumi.github.io/api/) · [官方 OpenAPI 定义](https://raw.githubusercontent.com/bangumi/api/master/open-api/v0.yaml)

| API 条目 | `volumes` / `eps` / `total_episodes` | 系列日期 | 最高同名单行本关系及其详情日期 |
| --- | --- | --- | --- |
| [薫る花は凛と咲く](https://api.bgm.tv/v0/subjects/355555) | 0 / 0 / 0 | 2022-03-09 | [第 25 卷](https://api.bgm.tv/v0/subjects/712302)，2026-12-09 |
| [SPY×FAMILY](https://api.bgm.tv/v0/subjects/279379) | 0 / 0 / 0 | 2019-07-04 | [第 18 卷](https://api.bgm.tv/v0/subjects/706689)，2026-11-04，日本日历当天 |
| [スキップとローファー](https://api.bgm.tv/v0/subjects/272611) | 0 / 0 / 0 | 2019-01-23 | [第 14 卷](https://api.bgm.tv/v0/subjects/715629)，2026-11-20 |
| [葬送のフリーレン](https://api.bgm.tv/v0/subjects/305429) | 0 / 0 / 0 | 2020-08-18 | [第 15 卷](https://api.bgm.tv/v0/subjects/595167)，2025-12-18 |
| [葬送のフリーレン TV](https://api.bgm.tv/v0/subjects/400602) | 0 / 28 / 36 | 2023-09-29 | `type=2`、`platform=TV`，排除 |

官方定义把 `volumes` 描述为旧服务端从书籍 wiki 提取的册数，`eps` 对书籍表示话数，`total_episodes` 表示数据库章节数。四部系列的 `date` 对应首卷发售日。版本分组仍可包含其他地区数据，例如薰香东立版和跃动的博集版、尖端版册数。单行本关系含未来发行的条目，详情中的出版社、ISBN 和日期也缺少明确的纸质普通版字段。

本轮保留 Bangumi 的已有匹配和可核对的资料。普通字段及历史推算保留为未确认口径的资料，统一卷数不从这些字段或关联数量推断。连载状态单独判断。

## 萌娘百科真实 API

2026-11-04 用本机直接请求官方端点，参数为 `action=parse`、条目名 `page`、`redirects=1`、`prop=text|sections|revid`、`format=json`、`formatversion=2`。尝试薰香花朵凛然绽放、SPY×FAMILY 间谍家家酒的标题形式，并用已确认的正式条目名「间谍过家家」再核对。三次请求均返回 HTTP 200，JSON 都带有 `error.code=action-notallowed` 和 `error.info=Unauthorized API call`，没有 `parse.text`。

当时的无登录 `action=parse` 测试未取得正文，因此该阶段仅保留官方原文链接。W2 另行验证了普通 HTML 与 `query + info`。 [W2 验证](moegirl-publication-w2.md) · [萌娘百科 API 帮助](https://zh.moegirl.org.cn/api.php) · [官方条目](https://zh.moegirl.org.cn/间谍过家家)

## 中文维基百科真实 API

2026-11-04 在本机使用原有中文维基 Action API，按页面 ID 串行请求五个固定样本。均返回 HTTP 200 和 `parse.text`、规范标题、页面 ID 及修订号。将实际响应交给本轮 Dart 解析器，与表格的日本出版社列对照。卷数仅描述这些页面修订里的普通单行本发行记录。 [MediaWiki Action API](https://www.mediawiki.org/wiki/API:Parsing_wikitext)

| 条目 | 页面 ID / 修订 | 出版范围 | 结果 |
| --- | --- | --- | --- |
| [薰香花朵凛然綻放](https://zh.wikipedia.org/wiki/薰香花朵凛然綻放#出版書籍) | 8327158 / [94531667](https://zh.wikipedia.org/w/index.php?oldid=94531667) | 出版書籍 → 日本 講談社 → 發售日期 | 第 1–24 卷，末卷日期 2026-09-09 |
| [SPY×FAMILY 間諜家家酒](https://zh.wikipedia.org/wiki/SPY×FAMILY間諜家家酒#漫畫) | 6776851 / [95275116](https://zh.wikipedia.org/w/index.php?oldid=95275116) | 出版書籍 → 漫畫 → 日本 集英社 → 發售日期 | 第 1–17 卷，末卷日期 2026-04-03 |
| [躍動青春](https://zh.wikipedia.org/wiki/躍動青春#出版書籍) | 7739196 / [94728529](https://zh.wikipedia.org/w/index.php?oldid=94728529) | 出版書籍 → 日本 講談社 → 發售日期 | 第 1–13 卷，末卷日期 2026-04-23 |
| [葬送的芙莉蓮](https://zh.wikipedia.org/wiki/葬送的芙莉蓮#單行本) | 7300372 / [95136530](https://zh.wikipedia.org/w/index.php?oldid=95136530) | 出版書籍 → 單行本 → 日本 小學館 → 發售日期 | 第 1–15 卷，末卷日期 2025-12-18 |
| [SPY×FAMILY 动画](https://zh.wikipedia.org/wiki/SPY×FAMILY間諜家家酒_(動畫)) | 8587617 / [95197765](https://zh.wikipedia.org/w/index.php?oldid=95197765) | 剧集及影碟范围 | 无漫画单行本出版列，可仅关联原文 |

## 口径与保存

- 在漫画出版章节中沿用 W1 的 DOM 和跨行跨列规则，以表头中的日本发行标记为证据。普通单行本使用同一出版列的日期。已发行卷号须从第 1 卷连续。首次遇到记录缺口、卷号歧义或混合日期时不产生主数字。已确认的范围刷新失败时保留上次有效数字。
- 日历按日本时间判定。未来发行日及明确预定留在详情。相同预定日期即使已经经过，也不会仅凭刷新时间自动升级。
- 一部作品只有一个经确认的有效主范围。沿用 W1 SQLite 快照，保留一份原先选中的非日版历史快照及可选萌娘百科原文链接。无新增数据库表或依赖。常态页面只显示可靠卷数，支持键盘聚焦和辅助技术，点击或从更多菜单打开详情。获取请求来自明确的关联或刷新操作。

## 本机验证

- 专项通过，覆盖日版普通列筛选、日本日期边界、预定、编号缺口、非日版历史、刷新失败保留、HTTP 200 API 错误及迟到结果隔离。组件测试验证默认卷数、两个详情入口、版别筛选期间零请求、解绑和萌娘原文。
- `bash tools/check_comicnotes.sh` 共 962 项测试通过，其中应用测试 622 项。macOS Debug 构建与 `git diff --check` 通过。
- Mac 锁定且原生会话无法接入。本轮的宽窄窗口、真实关联和重开流程未做实机窗口验收。上面的真实 API 请求与组件测试分别执行。
