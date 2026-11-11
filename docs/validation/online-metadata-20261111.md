# 在线单行本资料匹配：远程代码审阅记录（2026-11-11）

## 基线

- 仓库：`threeyang3/ComicNotes`
- 基线：PR #52，`codex/native-metadata-chapters-20261110`，提交 `9f90471a02e0e13d88307a470d865cd5a198aa64`。
- 新分支：`codex/online-volume-metadata-20261111`。
- 为避免在尚未合并的编辑器基础上生成 50 多个无关文件差异，本 PR 指向 **PR #52 的分支**，即堆叠 PR。PR #52 合并后应重新定基线至 main 再合并本 PR。

## 代码审阅范围

- 固定的 NDL / MangaBaka / AniList / MangaDex API 客户端，不创建通用网页爬虫。
- 单行本与系列资料的独立候选粒度；ISBN 校验与 ISBN-10→13；卷号与语言冲突禁止采用。
- NDL XML 书目字段、出版日期精度、ISBN 类型标签；无完整日期不写入精确日期。
- 日版参考与当前版的 ISBN、出版社、日期分别映射；书目版次不映射到资源分组。
- 用户手动编辑、明确清空、现有修订和内容身份保护；采用仅推入编辑器撤销历史，保存仍由既有库内事务完成。
- 控制数据源、请求大小、节流、关闭网络任务及重复结果；搜索只在用户主动点击时执行。
- 与 PR #52 的整理器集成而不复制文件写回、草稿／备份／同步模块。

## 当前未声称通过的验证

- **本执行环境无 Dart / Flutter SDK**。本轮未执行 `dart format`、`dart analyze`、`flutter test` 或 Mac / iPad 编译，新增测试为已提交的待运行测试。
- **未向真实第三方 API 发起验收请求**。固定的服务端响应解析仍需现场核对 API 格式和权限；尤其 NDL 书目差异及请求失败需要真实场景测试。
- **未启动 GitHub Actions**。Draft 保持省 CI 配额，不能用上一轮 276 项测试当作此次提交的结果。
- **尚未在 macOS/iPad 做实际 UI 验收**。请复核宽/窄窗、键盘滚动、长标题、单本不同版本及代理/离线异常。
- **用户数据未经触碰**。测试用例只创建内存或夹具对象；代码不执行自动迁移、下载原件或书库批量更新。

## 本地最小回归

参见 [在线匹配指南](../guide/online-volume-metadata.md) 中定向命令。优先跑解析/匹配和 Widget，再跑已有 `editorial_dialog_test.dart`、`editorial_session_test.dart`、`editorial_offline_session_test.dart`，最后用真实 macOS/iPad 软件验收。
