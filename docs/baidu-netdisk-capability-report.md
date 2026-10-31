# Baidu Netdisk Capability Report

Date: 2026-11-01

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
| Download link (`dlink`) | Available through the official download/meta flow | Verified through `filemetas → dlink`. |
| Download | Available through the official download flow | Partial reads verified; full download was not attempted. |
| HTTP Range / `206 Partial Content` | Undocumented/unknown | Verified across 12 multi-position, multi-size requests. |
| Redirect behavior | Depends on the CDN response | Observed during the authenticated dlink probe. |
| Cancellation | Adapter/client behavior | Unverified; not exercised by this probe. |
| dlink expiry/refresh | Temporary-link lifecycle | Unverified; expiry was not exercised. |

## Decision

```text
randomAccess = VERIFIED
```

The authenticated probe obtained a real dlink through the official
`filemetas → dlink` flow and verified bounded random access against a real CBZ:

```http
GET <dlink>
User-Agent: pan.baidu.com
Range: bytes=<start>-<end>
```

Evidence is intentionally sanitized and contains no filename, path, fsid,
token, or complete dlink:

```text
CBZ size:          186,328,013 bytes
Range probes:      12 / 12 passed
HTTP status:       206 for every probe
Content-Range:     exact match for every requested span and total size
range_honored:     true
bytes transferred: 16,711,680 bytes (~16.7 MB)
archive fraction:  8.97%
signature:         ZIP / CBZ (PK 03 04)
```

The 8.97% figure is the cumulative amount intentionally read by the probe:
64 KiB, 256 KiB, 1 MiB, and 4 MiB at the beginning, middle, and tail. It is a
capability test for multiple Range sizes and positions, not an estimate of the
traffic needed to open the first page in ComicNotes.

The resulting product contract is:

```text
browse       = yes
stat         = yes
randomAccess = yes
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

F3B can now implement `BaiduRandomAccessDataSource` with the existing range
cache. Production CDN requests must preserve the probe contract:

```text
User-Agent:   pan.baidu.com
access_token: required on the temporary dlink
```

The access token belongs to the request path only. The temporary dlink must
not enter `Replica` identity or database state. The F3B integration gate is a
real `BaiduNetdiskStorageSource → OpenDocumentUseCase → CbzDocument` first-page
read with bounded bytes and typed auth/network errors.

No private APIs, BDUSS/cookie scraping, third-party direct-link parsers, or
rate-limit workarounds are part of this spike.
