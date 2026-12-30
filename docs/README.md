# 漫笺说明中心

按系列管理和阅读漫画、用聚合目录跨卷找章节、整理卷册元数据、留下可回源的笔记，或从 Codex 通过 MCP 查询与管理本机书库。

[在线说明网站](https://manjian.threeyang.top/) · [日本語ガイド](https://manjian.threeyang.top/guide/ja.html) · [备用站](https://threeyang.top/ComicNotes/) · [项目首页](../README.md) · [功能地图](guide/features.md) · [当前开发状态](project-status.md) · [静态网站源码](../website/README.md)

> [漫笺 1.0.7+66](https://github.com/threeyang3/ComicNotes/releases/tag/v1.0.7) 同时提供 Mac 通用 DMG 与未签名更新 PKG、Windows x64 安装程序、Android ARM64 APK 和 iPhone / iPad 共用的未签名 IPA。升级前请核对[系统要求与签名](guide/getting-started.md#获取正式版)、[平台差异](guide/features.md#平台功能对照)和 [OPDS 同步兼容性](guide/data-and-sync.md#opds-在线书库同步)。实测范围见[当前开发状态](project-status.md)。

## 使用指南

| 你想做什么 | 说明 |
| --- | --- |
| 选择安装包，在 Mac 或其他设备开始读第一本漫画 | [开始使用](guide/getting-started.md) |
| 在 iPhone 与 iPad 签名安装、从「文件」导入漫画 | [iPhone 与 iPad](guide/ipad-private-testing.md) · [通用 IPA](release/IPADOS.md) |
| 在 Android 手机或平板安装 APK、导入文件 | [Android 手机和平板](guide/android-tablet-testing.md) |
| 在 Windows 安装、导入漫画和检查 WebView2 | [Windows 桌面版](guide/windows-desktop-preview.md) |
| 在包子漫画、拷贝国内或拷贝海外找书、选章和续读 | [在线漫画与自定义书源](guide/features.md#在线漫画与自定义书源) |
| 了解漫笺的重点与已实现能力 | [功能地图](guide/features.md) |
| 整理系列、卷册、版本与封面，调整阅读方式 | [书库与阅读](guide/library-and-reading.md) |
| 阅读文字 EPUB，调整排版并保存文字书签 | [EPUB 文字阅读与重排](guide/epub-reading.md) |
| 搜索已经打开的章节和主动识别的页面文字 | [本机正文搜索](guide/content-search.md) |
| 启用轻小说系列书架、区分译本、保存摘录与文字笔记 | [轻小说可选模块](guide/light-novel-module.md) |
| 为漫画或 EPUB 日语正文翻译、查词、收藏生词及返回原文 | [日语阅读辅助](guide/japanese-translation.md) |
| 使用完整封面与横向卷册详情，按本地题材与年份浏览馆藏 | [媒体库与沉浸详情](guide/media-library-and-cinematic-detail.md) |
| 按版别浏览聚合目录、管理卷册元数据和章节 | [聚合目录与卷册元数据](guide/metadata-and-chapters.md) |
| 收藏画面、整理笔记，导出到自己的资料库 | [画面笔记与导出](guide/notes-and-export.md) |
| 在 Mac 或 Windows 上用 Codex 查询系列、编辑笔记或批量整理资料 | [MCP 与 Agent 接入](manjian-agent.md) |
| 连接网盘、整册下载、选择漫笺账号或文件夹同步、备份资料库 | [数据与同步](guide/data-and-sync.md) |
| 浏览 OPDS 目录、调整内置 CBZ 与图片 EPUB 在线画质、保留外部收藏或加入馆藏 | [在线书库（OPDS）](guide/online-catalogs.md) |
| 查格式、升级、来源失联和平台限制 | [常见问题](guide/faq.md) |

## 进一步了解

| 专题 | 文档 |
| --- | --- |
| 本地文件、目录扫描与命名 | [本地导入与整理](local-import-and-organization.md) |
| 阅读时长与个人评价 | [统计与评价](reading-stats-and-personal-reviews.md) |
| 在 macOS 把书库中的一卷漫画发送到 Kindle | [发送漫画到 Kindle](guide/kindle-delivery.md) |
| 网盘接续与授权边界 | [夸克跨设备](quark-cross-device.md) · [网盘授权验证](validation/cloud-auth-ipad.md) |
| 协议与旧格式兼容 | [同步与备份格式](sync-format.md) |
| 原生控件和平台差异 | [苹果界面适配](apple-ui-audit.md) |
| 阅读性能的测量条件与历史结果 | [性能分析](performance-analysis.zh.md) · [翻页与内存](page-curl-and-memory.md) |

## 开发与维护

- [三站在线阅读实测](validation/web-comics-connections-20261226.md)记录 Mac 上选章、首图和连续翻章的测量结果及设备范围。
- [开发说明](development.md)：源码运行、目录分工与必要验证。
- [当前功能与开发状态](project-status.md)：统一区分实现、自动检查、主分支集成、实机验收和发行。
- [2026-11-19 个人资料、正文索引与阅读版本](improvements-20261119-personal-data.md)：评价、阅读时间、生词与人工纠正的同步、冲突和恢复保护，按需本机正文检索，以及优先台版的阅读首页。
- [2026-11-19 接续改进](improvements-20261119-followup.md)：阅读调度、断点接续、显示偏好、笔记选择与现有 iPad 文件流程。
- [代码来源与发布核查](architecture/code-provenance.md)记录参考实现、独立改写、OpenList 授权范围和离线比对方法。
- [在线书源接口](architecture/web-sources.md)介绍内置站点、用户脚本和旧版升级。
- [第三方许可与来源](third-party-notices.md)：随包声明、应用内查看入口及需要独立核对的素材范围。
- [内置书库实站验收](validation/opds-cbz-first-load-20261227.md)记录按页出图、连续翻页、自动画质和流量对照。
- [OPDS 外部书库决策](adr/0010-opds-external-catalogs.md)：目录、外部记录与馆藏边界，访问预算、schema 38、同步和回退限制。
- [原生整理验证记录](validation/native-editorial-20261111.md)：本轮章节、资料、OCR 与 CBZ 副本的测试证据和平台限制。
- [历史开发记录](development-status.md)：保留各阶段提交、测试和未完成事项；“当前／未推送”只对应记录当时。
- [内部测试技术参考](manjian-internal-test.md)：原有详细手册与维护者操作，不是普通测试用户的安装入口。
- [配图清单](screenshots.md)：演示数据、实机截图与关系图的出处。
- [网站维护](../website/README.md)：本地构建、静态部署、文档与网站同步更新。

## 如何读配图与状态

界面截图来自隔离演示书库；作品、笔记和阅读记录为演示样本。标注为「关系示意」的图用于解释导出和资料流转。

“已实现”表示在本次代码基线找到对应路径；不自动等于所有平台、所有网盘账号和所有安装包均已验收。“测试分发”也不等同于已公证的公开发行。新增能力时，请同时更新用户指南、功能地图与对应验证依据。
