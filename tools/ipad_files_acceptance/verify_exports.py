"""Check both Files copies after the app has removed its staging directories."""

import base64
import hashlib
import json
from pathlib import Path
import re
import sys


def require(condition, message):
    if not condition:
        raise SystemExit(message)


def main():
    container, checkpoint = map(Path, sys.argv[1:])
    containers = container.parents[2]
    note = json.loads(checkpoint.read_text())["note"]

    def exported_file(suffix):
        matches = list(containers.rglob(f"漫笺笔记.{suffix}"))
        require(len(matches) == 1, f"Expected one Files copy of {suffix}, found {len(matches)}.")
        match = matches[0]
        require("tmp" not in match.relative_to(containers).parts, "Found staging, not a Files copy.")
        return match

    markdown = exported_file("md")
    html = exported_file("html").read_text()
    manifest = json.loads((markdown.parent / "manifest.json").read_text())
    require(manifest["annotations"] == [note], "Exported annotation differs from the saved note.")
    require(note["body"] in markdown.read_text(), "Markdown note text is missing.")
    require(note["body"] in html and "第 2 页" in html, "HTML note text or original page is missing.")
    asset = manifest["assets"][note["id"]]
    png = (markdown.parent / asset["path"]).read_bytes()
    require(png.startswith(b"\x89PNG\r\n\x1a\n"), "Markdown asset is not a PNG.")
    require(hashlib.sha256(png).hexdigest() == asset["sha256"], "Markdown image checksum differs.")
    embedded = re.findall(r"data:image/png;base64,([A-Za-z0-9+/=]+)", html)
    require(len(embedded) == 1, "Expected one embedded image in HTML.")
    require(base64.b64decode(embedded[0], validate=True) == png, "HTML and Markdown images differ.")
    print("Verified two native Files copies with matching text, page and image.")


if __name__ == "__main__":
    main()
