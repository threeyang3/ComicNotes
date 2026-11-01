# Books 风格书库验收

日期：2026-11-01。分支：`codex/manjian-brand`，仅本地，未推送。

本轮对照本机 Apple Books 的「全部」书库，调整内嵌圆角侧栏、分类标题、封面与文字比例、网格对齐和工具栏密度。右上角保留导入及书库选项，排序、视图、封面尺寸和手动添加统一放入菜单。封面下增加更多操作。

## 验证

- `flutter test apps/comicnotes/test packages/comicnotes_design/test --reporter expanded`：121 项通过，覆盖菜单、尺寸/排序、窄窗口、明暗和既有系列管理。
- `flutter analyze apps/comicnotes packages/comicnotes_design`：无问题。
- `flutter build macos --debug`：成功，正常入口构建已安装至 `~/Applications/Manjian-Test.app`，ad-hoc 签名完整性通过。
- 本机深色窗口实际启动并检查书库和原生选项菜单；封面、系列名及已读 6% 正常显示。浅色本轮仅组件测试，未声称实机截图验收。
- 安装前数据库快照保存在 `~/Documents/Manjian Backups/before-books-library-20261101-204229/comicnotes.sqlite`。启动后逐行核对 series、publications、documents、document_pages、reading_progress、annotations、document_replicas 七表全部不变，integrity_check 为 ok。

主体书库仍为 Flutter；macOS 26+ 顶部工具组沿用原生 Liquid Glass 和系统菜单。未扩展格式或改变数据身份，未触发远端 CI。

## 菜单回调修复（同日）

用户反馈菜单失灵后，实际复现「切换列表」弹出但不执行。补充原生 action 回传测试，捕获 `type '(String) => void' is not a subtype of type '((dynamic) => void)?'`：异构工具组读取 PopupMenuButton<dynamic> 的强类型 onSelected 时发生运行时转换错误。修复为保留原始函数，并以原始菜单值调用。

修复前回归测试失败、修复后通过；设计组件与书库视图共 10 项测试通过，分析无问题，Debug 构建及安装签名验证成功。安装后实际执行网格→列表→网格、封面中→大→中，连续打开菜单正常；导入按钮可打开系统文件选择器并取消。此前只验证菜单弹出的证据不足以证明菜单选项可执行，以本节结果为准。
