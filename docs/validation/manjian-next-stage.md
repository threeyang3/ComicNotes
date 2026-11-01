# 漫笺：封面、现代书库与漫画格式验收

日期：2026-11-01。对应 [已确认规格](../manjian-next-stage.md)，本轮为本机内部测试版交付；未提交、推送或创建新 PR，未运行新 CI。安装指南及格式边界以 [测试版指南](../manjian-internal-test.md) 为准。

## 交付状态

- `codex/manjian-brand` 基于 F4A 已合并 main `267ffa7`；0.1.0+1，macOS arm64 Debug，最低系统声明 12.0。
- `~/Applications/Manjian-Test.app` 已从正常 `lib/main.dart` 构建更新，ad-hoc 签名及 `codesign --verify --deep --strict` 通过。Finder 启动成功；最终窗口停在日常漫画第 6 / 160 页。
- 保留 `com.example.comicnotes`、`com.example.comicnotes.credentials.v1`、数据库和 Dart package 身份，不迁移或重置资料库。
- 最新备份：`~/Documents/Manjian Backups/before-final-ui-20261101-200306`。SQLite integrity_check 为 ok；安装前后六张关键表逐行核对（series、publications、documents、document_pages、reading_progress、annotations）。原库仍为一册 CBZ，160 页、pageIndex 5、0 条笔记。

## 验收映射

| 条目 | 实现与证据 | 结论/边界 |
| --- | --- | --- |
| AC-01 既有书封面/身份 | CoverCache + ComicCover；安装版直接展示《我内心的糟糕念头（台版）第01卷》完整彩色封面；六表快照一致 | 通过，无需重新导入 |
| AC-02 缓存重用 | cover_cache_test：并发合并、跨实例命中、源不可用、损坏缓存修复、版本隔离；remote fixture 验证小于半册传输并关闭源，重开零读取 | 通过；不启动下载协调器 |
| AC-03 明暗主题 | ComicNotesApp ThemeMode.system；组件测试覆盖系统亮度变化；原生运行中核验深色安装版和浅色预览的书库、详情、阅读控制 | 通过；浅色用 tool/light_preview.dart 注入亮度，仅用于视觉 QA，未修改系统设置，未作为日常安装入口 |
| AC-04 实际 UI | CUA 原生截图核对网格、列表、详情、阅读器；中文工具栏/主菜单；完整封面；简化「继续阅读」按钮；800px 窗口组件回归 | 通过；非 Apple 原生重写，保留 Flutter |
| AC-05 本地离线状态 | OfflineActions 明确「已在此设备 · 离线可读」，本地导入无下载按钮；实际详情核验 | 通过 |
| AC-06 PDF/EPUB 完整流程 | PDFKit、EpubDocument、LocalDocumentFactory；真实样本全页解码与界面导入→翻页→区域笔记→独立进程恢复 | 通过，限下述样本类型 |
| AC-07 错误和原文件 | PDF/EPUB/MOBI 单元测试覆盖损坏、未支持格式、内容/页映射变化；导入先验证再登记，失败清理自建副本；真实样本原始字节核对 | 通过；不支持文字重排/DRM |
| AC-08 远程边界 | 新格式仅 LocalDocumentFactory；来源与离线协调器仍为 CBZ，用户指南列出本地/远程支持矩阵 | 通过，不声称新格式远程支持 |
| AC-09 MOBI | MobiDocument 直接解析经典 MOBI6；真实双格式文件经典部分187页解码、顺序、封面、区域笔记和跨进程恢复 | 通过；无额外转换程序 |

封面规则：CBZ 优先根目录 ComicInfo.xml 的 FrontCover，EPUB/MOBI 优先明确封面资源；无明确封面时采用首个阅读图片。坏图/不可用源显示占位并允许重试，不为了寻找封面遍历远程整册。系列封面按卷序及稳定入库顺序选择。该损坏处理是规格中「失败不阻止阅读」的具体实现。

## 自动与真实样本验证

