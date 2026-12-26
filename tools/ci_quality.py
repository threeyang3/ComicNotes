#!/usr/bin/env python3
"""Select ComicNotes checks, verify prior PR results and split app test files."""

import argparse
import hashlib
from http.client import HTTPException
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import time
from urllib.request import Request, urlopen


WORKFLOW = "comicnotes-quality.yml"
APP = Path("apps/comicnotes")
APP_TASKS = ("app-0", "app-1")
WEBSITE_INPUTS = {
    "apps/comicnotes/pubspec.yaml", "docs/manjian-agent.md",
    "docs/project-status.md", "docs/third-party-notices.md",
}
SHARED = {
    "pubspec.yaml", "pubspec.lock", "pubspec_overrides.yaml", "analysis_options.yaml",
    "dart_test.yaml", "tools/check_comicnotes.sh", "tools/ci_quality.py",
    "tools/tests/test_workspace_checks.py", "tools/tests/test_ci_quality.py",
    ".github/workflows/comicnotes-quality.yml", ".github/workflows/comicnotes-checks.yml",
}
NATIVE = {
    "apps/comicnotes/lib/main.dart",
    "apps/comicnotes/lib/app/account_controller.dart",
    "apps/comicnotes/lib/app/app_dependencies.dart",
    "apps/comicnotes/lib/app/app_dependencies_base.dart",
    "apps/comicnotes/lib/features/accounts/cloud_accounts.dart",
    "apps/comicnotes/test/account_controller_test.dart",
    "apps/comicnotes/test/pan115_acceptance_test.dart",
    "apps/comicnotes/test/remote_fixture.dart",
    "packages/comicnotes_application/lib/src/source_accounts.dart",
    "packages/comicnotes_sources/lib/src/source_account.dart",
    "packages/comicnotes_sources/lib/src/session_storage_source.dart",
    "tools/check_cloud_auth_macos.sh", "tools/install_manjian_local.sh",
}
NATIVE_DIRS = (
    "apps/comicnotes/macos/", "apps/comicnotes/apple/", "apps/comicnotes/integration_test/",
    "apps/comicnotes/lib/platform/", "packages/comicnotes_editorial_native/",
    "packages/comicnotes_source_baidu/", "packages/comicnotes_source_115/",
    "tools/keychain_smoke/", "tools/keychain_helper/",
)


def select(paths, manual_macos=None):
    """None means no reliable comparison. An empty list means no changes."""
    paths = None if paths is None else tuple(paths)
    tasks, macos, packages = select_flutter(paths, manual_macos)
    # Evaluate site sources independently. A lockfile or workflow change can
    # otherwise cause an early return before we see a changed guide.
    if paths is None or any(
        (path.startswith("website/") and not path.endswith(".md"))
        or path.startswith("docs/guide/") or path in WEBSITE_INPUTS
        or (path.startswith("docs/media/") and path.lower().endswith((".svg", ".png", ".webp", ".jpg", ".jpeg")))
        for path in paths
    ):
        tasks.append("website")
    return tasks, macos, packages


def select_flutter(paths, manual_macos):
    full = ["dart", *APP_TASKS]
    if manual_macos is not None:
        return full, manual_macos, ""
    if paths is None:
        return full, True, ""
    packages = set()
    macos = app = False
    for path in paths:
        if path.endswith(".md") and "/assets/" not in path:
            continue
        native = path in NATIVE or path.startswith(NATIVE_DIRS)
        if path in SHARED or (native and path.startswith("tools/")):
            return full, True, ""
        if not path.startswith(("apps/", "packages/")):
            continue
        member = re.fullmatch(r"((?:apps|packages)/[a-zA-Z0-9_-]+)/(.+)", path)
        if not member or member[2] in {"pubspec.yaml", "pubspec.lock", "pubspec_overrides.yaml"}:
            return full, True, ""
        packages.add(member[1])
        macos |= native
        # A package's test-only changes do not ship to the app. App tests share
        # helpers across files, so even app test-only edits run both shards.
        app |= not (path.startswith("packages/") and member[2].startswith("test/"))
    if not packages:
        return [], False, ""
    return full if app else ["dart"], macos, ",".join(sorted(packages))


def git(*args):
    return subprocess.check_output(["git", *args]).decode("utf-8", errors="surrogateescape")


