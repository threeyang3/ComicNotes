# 夸克网盘实验验收

仅用于 macOS Debug 只读实验。正式分发仍需确认夸克平台许可及可持续的第三方接入方式。接口、下载地址和网页登录流程可能随服务端变化。

## 启动隔离实验

在实验分支的工作区根目录运行以下命令。本机需要 Flutter 3.44.9、Xcode 和 CocoaPods。

```sh
bash tools/run_manjian_acceptance.sh quark-preview
# 验证会话、资料库与离线副本跨应用进程恢复
bash tools/run_manjian_acceptance.sh quark-preview --restart
```

脚本构建并运行独立应用标识 `com.example.comicnotes.quark-experiment`。资料库、缓存和下载位于本次运行的临时目录，钥匙串使用独立的单次运行服务。带 `--restart` 时，在第一轮保存阅读位置和笔记后用 ⌘Q 退出，脚本会用同一个临时资料库和钥匙串命名空间自动启动第二轮。第一轮保持来源连接，第二轮确认恢复后可断开来源，核对已下载副本。最后一次退出或脚本收到可捕获的中断时，会清除本次会话及临时目录。脚本被强制终止后若有残留，可在钥匙串访问中按 `com.example.comicnotes.quark-experiment.credentials.v1.` 前缀识别。日常安装请另用标准构建。

1. 打开「设置 → 数据与账号 → 管理网盘账号…」，选择「夸克网盘（实验性）」。
2. 点击「打开夸克官方登录页」，在 WebKit 窗口按网页提示自行登录，完成后点击「登录后允许连接」。漫笺核验服务端账号和根目录权限后将会话写入本机钥匙串。可在同一页面断开或重新连接原账号。
3. 网页会话无法使用时，可以点「高级：输入 Cookie」，在本地粘贴自己的夸克网页请求 Cookie。此入口把输入限定给账号和网盘的两个 API 主机。凭据请只输入在应用中。
4. 进入侧栏「网盘来源」，选择该连接并打开测试目录。输入内容可筛选当前目录，回车发起网盘搜索并显示首批结果。点击漫画单本登记，或勾选漫画、选择文件夹后按既有流程批量登记。
5. 到书库打开漫画。如果提示无法在线读取，选择卷册的下载操作，在下载队列开始任务。成功后可断开来源，重新打开已下载副本。
6. 使用测试副本核对移动或重命名。仍可按原 FID 找到时直接打开。原 FID 失效时，应用核对同账号索引中的候选。无法确认唯一结果时，可以选择新目录和文件，应用核对版本与内容后才接回原记录。

## 能力与边界

| 格式 | 实验实现 |
| --- | --- |
| CBZ | 复用 ZIP 中央目录和页面索引，按区间读取原始文件 |
| 图片 EPUB | 复用图片 EPUB 的既有分段读取和缓存 |
| PDF | 复用 PDFKit 和远程 PDF 缓存，首次打开可能需要物化文件 |
| MOBI | 复用首次完整校验和缓存 |
| 整册下载 | 显式走现有下载队列，完整校验后发布离线副本 |

在线读取核对 HTTP 206、区间与总长、编码和实际字节数。签名下载链接仅在本次打开期间缓存，失效时按原始 FID 重新获取。服务端忽略 Range 时会提示整册下载。应用复用现有书库、章节、阅读进度、书签和笔记。缓存、Cookie 和签名链接留在本机，稳定账号与原始 FID 通过[坚果云同步的独立清单](../sync-format.md)传递。

核心协议与读取逻辑在纯 Dart package 中。iOS／iPadOS 仍需应用端的登录与 Keychain 接入及平台构建验证。

## 协议来源

- OpenList 的公开驱动佐证目录、下载、Cookie 更新与 Web 代理需求。仓库采用 AGPL-3.0。[OpenList 驱动](https://github.com/OpenListTeam/OpenList/tree/main/drivers/quark_uc) · [许可证](https://github.com/OpenListTeam/OpenList/blob/main/LICENSE)
- Sync Vault Agent 公共仓库佐证账号和目录接口。独立的 Sync Vault CE 仓库采用专有许可证，移动端产品说明不能确认专业版驱动实现。[公开 Agent 驱动](https://github.com/abcamus/sync-vault-agent/blob/main/src/drives/quark.ts) · [CE 许可证](https://github.com/abcamus/obsidian-sync-vault-ce/blob/main/LICENSE) · [产品功能](https://sync-vault.com/zh/)
- rclone 提案描述了按 FID 获取原文件、异步下载链接和提案作者的 Range 验证。[rclone 夸克提案](https://github.com/rclone/rclone/issues/9661)

## 验收记录

```sh
bash tools/check_comicnotes.sh
```

真实 CBZ 验收使用已授权测试账号和指定文件。选择至少 100 MB 的 CBZ，记录文件大小、读取区间、实际数据量、请求次数和时间，分别验证首次打开、首中末跳页、重开、链接失效和显式下载。500 MB 左右的测试使用同样步骤。只记录测量结果与状态。

| 验收项 | 当前证据 |
| --- | --- |
| 全量检查 | Flutter 3.44.9 下，格式、静态分析及 1,118 项自动化测试通过 |
| 目录、账号与 Range | 适配器 fixture 验证账号隔离、分页、原始 FID、Cookie 更新、任意区间、重定向、链接过期及截断 |
| 登记与阅读 | 应用 fixture 通过来源浏览器重复登记同一 CBZ，校验首、中、末页实际内容、重开、断开及笔记保留 |
| 下载与离线 | SQLite fixture 验证服务端缺少 Range 时可整册下载，重开后可离线阅读，截断时保持原记录 |
| 移动与同步 | fixture 验证 FID 保持、候选核验和同步后的旧地址退役，原始 V2 客户端兼容性另有基线对照 |
| macOS | 已构建并启动隔离 Debug 应用。用两个合成钥匙串项目验证清理仅删除指定范围 |
| 重启验收流程 | 替身进程验证两轮使用同一临时库和钥匙串范围，并覆盖失败和中断清理。真实账号的第二轮待测 |
| 真实账号与大文件 | 等待在实验版内授权并指定测试文件，尚无真实 Range、时延或整册下载数据 |
| iOS／iPadOS | 协议层可复用，本仓库当前没有 iOS Runner，尚未编译和实机验证 |

实验版运行时会输出成功传输的文件大小、偏移、有效字节数、内容请求数和耗时。内容请求数包含下载重定向和重试，不含元数据请求。远程 CBZ 的首屏和跳页会记录 `Quark reader frame`，页码从 1 开始。首屏从开始打开文档计时，跳页从阅读器接受目标页计时，两者都在当前页解码完成并提交 Flutter 帧后记录。预读、提交跳页前的交互和系统显示器呈现时间不计入。
