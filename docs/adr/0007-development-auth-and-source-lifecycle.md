# ADR 0007: Development authorization and durable source lifecycle

Date: 2026-11-01. Status: accepted; merged in PR #6 (`69b578bd24a4e081194c42eab6c272b02a29b72a`).

## Personal Mac extension (2026-11-01)

The owner may provision their own Baidu app identity in the existing login
Keychain service under `comicnotes/personal-baidu-app/v1`. The desktop app can
then authorize without process environment variables, including outside Debug.
This is a per-machine owner configuration, not a bundled developer Secret or a
public distribution authentication service. The existing `development:<clientId>`
profile identifier remains unchanged for account compatibility.

Startup reads are noninteractive and bounded. A user-triggered retry can request
macOS consent for the personal configuration and denied saved Baidu account
entries. Ad-hoc code signatures change on rebuild and can require renewed system
consent; the app does not broaden Keychain ACLs silently. The original Debug-only
environment path remains available and is never read by Profile/Release.

### Stable personal-Mac credential process

The local install script now reuses an immutable, locally certificate-signed
`ManjianCredentials` executable. A stable self-signed app certificate alone did
not survive the login Keychain partition check in the two-build smoke test.
The helper retains its cdhash across ordinary app updates, inherits the app
sandbox, and validates its live parent signature, exact app identifier, and
same leaf certificate before accepting a request. Requests and results travel
through anonymous stdin/stdout pipes, never command-line arguments or logs.
Existing entries require explicit user consent once for this new accessing
process; no ACL/partition bypass or system trust modification is performed.
Rebuilding the helper remains a deliberate credential-identity migration, not
part of routine app installation. This is a personal development workaround;
public distribution still needs an appropriate signing/authentication design.

## Historical original decision

Public distribution authentication is **not ready**. A desktop executable cannot
keep a shared developer Secret confidential (RFC 8252 §8.5). The production
composition root reads development configuration only in Debug and only after
`COMICNOTES_DEVELOPMENT_AUTH=1`. The process environment supplies
`BAIDU_CLIENT_ID`, `BAIDU_CLIENT_SECRET`, and explicitly chosen `BAIDU_SCOPE`.
There are no Secret defines, assets, plist entries, dotenv files or generated
sources. Release/Profile do not read that environment path. The account sheet
explains the disabled authorization entry; it never asks users for a Secret.
`BaiduTokenExchange` is the replacement boundary for a future approved issuer;
there is no pretend broker or assumed PKCE support.

Baidu's official SDK uses GET `/oauth/2.0/device/code` with
`response_type=device_code`, then GET `/oauth/2.0/token` with
`grant_type=device_token`, `code`, `client_id`, `client_secret`. Refresh uses
`grant_type=refresh_token`. The implementation follows those provider parameters,
not RFC 8628's grant string. OAuth origins are fixed to openapi.baidu.com; no
redirects. Error JSON is bounded and parsed even on non-2xx; error descriptions
and credential URLs never enter diagnostics. Verification URLs are HTTPS on
openapi.baidu.com, exact `/device` or `/oauth/2.0/device`, without query,
fragment or userinfo. Request interval comes from the response; slow_down adds
five seconds. Expiry starts when the device response arrives.

Provider identity comes from `/rest/2.0/xpan/nas?method=uinfo`, `uk`, stored as a
decimal string without floating-point conversion. Scope is supplied by the
developer according to their approved application configuration, not invented
as a read-only permission. Actual account/permission compatibility remains a
separate smoke test.

## Persistence and recovery

Schema v5 adds `source_accounts` with an explicit whitelist of non-sensitive
columns. Unique `(provider, account_id, auth_profile_id)` preserves SourceId
across reconnect. Credential references include product, provider, profile,
account and source; the former fixed `baidu-netdisk` ID is never auto-adopted.
Reauthorizing a source with another account is rejected before any write.

A token bundle is one versioned generic-password Keychain item. Native Security
APIs implement read/update/add/delete; the service is product-owned, no access
group, no iCloud synchronization, no plaintext fallback. The macOS login
Keychain is used with LAContext.interactionNotAllowed; locked/denied do not open
an authorization window. Bundle ID, signing identity and sandbox remain intact.
Both entitlements explicitly permit outgoing network connections. No Keychain
Sharing entitlement is added because there is no cross-application sharing.

Connect commits pending intent → Keychain bundle → configured → runtime.
Pending with no item is missing, never connected; pending with a valid bound
item can finish recovery. A short serial commit queue protects writes/deletes;
network refresh never holds it. Disconnect revokes runtime immediately, then
commits disabled/disconnecting + new generation → deletes only its item →
disconnected. Delete failure remains disabled and retries on restart. No
library entities or replicas are deleted; local disconnect is not remote grant
revocation. Old documents guard page access **outside** their block cache.

Refresh is single-flight per source, with independent waiter cancellation.
The safety window is capped at one quarter of the server TTL. Before a refresh
request, repair intent is persisted. A successful rotated bundle must reach
Keychain before publication. A failed write retains the new bundle in memory;
retry saves it without calling refresh again. A crash or lost response leaves
repairRequired and blocks replay of the old refresh token. Explicit invalid_client
is a configuration problem and preserves the old bundle. The documented token
response requires refresh_token; missing rotation fields are protocol failures,
not an excuse to guess reuse. A stale rejection only affects its revision.

Automatic reactive credential retry applies only to documented API errno
110/111, once. Generic CDN 401/403 only invalidate the rejected dlink generation,
with at most two Range attempts. A shared per-read budget caps credential refresh
at one, dlink renewal at one and all metadata/token/Range HTTP attempts at six. List pagination and device polling have their
own bounded budgets. CDN targets use an explicit conservative HTTPS host policy:
pcs.baidu.com, d.pcs.baidu.com and label-bound baidupcs.com subdomains. Unknown
hosts fail closed. Each redirect is revalidated, Authorization/Cookie are never
forwarded, and existing access_token query fields or fragments are rejected.
This allowlist is not a claim that all future CDN deployments are covered.

## Evidence and limitations

- [Official Baidu device-code SDK](https://github.com/baidu-netdisk/mcp/blob/main/src/baidu-netdisk/openapi_client/api/auth_api.py)
- [Baidu refresh response](https://openauth.baidu.com/doc/doc.html)
- [Baidu OAuth errors and access-token 110/111](https://openauth.baidu.com/doc/appendix.html)
- [Official SDK user identity](https://pkg.go.dev/github.com/baidu-netdisk/baidu-drive-sdk-go/baidudriver/api)
- [RFC 8252](https://www.rfc-editor.org/rfc/rfc8252.html), [RFC 8628](https://www.rfc-editor.org/rfc/rfc8628.html)
- [Apple Keychain services](https://developer.apple.com/documentation/security/keychain-services)
- [Flutter macOS entitlements](https://docs.flutter.dev/platform-integration/macos/building)

See the F3C validation record for actual test/build/host outcomes. No live
Baidu authorization is implied by fake exchange tests. The two storage systems
and remote rotation cannot form a single atomic transaction. Formal release
authentication, complete Sources browsing and downloads remain out of scope.
