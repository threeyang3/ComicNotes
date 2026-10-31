# Baidu Open API Probe

This is a disposable F3A.1 probe, not a ComicNotes production dependency. It
uses the official Baidu Open API surface and Python's standard library only.

Credentials are read from environment variables and are never printed:

```sh
export BAIDU_ACCESS_TOKEN='...'
export BAIDU_REFRESH_TOKEN='...'
export BAIDU_CLIENT_ID='...'
export BAIDU_CLIENT_SECRET='...'
```

Use an existing access token for metadata and Range checks:

```sh
python3 tools/baidu_probe/baidu_open_api_probe.py \
  --fsid 123456789 \
  --probe-range
```

Verify refresh-token exchange separately:

```sh
python3 tools/baidu_probe/baidu_open_api_probe.py --refresh
```

The script prints sanitized JSON by default. It records status, response
headers, redirect hosts, byte counts, and a derived `range_honored` verdict;
it never prints access tokens or dlinks. The optional
`--include-sensitive-metadata` flag is for local debugging only. Do not paste
that output into issues or pull requests because it includes filename/path,
fsid, md5, and CDN URL paths.
`--probe-range` uses the official metadata/dlink flow and sends
`User-Agent: pan.baidu.com`. It tests the beginning, middle, and tail of the
file at 64 KiB, 256 KiB, 1 MiB, and 4 MiB where the file is large enough.

The script performs no write operation. Rename/move/copy identity checks must
use a disposable file and an explicitly authorized, separately reviewed probe.
