# 漫笺说明中心

阅读漫画，留下自己的注脚。这里按“开始使用 → 整理与阅读 → 笔记与导出 → 数据管理”组织说明。

[在线说明网站](https://manjian-reading-notes.threeyang9.chatgpt.site) · [项目首页](../README.md) · [功能地图](guide/features.md) · [静态网站源码](../website/README.md)

> **阅读基线**：2026-11-10 核对的 `main` 提交 `0c9d1537`。漫笺已开始测试分发；具体安装包的版本、平台与授权入口以随包说明为准。代码已经实现、真机验证与公开发行是不同状态，以下指南会保留这些边界。

## 使用指南

| 你想做什么 | 说明 |
| --- | --- |
| 安装测试版，开始读第一本漫画 | [开始使用](guide/getting-started.md) |
| 了解漫笺的重点与已实现能力 | [功能地图](guide/features.md) |
| 整理系列、卷册、版本与封面，调整阅读方式 | [书库与阅读](guide/library-and-reading.md) |
| 编辑章节与资料、识别页面文字、导出整理副本 | [章节、资料与文字识别](guide/metadata-and-chapters.md) |
| 收藏画面、整理笔记，导出到自己的资料库 | [画面笔记与导出](guide/notes-and-export.md) |
| 连接网盘、整册下载、同步与备份 | [数据与同步](guide/data-and-sync.md) |
| 查格式、升级、来源失联和平台限制 | [常见问题](guide/faq.md) |

## 进一步了解

| 专题 | 文档 |
| --- | --- |
| 本地文件、目录扫描与命名 | [本地导入与整理](local-import-and-organization.md) |
| 阅读时长与个人评价 | [统计与评价](reading-stats-and-personal-reviews.md) |
| 网盘接续与授权边界 | [夸克跨设备](quark-cross-device.md) · [网盘授权验证](validation/cloud-auth-ipad.md) |
| 本机自动化、MCP | [Agent 接入](manjian-agent.md) |
| 协议与旧格式兼容 | [同步与备份格式](sync-format.md) |
| 原生控件和平台差异 | [苹果界面适配](apple-ui-audit.md) |
| 阅读性能的测量条件与历史结果 | [性能分析](performance-analysis.zh.md) · [翻页与内存](page-curl-and-memory.md) |

## 开发与维护

- [开发说明](development.md)：源码运行、目录分工与必要验证。
- [原生整理验证记录](validation/native-editorial-20261111.md)：本轮章节、资料、OCR 与 CBZ 副本的测试证据和平台限制。
- [历史开发记录](development-status.md)：保留各阶段提交、测试和未完成事项；“当前／未推送”只对应记录当时。
- [内部测试技术参考](manjian-internal-test.md)：原有详细手册与维护者操作，不是普通测试用户的安装入口。
- [配图清单](screenshots.md)：现有示意图、真实截图要求、优先级与替换位置。
- [网站维护](../website/README.md)：本地构建、静态部署、文档与网站同步更新。

## 如何读配图与状态

目前的界面配图是**根据代码制作的功能示意，非实机截图**。示例作品、笔记和数量均为虚构，不代表应用内置漫画或测试成绩。后续以可公开展示的真实测试库截图替换。

“已实现”表示在本次代码基线找到对应路径；不自动等于所有平台、所有网盘账号和所有安装包均已验收。“测试分发”也不等同于已公证的公开发行。新增能力时，请同时更新用户指南、功能地图与对应验证依据。
