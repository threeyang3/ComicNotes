#!/usr/bin/env bash
# Pure checks never require a browser or platform Keychain. Native smoke is explicit.
set -euo pipefail
cd "$(dirname "$0")/.."

# Keep discovery with the entrypoint watched by the quality workflow. Python's
# standard library avoids adding a package just to inspect this small manifest.
python3 - "$@" <<'PY'
import argparse
import glob
import json
from pathlib import Path
import re
import shlex
import shutil
import subprocess
import sys


def scalar(value):
    """Read one quoted or unquoted scalar; reject unsupported YAML syntax."""
    parts = shlex.split(value, comments=True)
    if len(parts) != 1 or any(c in parts[0] for c in "[]{}&,!|>"):
        raise ValueError(f"unsupported manifest value: {value!r}")
    return parts[0]


def field(text, key):
    matches = re.findall(rf"^{key}:\s*([^\n]+)$", text, re.MULTILINE)
    if len(matches) != 1:
        raise ValueError(f"expected one top-level {key}: field")
    return scalar(matches[0])


def workspace_patterns(text):
    # This intentionally accepts the block list used by Dart workspaces, not a
    # partial interpretation of arbitrary YAML. A changed syntax fails visibly.
    lines = text.splitlines()
    starts = [i for i, line in enumerate(lines) if re.fullmatch(r"workspace:\s*(#.*)?", line)]
    if len(starts) != 1:
        raise ValueError("pubspec.yaml must declare one workspace: block list")
    patterns = []
    for line in lines[starts[0] + 1:]:
        if not line.strip() or line.lstrip().startswith("#"):
            continue
        if not line[0].isspace():
            break
        match = re.fullmatch(r"\s+-\s+(.+)", line)
        if match is None:
            raise ValueError(f"unsupported workspace entry: {line!r}")
        pattern = scalar(match[1])
        if Path(pattern).is_absolute() or ".." in Path(pattern).parts:
            raise ValueError(f"workspace entry must stay inside the repository: {pattern}")
        patterns.append(pattern)
    if not patterns:
        raise ValueError("workspace has no members")
    return patterns


def discover(root):
    paths = set()
    for pattern in workspace_patterns((root / "pubspec.yaml").read_text()):
        manifests = sorted(glob.glob(str(root / pattern / "pubspec.yaml"), recursive=True))
        if not manifests:
            raise ValueError(f"workspace entry has no pubspec.yaml: {pattern}")
        for manifest in manifests:
            member = Path(manifest).parent.resolve()
            member.relative_to(root)
            if member == root:
                raise ValueError("workspace cannot contain its own root")
            paths.add(member.relative_to(root).as_posix())
    members = []
    names = set()
    for path in sorted(paths, key=lambda path: (path.startswith("apps/"), path)):
        text = (root / path / "pubspec.yaml").read_text()
        name = field(text, "name")
        if not re.fullmatch(r"[a-z][a-z0-9_]*", name) or name in names:
            raise ValueError(f"invalid or duplicate workspace package name: {name}")
        if field(text, "resolution") != "workspace":
            raise ValueError(f"{path} must use resolution: workspace")
        names.add(name)
        flutter = bool(re.search(r"^\s+sdk:\s*['\"]?flutter['\"]?\s*(?:#.*)?$", text, re.MULTILINE))
        members.append((name, path, "flutter" if flutter else "dart"))
    return members


def affected_packages(members, changed_paths):
    """Only narrow test selection when pub's resolved graph accounts for every member."""
    by_path = {path: name for name, path, _ in members}
    names = set(by_path.values())
    if not changed_paths:
        return names
    try:
        affected = {by_path[path] for path in changed_paths.split(",")}
        graph = json.loads((ROOT / ".dart_tool/package_graph.json").read_text())
        roots = set(graph["roots"])
        packages = {p["name"]: p for p in graph["packages"]}
        if len(packages) != len(graph["packages"]) or not names <= roots <= packages.keys():
            raise ValueError("inconsistent workspace packages")
        downstream = {name: set() for name in packages}
        for name, package in packages.items():
            fields = ("dependencies", "devDependencies") if name in roots else ("dependencies",)
            for key in fields:
                if not isinstance(package[key], list):
                    raise ValueError(f"invalid {key} for {name}")
                for dependency in package[key]:
                    downstream[dependency].add(name)
    except (KeyError, OSError, TypeError, ValueError) as error:
        print(f"Cannot determine affected packages ({error}); testing all packages.", flush=True)
        return names

    pending = list(affected)
    while pending:
        for dependent in downstream[pending.pop()] - affected:
            affected.add(dependent)
            pending.append(dependent)
    return names & affected


def run(command, cwd):
    print(f"+ ({cwd.relative_to(ROOT)}) {shlex.join(command)}", flush=True)
    subprocess.run(command, cwd=cwd, check=True)


