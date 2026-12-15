# 漫笺账号服务

此目录是独立的 Cloudflare Worker。仓库根目录的 `wrangler.jsonc` 继续负责说明网站。用户操作见[漫笺账号指南](../../docs/guide/data-and-sync.md#漫笺账号)。

## 部署与维护

使用 Node.js 22.13 以上版本，在本目录执行本地检查。测试使用内存 SQLite 和本机 workerd，使用模拟账号，不读取日常资料库。

```sh
npm ci
npm test
npm run check
```

部署前确认目标 Cloudflare 账号和 `wrangler.jsonc` 中的服务名、限流命名空间及迁移。新实例按配置创建启用 SQLite 的 Durable Object 类。保持类名、命名空间和 `invite-directory-v1` 名称稳定，以免连到空库。数据结构变更需要兼容已有数据库。得到部署授权后执行下列命令。

```sh
npx wrangler whoami
npx wrangler deploy
```

部署后检查 HTTPS 域名下的 `/health` 和 `/v1/options`。默认分别返回 `{"api":1,"registration":"invite"}` 和 `{"emailEnabled":false,"inviteRequired":true}`。客户端默认使用项目运营的邀请制服务。自行部署时，通过 Flutter 构建参数 `--dart-define=MANJIAN_ACCOUNT_ORIGIN=https://你的服务域名` 指向自己的纯 HTTPS 源，传入空值可隐藏账号入口。其他域名无法读取原服务的本机会话。

## 邀请码

初次部署时注册关闭。需要开放一批名额时，运行下列命令，将输出文件放在仓库外的个人目录。每个邀请码只能注册一次，14 天到期。文件包含可用的原始邀请码，请单独保管，避免提交、贴到日志或上传到公开位置。

```sh
mkdir -p "$HOME/.config/manjian"
node issue-invites.mjs --replace "$HOME/.config/manjian/invitations-$(date +%Y%m%d-%H%M%S).txt" 5
```

**每次成功执行都会让上批尚未使用的邀请码失效。** 命令拒绝覆盖已有文件，仅通过标准输入把邀请码摘要及有效期写入 Worker Secret `INVITE_HASHES`。等待 Wrangler 确认成功后再分发。在邀请模式下可用 `npx wrangler secret delete INVITE_HASHES` 停止新注册。这不会删除已有账号。有效期截止时间使用 UTC。

线上验收会创建并删除一个临时账号，消耗文件中的一个邀请码。提供一份只含单个专用码的临时文件，勿使用真实用户密码。用来验收的书库都在内存中。测试逐项验证旧会话失效、重用邀请码被拒、两端进度合并、注销后无法重新登录。常规回归不调用真实服务。

```sh
cd ../../apps/comicnotes
MANJIAN_TEST_ACCOUNT_ORIGIN=https://你的服务域名 \
MANJIAN_TEST_INVITE_FILE=/专用临时目录/单个验收码.txt \
flutter test --no-pub tool/cloud_account_live_test.dart
```

## 可选的邮箱验证

默认保留用户名、密码、一次性邀请码注册。设备管理独立于邮件功能。Worker 自行验证账号和管理会话，只有发送验证码时才向 Brevo 提交收件地址、发件人和纯文本邮件。无需调整已有数据库、邀请码或客户端地址。

1. 按 [Brevo 事务邮件指南](https://developers.brevo.com/docs/send-a-transactional-email) 准备 API 密钥与已验证发件地址。发送验证码前检查[事务邮件保留设置](https://help.brevo.com/hc/en-us/articles/4415743225746-Configure-a-custom-retention-period-for-your-transactional-logs-and-email-previews)，选择不保存邮件预览并限制日志留存期。
2. 在本目录执行 `npx wrangler secret list` 核对 [Worker Secrets](https://developers.cloudflare.com/workers/configuration/secrets/)。仅当没有 `EMAIL_CODE_SECRET` 时，运行下面的第一条命令生成独立随机密钥。更换它会使待验证的邮件失效。后两项按 Wrangler 提示在本机输入。不要把密钥填入代码、聊天、命令参数或 Flutter 构建配置。

   ```sh
   node -e 'process.stdout.write(require("node:crypto").randomBytes(32).toString("hex"))' | npx wrangler secret put EMAIL_CODE_SECRET
   npx wrangler secret put BREVO_SENDER_EMAIL
   npx wrangler secret put BREVO_API_KEY
   ```

3. 三项配置齐备后，检查 `GET /v1/options` 返回 `{"emailEnabled":true,"inviteRequired":true}`。重新打开新版客户端面板，在专用账号上验证绑定、投递和重设密码。配置就绪仅表示入口可见，实际送达仍取决于服务商和收件方。撤下 `BREVO_API_KEY` 可暂停发信，保留用户名和已绑定邮箱的密码登录。

启用邮箱后仍需邀请码。只有显式设置 `REGISTRATION_MODE` 为 `open` 且邮件配置齐备，服务端才允许无邀请码注册，此时必须验证邮箱。邮件配置缺失或模式未知时回到邀请制。公开注册前还需评估滥用防护与发送配额。

### 验证码和会话

- `POST /v1/email/code` 接收邮箱和用途。注册须校验有效邀请，绑定须同时提供当前会话和密码。登录与重设对未知邮箱也返回相同的受理结果。请求成功不代表投递成功。发信只认 Brevo 的 201 和有效消息 ID，禁止跟随重定向，超时或失败即废弃验证码。
- 6 位数字码仅适用于本次用途及关联的邀请、账号或会话，10 分钟到期，最多试错 5 次。相同邮箱和用途重发后旧码失效。数据库只保存待验证邮箱和验证码的带密钥摘要、随机数与必要状态。限制每个地址每 60 秒一次、每小时 5 次，每个账号或邀请每小时 10 次，全服务滚动 24 小时上限 270 次。过期记录在后续发码时清理。
- `POST /v1/email/login` 使用验证码登录。`POST /v1/email/reset` 验证后重设密码并撤销全部会话。`POST /v1/email/bind` 需要当前会话、密码与新邮箱验证码，成功后撤销其他会话。已验证的邮箱小写保存，一个地址只能绑定一个账号。
- 登录后用 `GET /v1/security` 获取绑定邮箱和会话列表。平台名称只记录客户端自报的系统类型，旧会话可能显示为未知设备。用 `POST /v1/devices/revoke` 撤销本账号其他会话。设备标识不能用作登录凭据。

## 存储和同步协议

- 同一个 [SQLite Durable Object](https://developers.cloudflare.com/durable-objects/api/sqlite-storage-api/) 处理邀请核销、账号、会话和进度。小规模邀请制部署选择单一实例以简化唯一性及原子操作。扩大规模前需复核单实例吞吐、CPU、存储和费用。
- 用户名为 3 到 32 位 ASCII 字母、数字、下划线或连字符，首位为字母或数字，统一存为小写。密码通过 HTTPS 提交，服务端做 NFC 规范化，使用 scrypt（N=16384、r=8、p=5）和 16 字节随机盐，仅保存校验值与盐。未绑定邮箱的账号无法自助找回密码。
- 设备仅把 32 字节随机会话令牌及自动同步选择放入系统凭据库。服务端只存令牌摘要，有效期 30 天，一个账号最多保留 12 个会话。服务端会话过期即拒绝访问，新建会话时清理过期记录。注销账号会级联删除活跃数据库内的会话和进度，已核销邀请码保持失效。Cloudflare 的恢复历史由平台策略管理。
- Worker 使用[限流绑定](https://developers.cloudflare.com/workers/runtime-apis/bindings/rate-limit/)，身份请求与进度请求分开计数。连续输错密码还会触发账号冷却。不要在网关、调试输出或错误报告中记录请求体、Authorization 或原始返回值。
- `POST /v1/register`、`POST /v1/login` 建立会话。会话管理、进度和邮箱绑定使用 Bearer 认证。`GET /v1/session` 验证会话，`POST /v1/logout` 撤销本机会话，`POST /v1/delete` 需要密码。请求体仅接受 JSON。
- `GET /v1/progress` 返回有序的 `rows` 和下一页游标 `next`。用 `?after=<id>` 继续，直到 `next` 为 null。`POST /v1/progress` 仅接收 `rows`。每行仅含按账号限定的版本摘要 `id`、从 0 开始的 `page`、布尔值 `completed` 与 UTC 微秒时间戳 `updated`。每批最多 500 条、96 KiB，每账号上限 20,000 条，按时间、读完状态、页码依次比较。服务端可以读取这四个字段。
- 客户端先完整拉取并校验，再合并已有且能唯一匹配的本地版本，仅上传有差异的进度。不同分页独立提交，中断后重试可收敛。隐私状态不可读时停止合并和上传。作品从书库移除或改为私密不会删除已同步的云端行。

### 维护者本机一键邀请

一键签发只给配置了专用签发密钥的维护者使用。仅新配置
`LOCAL_INVITE_KEY` 后才生效，不需要改动或读取 `INVITE_HASHES`，没有新增公网管理入口。
密钥应为独立的 32 字节随机值（64 位小写十六进制），不要复用 Token 或邮件密钥。
维护者本机把同一密钥保存为仅自己可读写的
`~/.config/manjian/local-invite-signing-key`（权限 0600）。
在已验证账户 Worker 版本以及对应密钥生效后，执行
`node copy-local-invite.mjs` 会把邀请文案复制到 macOS 剪贴板，不显示原码。
在 Worker 中撤下该专用密钥可让尚未使用的本机签发码失效，不修改旧式邀请码。
签发码今天起 14 个日历日内到期（UTC），同一码不因再次签发而提前失效。
