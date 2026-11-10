# PR #49：Ad Hoc 更新后的 Agent 重授

基线：`550d94e2dcb4422104242026fdfe1f389cf21c99`。本次仅处理已实测的 Agent
旧凭据不可访问、无法重授问题及直接关联的备份恢复行为；不修改 Bundle ID、
Keychain service、原生 ACL、签名策略、网盘账号或 SQLite schema。

## 问题与证据边界

`VALIDATION.md` 中的 58 张表／11 个持久文件、schema 30→30 的真实升级与
外部目录书签结果保留。它们不是历史 schema 真机迁移、所有平台或本次修复的证明。
旧候选 `0.1.0+2` 没有包含本次修复，不能因为源码更新而继续把旧 DMG 当作新候选。

旧实现的两个确定问题：

- `app_dependencies.dart` 将 Agent 的读写固定到同一 Keychain account key。
  `ComicNotesKeychain.write` 先更新该项，只有不存在时才新增；同一项被拒绝时，
  重试更新并不是重授。
- 设置页仅在监听成功后允许“撤销旧凭据”。启动读取被拒绝时，重授入口本身不可用。
  关闭再启用仍会读取相同的旧项。

Apple TN3127 说明 Ad Hoc designated requirement 与具体构建绑定；相同 Bundle ID
不等于跨构建获得相同访问许可。这符合隔离实测，但不能由 Agent 的失败推断所有
网盘凭据都失败，也不能把一次钥匙串访问拒绝诊断成数据库丢失。
参考：<https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements>

## 本次代码调整

`AgentCredentialStore` 在没有新引用时保持旧 key 的只读兼容。新建／轮换时使用
新的随机 item key，写入并读回成功之后，才原子发布 `agent-credential-ref`。
该文件只含版本和随机标识，不含令牌。令牌仍只通过现有 Keychain 接口保存。
已有引用的凭据缺失、不可读或引用损坏时，不回退到旧凭据、不自动轮换。

设置页在服务未启动时提供“重新授权并启用”。确认后不读取、覆盖或删除受拒绝旧项，
为当前应用生成新凭据并启动监听。用户需要复制新 MCP 配置并重新连接客户端。
成功轮换后，当前服务不再接受旧令牌的新请求；已经开始执行的业务操作不承诺撤回。

钥匙串锁定／访问拒绝、端口占用与资料目录失败分别提供提示。新凭据写入或读回失败
不切换引用，已有健康服务的授权保持不变。启用标记原子保存；无法保存时关闭新监听。
用户取消确认时不修改凭据。普通启动不静默重新授权。

旧 Keychain 项保留，不通过宽松 ACL、共享私钥、关闭 Gatekeeper 或删除整个 service
解决问题。以后再次更换 Ad Hoc 构建仍可能需要重授；这不是跨版本免授权方案。

## 与完整备份恢复的关系

Agent 开关继续按 V3 备份合同保存。令牌及“当前使用哪个凭据”的引用属于设备授权
状态，不写入资料库备份；V1/V2/V3 格式不变，普通覆盖升级保留引用文件。

同机整库恢复后，从恢复前保留的目录沿用当前引用，不从旧备份倒退到已撤销的令牌。
若该可选引用损坏或不可读，写入明确的待重授标记，让书库恢复继续完成、Agent 保持
不可用，不能因 Agent 故障阻塞本地阅读，也不能悄悄退回旧令牌。旧版没有引用文件时
仍保持原有兼容路径。原目录和 Keychain 均不被清空。

引用不是凭据备份。整机资料／钥匙串丢失后不能靠它恢复 Token，仍需显式重授。

## 本轮验证状态

本次执行环境为 Linux，无 Dart/Flutter、macOS 或用户的本地 DMG。
已核对四份修改前文件的 Git blob SHA 与 `550d94e2` 一致，并通过 `git diff --check`。
新增下列 Dart 测试，但**尚未执行格式器、静态分析、Flutter 测试或原生验收**。
不得沿用前一轮的 607／1,012／36／2 项通过结果来证明本次补丁通过。