def plan(event, base, manual_macos, pool):
    tree, *parents = git("log", "-1", "--format=%T %P").split()
    paths = None
    if parents and parents[0] == base:
        paths = git("diff", "--no-renames", "--name-only", "-z", base, "HEAD", "--").split("\0")[:-1]
    linux, macos, packages = select(paths, manual_macos if event == "workflow_dispatch" else None)
    # Synthetic PR merge and actual merge must agree on tree, both parents,
    # runner pool AND the complete plan. Direct pushes cannot claim PR results.
    identity = [tree, parents, base, pool, linux, macos, packages]
    if event == "workflow_dispatch":
        identity.append("manual")
    fingerprint = hashlib.sha256(json.dumps(identity).encode()).hexdigest()
    return {
        "linux": json.dumps(linux), "macos": json.dumps(macos), "packages": packages,
        "fingerprint": fingerprint,
        "pr_head": parents[1] if event == "push" and paths is not None and len(parents) == 2 else "",
    }


def api(path):
    url = f"{os.environ['GITHUB_API_URL']}/repos/{os.environ['GITHUB_REPOSITORY']}/actions/{path}"
    request = Request(url, headers={"Authorization": "Bearer " + os.environ["GH_TOKEN"]})
    with urlopen(request, timeout=8) as response:
        return json.load(response)


def verified_run(repo, head, fingerprint, expected):
    """Read only GitHub job metadata. Never download or execute PR artifacts."""
    if (not {"dart", "website"}.intersection(expected) or not re.fullmatch("[0-9a-f]{40}", head)
            or not re.fullmatch("[0-9a-f]{64}", fingerprint)):
        return None
    query = f"workflows/{WORKFLOW}/runs?event=pull_request&head_sha={head}&per_page=1"
    # The shared concurrency slot can be released just before the run is final.
    for attempt in range(3):
        runs = api(query)["workflow_runs"]
        if not runs:
            return None
        run = runs[0]
        if (run["event"] != "pull_request" or run["head_sha"] != head
                or run["path"] != ".github/workflows/" + WORKFLOW
                or run["head_repository"]["full_name"] != repo):
            return None
        if run["status"] == "completed":
            break
        if attempt < 2:
            time.sleep(3)
    if run["status"] != "completed" or run["conclusion"] != "success":
        return None
    jobs = api(f"runs/{int(run['id'])}/jobs?filter=latest&per_page=100")["jobs"]
    checked = set()
    for job in jobs:
        name = job["name"].split(" / ")[-1]
        if name not in expected:
            continue
        if (name in checked or job["conclusion"] != "success"
                or not any(step["name"] == "Check out " + fingerprint and step["conclusion"] == "success"
                           for step in job["steps"])):
            return None
        checked.add(name)
    return run["id"] if checked == expected else None


def reuse(env):
    expected = set(json.loads(env["LINUX"]))
    if env["MACOS"] == "true":
        expected.add("macos")
    try:
        run = verified_run(env["GITHUB_REPOSITORY"], env["PR_HEAD"], env["FINGERPRINT"], expected)
    except (HTTPException, OSError, KeyError, TypeError, ValueError, AttributeError) as error:
        print(f"Cannot verify PR checks ({type(error).__name__}).")
        run = None
    if run:
        url = f"{env['GITHUB_SERVER_URL']}/{env['GITHUB_REPOSITORY']}/actions/runs/{run}"
        message = f"Reused [successful PR checks]({url}) for the same merge tree and scope."
    else:
        message = "No exact successful PR checks found. Running the planned checks."
    print(message)
    with open(env["GITHUB_STEP_SUMMARY"], "a") as summary:
        print(message, file=summary)
    return {"verified": json.dumps(bool(run))}


def shard(task):
    files = sorted(str(p.relative_to(APP)) for p in (APP / "test").rglob("*_test.dart") if p.is_file())
    selected = files[APP_TASKS.index(task)::len(APP_TASKS)]
    if not selected:
        sys.exit(f"Empty app test shard: {task}")
    return selected


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("task", choices=["plan", "reuse", *APP_TASKS])
    task = parser.parse_args().task
    env = os.environ
    if task in APP_TASKS:
        files = shard(task)
        print(f"{task}: {len(files)} test files", flush=True)
        sys.exit(subprocess.call(["flutter", "test", "--no-pub", "--reporter", "expanded", *files], cwd=APP))
    if task == "plan":
        outputs = plan(env["GITHUB_EVENT_NAME"], env.get("BASE_SHA", ""),
                       env.get("MANUAL_MACOS") == "true", env.get("RUNNER_POOL", ""))
    else:
        outputs = reuse(env)
    with open(env["GITHUB_OUTPUT"], "a") as output:
        for name, value in outputs.items():
            print(f"{name}={value}", file=output)
            print(f"{name}={value}")


if __name__ == "__main__":
    main()
