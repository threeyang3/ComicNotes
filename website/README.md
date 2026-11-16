# 漫笺静态说明网站

[已部署的漫笺说明网站](https://manjian-reading-notes.threeyang9.chatgpt.site)保持私密访问，需要使用所有者的 ChatGPT 账号登录。

首页介绍系列书库与阅读、画面笔记、聚合目录、卷册元数据和本机 MCP。说明中心与八篇使用指南从 `docs/guide/` 和 `docs/manjian-agent.md` 生成。读者可以点击首页实拍图查看原尺寸。[截图清单](../docs/screenshots.md)记录实拍环境和示例素材。

网站内容于 2026-11-16 按 [main `120c845f`](https://github.com/threeyang3/ComicNotes/commit/120c845f6786b8f71eeca9eff8556c94b2f4cacf) 核对。首页引导读者先查看安装说明。macOS 与 iPad 的私有测试包由维护者分发，具体功能以各包的说明为准。

## 构建与检查

需要 Node.js **20 或更新版本**。Markdown 解析器 Marked 17.0.5 已作为构建期文件随仓库保存，不需要 `npm install`，也不访问网络。

在仓库根目录运行以下命令。

```sh
node website/build.mjs
node website/check.mjs
```

产物位于 `website/dist/`，含首页、说明中心与八篇指南。构建会重建该目录，Git 忽略生成文件。

可在本地用 Python 启动静态预览。

```sh
python3 -m http.server 8080 --bind 127.0.0.1 --directory website/dist
```

打开[首页预览](http://127.0.0.1:8080/)和[说明中心](http://127.0.0.1:8080/guide/)。页面使用相对链接，也可以挂在域名子目录下。关闭 JavaScript 后，仍可阅读产品介绍和各篇指南。JavaScript 提供实拍切换、细节筛选、移动导航与按标题和摘要检索指南。

## 文件职责

| 文件 | 职责 |
| --- | --- |
| `index.html` | 产品首页、功能介绍与应用实拍 |
| `styles.css` | 桌面/手机布局、指南排版、可见焦点、减少动态效果及打印样式 |
| `site.js` | 实拍切换、细节筛选、移动导航与指南主题检索 |
| `build.mjs` | 从 Markdown 生成指南页、处理相对链接并复制配图 |
| `check.mjs` | 检查静态页内部链接、资源、锚点、重复 ID 与基础元数据 |
| `assets/` | 应用图标与原创示例漫画 |
| `vendor/marked.mjs` | 构建期 Markdown 解析；不作为浏览器脚本分发 |
| `vendor/marked.LICENSE.md` | Marked MIT 许可原文 |

应用实拍和流程图来自 `docs/media/`。指南正文生成到站内，进一步参考和源码链接可能需要 GitHub 仓库权限。

## 如何继续维护

1. 更新对应用户指南。功能状态与限制也同步更新 `docs/guide/features.md`；重要定位变更再更新 README 和首页。
2. 按[截图清单](../docs/screenshots.md)更新实拍，记录应用版本、外观与截图日期。关系图和流程图用图注说明。
3. 构建并检查链接。在桌面和手机宽度核对首页、指南表格和主要交互。
4. 提交源文件，部署本次构建的 `dist/`。

新增指南时，向 `build.mjs` 的 `pages` 数组添加 slug、标题与摘要。

## 静态托管

将 `website/dist/` 内所有文件作为站点根目录部署。各指南以 `.html` 静态页面提供。

ChatGPT Sites 使用单独的站点 checkout，`.openai/hosting.json` 的 `static.directory` 指向 `dist`。部署时把静态产物复制到该 checkout 的 `dist/`，保留既有站点身份及访问设置。

## 验证范围

`check.mjs` 检查站内链接、资源、锚点、重复 ID 与基础元数据。应用功能依据见用户指南末尾与对应验收记录。

## 第三方代码与素材

构建期使用 [Marked 17.0.5](https://github.com/markedjs/marked)，并保留其 [MIT 许可](vendor/marked.LICENSE.md)。图片出处见[网站素材](assets/README.md)。
