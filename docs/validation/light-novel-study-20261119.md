# 轻小说日语阅读辅助验证（2026-11-19）

本轮在 EPUB 重排与轻小说模块的已有分支上接入日语阅读辅助，继续提交到 PR #93。功能为新增源码能力，已有 Mac／iPad 测试包不会自动获得。以下结果来自 Linux 开发环境，不等同于 Apple 原生或付费在线服务的验收。

## 已实现的完整路径

1. 在 EPUB「文字与排版」底部按需开启日语阅读辅助；开关只属于当前书籍会话。
2. 选择真实正文，通过共用查询界面执行 Apple、DeepL、AI 翻译或 AI 词句讲解，直接读取正文而不经过 OCR。
3. 将词句及释义、读音、辞书形、词性、讲解、例句和个人笔记保存到既有生词本。
4. 词条关联原始文件指纹、章节路径、CFI、原始选文与前后文；编辑查询内容不改变来源。重复收藏保留已有人工修改。
5. 在轻小说工作区、EPUB 阅读器或笔记管理打开共用生词本，返回准确文件的正文位置；以独立查阅路由打开，返回后保留原阅读器、续读位置和最近阅读书籍。
6. 启用轻小说模块后，可将查询结果带入文字笔记编辑器，查看和编辑后保存。取消和失败保留查询内容／草稿，模块停用时基础翻译与词句本仍可使用。

### 与已有翻译模块协作

- 使用同一个 `TranslationSettingsStore`、`translation-settings.json`、服务地址对应的 Keychain 密钥及 SQLite `reading_vocabulary` 表。
- 沿用 Apple、DeepL 与 Chat Completions 提供方，增加共用的直接 AI 正文翻译操作，不创建另一套翻译 SDK 或账户模型。
- 已选默认服务优先显示；单次点击其他服务不修改默认设置。已有自定义提示词不被新默认内容覆盖。
- 在打开查询、打开设置、执行在线请求及异步密钥操作后的配置合并边界读取最新设置；从另一卷返回后不会继续使用缓存的旧模型或覆盖另一类服务的新配置。
- 设置文件损坏时保留上次有效快照并显示提示，在线请求在读取密钥前停止；读者可明确保存配置进行修复。
- 打开辅助、选择文字、打开查询、保存配置和收藏不发在线请求。提供方选择由读者明确点击；沿用既有 AI 有界重试策略，DeepL 不自动重试，也不在服务间回退。

### 日语 ruby 与选区

选择段落时，仅从提交学习的纯文本及上下文中排除 `rt`／`rp` 注音节点，保留正文汉字、假名、标点和注脚引用文字。原始 DOM、书内 ruby 排版、图片及原生选区均不被改写。

CFI 始终定位原始 DOM。已有文本节点端点保持不变；整段选择产生的元素端点在克隆 Range 上转换为等价首尾文本端点，修复 EPUB.js 在这类范围上漏掉末尾标点／注脚引用的情况。真实 EPUB.js CFI 往返验证覆盖两类端点。

所选基础正文限制 8,192 个 UTF-16 单元，超过限制拒绝整个范围，不静默截断；单次 DOM 遍历限制 65,536 个元素／文本节点。前后文各限 128 单元，外侧边界不留下半个代理对。AI 讲解仍限制 1,000 单元，词句收藏限制 2,000，文字笔记合并正文限制 16,000；界面保留原文及结果并解释操作上限。

### 持久化与备份

数据库由 schema 38 迁移到 39，为生词表增加可空的 `text_source_json`。漫画旧数据与查重键不变；EPUB 查重包含原始文档、版本、章节和 CFI，无 CFI 时使用原文与前后文。修改词条保留已保存的来源与创建时间；损坏来源仅禁用回跳，仍可读取词条文字。

完整资料库备份加入既有 `translation-settings.json`，与 SQLite 生词、轻小说笔记一起恢复；API 密钥继续留在 Keychain。缺少此设置文件的旧备份仍可恢复。旧应用不能直接打开已迁移到 schema 39 的资料库；如需退回旧构建，应使用升级前的备份。

## 最终验证结果

| 验证范围 | 结果 |
| --- | --- |
| 应用组合：EPUB／轻小说、翻译／查询、词句回跳、笔记、备份、设置、导入、漫画阅读及换卷 | **348 / 348 通过** |
| 数据库组合：词句、EPUB 来源、旧 schema 迁移、漫画翻译存储及在线目录 | **77 / 77 通过** |
| 完整翻译包：Apple 之外的提供方协议、DeepL、AI、提示词及输入输出界限 | **46 / 46 通过** |
| 原生包 Dart 测试 | **39 / 39 通过** |
| DOM／Selection／Range 与实际 EPUB.js CFI，含上传样本弹注 | **14 组通过** |
| 实际 Book／Spine／XML 资源桥 | 通过 |
| EPUB vendor 摘要、许可、宿主 JS 语法 | 通过 |
| 完整 App、数据库、翻译包与原生包静态分析 | 无问题 |
| 修改的 Dart 文件格式及 `git diff --check` | 通过 |

348 项为同一次最终应用组合结果，已包含共享辅助 75 项、既有漫画翻译 34 项、EPUB 阅读器 25 项、备份 24 项及新增来源导航／词句界面验证，不把这些子组合再次累计。Flutter 组件测试覆盖 360 像素窄窗口；原生 EPUB 视图使用替身。测试没有调用用户 Keychain 凭据或实时付费翻译接口。

上传的实际书籍仍用于原有弹注兼容回归，日语 ruby、语法、选区、翻译请求及持久化夹具均为合成文本。未提交用户 EPUB、正文、字体或图片；该样本本身为中文正文且不含 WebP，不能用它验证日语翻译质量或 WebP 的设备显示。