- 本地格式检查与静态分析通过；共 **310 项**单元/组件测试通过（各组4、11、8、3、4、17、12、126、10、7、108）。最终全流程检查发现一条旧按钮文字断言；更新断言后应用完整108项重跑通过，其余组未变。
- `integration_test/pdf_smoke_test.dart`：实际 PDFKit 合成旋转页渲染通过。
- `integration_test/format_samples_smoke_test.dart`：真实 PDF 22页（薰香花朵第141话）、EPUB 66页（150–152话图片漫画，Calibre EPUB2）、MOBI 187页（第1卷，MOBI6+KF8双格式的经典部分）。每页及封面在 Flutter engine 中解码，关闭重开页身份保持一致，原文件字节保持一致。
- `integration_test/format_library_smoke_test.dart`：create/restart 两个独立 macOS 进程，三个格式都经实际 UI 导入、打开、翻页、框选、保存中文区域笔记。重启核对 PID 不同、六表相同、pageIndex 1、PageId/笔记正文/归一化区域恢复一致。测试专用数据库，与日常库隔离。
- `integration_test/baidu_offline_smoke_test.dart` 既有真实 CBZ 整册下载及离线重启证据见 [0.1.0 验证](manjian-0.1.0.md)。本轮未重复下载。

可复现：

```sh
bash tools/check_comicnotes.sh
cd apps/comicnotes
flutter test integration_test/pdf_smoke_test.dart -d macos
flutter test integration_test/format_samples_smoke_test.dart -d macos "--dart-define=MANJIAN_FORMAT_SAMPLES=$HOME/Library/Containers/com.example.comicnotes/Data/Library/Application Support/com.example.comicnotes/format-samples"
flutter test integration_test/format_library_smoke_test.dart -d macos --dart-define=MANJIAN_LIBRARY_PHASE=create
flutter test integration_test/format_library_smoke_test.dart -d macos --dart-define=MANJIAN_LIBRARY_PHASE=restart
flutter build macos --debug
```

真实样本测试需本机已准备的沙盒 format-samples；create 阶段要求独立 format-library-smoke 库为空，重复执行前应先另存已有测试库（不得指向日常库）；不将漫画、token、个人数据库提交到仓库。运行集成测试后须重新正常构建，不能把测试入口的产物安装给用户。

本机临时日志：`/tmp/manjian-final-check.log`、`/tmp/manjian-final-app-tests.log`、`/tmp/manjian-final-build.log`、`/tmp/manjian-formats-native.log`、`/tmp/manjian-library-create.log`、`/tmp/manjian-library-restart.log`。过程调查见 [阶段实现记录](manjian-next-stage-progress.md)，其中「待验证」指相应历史时点，当前结论以本文为准。

## 依赖、后续与收尾

- PDF 使用系统 PDFKit；EPUB 的 xml 6.6.1 和 MOBI HTML 解析的 html 0.15.6 均为 MIT，保留 pub 锁定及依赖许可。MOBI 解析为本项目实现，不打包 libmobi 或外部转换工具。公开发行前仍需做整个应用的完整许可与签名审查。
- 未完成且不属于本轮承诺：文字书重排、任意 CSS 复合 EPUB、KF8-only/AZW3、HUFF/CDIC、DRM、新格式远程链路、视图偏好持久化、Notes Workspace/导出、后台下载队列、iPad、Intel/Release/公证、一键备份恢复与完整人工恢复演练。
- 事实面：产品/代码/本机运行/用户文档 changed-and-verified；用户提供的浏览器和 CI 规则 verified-current；远端发布 out-of-scope。未新建治理规则文件。
- 保留规范、验收测试、真实样本检查工具与浅色 QA 入口。`/tmp/Manjian-Light-Preview.app` 仅为已退出的临时核验副本；独立格式测试资料库和样本为验收材料，未自动清理。工作区原有 android/apple/ios/linux/macos/packages/rhttp/windows 未纳入本次改动，不删除、不提交。
