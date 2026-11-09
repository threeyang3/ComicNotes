# PR #49 验证记录

旧版基线为 main `0c9d1537bf64994fa12a4ba998fecc08b7a32204`，本轮开始时的 PR 提交为 `1d5844f2441f4f6fb9b42bf3a18a3d48275b3dbe`。首次实现阶段在 Linux 运行了 Python 测试。本轮在 Apple Silicon Mac 上重新验证，使用 macOS 26.6（25G72）、Xcode 27.2、Flutter 3.44.9 与 Dart 3.12.2。

## 已通过的检查

| 范围 | 实际结果 |
| --- | --- |
| Dart 格式与静态分析 | 修正两处已有格式偏差。完整检查脚本的格式检查和 13 个项目的静态分析通过 |
| 资料库启动保护、启动页、完整备份与恢复 | 34 项通过。包括缺库、空库、损坏库和未来 schema 拒绝覆盖、WAL 快照、快照失败停止迁移、事务失败保留原行和快照，以及 V1/V2 兼容、V3 设置往返和敏感字段排除 |
| SQLite schema 迁移 | `packages/comicnotes_database/test/schema_migration_test.dart` 共 11 项通过 |
| 完整质量检查 | `bash tools/check_comicnotes.sh` 通过。包测试 607 项通过，应用测试 1,012 项通过、5 项按既有条件跳过 |
| Python 发行工具 | `python3 -m unittest discover -s tools/release/tests -v` 共 36 项通过 |
| macOS 原生启动与 Keychain | 在现有独立试用 Bundle ID、临时资料目录和单次 Keychain 服务下运行 2 项。应用正式入口打开临时库，合成项写入、读取、替换、删除通过 |

原生试用测试验证单一构建的行为。跨构建凭据和正式 Bundle ID 的升级证据单独记录。

## Release 与 DMG

Beta A 从旧版 main 构建为 `0.1.0+1`。Beta B 从 `2f9262b39adfcb8a136d1c4895ccfc46439e49b9` 运行 `tools/release/build_macos_beta.py`，产物为 `Manjian-0.1.0+2-macOS-universal-candidate.dmg`。两者均走 `lib/main.dart`，保留 Bundle ID `com.example.comicnotes` 和原 Keychain service。

- A 的 Dart AOT SHA-256 为 `ca43c5086dc1785749649cf275b4dfa23a75e9ff7efb73a5ae783647dd493e8b`。
- B 的 Dart AOT SHA-256 为 `f7a38bad595450ed0e21ab6247c430a22f6c0693fd477d31d43720ee7c16d628`。
- B 的 DMG SHA-256 为 `8af5a0000b5f37e56e83d22eabdbde4a0b2a32e50a16e76944b348635c28fb2a`。`SHA256SUMS.txt` 校验 DMG 和构建清单均通过。

B 首次打包因 Xcode 为 Ad Hoc 签名注入 `get-task-allow` 被工具拒绝。关闭该次构建的 Xcode 基础权限注入后，保留项目 Release 所需的沙盒、用户所选文件读写、应用级书签、网络和照片权限。实际原生签名检查、全部 Mach-O 的 arm64/x86_64 架构、DMG 校验和只读挂载通过。打包内容检查未发现个人凭据 helper、私钥、书库或调试内核。B 未使用个人证书，也未获 Apple 公证；本机 `spctl` 拒绝结果已原样记录。系统安全策略没有调整。

## 隔离 macOS 实际覆盖升级

在没有宿主机目录挂载的 Apple Silicon macOS 15.6.1（24G90）虚拟机里，使用独立的普通用户和该用户自己的沙盒与登录钥匙串。分别只读挂载 A、B 的 DMG，将应用复制到同一个测试用户的「应用程序」位置。A 正常启动并建库后，使用 A 提交里的存储代码生成合成记录，再由 A 打开和正常退出。覆盖时保留该用户的资料目录，启动 B 后再次退出。两次读取的都是退出后的同一实际资料目录。

`audit_upgrade.py` 对照通过。58 张数据库表的原有行和 11 个原有持久文件保留，B 新增书库保护标记。样本包含两个卷册、受管 CBZ 和另一卷的离线下载、副本与来源关系、进度及完成状态、两条带稳定页锚点和整页 PNG 的笔记、系列及卷册备注、评分、短评、书架、手工封面、应用和阅读偏好、禁用的合成坚果云设置及下载队列。两端 `PRAGMA integrity_check` 均为 `ok`。两版均使用 schema 30，因此不同 schema 的历史迁移证据来自上述固定夹具及故障测试。

B 可继续阅读原受管漫画，从第 2 页翻到第 3 页并保存新整页笔记。再次退出并启动后，界面和 SQLite 均显示新进度，SQLite 保留原两条笔记和新正文，持久 PNG 由 2 个增加到 3 个。

临时移走隔离库的 SQLite 文件后，正式 B 显示已有资料但数据库缺失，停止启动。资料目录没有生成新的 SQLite 或附属文件。移回原库后，原库 SHA-256 一致，完整性检查通过，B 再次正常启动。快照写入失败、迁移事务回滚和未来 schema 保护由上述故障注入测试验证。

## Keychain 与外部授权

正式 A 在隔离登录钥匙串内创建了合成 Agent 项，Agent 开始监听本机回环地址，未鉴权请求返回 HTTP 401。换为正式 B 后，同一项仍在，创建及修改时间未变。B 未能读取并启用原 Agent，界面显示「已启用，服务未连接」及检查钥匙串和资料目录的提示。关闭再启用依旧无法启动，界面上的「撤销旧凭据」不可用。本地资料、已下载文件和来源关系在此期间保留。现有 Agent 入口不能处理这次签名切换的旧凭据重授，公开发行不能承诺 Ad Hoc 构建间免重授。未调整钥匙串访问控制。

使用 A 的原生选择器授权测试账户 Documents 下的临时目录，A 成功写入阅读进度同步文件。B 覆盖安装后保留该文件夹书签。在 B 退出时移走合成进度输出，重启后 B 无需重新选择目录即自动重建同名同内容的文件，外部 CBZ 的 SHA-256 也一致。本次没有使用 iCloud 账号，未测试撤销书签后的重新授权。

真实下载隔离属性下的首启、真实网盘账号重授与续期、Intel 运行及最低系统实测仍待验收。项目及继承代码的分发条件、实际依赖和图标声明、第三方网盘公开使用权限见 ACCEPTANCE.md。
