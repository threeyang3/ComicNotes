# 贡献指南 · Contributing to Manjian (漫笺)

感谢你对 **漫笺 · Manjian**（仓库名 `ComicNotes`）的兴趣！欢迎通过 Issue、讨论或 Pull Request 参与改进。

## 1. 开发环境要求

- **Flutter SDK**: `3.44.9`（仓库根目录已提供 `.fvmrc`，使用 [FVM](https://fvm.app/) 可直接 `fvm install && fvm use`）。
- **macOS / iOS 构建**：Xcode 与 CocoaPods。
- **Windows 构建**：Visual Studio（Desktop development with C++）与 CMake。
- **Android 构建**：Android SDK / Gradle。

在仓库根目录安装全部 workspace 依赖：

```bash
flutter pub get
```

## 2. 仓库结构

本项目采用 Dart/Flutter Workspace Monorepo：

- `apps/comicnotes/` — 主应用（macOS / iPadOS / Android / Windows）
- `packages/comicnotes_core/` — 领域模型与稳定身份标识（无 Flutter / SQLite 依赖）
- `packages/comicnotes_annotations/` — 画面摘录、书签与批注模型及存储接口
- `packages/comicnotes_library/` — 系列/卷册/书架书库领域模型与筛选排序
- `packages/comicnotes_database/` — SQLite 持久化、迁移与个人数据版本库
- `packages/comicnotes_sources/` — 随机访问数据源、范围磁盘缓存、OneDrive 与 WebDAV 适配器
- `packages/comicnotes_source_*` — 各存储源适配器
- `packages/comicnotes_documents/` — CBZ / EPUB / MOBI 归档解析与范围读取
- `packages/comicnotes_catalogs/` — OPDS 与在线目录客户端
- `packages/comicnotes_application/` — 用例编排、离线下载与远端预热
- `packages/comicnotes_design/` — 跨平台视觉 Token、主题与自适应组件
- `packages/comicnotes_reader/` — 漫画阅读器视图、翻页动效、缓存与超分控制
- `packages/comicnotes_translation/` — 日语词典查询与翻译服务
- `packages/comicnotes_editorial_native/` — 原生 PDF 渲染、OCR/翻译与归档编辑桥接
- `packages/comicnotes_ipad/` — iPadOS 平台桥接

更多依赖方向见 [docs/architecture/dependencies.md](docs/architecture/dependencies.md)。

## 3. 运行检查与测试

提交 PR 前，请至少运行与你改动相关的包测试和静态分析：

```bash
# 运行仓库统一质量检查（纯 Dart 包与 Flutter 包）
bash tools/check_comicnotes.sh

# 或单独运行某个包的测试
(cd packages/comicnotes_documents && dart test)
(cd packages/comicnotes_reader && flutter test)
(cd apps/comicnotes && flutter test)
```

### 测试数据规范
- [验收数据隔离与清理要求](AGENTS.md)适用于所有测试。Dart 单进程测试可使用内存数据库，或用 `Directory.systemTemp.createTemp` 建立工作区并立即注册 `addTearDown`。命令行流程可用退出钩子。等效实现也应在失败或可捕获的中断时清理数据。
- 请勿在仓库、Issue 或 PR 中提交任何受版权保护的商业漫画样本、真实账号凭据、Token 或个人绝对路径。

## 4. Pull Request 建议

1. 保持 PR 范围聚焦（一个功能、一类性能优化或一个问题修复）。
2. 为新逻辑或修复补充单元测试 / Widget 测试。
3. 如涉及 UI 变更，请在 PR 描述中附上使用演示书库（非版权素材）的明暗色截图。
4. 遵循仓库现有代码风格，提交前运行 `dart format` 与 `flutter analyze`。