ROOT = Path.cwd().resolve()
parser = argparse.ArgumentParser(prog="bash tools/check_comicnotes.sh",
                                 description="Check every Dart/Flutter member declared by pubspec.yaml.")
parser.add_argument("--package", action="append", default=[], metavar="NAME_OR_PATH",
                    help="check only this workspace member; repeat for several members")
parser.add_argument("--no-pub", action="store_true", help="reuse an already resolved workspace")
parser.add_argument("--list", action="store_true", help="print selected members and runners without invoking an SDK")
parser.add_argument("--macos", action="store_true", help="also run native macOS smoke tests and a Debug build")
parser.add_argument("--ci-workspace", action="store_true",
                    help="run workspace checks alongside separate apps/comicnotes test jobs")
parser.add_argument("--changed-packages", metavar="PATHS",
                    help="CI only: test comma-separated member paths and their dependents")
args = parser.parse_args()

try:
    members = discover(ROOT)
    if args.ci_workspace and (args.package or args.list or args.macos):
        parser.error("--ci-workspace cannot be combined with --package, --list or --macos")
    if args.changed_packages is not None and not args.ci_workspace:
        parser.error("--changed-packages requires --ci-workspace")
    if args.macos and args.package:
        parser.error("--macos requires the full workspace; omit --package")
    if args.package:
        selected = set()
        for target in args.package:
            matches = [member for member in members if target.rstrip("/") in member[:2]]
            if not matches:
                parser.error(f"unknown workspace member: {target}; use --list to see names and paths")
            selected.add(matches[0][0])
        members = [member for member in members if member[0] in selected]
    if args.list:
        for name, path, runner in members:
            print(f"{name}\t{runner}\t{path}")
        sys.exit(0)
    if args.macos and sys.platform != "darwin":
        parser.error("--macos requires macOS with Xcode; normal checks need no Apple SDK")

    format_paths = []
    javascript_checks = []
    for name, path, _ in members:
        for directory in ("lib", "test", "integration_test", "tool", "bin"):
            source = ROOT / path / directory
            if source.is_dir() and next(source.rglob("*.dart"), None) is not None:
                format_paths.append(f"{path}/{directory}")
        if name == "comicnotes_editorial_native":
            # The same directory also contains opt-in browser and DOM suites.
            # These two modes need no browser, npm install, network or device.
            javascript_checks.extend([
                ["node", f"{path}/test/epub_browser_test.cjs", "--preflight"],
                ["node", f"{path}/test/epub_bridge_test.cjs"],
            ])
    required = ["flutter", "dart", "git"] + (["node"] if javascript_checks else [])
    missing = [command for command in required if shutil.which(command) is None]
    if missing:
        parser.error(f"required executable(s) not found: {', '.join(missing)}")

    fixture_tests = ROOT / "tools/tests/test_workspace_checks.py"
    if not args.package and fixture_tests.is_file():
        run([sys.executable, str(fixture_tests)], ROOT)
    if not args.no_pub:
        run(["flutter", "pub", "get"], ROOT)
    if format_paths:
        run(["dart", "format", "--output=none", "--set-exit-if-changed", *format_paths], ROOT)
    run(["flutter", "analyze", "--no-pub", *(path for _, path, _ in members)], ROOT)
    if args.ci_workspace:
        affected = affected_packages(members, args.changed_packages)
        members = [m for m in members if m[0] in affected and m[1] != "apps/comicnotes"]
        print("CI package tests:", ", ".join(m[0] for m in members) or "(none)", flush=True)
        if "comicnotes_editorial_native" not in affected:
            javascript_checks = []
    for name, path, runner in members:
        tests = ROOT / path / "test"
        if next(tests.rglob("*_test.dart"), None) is None:
            print(f"No Dart tests: {name}", flush=True)
            continue
        command = [runner, "test"]
        if runner == "flutter":
            command.append("--no-pub")
        run([*command, "test", "--reporter", "expanded"], ROOT / path)
    for command in javascript_checks:
        run(command, ROOT)
    if args.macos:
        run(["bash", "tools/check_cloud_auth_macos.sh"], ROOT)
        run(["flutter", "test", "--no-pub", "integration_test/keychain_smoke_test.dart", "-d", "macos", "--reporter", "expanded"], ROOT / "apps/comicnotes")
        # The smoke test builds another Dart entrypoint; leave the normal app.
        run(["flutter", "build", "macos", "--debug", "--target", "lib/main.dart", "--no-pub"], ROOT / "apps/comicnotes")
    run(["git", "diff", "--check"], ROOT)
except (ValueError, OSError) as error:
    parser.exit(2, f"Workspace check: {error}\n")
except subprocess.CalledProcessError as error:
    sys.exit(error.returncode if error.returncode > 0 else 128 - error.returncode)
except KeyboardInterrupt:
    sys.exit(130)
PY
