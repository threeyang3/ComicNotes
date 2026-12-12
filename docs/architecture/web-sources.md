# 漫笺在线书源

[内置目录](../../apps/comicnotes/lib/features/web_comics/web_source_catalog.dart)为每个站点选择一个原生会话。MangaDex 使用 JSON API，星海社和 KADOKAWA 使用公开网页。用户另行导入的脚本通过 QuickJS 执行。拷贝漫画、包子漫画的网页阅读走单独的站点流程。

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
