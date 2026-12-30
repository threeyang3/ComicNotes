# 漫笺静态说明网站

[漫笺说明网站](https://manjian.threeyang.top/)与[应用内帮助链接的 GitHub Pages 站点](https://threeyang.top/ComicNotes/)使用同一份静态产物。页面包括产品首页、说明目录和 19 篇指南，具体路由见 `build.mjs` 的 `pages`。[截图清单](../docs/screenshots.md)记录实拍环境和示例素材。

首页与指南共用[平台功能对照](../docs/guide/features.md#平台功能对照)。表中第一列名为「功能」，其余列按设备排列，脚本根据列标题生成筛选按钮。关闭 JavaScript 后仍可横向滚动查看全部列。首页与说明目录的正式版本、下载地址和体积取自 `website/release.json`。每次正式发布完成后，按 GitHub Releases 的实际附件更新 `build`（版本号加构建号）和 `assets`（每项含 `name` 与字节数 `size`），同步更新安装指南中五个平台的直接下载链接、校验值和发行清单，核对功能对照表。开发分支改版号不会提前替换公开下载链接。

若仅 Mac 更新，`build` 写 Mac 版本，`otherBuild` 写其他平台的版本，如 `1.0.6+65` 和 `1.0.5+64`。两组安装包各取对应发行页的文件名和字节数。列表中仅登记一次 `SHA256SUMS.txt` 和 `release-manifest.json`，使用 Mac 发行页的数据。网站会另行链接旧版的校验值与清单。五个平台同版时省略 `otherBuild`。

若公开发行包含覆盖更新用的 `Manjian-版本号+构建号-macOS-universal.pkg`，将其与同版本的 DMG 一起列入 `assets`。首页会在 DMG 下方显示未签名 PKG 的下载链接和体积。安装指南的 Mac 一行以 DMG 为首次安装入口。仅更新 Mac 时，将未签名 PKG 列为第二个下载链接。仅有 DMG 的历史版本保持原样。发布前先按[发行说明](../docs/development.md#合并更新包与最终校验值)核对多平台清单和校验值。

## 构建与检查

需要 Node.js **20 或更新版本**。Markdown 解析器 Marked 17.0.5 已作为构建期文件随仓库保存，不需要 `npm install`，也不访问网络。

在仓库根目录运行以下命令。

```sh
node website/build.mjs
node website/check.mjs
```

日语指南取自应用内的离线帮助。更新日语帮助内容或对应译文后，在仓库根目录执行 `dart apps/comicnotes/tool/export_japanese_guide.dart`，将 `website/ja-guide.json` 与帮助内容一起提交。网站构建只读取生成的 JSON，无需 Flutter。

产物位于 `website/dist/`，含首页、说明中心、当前开发状态、中日文指南，共 22 页。构建会重建该目录，Git 忽略生成文件。

可在本地用 Python 启动静态预览。

```sh
python3 -m http.server 8080 --bind 127.0.0.1 --directory website/dist
```

打开[首页预览](http://127.0.0.1:8080/)和[说明中心](http://127.0.0.1:8080/guide/)。页面使用相对链接，也可以挂在域名子目录下。关闭 JavaScript 后，仍可阅读产品介绍和各篇指南。JavaScript 提供平台对照、实拍切换、细节筛选、移动导航与按标题和摘要检索指南。

## 文件职责

| 文件 | 职责 |
| --- | --- |
| `index.html` | 产品首页、功能介绍与应用实拍 |
| `styles.css` | 桌面/手机布局、指南排版、可见焦点、减少动态效果及打印样式 |
| `site.js` | 平台对照、实拍切换、细节筛选、移动导航与指南主题检索 |
| `build.mjs` | 从 Markdown 生成指南页、处理相对链接并复制配图 |
| `check.mjs` | 检查平台对照、公开安装包、静态页内部链接、资源、锚点、重复 ID 与基础元数据 |
| `assets/` | 应用图标与原创示例漫画 |
| `vendor/marked.mjs` | 构建期 Markdown 解析；不作为浏览器脚本分发 |
| `vendor/marked.LICENSE.md` | Marked MIT 许可原文 |

应用实拍和流程图来自 `docs/media/`。指南正文生成到站内，进一步参考和源码链接指向 GitHub 公开仓库。

## 如何继续维护

1. 更新对应用户指南。功能状态与限制也同步更新 `docs/guide/features.md`；重要定位变更再更新 README 和首页。
2. 按[截图清单](../docs/screenshots.md)更新实拍，记录应用版本、外观与截图日期。关系图和流程图用图注说明。
3. 构建并检查链接。在桌面和手机宽度核对首页、指南表格和主要交互。
4. 提交源文件，部署本次构建的 `dist/`。

新增指南时，向 `build.mjs` 的 `pages` 数组添加 slug、标题与摘要。

## 静态托管

将 `website/dist/` 内所有文件作为站点根目录部署。各指南以 `.html` 静态页面提供。

主站使用仓库根目录的 `wrangler.jsonc`，发布前先做 dry-run，核对目标为 `manjian-docs`。GitHub Pages 从 `gh-pages` 分支根目录提供同一份产物，保留 `.nojekyll`。账户服务有独立的配置和发布流程。

## 验证范围

`check.mjs` 检查站内链接、资源、锚点、重复 ID 与基础元数据，并对照发行附件检查平台表、安装包文件名、地址编码和下载体积。安装指南会逐行核对设备与安装包的对应关系，iPhone 和 iPad 共用同一个 IPA。应用功能依据见用户指南末尾与对应验收记录。

## 第三方代码与素材

构建期使用 [Marked 17.0.5](https://github.com/markedjs/marked)，并保留其 [MIT 许可](vendor/marked.LICENSE.md)。图片出处见[网站素材](assets/README.md)。
