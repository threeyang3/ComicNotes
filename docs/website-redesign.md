# 漫笺说明网站改版｜设计进展与真实截图档案

**状态：已存档到私有分支，草稿 PR 待迭代；不合并、不公开部署。**

## 范围

保留原有 `website/` 与 `docs/guide/` 作为生产网站源码。新增独立 `website/redesign-preview/` 展示深色网站原型与真实产品截图，不影响已发布的 GitHub Pages。

这批页面的创作起点是 2026-11-10 用户提供的 11 张 macOS 漫笺截图。官网视觉获初步认可，但首页、信息架构与详细文档集成仍未最终验收，不能将其标记为完成的生产版本。

## 素材对应表

| 原始图片时间戳 | 网站图 | 源 PNG | 用户界面 |
| --- | --- | --- | --- |
| 08:45:21 | `library-all.webp` | `library-all.png` | 书库全部 |
| 08:45:33 | `wishlist.webp` | `wishlist.png` | 欲读清单 |
| 08:45:46 | `home.webp` | `home.png` | 主页继续阅读 |
| 09:03:16 | `series-detail.webp` | `series-detail.png` | 作品详情与卷册 |
| 09:03:55 | `reader-scroll.webp` | `reader-scroll.png` | 连续阅读 |
| 09:04:12 | `reader-spread.webp` | `reader-spread.png` | 双页阅读 |
| 09:04:24 | `reader-navigation.webp` | `reader-navigation.png` | 进度缩略图 |
| 09:04:31 | `reader-catalog.webp` | `reader-catalog.png` | 目录导航 |
| 09:05:12 | `capture-editor.webp` | `capture-editor.png` | 画面摘录编辑 |
| 09:06:28 | `reader-notes.webp` | `reader-notes.png` | 阅读器笔记列表 |
| 09:10:38 | `notes-workspace.webp` | `notes-workspace.png` | 笔记工作区 |

WebP 在 `website/redesign-preview/assets/`，原始 PNG 在 `docs/media/real-screenshots/`。内容包含用户的漫画书架及漫画画面，**禁止将本分支或截图目录公开发布，除非素材展示权限已经检查。**

## 下一轮工作

1. 继续理清站点结构：产品、功能、开始使用、详细指南、数据安全与 FAQ。
2. 保留现有 `docs/guide/*.md` 为唯一权威手册来源，正式改版时更新 `website/build.mjs` 让新版布局与指南同步生成，避免两套手册分叉。
3. 依据实际版本替换过时产品截图，补充批量整理、同步、导出和网盘管理等尚缺的画面。
4. 静态编译、资源/锚点检查和桌面/移动浏览验收后，单独审批合并与部署。
5. 发布前审查版权、作品素材来源、隐私与对外展示权限。

原始的完整截图清单仍见 [`docs/screenshots.md`](screenshots.md)。