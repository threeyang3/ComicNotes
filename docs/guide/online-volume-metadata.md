# 漫笺：在线匹配单行本资料

本功能是 [PR #52](https://github.com/threeyang3/ComicNotes/pull/52)「整理章节与资料」的增量能力，**不是独立刮削器，也不需要安装 MangaTag / Python / Qt / Agent**。

## 入口与使用

1. 在系列详情打开 **卷册管理 → 卷册资料…**，选中一卷并点击「在线匹配本卷」。也可以从整理编辑器的「资料」页进入。
2. 选择信息源和采用目标。查台版时选 **台湾 ISBN 站**，采用目标会切到「当前文件版本」。优先输入版权页或封底的 ISBN；也可用繁体书名检索。
3. 左侧是候选及匹配参考，右侧显示来源、卷号、ISBN、出版社、日期精度、书目版次和明确的冲突提示。窄窗下改为上下布局。
4. 点击候选逐字段勾选。「人工修改」「明确清空」均不会默认勾选；ISBN、卷号、语言或已知台版/日版身份明显冲突时，禁止采纳。
5. **采用到草稿**只产生一条可撤销的整理记录。回到主编辑器确认后，才可以执行 **保存到书库**。原漫画文件不会在本步骤改写。

## 来源边界与数据模型

- **NDL Search / 日本国立国会图书馆**：OpenSearch 按标题或 ISBN 获取**具体单行本书目**，提取卷号、ISBN、出版语言、出版社、日期及书目版本。仅完整 `YYYY-MM-DD` 可以写入日期字段；`YYYY-MM` 原样展示但不补造「1 日」。
- **台湾 ISBN 站／全國新書資訊網**：查询公开书目，按卷册 ISBN 提取出版社、册次及出版日期。只写当前版本的出版社、ISBN 和来源提供的精确日期。民国年月会转成公元年月；只有年月或与手头版次不符时，请在「继续编辑」中按版权页核对，漫笺不会自行补日。
- **MangaBaka、AniList、MangaDex**：仅提供**系列级**标题、原名、作者、绘者、别名及简介等，不能为具体一卷提供 ISBN、发行日期和出版社。
- **Bangumi、维基百科与萌娘百科**：沿用漫笺原有来源关联及出版参考功能，不复制一套独立的系列数据库或刷新机制。本轮不将它们的系列信息当作卷册记录。
- **版本隔离**：台版文件的日版参考保存到独立的日版出版社、ISBN、纸书发行日和电子版上线日字段，不覆盖当前版本资料或共享卷名。书目版次只用来核对，不会自动改变文件的「日版／台版」分组。
- **用户数据**：继续复用 PR #52 的书目、文档指纹、字段覆盖、草稿／撤销、修订冲突及同步机制。个人笔记、阅读进度、评分、系列归属、封面选择不参与此次候选写入。
- **来源标记**：采用字段记录 `online:<source> · <url> · 人工逐字段确认`；不保存账号令牌或本地路径。

## 网络与性能

- 只有点击「检索」时才向选定的书目来源发请求；台湾 ISBN 站只查询首页、结果页和至多五条书目详情。
- 每次请求最多接受 2 MiB 响应，单次连接和响应阶段均有超时；搜索串行，间隔至少约 1.25 秒。存在最多 32 条、有效期 15 分钟的会话内缓存；收到 HTTP 429 后退避。
- 面板关闭时关闭自身网络客户端；迟到的网络响应通过 UI 请求序号丢弃。
- 查询使用应用内的网络客户端。台湾 ISBN 站的查询会话仅用于本次检索，不写入书库。
- 第三方书目服务的可用性、限速、条款及内容覆盖取决于提供方；NDL / 漫画站的候选不构成出版真实性保证。

## 本地验证入口

在已有 PR #52 的开发工作树中：

```sh
flutter pub get
dart format apps/comicnotes/lib/features/editorial/online_metadata_*.dart \
  apps/comicnotes/test/online_metadata_*.dart
dart analyze apps/comicnotes/lib/features/editorial \
  apps/comicnotes/test/online_metadata_match_test.dart \
  apps/comicnotes/test/online_metadata_dialog_test.dart
cd apps/comicnotes
flutter test test/online_metadata_match_test.dart
flutter test test/online_metadata_dialog_test.dart
flutter test test/editorial_dialog_test.dart test/editorial_session_test.dart
```

还需在 macOS / iPad 复核真实 NDL 返回格式、不同地区和日文/中文标题、多版次同名 ISBN、API 限流、窄窗键盘焦点、沙箱联网权限，以及和其他整理操作并发时的撤销与保存。

本流程不会扫描整库、下载封面或批量写入未经确认的资料。
