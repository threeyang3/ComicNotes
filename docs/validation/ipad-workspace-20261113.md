# iPad 工作区对齐：实际验证与边界（2026-11-13）

## 基线与提交范围

main 基线：`73dea039f1ea95a8171729a422fdb6cb0f70454b`（#58、#59 已合并）。PR #61 独立开发，未合并 main。恢复并保存前几轮已创建但未完整纳入分支的接线，再补齐测试、Files 传输保护和个人设备运行脚本。

共用完整工作区、导航适配、原生分享/剪贴板/来源链接、外观、完整备份的 Files 入口、私有网盘授权开关。保持既有 Bundle ID、书库身份、原件与凭据边界；不增加整本远端漫画身份校验、不改抽样读取预算、不准备正式发行。

## 本环境实际执行

- Swift 6.2.1 / Linux 编译并执行 `IPadTransferPolicy.swift` 与 `transfer_policy_tests.swift`：**20 条断言通过**。覆盖允许的来源链接、拒绝外部/凭据/端口/路径/片段/超长链接、目录祖先关系、前缀伪装、路径穿越、符号链接逃逸、容器路径别名和缺失暂存内容。
- 初次运行发现 `URL.resolvingSymlinksInPath` 在最终子路径不存在时不能可靠作为发布边界。改用对完整现存路径的 `realpath` 解析；不把不存在的暂存目录判为可发布。再次运行 20 条通过。重复运行不累计为 40 条。
- 两个新增 shell 脚本执行 `bash -n` 通过；`check_ipad_workspace.sh policy` 实际通过并自动清理测试产物。
- 本地新增测试源与脚本完成 UTF-8、NUL、尾随空白检查。不是 Dart 类型检查。

## 已提交但未执行的测试

- `ipad_adaptive_navigation_test.dart`：宽窄窗切换保留工作区 State、抽屉选择后立即操作、旋转关闭遮罩、键盘/安全区。
- `ipad_touch_controls_test.dart`：无悬停操作、触控动作列、Files 打开指导不调用 Mac 通道、图片剪贴板只写 bytes。
- `packages/comicnotes_ipad/test/file_transfer_test.dart`：导出取消不是成功、路径校验、畸形返回拒绝、导入租约并发清理与失败重试。
- 原有 `external_file_navigation_test.dart` 保留为替换阅读器、草稿确认与文件租约释放回归。

**本环境没有 Dart/Flutter SDK，网络也不能取得 SDK；没有运行 Flutter formatter、analyzer、widget/integration tests 或 iOS/macOS 构建。没有 UIKit/Photos/File Provider 真机验收。** Foundation 测试不证明 UIKit 或 Flutter 插件可编译。

## 复审修复

- 原生文件传输模块注册到插件入口，避免“有代码但无通道”。
- 系统选择器/分享表单回调按当前控制器身份核验；旧表单迟到的 dismiss 不关闭新请求。
- 备份 manifest 在读入时再执行实际字节上限，防止检查大小后文件增长造成无界读取。
- 清理失败保留导入租约，允许重试；只删除本次创建的临时副本。
- 导航外层不二次避让键盘，宽窗恢复后关闭旧抽屉；不重建整个书库或改写折叠偏好。
- 私有 iPad 授权采用独立显式开关，不默认开启旧实验资料生命周期。

## 合并前仍需完成

旧精简 iPad UI 的特定 fixture 有过时选择器，尤其 `library_author_filter_test.dart`、`library_import_entrypoints_test.dart` 和 `integration_test/ipad_reader_smoke_test.dart` 中的旧三标签/行键。应迁移到共享工作区的实际入口，并保留原来的作者筛选、文件授权、跨进程离线恢复、读取进度和凭据隔离断言；本轮未删除或跳过这些旧测试，也未宣称全量回归通过。

需在有 SDK 的隔离工作树完成格式化、依赖解析、完整静态分析、定向/全量回归、模拟器与真机编译。特别检查嵌套导航、安全区、目录导出残留路径、大字体、阅读器触摸与分享权限。完成前保持 Draft。

本轮不测量或报告网盘提速百分比。授权和第三方服务可用性必须用本人的测试账号确认；不要将令牌、Cookie、个人书目或漫画样本写进测试报告。
