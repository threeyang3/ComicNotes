# 漫笺 · Manjian

ComicNotes · Comic Reading & Annotation

阅读漫画，收藏灵感，记录思考。

- `manjian-original.png`：用户选定的原始 PNG，完整保留。
- `manjian-1024.png`：透明外部背景的 1024×1024 图标母版，保留内部漫画背景、蓝色书签和黄色批注。由图像编辑工具提取，非逐像素无损抠图。
- `Manjian.iconset/` 与 `Manjian.icns`：macOS 尺寸资源及独立图标。
- 应用消费 `apps/comicnotes/macos/Runner/Assets.xcassets/AppIcon.appiconset/`。

界面沿用深色阅读底色；交互强调色为 `#63B6FF`，选中背景为 `#20364F`，强选中为 `#285784`。黄色作为图标批注识别色；成功、警告和错误继续使用各自语义色。界面字体沿用系统字体与现有字号层级。

用户可见名称为「漫笺」，关于窗口为「漫笺 Manjian」。英文副标题为 ComicNotes。工程、可执行文件、Dart package、Bundle ID、Keychain service、数据库名称和仓库名称保留，避免身份迁移。

图标转换使用 macOS `sips -z SIZE SIZE` 和 `iconutil -c icns`，不重新生成图案。
