# 漫笺同步与备份格式

## 已发布的读取范围

| 数据 | V1 格式 | 兼容要求 |
| --- | --- | --- |
| 坚果云同步 | 所选目录下 `Manjian Sync/manjian-progress-<设备 UUID>.json`。UTF-8 JSON，包含 `version`、`notes`、`reading`、`accounts`。 | 每份快照先完整校验。任何快照无法识别时，此轮暂停合并和发布，保留云端快照和本机数据。 |
| 笔记与截图 | `notes` 使用 `manjian-notes-sync` V1，包含 `records`、`deleted`。截图位于 `images/<SHA-256>.png`。 | 原笔记 ID、锚点、正文、标签和删除记录保留。截图按摘要核对，声明了截图的笔记在文件可用后恢复。 |
| 阅读进度与书库 | iCloud 独立快照和坚果云 `reading` 共用 V1 编解码器。`progress` 按格式、内容指纹、页数标识同一版本，进度行还包含从零开始的页码、读完状态和时间。旧 iCloud 快照允许省略 `library` 与 `libraryDeleted`。 | 只读迁移继续读取 V1。校验失败时跳过整份 iCloud 快照，本机对应的旧快照保留原字节。已迁入书库的记录可再发布到坚果云。 |
| 来源账号 | `accounts` 中各行使用 `provider`、`accountId`、`authProfileId`、`displayName`。 | 新设备建立待授权配置。密码、令牌、App Secret 与 Keychain 引用留在设备本机。 |
| 独立笔记备份 | `manjian-notes-backup` V1。 | 支持已发布的 V1，包括未保存来源系列 ID 的早期备份。恢复前核对记录和附件，遇到未知版本保留本机数据。 |
| 完整资料库备份 | `manjian-library-backup` V1，以 SHA-256 列出 SQLite 和附带文件。SQLite `user_version` 独立于清单版本。 | 已发布的 SQLite v7 备份可以经迁移恢复。先核对备份和暂存文件，再替换目录，保留恢复前的资料库。 |

同步时间以 ISO 8601 记录，写出时统一为 UTC。书库和笔记的永久删除记录保留对应的身份，迁移及合并时一起传递，避免旧快照恢复已删除数据。坚果云先发布截图，再发布当前设备的快照。首次发布使用 WebDAV 暂存文件和同目录 `MOVE`。更新已有快照时使用同一路径的 `PUT`，因为坚果云会拒绝 `MOVE` 覆盖已有文件。

## 格式变更规则

- 保留已发布版本的读取器和固定样本。同步协议、备份清单和 SQLite 版本各自管理。依靠明确的版本分派转换到当前内部模型。
- 改变字段、类型、含义或标识规则时提升对应的格式版本，并覆盖旧版数据读取和新旧客户端混用。对无法识别的版本和字段停止合并及覆盖。未通过验证的文件保留以便重试或使用支持该版本的应用恢复。
- 固定样本从已发布格式保存，禁止用本次变更后的写入器重新生成来通过测试。涉及同步格式的变更应验证旧样本经实际入口读取后，笔记、原路径、进度、账号配置、截图和删除记录仍可恢复。反向用例须验证未知版本或损坏内容保留原文件和已有数据。
- 涉及本地资料库升级时验证旧 SQLite 及备份恢复。涉及换格式发布时验证失败重试可继续使用上一次发布的快照。

固定样本和失败路径见 `nutstore_sync_test.dart`、`reading_progress_sync_test.dart`、`icloud_library_sync_test.dart`、`note_backup_test.dart` 和 `library_backup_test.dart`。
