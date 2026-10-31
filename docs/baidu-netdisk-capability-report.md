# Baidu Netdisk Capability Report

Date: 2026-10-31

Scope: F3A capability spike for the first real Remote Source. This report
covers the currently available official Baidu Netdisk connector surface and a
real authenticated account. No files were downloaded or modified.

## Account And API Probe

The authenticated account probe succeeded:

- Baidu account: `threeyang9`
- `user_info`: success (`errno: 0`)
- Root listing: success (`errno: 0`)
- Nested directory listing: success (`errno: 0`)
- Filename search for `cbz`: success (`errno: 0`)
- File metadata lookup for a CBZ: success (`errno: 0`)

The account contains CBZ candidates, including files with non-zero sizes and
metadata containing `fsid`, `path`, `size`, and `md5`.

## Capability Matrix

| Capability | Result | Evidence |
| --- | --- | --- |
| OAuth/account context | Available | Authenticated `user_info` returned `threeyang9`. |
| Browse/list | Yes | Root and nested directory listings returned successfully. |
| File metadata/stat | Yes | CBZ metadata returned name, size, fsid, path, and md5. |
| Opaque file identity | Yes | `fsid` is available and is suitable for an adapter-owned locator. |
| Download link (`dlink`) | Unverified | The current official connector exposes metadata but no dlink/download operation. |
| HTTP Range / `206 Partial Content` | Unverified | No dlink was available for a real HTTP request. |
| Redirect behavior | Unverified | No dlink was available for a redirect-chain probe. |
| Cancellation | Unverified | No adapter HTTP request was made. |
| dlink expiry/refresh | Unverified | No dlink lifecycle was exposed by the connector. |

## Decision

```text
randomAccess = UNVERIFIED
```

This is a capability gate, not a claim that Baidu dlinks do or do not support
Range requests. The current evidence proves browse and metadata access only.
Declaring `randomAccess = YES` would require a real dlink request with:

```http
GET <dlink>
User-Agent: pan.baidu.com
Range: bytes=0-1023
```

and a second request for the final 64 KiB of a real CBZ. The adapter must record
the status code, `Content-Range`, `Content-Length`, `Accept-Ranges`, and the
full redirect chain. Until that probe is possible, the safe product contract
is:

```text
browse       = yes
stat         = yes
randomAccess = not yet enabled
download     = not yet enabled by this adapter
```

## Locator Recommendation

The adapter should represent a file with an opaque `SourceLocator` containing
the Baidu `fsid`, for example:

```text
file:<fs_id>
```

The path and display name remain listing metadata. They must not be the sole
replica identity because a user can rename or move a file without changing its
`fsid`. The Baidu `md5` or other revision-like metadata may be retained as a
source revision, but it must not replace ComicNotes document fingerprints.

## Next Gate

Before F3B implements `BaiduRandomAccessDataSource`, obtain an official dlink
through the approved Baidu API/authentication flow and rerun the Range probe.
If the probe reliably returns `206` with a valid `Content-Range`, implement
`BaiduNetdiskStorageSource` with random access and the existing range cache.
If it does not, implement browse/stat plus an explicit download capability and
route the file through a managed-local replica in F4.

No private APIs, BDUSS/cookie scraping, third-party direct-link parsers, or
rate-limit workarounds are part of this spike.
