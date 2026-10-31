#!/usr/bin/env python3
"""Probe Baidu Open API metadata, dlinks, token refresh, and HTTP ranges."""

from __future__ import annotations

import argparse
import json
import os
from pathlib import Path
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from dataclasses import dataclass
from http.client import HTTPResponse
from typing import Any


META_URL = "https://pan.baidu.com/rest/2.0/xpan/multimedia"
FILE_LIST_URL = "https://pan.baidu.com/rest/2.0/xpan/file"
TOKEN_URL = "https://openapi.baidu.com/oauth/2.0/token"
DEVICE_CODE_URL = "https://openapi.baidu.com/oauth/2.0/device/code"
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


def refresh_access_token(refresh_token: str | None = None) -> dict[str, Any]:
    client_id = env("BAIDU_CLIENT_ID")
    client_secret = env("BAIDU_CLIENT_SECRET")
    refresh_token = refresh_token or env("BAIDU_REFRESH_TOKEN")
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


def request_device_code(scope: str) -> dict[str, Any]:
    client_id = env("BAIDU_CLIENT_ID")
    payload = json_request(
        DEVICE_CODE_URL,
        params={
            "response_type": "device_code",
            "client_id": client_id or "",
            "scope": scope,
        },
    )
    if not payload.get("device_code"):
        raise RuntimeError(
            f"device code request failed: {payload.get('error_description') or payload.get('error') or payload}"
        )
    return payload


def request_device_token(device_code: str) -> dict[str, Any]:
    client_id = env("BAIDU_CLIENT_ID")
    client_secret = env("BAIDU_CLIENT_SECRET")
    return json_request(
        TOKEN_URL,
        params={
            "grant_type": "device_token",
            "code": device_code,
            "client_id": client_id or "",
            "client_secret": client_secret or "",
        },
    )


def device_auth(scope: str) -> dict[str, Any]:
    device = request_device_code(scope)
    verification_url = device.get("verification_url") or device.get("verification_uri")
    print(
        json.dumps(
            {
                "device_auth": {
                    "verification_url": verification_url,
                    "user_code": device.get("user_code"),
                    "expires_in": device.get("expires_in"),
                    "interval": device.get("interval"),
                }
            },
            ensure_ascii=False,
        ),
        flush=True,
    )
    input("Open the verification URL, authorize the device, then press Enter: ")

    interval = max(1, int(device.get("interval") or 5))
    expires_in = int(device.get("expires_in") or 600)
    deadline = time.monotonic() + expires_in
    while time.monotonic() < deadline:
        token = request_device_token(device["device_code"])
        error = token.get("error")
        if not error and token.get("access_token"):
            return token
        if error in {"authorization_pending", "authorization_pending_error"}:
            time.sleep(interval)
            continue
        if error == "slow_down":
            interval += 5
            time.sleep(interval)
            continue
        detail = token.get("error_description") or error or token
        raise RuntimeError(f"device token request failed: {detail}")
    raise RuntimeError("device authorization expired before approval")


def load_token_file(path: Path) -> dict[str, Any]:
    try:
        payload = json.loads(path.read_text(encoding="utf-8"))
    except OSError as error:
        raise RuntimeError(f"could not read token file: {path}") from error
    if not isinstance(payload, dict) or not payload.get("refresh_token"):
        raise RuntimeError(f"token file has no refresh_token: {path}")
    return payload


def save_token_file(path: Path, token: dict[str, Any]) -> None:
    refresh_token = token.get("refresh_token")
    if not refresh_token:
        raise RuntimeError("token response did not contain a refresh_token")
    path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    path.write_text(
        json.dumps(
            {
                "access_token": token.get("access_token"),
                "refresh_token": refresh_token,
                "expires_in": token.get("expires_in"),
                "token_type": token.get("token_type"),
            },
            indent=2,
        )
        + "\n",
        encoding="utf-8",
    )
    path.chmod(0o600)


def token_summary(token: dict[str, Any]) -> dict[str, Any]:
    return {
        "has_access_token": bool(token.get("access_token")),
        "has_refresh_token": bool(token.get("refresh_token")),
        "expires_in": token.get("expires_in"),
    }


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


def fetch_list(access_token: str, directory: str) -> list[dict[str, Any]]:
    payload = json_request(
        FILE_LIST_URL,
        params={
            "method": "list",
            "access_token": access_token,
            "dir": directory,
        },
    )
    if payload.get("errno") not in (None, 0):
        raise RuntimeError(f"file list failed with errno={payload['errno']}")
    entries = payload.get("list", [])
    return [
        {
            "fsid": entry.get("fsid", entry.get("fs_id")),
            "name": entry.get("filename", entry.get("server_filename")),
            "isdir": entry.get("isdir", 0),
            "size": entry.get("size"),
            "path": entry.get("path"),
        }
        for entry in entries
    ]


def safe_url(url: str, *, include_path: bool = False) -> dict[str, str]:
    parsed = urllib.parse.urlsplit(url)
    result = {"scheme": parsed.scheme, "host": parsed.netloc}
    if include_path:
        result["path"] = parsed.path
    return result


def parse_content_range(value: str | None) -> tuple[int, int, int] | None:
    if not value or not value.startswith("bytes "):
        return None
    try:
        span, total = value[6:].split("/", 1)
        start, end = span.split("-", 1)
        return int(start), int(end), int(total)
    except (TypeError, ValueError):
        return None


