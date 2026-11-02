# 笔记工作区原生风格、复制与多格式导出

2026-11-02，Flutter 3.44.9 / Dart 3.12.2。

- 工作区保留查询、分页、批量与草稿逻辑，改为紧凑的系统字体、侧栏、SF Symbols 和工具栏；macOS 26+ 复用 AppKit 平台视图，筛选与导出使用真正的 `NSMenu`。内容与文本编辑区仍由 Flutter 渲染。
- 图片卡片、详情、右键菜单和非文本焦点的 ⌘C 接通同一全尺寸图片读取与原生剪贴板。先验证 PNG 并生成 TIFF，再写 `NSPasteboard`；不把图片路径冒充图片。文本框内的复制保持文本语义。
- 原有 Markdown 快照保留；增加单文件 HTML（内嵌完整裁图，正文、标签、出处转义，离线阅读与打印），以及主动导入 Eagle。勾选时导出所选，否则导出全部筛选结果。
- Eagle 方案、官方依据、去重与当前实机限制见 [Eagle 调查](notes-eagle.md)。不实现私有 Eaglepack、直接修改素材库、双向同步或自动覆盖人工内容。

验证对应：`notes_native_controls_test.dart` 检查 AppKit 控件和菜单；`notes_workspace_test.dart` 检查草稿/响应式/返回状态并渲染明暗和窄窗口；`note_image_clipboard_test.dart` 检查通道，`note_image_copy_flow_test.dart` 用持久大图验证实际卡片/详情/右键/快捷键复制；`note_html_export_test.dart` 验证真实内嵌 PNG、转义、取消与快照不覆盖；`eagle_export_test.dart` 使用临时本地 HTTP 服务验证官方接口调用、元数据、去重与部分失败。

原生隔离剪贴板 smoke 已验证 PNG/TIFF 都保留 800×450 像素，成功复制不是文本路径，无效图片拒绝写入；使用独立命名剪贴板，未读取或修改用户的系统剪贴板。macOS Debug 构建已通过，未安装覆盖日常应用或操作日常资料库。未启动 Chrome，未推送或触发托管 CI。

最终 `bash tools/check_comicnotes.sh` 的格式、静态分析、11 组测试共 **547 项全部通过**。复制端到端测试在实际缩略图小于等于 400×800 的情况下，验证传给原生端的持久图仍为 900×1200，且不读取失联的原作；选中文字时实际发送 `Clipboard.setData` 而非图片复制。明色、暗色、窄窗口渲染的 7 项工作区检查通过，保存与关闭动作可达。最终 macOS Debug 构建命令为 `cd apps/comicnotes && flutter build macos --debug`。
