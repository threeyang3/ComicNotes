"""Select CI scope from the entire push/PR diff; unknown paths require full checks."""

import os
import re
import subprocess
from pathlib import Path


def is_document(path):
    return path.startswith("docs/") or path in {
        "README.md",
        "CHANGELOG.md",
        "AGENTS.md",
        "CLAUDE.md",
        "LICENSE",
        "LICENSE.md",
    }


def classify(paths):
    code = [path for path in paths if not is_document(path)]

    # Dart-only changes keep the complete analyzer and test suite on Linux.
    # Native host, dependencies/assets/toolchain, and unknown files also require macOS.
    def routine(path):
        parts = path.split("/")
        return (
            len(parts) >= 4
            and parts[0] in {"apps", "packages"}
            and parts[2] in {"lib", "test"}
            and path.endswith(".dart")
        )

    full = any(not routine(path) for path in code)
    return {"code": bool(code), "full": full, "docs": bool(paths) and not code}


def git(*args):
    return subprocess.check_output(["git", *args])


def changed_paths(event, base, head):
    if not re.fullmatch(r"[0-9a-f]{40}", head or ""):
        raise ValueError("Missing or invalid head SHA")
    if not re.fullmatch(r"[0-9a-f]{40}", base or ""):
        raise ValueError("Missing or invalid base SHA")
    if base == "0" * 40:
        raw = git("ls-tree", "-r", "--name-only", "-z", head)
    else:
        if event == "pull_request":
            base = git("merge-base", base, head).decode().strip()
        # No rename detection: both old and new paths must affect scope.
        raw = git("diff", "--no-renames", "--name-only", "-z", base, head)
        git("diff", "--check", base, head)
    return [os.fsdecode(path) for path in raw.split(b"\0") if path]


def main():
    event = os.environ["CI_EVENT"]
    if event == "workflow_dispatch" or os.environ.get("CI_REF", "").startswith("refs/tags/"):
        result = {"code": True, "full": True, "docs": False}
    elif event in {"push", "pull_request"}:
        result = classify(changed_paths(event, os.environ["CI_BASE"], os.environ["CI_HEAD"]))
    else:
        raise ValueError(f"Unsupported CI event: {event}")
    output = "".join(f"{key}={str(value).lower()}\n" for key, value in result.items())
    print(output, end="")
    with Path(os.environ["GITHUB_OUTPUT"]).open("a", encoding="utf-8") as handle:
        handle.write(output)


if __name__ == "__main__":
    main()