def range_probe(
    dlink: str,
    access_token: str,
    file_size: int,
    start: int,
    end: int,
    *,
    include_sensitive_metadata: bool = False,
) -> dict[str, Any]:
    trace = RedirectTrace([])
    opener = urllib.request.build_opener(TraceRedirectHandler(trace))
    parsed_dlink = urllib.parse.urlsplit(dlink)
    dlink_query = urllib.parse.parse_qsl(parsed_dlink.query, keep_blank_values=True)
    dlink_query.append(("access_token", access_token))
    authorized_dlink = urllib.parse.urlunsplit(
        (
            parsed_dlink.scheme,
            parsed_dlink.netloc,
            parsed_dlink.path,
            urllib.parse.urlencode(dlink_query),
            parsed_dlink.fragment,
        )
    )
    request = urllib.request.Request(
        authorized_dlink,
        headers={"User-Agent": USER_AGENT, "Range": f"bytes={start}-{end}"},
        method="GET",
    )
    try:
        with opener.open(request, timeout=60) as response:
            requested_length = end - start + 1
            body = response.read(requested_length + 1)
            headers = response.headers
            content_range = headers.get("Content-Range")
            parsed_range = parse_content_range(content_range)
            result = {
                "requested": {"start": start, "end": end, "length": requested_length},
                "status": response.status,
                "content_range": content_range,
                "content_length": headers.get("Content-Length"),
                "accept_ranges": headers.get("Accept-Ranges"),
                "bytes_received": len(body),
                "final_url": safe_url(
                    response.geturl(), include_path=include_sensitive_metadata
                ),
                "redirect_hosts": trace.hosts,
                "matches_requested_length": len(body) == end - start + 1,
                "file_size": file_size,
            }
            result["range_honored"] = (
                response.status == 206
                and parsed_range == (start, end, file_size)
                and len(body) == requested_length
            )
            return result
    except urllib.error.HTTPError as error:
        return {
            "requested": {"start": start, "end": end, "length": end - start + 1},
            "status": error.code,
            "error": str(error.reason),
            "redirect_hosts": trace.hosts,
            "range_honored": False,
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
    parser.add_argument("--device-auth", action="store_true")
    parser.add_argument("--scope", default="basic,netdisk")
    parser.add_argument("--list-dir", help="list a Baidu directory and show fsids")
    parser.add_argument(
        "--token-file",
        help="local 0600 token file outside the repository",
    )
    parser.add_argument("--fsid")
    parser.add_argument("--probe-range", action="store_true")
    parser.add_argument(
        "--include-sensitive-metadata",
        action="store_true",
        help="include filename/path/fsid/md5 and CDN URL paths for local debugging",
    )
    args = parser.parse_args()

    try:
        output: dict[str, Any] = {}
        access_token = os.environ.get("BAIDU_ACCESS_TOKEN")
        token_file = Path(args.token_file).expanduser() if args.token_file else None
        stored_token = load_token_file(token_file) if token_file and token_file.exists() else None
        access_token = access_token or (stored_token or {}).get("access_token")
        if args.device_auth:
            token = device_auth(args.scope)
            output["device_auth_result"] = token_summary(token)
            if token_file:
                save_token_file(token_file, token)
                output["token_file"] = {"saved": True, "path": str(token_file)}
            access_token = token.get("access_token")
        if args.refresh:
            refresh_token = stored_token.get("refresh_token") if stored_token else None
            refreshed = refresh_access_token(refresh_token)
            output["refresh"] = token_summary(refreshed)
            if token_file:
                save_token_file(token_file, refreshed)
                output["token_file"] = {"saved": True, "path": str(token_file)}
            access_token = refreshed.get("access_token") or access_token
        if args.probe_range and not args.fsid:
            raise RuntimeError("--probe-range requires --fsid")
        if args.fsid:
            access_token = access_token or env("BAIDU_ACCESS_TOKEN")
            meta = fetch_meta(access_token or "", args.fsid)
            output["meta"] = {
                "has_fsid": bool(meta.get("fsid")),
                "size": meta.get("size"),
                "has_md5": bool(meta.get("md5")),
            }
            if args.include_sensitive_metadata:
                output["meta"]["sensitive_debug"] = {
                    key: meta.get(key)
                    for key in ("fsid", "filename", "md5", "path")
                }
            if args.probe_range:
                dlink = meta.get("dlink")
                if not dlink:
                    raise RuntimeError("filemetas did not return a dlink")
                size = int(meta["size"])
                range_results = [
                    range_probe(
                        dlink,
                        access_token or "",
                        size,
                        start,
                        end,
                        include_sensitive_metadata=args.include_sensitive_metadata,
                    )
                    for start, end in ranges_for(size)
                ]
                output["ranges"] = range_results
                output["range_honored"] = bool(range_results) and all(
                    result["range_honored"] for result in range_results
                )
        if args.list_dir:
            access_token = access_token or env("BAIDU_ACCESS_TOKEN")
            output["list"] = fetch_list(access_token or "", args.list_dir)
        print(json.dumps(output, ensure_ascii=False, indent=2))
        return 0
    except (RuntimeError, ValueError, urllib.error.URLError) as error:
        print(f"probe failed: {error}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    raise SystemExit(main())