- `agent_credential_recovery_test.dart`：旧 key 兼容、拒绝后的显式重授、旧令牌 401、
  新令牌成功及重启、关闭再启用、写入／读回失败不切换、引用损坏、文件提交失败、
  单飞／销毁、停止状态的恢复按钮及取消。
- `agent_credential_backup_test.dart`：同机恢复不撤回当前授权、坏引用不阻塞书库恢复、
  旧版没有引用文件时的恢复合同。

本机仅需先检查这些改动和直接相关回归：

```sh
cd apps/comicnotes

dart format lib/features/automation/agent_credential_store.dart \
  lib/features/automation/agent_settings.dart \
  lib/features/automation/agent_settings_panel.dart \
  lib/app/app_dependencies.dart lib/features/backup/library_backup.dart \
  test/agent_credential_recovery_test.dart test/agent_credential_backup_test.dart \
  test/agent_settings_lifecycle_test.dart

flutter analyze lib/features/automation lib/app/app_dependencies.dart \
  lib/features/backup/library_backup.dart \
  test/agent_credential_recovery_test.dart test/agent_credential_backup_test.dart \
  test/agent_settings_lifecycle_test.dart

flutter test test/agent_credential_recovery_test.dart \
  test/agent_credential_backup_test.dart test/library_backup_test.dart \
  test/settings_page_test.dart test/agent_settings_lifecycle_test.dart
```

## 必须补验的原生步骤

使用原有发行脚本生成新的候选构建号，不能覆盖 `0.1.0+2` 的产物或清单。
在原来那种隔离账户中复现“旧版创建 Agent 项 → Ad Hoc 新版不能读取”，再安装
包含本次补丁的候选；不要测试开发者日常安装或个人钥匙串。

先在手动重授之前运行既有升级核验，确认书库、受管文件、来源关系和旧引用未变。
再点击“重新授权并启用”：新项写入和读回成功，旧项保持，旧配置新请求 401，
新配置可调用工具，重启后继续可用。关闭再开启应复用新项，不不断生成新令牌。
钥匙串不可用或拒绝时，应停止／提示，不产生匿名监听、不删除书库。

重授是用户主动变更，允许引用和启用标记按预期更新；不要把这些预期变化当作
普通升级的数据损失。再次核对其余库表／持久文件，及从旧备份恢复后仍选用当前引用。

本次没有更改网盘凭据写入路径，不代表真实网盘账号的跨构建重授已验收。
下载隔离属性下首启、目标平台实机及许可／服务授权关卡仍以 ACCEPTANCE.md 为准。
PR 保持草稿，不合并、不发布；Agent 阻塞项须在上述原生步骤通过后才能关闭。

## 继续复审：启动与停用边界（2026-11-10）

在 `59253af` 的重授实现上补充两项直接相关修复，不修改任何书库数据格式：

- 自动启动恢复只允许读取已有凭据。若旧 key 已不存在，即使保留或从备份恢复了
  `agent-enabled`，也停止并提示重授；不再因读取返回 `null` 就自动生成令牌。
  用户首次显式启用仍可创建凭据，已有可读凭据继续复用。
- 用户关闭接入时先停止监听、清除内存令牌，再保存关闭设置。删除启用标记失败时，
  本次服务也保持停止，并明确提示持久设置未保存、下次启动可能再次启用。
  不把这个失败报告为已经永久关闭，也不删除 Keychain 项。

另外，读取凭据期间退出应用后，不再继续创建新凭据。已开始执行的业务操作仍不
承诺撤回；不能据此宣称回滚到不含修复的旧应用也会遵守新引用或撤销规则。

新增 `agent_settings_lifecycle_test.dart` 的四个回归：缺失旧项的自动恢复必须等待
显式重授、首次显式启用及复用、关闭标记删除失败仍停服、待读取期间销毁不再写凭据。
关闭失败使用定向文件故障注入，不依赖以 root 运行时无效的 chmod 测试。

本次仍只有 Linux 代码复审、修改前 blob SHA 核对和差异空白检查；没有 Dart/Flutter
或原生运行结果，不能把新增测试算作通过。原生 Agent 重授阻塞仍待隔离 Mac 复验。
不需要重新执行此前与本次改动无关的全部验收；历史通过结果保留原来的适用范围。
