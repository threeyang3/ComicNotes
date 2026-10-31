# Baidu Netdisk Capability Report

Date: 2026-10-31

Scope: F3A capability spike for the first real Remote Source. This report
covers the currently available official Baidu Netdisk connector surface and a
real authenticated account. No files were downloaded or modified.

## Account And API Probe

The authenticated test-account probe succeeded:

- `user_info`: success (`errno: 0`)
- Root listing: success (`errno: 0`)
- Nested directory listing: success (`errno: 0`)
- Filename search for `cbz`: success (`errno: 0`)
- File metadata lookup for a CBZ: success (`errno: 0`)

The account contains CBZ candidates, including files with non-zero sizes and
metadata containing `fsid`, `path`, `size`, and `md5`.

## Capability Matrix

| Capability | Platform/API | This probe |
| --- | --- | --- |
| Authenticated API access | Available | Verified with `user_info`. |
| OAuth authorization flow | Available in the official SDK/API | Unverified by this probe. |
| Refresh-token lifecycle | Available in the official SDK/API | Unverified by this probe. |
| Browse/list | Available | Verified for root and nested directories. |
| File metadata/stat | Available | Verified for CBZ metadata. |
| Download link (`dlink`) | Available through the official download/meta flow | Unverified; the current connector does not expose it. |
| Download | Available through the official download flow | Unverified. |
| HTTP Range / `206 Partial Content` | Undocumented/unknown | Unverified; no dlink was available. |
| Redirect behavior | Depends on the CDN response | Unverified; no dlink was available. |
| Cancellation | Adapter/client behavior | Unverified; no HTTP request was made. |
| dlink expiry/refresh | Temporary-link lifecycle | Unverified; no dlink was available. |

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

The adapter should represent a file with an opaque `SourceLocator` using the
Baidu `fsid` as the preferred identity candidate, for example:

```text
file:<fs_id>
```

The path and display name remain listing metadata. They should not be the sole
replica identity. This report has not yet verified that rename and move
preserve `fsid`, so that stability remains an explicit F3A.1 probe. The Baidu
`md5` or other revision-like metadata may be retained as a source revision,
but it must not replace ComicNotes document fingerprints.

## Next Gate

Before F3B implements `BaiduRandomAccessDataSource`, obtain an official dlink
through the approved Baidu API/authentication flow and run the disposable-file
identity probe plus the Range probe. The probe tooling lives under
`tools/baidu_probe/` and reads credentials only from environment variables.
If the probe reliably returns `206` with a valid `Content-Range`, implement
`BaiduNetdiskStorageSource` with random access and the existing range cache.
If it does not, implement browse/stat plus an explicit download capability and
route the file through a managed-local replica in F4.

No private APIs, BDUSS/cookie scraping, third-party direct-link parsers, or
rate-limit workarounds are part of this spike.
