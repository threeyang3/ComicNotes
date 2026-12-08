# 产品截图与配图

[说明目录](README.md) · [网站维护](../website/README.md)

截图于 **2026-11-16** 取自运行中的漫笺 `0.1.0+7`，源码基线为 `main` 提交 `120c845f`。macOS 26.6（25G72）使用深色外观，应用内容视口为 1440 × 900 逻辑像素，整窗截图为 2160 × 1350 像素，部分面板作了局部裁切。iPad 阅读器来自 iPadOS 27.0（24A434）的 iPad Pro 13 英寸（M5）模拟器，使用深色横屏，截图为 2752 × 2064 像素。

演示使用独立的测试书库，以《雨后书店》为主要作品。作品、封面、目录、笔记与阅读进度均为演示数据。原创漫画页面使用 [网站样例](../website/assets/README.md)；导入后由漫笺实际打开和渲染。

## 应用截图

| 截图 | 画面内容 | 文档位置 |
| --- | --- | --- |
| [《葬送的芙莉莲》作品详情](media/frieren-detail-real.jpg) | 漫笺 1.0 真实书库实拍：14 卷东立台版、正篇/画集切换、版别徽章与聚合目录入口 | 项目首页、说明网站 |
| [《葬送的芙莉莲》双页阅读](media/frieren-reader-real.jpg) | 漫笺 1.0 实拍：右至左双页漫画阅读、悬浮磨砂控制栏与进度条 | 说明网站 |
| [日文漫画页内译文气泡（纯净模式）](media/jp-translation-overlay-real.jpg) | 真实日文原版漫画《トモちゃんは女の子！》页内贴合气泡、自适应缩字与悬停角标 | 说明网站、日语阅读辅助指南 |
| [日文漫画页内双语对照与单气泡折叠](media/jp-translation-bilingual-real.jpg) | 同气泡内日汉双语对照与单气泡独立折叠为序号小徽章 | 说明网站、日语阅读辅助指南 |
| [日文阅读翻译弹窗](media/japanese-translation-real.jpg) | 漫笺 1.0 实拍：AI / DeepL / Apple 三引擎切换、原译对照、人工修订保留与词句操作 | 说明网站、日语阅读辅助指南 |
| [真实漫画库海报墙（景深模糊）](media/library-wall-showcase.jpg) | 69 部系列海报墙全景，聚焦当前作品并对周边作品作自然景深模糊 | 说明网站 |
| [主页续读工作台（景深模糊）](media/home-frieren-real.jpg) | 柔和封面取色续读卡片与阅读统计 | 说明网站 |
| [主页](media/library-overview-real.webp) | 按系列查看继续阅读、欲读清单和最近加入 | 项目首页、功能地图、说明网站 |
| [媒体库（浅色）](media/media-library-real.png) | 完整封面馆藏、题材/年份/连载筛选与阅读进度 | 说明网站 |
| [沉浸式作品详情（深色）](media/series-cinematic-real.png) | 作品背景氛围、横向卷册列表与版别标签 | 说明网站 |
| [作品详情](media/series-detail-real.webp) | 《雨后书店》的卷册、入库状态、版别与继续阅读 | 书库指南、说明网站 |
| [聚合目录](media/chapter-directory-real.webp) | 按卷册浏览章节和起始文件页 | 聚合目录指南、说明网站 |
| [元数据管理](media/metadata-management-real.webp) | 从「资料」标签核对系列、卷册和当前版本，按需在线匹配 | 卷册元数据指南、说明网站 |
| [画面笔记](media/reader-annotation-real.webp) | 框选漫画画面并编辑笔记正文 | 项目首页、功能地图、笔记指南、说明网站 |
| [笔记工作区](media/notes-workspace-real.webp) | 摘录图库、已保存视图和笔记详情 | 项目首页、笔记指南、说明网站 |
| [连续回顾](media/notes-review-real.webp) | 回顾筛选结果中第 2 则摘录及原页出处 | 笔记指南 |
| [批量裁剪封面](media/batch-covers-real.webp) | 对三卷应用居中 1:1 的规则前预览 | 书库指南 |
| [批量卷名](media/batch-titles-real.webp) | 根据序号生成并预览三卷的显示名称 | 书库指南 |
| [iPad 阅读器](media/ipad-reader-real.webp) | 横屏下查看点批注、阅读工具栏和页码进度 | 开始使用、iPad 私有测试指南 |

## 功能关系图

- [摘录导出与回源](media/export-workflow.svg) 展示 Markdown、Obsidian、作品随记、HTML、Eagle 与回源之间的关系。
- [原文件与离线副本](media/cloud-offline.svg) 展示来源、书库记录、阅读缓存和整册离线下载之间的关系。
- [备份与开放格式](media/data-portability.svg) 对照完整资料库备份、独立笔记备份和图文快照的用途。

## 重拍和更新

1. 在隔离书库中准备可展示的漫画、卷册和笔记。使用测试库中同一部作品贯穿多个画面。
2. 在对应应用界面加载完成后取图，保存原图并按上述稳定文件名导出 WebP。检查关键控件与文字能否在指南和网站的实际显示尺寸下读清。
3. 更新本页的版本、平台、外观与画面说明，核对 README、各指南和 `website/index.html` 的图片引用。运行 `node website/build.mjs`，检查桌面与手机显示。
