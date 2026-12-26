# 漫笺在线书源

[内置目录](../../apps/comicnotes/lib/features/web_comics/web_source_catalog.dart)为每个站点选择一个原生会话。MangaDex 使用 JSON API，星海社和 KADOKAWA 使用公开网页。用户另行导入的脚本通过 QuickJS 执行。拷贝漫画、包子漫画的网页阅读走单独的站点流程。

官网图片客户端由同站最外层阅读入口持有，初次读图时创建。连续翻章、退回目录再选章都能使用已有连接，离开网站即关闭。每个来源最多传输两张图，整个客户端最多同时传输六张、排队六张。队列遇到满载的来源会先处理还有空位的来源，取消排队无需等待底层套接字。图片连接空闲上限为 45 秒，不发送额外保活请求。原生书源仍按书源会话复用连接，导入脚本仍按文档隔离。各站样本、计时范围和复测命令见[在线漫画实站验收](../validation/web-comics-20261226.md)。

## 首次打开与换章

- 官网加载时可以搜索、看历史或续读。旧搜索、旧网页实例的回调不能改写后来打开的页面。原生书源保留最近一分钟内的首页及分页位置，显式刷新和重试会重新请求。三家原生书源从历史续读时，先请求目录，再尽量复用连接获取指定章节清单。只有在目录返回后才确定译本、阅读方向和前后章。导入脚本继续按顺序调用。
- 选章时，官网阅读器与 WebView 导航并行准备磁盘缓存索引。页图请求等候 48 毫秒后仍未取得缓存会话时，允许网络和磁盘并行。已经开始读盘的缓存仍有 180 毫秒的优先时间。慢命中会取消未完成的网络请求。
- 拷贝漫画公布总页数后即可读取首段连续的有效地址。后续占位图仍按网站正常滚动补齐。包子漫画等当前 HTML 分段全部发布后才交给阅读器。完整且无需分页的包子章节可短时保留后台 WebView，在同一作品切换相邻章节。旧网页回调必须与当前请求的章节和分段一致。需要继续滚动、拼接分页或下载的网页保持独立。退后台、内存压力、超时、取消或闲置 45 秒都会释放可复用的网页。
- 后台双页预读先取一页，给正在看的章节保留连接。读者提前切章时，另一页可以立即启动，第一张图继续原请求。等待章节内容时由网页观察 DOM 变化最多 12 秒，Dart 侧另设 15 秒提取上限。首页和目录仍使用 1.5 秒的观察期。
- 同一页的等待者共享一次读取和一次补试机会。首次原图 GET 收到成功响应头后传输停滞达 7 秒、连接中断、请求超时或收到 HTTP 408、500、502、503、504 时，如果预算允许，等 220 毫秒再试一次。两次共用 22 秒的网络预算。第二次不套用短超时。有 Retry-After、权限限制、限流或无效图片时不自动补试。若磁盘查询先前已超出优先时间且网络也失败，最多再等 2 秒接收本地副本。
- 换章期间保留当前正文。等下一章首屏完成读取和解码，按页面将已准备的字节交给阅读器。仅在整组页面都可用时同步显示，保留读者收起的工具栏。切章立即阻止重复操作，超过 150 毫秒才显示可取消的提示。目标页真正显示后再保存进度。

六个入口的对照数据与边界见[首屏、弱网与连续换章验收](../validation/web-comics-transitions-20261226.md)。实体 Mac 测量和复测方法见[官网图片连接与 WebView 换章验收](../validation/web-comics-connections-20261226.md)。

## 编写一个书源

每个 UTF-8 的 `.js` 文件注册一个对象。下面的示例使用占位网址，可检验搜索和目录。将图片网址替换为自己有权提供的 HTTPS 资源后即可试读。

```js
Manjian.register({
  key: 'example_shelf',
  name: '示例书架',
  version: '1',
  search({query, page, cursor}) {
    const book = {id: 'r', title: '河边散步', subtitle: '示例作品'};
    return {comics: book.title.includes(query) ? [book] : [], more: false};
  },
  details(book) {
    return {
      title: '河边散步', description: '短篇',
      chapters: [{id: 'spring', title: '春', group: '上卷', credit: '示例作者'}]
    };
  },
  chapter(book, episode) {
    return ['https://example.org/river/1.png'];
  }
});
```

在「在线漫画 → 导入书源」选择本地文件或输入 HTTPS 脚本地址。导入会在校验书源时运行脚本，仅导入可信内容。文件上限为 1 MiB。阅读记录与收藏按书源、作品和章节标识关联。更新脚本时保持这些标识稳定。`website:` 前缀留给网页阅读功能。若脚本与内置书源标识相同，应用会在保存前提示确认，并在列表中标出已保存的脚本。

- 三个查询方法可同步返回，也可返回 Promise。页码从 1 开始。按页请求返回 `more`，按游标请求返回 `next`，没有下一页时返回 `null`。列表按作品标识去重。按页请求未带来新作品或游标重复时停止翻页。请求失败后可用原页码和游标重试。
- 作品可提供 HTTPS `cover` 和 `catalogNote`。目录可提供 `originalLanguage`，例如 `ja`。把同一译本的章节按阅读顺序放入同一 `group`，并用 `credit` 标注翻译组。
- `chapter` 返回 1 至 20000 项的字符串数组。可以增加 `image(page, book, episode)`，为页面返回 `{url, headers}`。读取使用 HTTPS GET。
- 可选的 `settings` 对象以设置名为键，值形如 `{title: '语言', default: 'ja', options: [{value: 'ja', label: '日本語'}]}`。最多提供 64 个设置项，选项总数不超过 2048。应用在调用可选的 `init()` 前载入偏好，通过 `Manjian.setting('language')` 读取。旧偏好不再适用时使用默认值。
- `await Manjian.request(url, {method, headers, body})` 支持 HTTPS GET 和 POST，返回 `{status, headers, body}`。请求使用独立客户端，不提供应用凭据或浏览器 Cookie。响应上限为 4 MiB。用 `new Manjian.Page(body)` 解析 HTML，支持 `querySelector`、`querySelectorAll`、`text`、`attributes`、`innerHtml` 和 `children`。文档节点只在当前调用期间有效，解析完成后可调用 `dispose()`。

单次调用返回的 JSON 和同时保留的 HTML 原文各有 4 MiB 上限，按 UTF-8 计。处理多份网页时及时调用 `dispose()`，可释放当前文档占用的额度。若脚本执行超时，当前会话和排队中的请求会一起结束，请返回列表重新打开书源。

## 升级和测试

旧的 `class … extends ComicSource` 用户脚本由[兼容适配器](../../apps/comicnotes/assets/web_comics/legacy_source.js)映射到上述接口。覆盖基础搜索、目录、章节、选择设置、临时状态和页图请求。没有通用网站登录、图片变换或专用解密能力。

自动缓存过的旧版 MangaDex 脚本以已知 SHA-256 识别并跳过，应用保留本地记录。可用「移除本地脚本」删除旧文件。用户另行安装的同名脚本仍优先，移除后恢复内置实现。升级无需改写资料库。

在 `apps/comicnotes` 中运行 `flutter test --no-pub test/publisher_source_test.dart test/mangadex_source_test.dart test/imported_web_source_test.dart`。QuickJS 执行测试还需要将 `FLUTTER_QJS_NEXT_LIBRARY` 指向与锁定插件匹配的本机动态库。没有该库时脚本执行组跳过，其余测试仍可运行。更多站点验收见[在线阅读集成测试](../../apps/comicnotes/integration_test/web_comic_source_test.dart)。