### 可复现命令

运行时为 Flutter 3.44.9／Dart 3.12.2，使用仓库锁定依赖。遵守 `AGENTS.md`：数据库使用内存或每次运行创建的临时目录，释放文档／数据库后清理，未使用日常资料库。Linux 测试需能加载系统 SQLite 动态库。

在 `apps/comicnotes` 中运行最终应用组合：

```sh
flutter test --no-pub --reporter expanded --concurrency=4 \
  test/light_novel_store_test.dart \
  test/light_novel_module_ui_test.dart \
  test/light_novel_volumes_test.dart \
  test/light_novel_workflow_regression_test.dart \
  test/epub_reader_screen_test.dart \
  test/reader_volume_sequence_test.dart \
  test/reader_volume_transition_test.dart \
  test/library_backup_test.dart \
  test/settings_page_test.dart \
  test/native_settings_test.dart \
  test/settings_search_navigation_test.dart \
  test/library_import_entrypoints_test.dart \
  test/epub_import_title_test.dart \
  test/local_comic_import_test.dart \
  test/import_title_test.dart \
  test/epub_reader_state_test.dart \
  test/reader_preferences_store_test.dart \
  test/text_epub_capabilities_test.dart \
  test/japanese_reading_service_test.dart \
  test/japanese_lookup_dialog_test.dart \
  test/reading_study_dialog_test.dart \
  test/translation_settings_test.dart \
  test/translation_settings_dialog_test.dart \
  test/translation_dialog_test.dart \
  test/translation_session_test.dart \
  test/vocabulary_dialog_test.dart \
  test/epub_reading_study_test.dart \
  test/epub_vocabulary_navigation_test.dart \
  test/epub_vocabulary_backup_test.dart
```

在 `packages/comicnotes_database` 中运行数据库组合：

```sh
dart test --reporter expanded \
  test/vocabulary_store_test.dart \
  test/vocabulary_text_source_test.dart \
  test/schema_migration_test.dart \
  test/translation_store_test.dart \
  test/sqlite_catalog_store_test.dart
```

在 `packages/comicnotes_translation` 运行 `dart test --reporter expanded`；在 `packages/comicnotes_editorial_native` 运行 `flutter test --no-pub --reporter expanded`。

在仓库根目录运行脚本与静态分析：

```sh
node packages/comicnotes_editorial_native/test/epub_browser_test.cjs --preflight
node packages/comicnotes_editorial_native/test/epub_bridge_test.cjs
bash packages/comicnotes_editorial_native/test/run_epub_dom_tests.sh
flutter analyze --no-pub apps/comicnotes packages/comicnotes_database \
  packages/comicnotes_translation packages/comicnotes_editorial_native
git diff --check
```

给 DOM 脚本设置 `EPUB_SAMPLE` 为测试者持有的样本路径即可额外执行实际样本弹注检查；不设置时不会读取用户书籍，合成验证仍可运行。

## 体积

未增加运行时依赖、模型、字体、浏览器内核或厂商 SDK。本轮 EPUB 宿主 JS 为 ruby 与选区增加 **3,076 字节**，打包静态资产合计 **296,222 字节**（约 289 KiB）：

| 资源 | 字节 |
| --- | ---: |
| 固定 EPUB.js vendor | 223,875 |
| HTML／宿主 JS | 45,187 |
| 许可与第三方声明 | 27,160 |

`reader_interactions.js` 为 28,146 字节，SHA-256 为 `2353146a5993ad5408fd8375993db3a702beafd2708edaf2324031d98cb45b15`。vendor 摘要仍为 `06eae15745107b4aa508c95538275251f69bfb9f1175621fc458d9f42ed082d4`。

另有本轮 Dart 代码及 SQLite 字段。上述数字不是同架构 Apple Release 安装包增量，最终安装体积仍须在本机构建中比较。

## 合并前 Mac／iPad 验收

当前环境没有 Apple SDK／Swift 编译器。jsdom 不执行真实分页、字体排版、图片解码或触控；翻译提供方测试使用受控传输与假凭据，未测实际账号、网络和模型质量。PR 保持 Draft，提交带 `[skip ci]`，不主动启动 GitHub Actions。

1. 使用隔离验收资料库构建并启动应用，确认原有漫画和文字 EPUB 都能打开；在 iPad 分屏与 Mac 窄窗检查新增操作不溢出。
2. 保持轻小说模块关闭，开启 EPUB 日语阅读辅助；确认打开和选字不发请求，正文可翻译与收藏。开启模块后确认「存为文字笔记」先显示可编辑草稿。
3. 使用带 ruby、竖排、标点及注脚引用的日文 EPUB，检查正文和注音显示、部分词句／整段选取、复制、翻译文本及收藏回跳。改变字号后确认返回同一段。
4. 用现有配置分别明确调用系统翻译、DeepL 和 AI；确认已安装系统语言资源、对应密钥及服务可用。只执行所选服务，失败不自动回退。取消或退出后旧回复不写回。
5. 从词句本打开另一卷，修改模型或提示词，返回原卷后再次查询；确认使用最新设置，DeepL 与 AI 的独立配置不互相覆盖。
6. 编辑收藏释义后重复收藏同一词句；确认保留手工内容。回到原文再关闭查阅，确认原阅读器、续读位置和最近阅读书籍未改变。另测原书移除或版本变化。
7. 在临时资料库执行完整备份／恢复，确认词句、CFI、指纹、文字笔记和共用翻译设置恢复，Keychain 密钥仍需由原设备管理。停用模块不删除已保存资料。

本轮不包含整章／整书自动翻译、双语排版、朗读、离线词典、间隔复习或跨设备词句合并。
