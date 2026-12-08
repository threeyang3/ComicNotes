# 产品截图与配图

[说明目录](README.md) · [网站维护](../website/README.md)

全部应用截图均于 **2026-12-08** 在 macOS 桌面端运行漫笺真实纯漫画书库隔离副本时实机截取（内容视口 1440 × 840 @ 1.5x → 2160 × 1260 像素，紧凑/平板横屏 1180 × 820 @ 1.5x → 1770 × 1230 像素）。所有画面仅呈现漫画馆藏（不含画集与设定集），日语页内翻译实拍使用真实日文原版漫画《トモちゃんは女の子！》。

## 应用截图

| 截图 | 画面内容 | 文档位置 |
| --- | --- | --- |
| [《葬送的芙莉莲》沉浸式作品详情](media/frieren-detail-real.jpg) | 沉浸式大画廊布局：14 卷东立台版正篇清晰排列、海洋主题、版别徽章与聚合目录入口 | 项目首页、书库指南、说明网站 |
| [《葬送的芙莉莲》双页阅读](media/frieren-reader-real.jpg) | 右至左双页漫画阅读、悬浮磨砂控制栏与进度条 | 说明网站 |
| [真实漫画书库海报墙](media/library-wall-showcase.jpg) | 54 部纯漫画作品海报墙（已遵循隐私空间隐藏设置），含连载状态、评分与馆藏卷数 | 说明网站 |
| [主页续读工作台](media/home-frieren-real.jpg) | 继续阅读卡片、最近笔记与最近加入漫画 | 功能地图、说明网站 |
| [日文漫画页内译文气泡（纯净模式）](media/jp-translation-overlay-real.jpg) | 真实日文原版漫画《トモちゃんは女の子！》页内贴合气泡、自适应缩字与悬停角标 | 说明网站、日语阅读辅助指南 |
| [日文漫画页内双语对照与单气泡折叠](media/jp-translation-bilingual-real.jpg) | 同气泡内日汉双语对照与单气泡独立折叠为序号小徽章 | 说明网站、日语阅读辅助指南 |
| [日文阅读翻译弹窗](media/japanese-translation-real.jpg) | AI / DeepL / Apple 三引擎切换、原译对照、人工修订保留与词句操作 | 说明网站、日语阅读辅助指南 |
| [聚合目录](media/chapter-directory-real.jpg) | 《葬送的芙莉莲》跨卷聚合目录，按卷列出章节与起始页 | 聚合目录指南、说明网站 |
| [元数据管理](media/metadata-management-real.jpg) | 《葬送的芙莉莲》第 1 卷「整理章节与资料」窗口：在线匹配、系列资料与东立台版字段 | 卷册元数据指南、说明网站 |
| [画面笔记](media/reader-annotation-real.jpg) | 《葬送的芙莉莲》第 1 卷框选画面并实时在右侧撰写随记 | 项目首页、功能地图、笔记指南、说明网站 |
| [笔记工作区](media/notes-workspace-real.jpg) | 《地。－关于地球的运动》《薰香花朵凛然绽放》真实漫画摘录图库与右侧详情 | 项目首页、笔记指南、说明网站 |
| [连续回顾](media/notes-review-real.jpg) | 在笔记工作区连续回顾《地。－关于地球的运动》摘录大图与原页出处 | 笔记指南 |
| [批量裁剪封面](media/batch-covers-real.jpg) | 《葬送的芙莉莲》14 卷批量裁剪封面规则预览 | 书库指南 |
| [批量卷名](media/batch-titles-real.jpg) | 《葬送的芙莉莲》14 卷批量修改显示名称与全名预览 | 书库指南 |
| [平板横屏阅读器](media/ipad-reader-real.jpg) | 《葬送的芙莉莲》第 1 卷紧凑横屏阅读界面与悬浮工具栏 | 开始使用、iPad 私有测试指南 |

## 功能关系图

- [摘录导出与回源](media/export-workflow.svg) 展示 Markdown、Obsidian、作品随记、HTML、Eagle 与回源之间的关系。
- [原文件与离线副本](media/cloud-offline.svg) 展示来源、书库记录、阅读缓存和整册离线下载之间的关系。
- [备份与开放格式](media/data-portability.svg) 对照完整资料库备份、独立笔记备份和图文快照的用途。

## 重拍和更新

1. 在隔离临时副本中准备纯漫画书库与笔记，不改动日常应用支持目录。
2. 在对应应用界面加载完成后取图并导出高质量 JPG，核对关键控件与文字在指南和网站实际显示尺寸下清晰可读。
3. 更新本页清单，核对 README、各指南和 `website/index.html` 的图片引用。运行 `node website/build.mjs && node website/check.mjs`，检查全部链接与资源。
