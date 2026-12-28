# 漫笺账号服务

此目录是独立的 Cloudflare Worker。仓库根目录的 `wrangler.jsonc` 继续负责说明网站。用户操作见[漫笺账号指南](../../docs/guide/data-and-sync.md#漫笺账号)。

## 云端漫画库

浏览器打开账号服务的 `/opds`，用漫笺账号登录后可浏览目录、筛选标题和作者、排序及查看卷册资料。网页只显示目录，阅读和下载请使用漫笺客户端。浏览器直接导航到 `/v1/opds/catalog` 时，未带授权且明确请求 HTML 的页面导航会跳转到 `/opds`。OPDS 客户端继续使用原 Atom 地址和 Bearer 认证。

网页会话令牌仅保留在页面内存中。退出时请求撤销当前会话，离开页面也会尝试撤销。网页不会请求正文或第三方封面。不要将私人网盘的直链当作公共分发服务，Worker 请求统计不包含设备直接从网盘读取的数据。

仅 `/v1/opds/file` 可将源站返回的 302 交给客户端。Worker 核对百度 HTTPS 文件节点和端口，并拒绝带用户信息、片段或凭据参数名的链接。合法签名参数保持原样。文件跳转及按页请求始终绕开共享缓存。

### 可选的系列和卷册封面

默认沿用原目录。先按照[源站接入说明](../../services/opds_pages/README.md#系列和卷册封面)安装源站目录和缩略图服务，为受信的 `/manjian-opds/showcase/` 下三个精确路径设置转发，再开启独立开关 `MANJIAN_OPDS_SHOWCASE=1`。部署时沿用 `--keep-vars`。需要回退时先将该开关设为 `0`，再撤下新增路由。此开关和 CBZ 和 EPUB 阅读图开关互不依赖。

启用后，普通的 `GET /v1/opds/catalog` 和 `GET /v1/opds/browse?path=…` 仍返回 OPDS 1.2 Atom，补充作者、简介和标准缩略图链接。分页等其他查询、文件读取和第三方 OPDS 地址保留原行为。封面使用同源 `GET /v1/opds/cover`，参数为系列相对目录 `series` 或卷册相对路径 `path`，二选一。卷册封面支持 CBZ、EPUB 和 PDF，PDF 只支持封面。每次取图核对 Bearer 会话，单独计入封面限流。默认向源站传服务密钥和从账号派生的独立缓存范围。响应只允许有界的 Atom 或 JPEG，不转发跳转、错误正文、Cookie 和凭据。

### 可选的 Cloudflare 目录和缩略图缓存

缓存默认关闭。只有所有已登录读者都能看同一份内置书库时才可开启。若以后按账号授权或展示个性化目录，先关闭此开关。每次请求都先限流并向账号服务核对当前会话。命中后仍返回 `Cache-Control: private, no-store`，请勿在公开路径上配置 CDN 强制缓存。Worker 回源时不携带读者身份，符合缓存条件的展示请求使用固定的书库作用域。阅读正文继续使用独立的账号范围。

只保存检查通过的 Atom 目录、书目信息和重新编码的 JPEG 缩略图，单项上限 2 MiB。目录中的导航、封面和获取链接只允许站内标准路径和参数。额外参数、外链、跳转、签名地址、错误、分段请求、整册、正文页面、个人资料和同步数据都不进入共享存储。任何存储后端都没有公开读取路由，也不会保存请求头和源站响应头。

#### 长期副本与自动更新

`workers.dev` 生产环境使用独立的 SQLite Durable Object。账号 Worker 的 `wrangler.jsonc` 保留原有 `ACCOUNTS` 和 v1 迁移，v2 加入专用的 `MANJIAN_OPDS_MIRROR_DB` 绑定和 `OpdsMirror` 类，无需 KV。确认源站的目录和缩略图路径均已就绪，保留 `MANJIAN_OPDS_ORIGIN_KEY` 密钥以及已有账号配置，添加以下运行变量。部署时使用 `--keep-vars` 保留远端设置。

```jsonc
{
  "vars": {
    "MANJIAN_OPDS_SHOWCASE": "1",
    "MANJIAN_OPDS_CACHE": "1",
    "MANJIAN_OPDS_MIRROR": "1",
    "MANJIAN_OPDS_CACHE_VERSION": "v1"
  }
}
```

默认服务地址为 `https://manjian-account.threeyang9.workers.dev`。使用自定义域名时用 `MANJIAN_OPDS_PUBLIC_ORIGIN` 指定 HTTPS 站点根地址。服务地址、`MANJIAN_OPDS_ORIGIN`、展示模式和版本共同决定副本的隔离范围。后台只访问指定的 Oracle 源站，经已有服务密钥读取 OpenList 生成的目录。Worker 不需要 OpenList 凭据。

- [定时触发器](https://developers.cloudflare.com/workers/configuration/cron-triggers/)每 15 分钟检查根目录。同步优先按层读取目录，再预取系列封面和卷册封面。支持目录与卷册混排。每批最多 8 次源站请求，串行执行，间隔至少 250 毫秒。尚有待处理项时由对象在一分钟后安排下一批。首次读取也能直接补齐已登记的条目。
- 目录中条目的修订时间、文件长度、链接、作者、出版社、语言和简介都参与比对。忽略每次请求自动变化的目录生成时间。未变化时不重写目录或封面。修改会触发相关条目重新检查。分目录还会按一小时的间隔复核，已保存的缩略图按七天的间隔复核。以上是复核间隔，非固定过期时间。
- 仅含子目录的系列暂缺封面时，普通请求会按自然顺序从已保存的子系列和卷册中选取可用缩略图，最多向下两层、读取五份目录。只复用当前分支已经校验的 JPEG，不另存父级副本。子图换版或下架后立即重新选择。同级有卷册时仍由源站决定封面。手动刷新和后台复核继续检查原系列封面。
- 目录成功移除某项时，在同一笔事务删除对应子树和缩略图，七天内仅保留路径摘要以拒绝旧链接，重新上架时恢复。网络故障、错误正文或源站忙时保留上次通过校验的副本。后台拒绝存储非预期格式。正文按页渲染与下载跳转仍直接回源。
- 用测试账号连续读取目录和封面，响应头 `X-Manjian-OPDS-Cache-Backend` 应为 `DurableObject`。`X-Manjian-OPDS-Cache` 可为 `MISS`（首次写入）、`HIT`（复用）、`REFRESH`（主动刷新）或 `BYPASS`（未写入）。客户端以 `Cache-Control: no-cache` 请求最新条目，以 `no-store` 绕过缓存。未登录或已撤销的令牌必须返回 401 且不含缓存诊断。
- 权限变更或需要立即绕开旧内容时，将 `MANJIAN_OPDS_CACHE` 设为 `0` 并使配置生效，停止后台同步和读取副本。重新启用时换用从未用过的 `MANJIAN_OPDS_CACHE_VERSION`，允许 1 至 64 位英文字母、数字、下划线或连字符，默认 `1`。换版本只隔离旧对象，不删除其数据。日常增删改通过增量同步完成，避免反复换版本。

#### 可选的短期缓存

关闭长期副本并保留 `MANJIAN_OPDS_CACHE=1` 时，`/v1/opds/catalog` 和 `/v1/opds/browse?path=…` 最长保存 5 分钟，`/v1/opds/cover?series=…` 和 `/v1/opds/cover?path=…` 最长保存 24 小时。此模式不执行后台同步。封面需另开 `MANJIAN_OPDS_SHOWCASE=1`。

有专用 KV 时可以在账号 Worker 配置中加入 `"kv_namespaces": [{"binding": "MANJIAN_OPDS_CACHE_KV", "id": "<专用 KV 命名空间 ID>"}]`。绑定后只用 KV，测试与生产分开。KV 有[写入速率限制](https://developers.cloudflare.com/kv/api/write-key-value-pairs/)和[跨地区更新延迟](https://developers.cloudflare.com/kv/concepts/how-kv-works/)。未绑定时使用[命名 Cache API](https://developers.cloudflare.com/workers/runtime-apis/cache/)，不同机房各自预热，注意该接口在 [workers.dev 域名可能无效](https://developers.cloudflare.com/r2/examples/cache-api/)。这两种后端的诊断名称分别为 `KV` 和 `CacheAPI`。在本目录执行 `npm test` 可通过 Miniflare 和模拟源站验证三种模式。

### 可选的 CBZ 和 EPUB 阅读图

先配置受信源站的 `/manjian-opds/page`，确认只有通过服务密钥验证的请求才能获取图片。账号 Worker 使用现有 `MANJIAN_OPDS_ORIGIN` 和 `MANJIAN_OPDS_ORIGIN_KEY`。仅在 `MANJIAN_OPDS_PAGES=1` 时，内置书库 CBZ 和 EPUB 的文件跳转会附带 `X-Manjian-Page-Widths: 800,1024`。撤下开关后不再宣告能力，按页接口返回 404，原文件仍通过原来的文件入口打开或整册下载。

源站安装和资源边界见[独立按页服务](../../services/opds_pages/README.md)。部署命令使用 `--keep-vars` 保留已设置的远端开关。需要明确更改时，在获准部署的命令上追加 `--var MANJIAN_OPDS_PAGES:1` 或 `--var MANJIAN_OPDS_PAGES:0`。回退时先停止宣告，再移除源站专用路由。已打开的卷册如果仍使用旧能力，可以切换为「原图」或关闭后重新打开。

- `GET /v1/opds/page` 需要 Bearer 会话。查询参数只允许相对路径 `path`、ZIP 中央目录序号 `entry`（从零开始）、宽度上限 `width`（800 或 1024）、条目原始字节数 `size`、十进制 CRC32 `crc` 及整册字节数 `length`，每个参数出现一次。用 `If-Match` 传入打开卷册时获得的原始强 ETag 或百度直链的 32 位十六进制标签。版本不符返回 412。
- 客户端可以用一个 `X-Manjian-Next-Entry` 请求头提示下一阅读页。格式为 `entry,size,crc`，例如 `17,152000,30411908`。三项只接受十进制非负整数，不带空格或多余前导零。序号范围 0 至 65534，必须与当前页不同。原始大小 1 至 2097152 字节，CRC32 范围 0 至 4294967295。重复或非法的提示返回 400。阅读顺序可能与 ZIP 条目顺序不同，因此序号可以不连续。提示复用当前卷册、宽度和版本，不能指定另一条路径或改变权限范围。
- 每张图都先检查会话。限流沿用 `SYNC_GATE` 并使用独立的阅读计数键。Worker 只向源站传服务密钥、由账号标识派生的缓存范围、版本条件、编码要求和校验过的下一页提示。账号令牌、Cookie、客户端指定的范围标识和流量计数不转发。源站按权限范围、修订、条目和尺寸隔离缓存。按页子请求[绕开共享缓存](https://developers.cloudflare.com/workers/examples/cache-using-fetch/)，响应使用 `private, no-store`，不得配置公开缓存规则。
- 成功时返回 JPEG 或 PNG，最大 16 MiB，附带原文件 `ETag` 和 `Content-Length`。拒绝跳转、部分响应和无界正文。验收只记录匿名计数和耗时，避免记录路径、请求头或图片内容。

仅按页响应提供以下状态。除缓存状态外，其余字段均为可选，缺失不能当作零。

| 响应头 | 含义 |
| --- | --- |
| `X-Manjian-Page-Cache` | `hit` 表示缓存命中，`miss` 表示按需生成，`ahead` 表示已提前生成，`joined` 表示等待正在生成的预取任务。 |
| `X-Manjian-Page-Ahead` | 下一页提示的处理结果，`queued` 为已排队，`skipped` 为跳过，`none` 为无提示。 |
| `X-Manjian-Source-Reused` | 此次取源是否复用连接，`1` 表示复用，`0` 表示未复用。 |
| `X-Manjian-Source-Bytes` | 本次请求取源正文的字节数。 |
| `X-Manjian-Volume-Bytes` | 同一账号、卷册、版本和宽度在源站计数周期内的累计取源字节数，包含已结算的后台和取消任务。比较同一周期内的增量，不要逐页相加或与单次取源计数叠加。 |

两个字节计数均须为 0 至 9007199254740991 的十进制整数。统计额外预取开销时，应考虑尚未结算的任务和计数周期重置。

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
npx wrangler deploy --keep-vars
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

- 同一个 [SQLite Durable Object](https://developers.cloudflare.com/durable-objects/api/sqlite-storage-api/) 处理邀请核销、账号、会话、进度与书库快照。小规模邀请制部署选择单一实例以简化唯一性及原子操作。扩大规模前需复核单实例吞吐、CPU、存储和费用。
- 用户名为 3 到 32 位 ASCII 字母、数字、下划线或连字符，首位为字母或数字，统一存为小写。密码通过 HTTPS 提交，服务端做 NFC 规范化，使用 scrypt（N=16384、r=8、p=5）和 16 字节随机盐，仅保存校验值与盐。未绑定邮箱的账号无法自助找回密码。
- 设备仅把 32 字节随机会话令牌、自动同步选择及用于判断偏好变化的摘要放入系统凭据库。服务端只存令牌摘要，有效期 30 天，一个账号最多保留 12 个会话。服务端会话过期即拒绝访问，新建会话时清理过期记录。注销账号会级联删除活跃数据库内的会话、进度和书库快照，已核销邀请码保持失效。Cloudflare 的恢复历史由平台策略管理。
- Worker 使用[限流绑定](https://developers.cloudflare.com/workers/runtime-apis/bindings/rate-limit/)，身份请求与进度请求分开计数。连续输错密码还会触发账号冷却。不要在网关、调试输出或错误报告中记录请求体、Authorization 或原始返回值。
- `POST /v1/register`、`POST /v1/login` 建立会话。会话管理、进度和邮箱绑定使用 Bearer 认证。`GET /v1/session` 验证会话，`POST /v1/logout` 撤销本机会话，`POST /v1/delete` 需要密码。请求体仅接受 JSON。
- `GET /v1/progress` 返回有序的 `rows` 和下一页游标 `next`。用 `?after=<id>` 继续，直到 `next` 为 null。`POST /v1/progress` 仅接收 `rows`。每行仅含按账号限定的版本摘要 `id`、从 0 开始的 `page`、布尔值 `completed` 与 UTC 微秒时间戳 `updated`。每批最多 500 条、96 KiB，每账号上限 20,000 条，按时间、读完状态、页码依次比较。服务端可以读取这四个字段。
- 客户端先完整拉取并校验，再合并已有且能唯一匹配的本地版本，仅上传有差异的进度。不同分页独立提交，中断后重试可收敛。隐私状态不可读时停止合并和上传。作品从书库移除或改为私密不会删除已同步的云端行。

## 书库同步与免费额度估算

手动确认或单独开启资料自动同步后，客户端以 Bearer 会话访问 `GET /v1/library`，合并后如内容变化再向同一路径 POST `{revision,payload}`。每账号只存最新一版。版本不符返回 409，客户端需重新拉取合并。payload 为 gzip 后的 Base64，最多 4 MiB 文本（压缩后 3 MiB，分成至多四行，事务内更新），客户端原始 JSON 上限 16 MiB。服务端检查编码外形，内容由客户端解压校验。数据库超过 700 MB 时拒绝新的快照写入，为进度和账号操作留空间。保护线无法限制其他业务的用量。

客户端可以在 GET 中发送 `X-Manjian-Library: splice-v1` 协商增量传输。若已缓存同一会话下的完整快照，附带已确认的修订号，例如 `X-Manjian-Library: splice-v1/12`。仅在响应明确包含 `patch: "splice-v1"`、修订号相同且 `payload` 为 null 时，复用该快照。旧服务忽略请求头，返回原有的两个字段，客户端仍读写整包。

客户端还可以附带 `X-Manjian-Library-Prefix: <长度>/<摘要>`。长度以 Base64 字符计，取压缩书目段可完整编码的四字符组，摘要是这段文本的 SHA-256 小写十六进制值。修订号未变时只查版本。修订号增加时，若前缀超过 192 个字符且摘要吻合，服务端返回 `{revision,patch,prefixLength,suffix,digest}`。客户端将已确认的前缀和新尾部拼接，校验完整长度、编码和全文摘要后再合并。前缀不匹配或服务仅支持增量上传时，继续接收整包。服务端无需保留旧快照。

确认服务支持后，小幅修改可向同一路径 POST `{revision,patch,start,end,replacement,digest}`。`patch` 是 `"splice-v1"`，`[start,end)` 是原 Base64 文本中从零开始的字符区间，`digest` 是替换后完整 Base64 文本的 SHA-256 小写十六进制摘要。服务端在同一事务中核对修订号、重建快照并检查编码、容量和摘要，只保存完整结果。修订或摘要不符时返回 `libraryConflict`，需要重新拉取。客户端不会在写入结果不明时自动改发整包。现有数据库和旧客户端可继续读写。

新版支持读取 v1 快照，上传 v2 后旧版客户端会停止资料合并。自动同步选择绑定资料范围版本。v2 新增词条、人工纠正、章节、链接、受支持来源的账号配置与文件引用，不含隐私空间配置或笔记图片。

`POST /v1/covers` 在同一账号及书库版本下校验封面清单、读写二进制封面。按 SHA-256 去重，提交完整清单时回收不再引用的封面，账号删除时级联清理。单张 1 MiB，每账号 512 张、24 MiB，数据库达到 480 MB 时拒绝新增封面。容量按实际占用共享，不能承诺每人同时用满。没有新增 D1、R2 或百度网盘后端。

按 [Workers 免费限制](https://developers.cloudflare.com/workers/platform/limits/)、[Durable Objects 定价](https://developers.cloudflare.com/durable-objects/platform/pricing/)和[单实例限制](https://developers.cloudflare.com/durable-objects/platform/limits/)估算，Workers 和 DO 各有每日 10 万次请求，DO 每日 13000 GB-s、SQLite 每日读 500 万行、写 10 万行，账号共 5 GB，当前单实例上限 1 GB。免费额度共享，触顶可能中断服务。维持邀请制，扩容前核对实际套餐、用量及最新限制。

- 预留一半读额度。按每位日活用户每天拉取进度 20 次、每次 300 行估算，250 万 ÷ 6000 约为 417 人。若每天拉取 100 次，约为 83 人。尚未扣除会话、索引和其他查询，不能作为承诺容量。
- 以全库 480 MB 封面保护线估算，若平均每人压缩快照 256 KiB、封面共 2 MiB，计入 Base64 后约容纳 196 个账号。若每人同时用满 3 MiB 快照和 24 MiB 封面，则约 16 个账号。两者都未扣除进度、数据库页、索引与其他数据。建议在数据库到达 350 MB 前复核实际增长和迁移方案。不要将用户资料自动转存至私人网盘。
