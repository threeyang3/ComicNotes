#!/usr/bin/env python3
"""Probe Baidu Open API metadata, dlinks, token refresh, and HTTP ranges."""

from __future__ import annotations

import argparse
import json
import os
import sys
import urllib.error
import urllib.parse
import urllib.request
from dataclasses import dataclass
from http.client import HTTPResponse
from typing import Any


META_URL = "https://pan.baidu.com/rest/2.0/xpan/multimedia"
TOKEN_URL = "https://openapi.baidu.com/oauth/2.0/token"
USER_AGENT = "pan.baidu.com"


@dataclass
class RedirectTrace:
    hosts: list[str]


class TraceRedirectHandler(urllib.request.HTTPRedirectHandler):
    def __init__(self, trace: RedirectTrace) -> None:
        super().__init__()
        self.trace = trace

    def redirect_request(
        self,
        req: urllib.request.Request,
        fp: HTTPResponse,
        code: int,
        msg: str,
        headers: Any,
        newurl: str,
    ) -> urllib.request.Request | None:
        self.trace.hosts.append(urllib.parse.urlsplit(newurl).netloc)
        return super().redirect_request(req, fp, code, msg, headers, newurl)


def env(name: str, *, required: bool = True) -> str | None:
    value = os.environ.get(name)
    if required and not value:
        raise RuntimeError(f"missing required environment variable: {name}")
    return value


def json_request(
    url: str,
    *,
    params: dict[str, str],
    headers: dict[str, str] | None = None,
    method: str = "GET",
    timeout: float = 30,
) -> dict[str, Any]:
    encoded = urllib.parse.urlencode(params).encode("utf-8")
    request = urllib.request.Request(
        url if method == "POST" else f"{url}?{encoded.decode('utf-8')}",
        data=encoded if method == "POST" else None,
        headers={
            **({"Content-Type": "application/x-www-form-urlencoded"} if method == "POST" else {}),
            **(headers or {}),
        },
        method=method,
    )
    try:
        with urllib.request.urlopen(request, timeout=timeout) as response:
            payload = json.loads(response.read().decode("utf-8"))
    except urllib.error.HTTPError as error:
        body = error.read().decode("utf-8", errors="replace")
        raise RuntimeError(f"HTTP {error.code}: {body[:500]}") from error
    if not isinstance(payload, dict):
        raise RuntimeError("Baidu API returned a non-object JSON payload")
    return payload


def refresh_access_token() -> dict[str, Any]:
    client_id = env("BAIDU_CLIENT_ID")
    client_secret = env("BAIDU_CLIENT_SECRET")
    refresh_token = env("BAIDU_REFRESH_TOKEN")
    return json_request(
        TOKEN_URL,
        params={
            "grant_type": "refresh_token",
            "refresh_token": refresh_token or "",
            "client_id": client_id or "",
            "client_secret": client_secret or "",
        },
        method="POST",
    )


def fetch_meta(access_token: str, fsid: str) -> dict[str, Any]:
    payload = json_request(
        META_URL,
        params={
            "method": "filemetas",
            "access_token": access_token,
            "fsids": json.dumps([int(fsid)]),
            "dlink": "1",
            "extra": "1",
        },
    )
    if payload.get("errno") not in (None, 0):
        raise RuntimeError(f"filemetas failed with errno={payload['errno']}")
    entries = payload.get("list") or payload.get("data", {}).get("list", [])
    if not entries:
        raise RuntimeError("filemetas returned no file")
    return entries[0]


def safe_url(url: str) -> dict[str, str]:
    parsed = urllib.parse.urlsplit(url)
    return {"scheme": parsed.scheme, "host": parsed.netloc, "path": parsed.path}


def range_probe(dlink: str, file_size: int, start: int, end: int) -> dict[str, Any]:
    trace = RedirectTrace([])
    opener = urllib.request.build_opener(TraceRedirectHandler(trace))
    request = urllib.request.Request(
        dlink,
        headers={"User-Agent": USER_AGENT, "Range": f"bytes={start}-{end}"},
        method="GET",
    )
    try:
        with opener.open(request, timeout=60) as response:
            requested_length = end - start + 1
            body = response.read(requested_length + 1)
            headers = response.headers
            return {
                "requested": {"start": start, "end": end, "length": requested_length},
                "status": response.status,
                "content_range": headers.get("Content-Range"),
                "content_length": headers.get("Content-Length"),
                "accept_ranges": headers.get("Accept-Ranges"),
                "bytes_received": len(body),
                "final_url": safe_url(response.geturl()),
                "redirect_hosts": trace.hosts,
                "matches_requested_length": len(body) == end - start + 1,
                "file_size": file_size,
            }
    except urllib.error.HTTPError as error:
        return {
            "requested": {"start": start, "end": end, "length": end - start + 1},
            "status": error.code,
            "error": str(error.reason),
            "redirect_hosts": trace.hosts,
        }


def ranges_for(file_size: int) -> list[tuple[int, int]]:
    ranges: list[tuple[int, int]] = []
    for length in (64 * 1024, 256 * 1024, 1024 * 1024, 4 * 1024 * 1024):
        if file_size >= length:
            ranges.append((0, length - 1))
            middle = max(0, file_size // 2 - length // 2)
            ranges.append((middle, min(file_size - 1, middle + length - 1)))
            ranges.append((file_size - length, file_size - 1))
    return ranges


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--refresh", action="store_true")
    parser.add_argument("--fsid")
    parser.add_argument("--probe-range", action="store_true")
    args = parser.parse_args()

    try:
        output: dict[str, Any] = {}
        access_token = os.environ.get("BAIDU_ACCESS_TOKEN")
        if args.refresh:
            refreshed = refresh_access_token()
            output["refresh"] = {
                "error": refreshed.get("error"),
                "expires_in": refreshed.get("expires_in"),
                "has_access_token": bool(refreshed.get("access_token")),
                "has_refresh_token": bool(refreshed.get("refresh_token")),
            }
            access_token = refreshed.get("access_token") or access_token
        if args.probe_range and not args.fsid:
            raise RuntimeError("--probe-range requires --fsid")
        if args.fsid:
            access_token = access_token or env("BAIDU_ACCESS_TOKEN")
            meta = fetch_meta(access_token or "", args.fsid)
            output["meta"] = {
                key: meta.get(key)
                for key in ("fsid", "filename", "size", "md5", "path")
            }
            if args.probe_range:
                dlink = meta.get("dlink")
                if not dlink:
                    raise RuntimeError("filemetas did not return a dlink")
                size = int(meta["size"])
                output["ranges"] = [
                    range_probe(dlink, size, start, end)
                    for start, end in ranges_for(size)
                ]
        print(json.dumps(output, ensure_ascii=False, indent=2))
        return 0
    except (RuntimeError, ValueError, urllib.error.URLError) as error:
        print(f"probe failed: {error}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    raise SystemExit(main())
