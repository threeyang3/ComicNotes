#!/usr/bin/env python3
"""Exercise workspace discovery and command routing without an installed SDK."""

import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest


CHECKER = Path(__file__).resolve().parents[1] / "check_comicnotes.sh"
BASH = shutil.which("bash")


class WorkspaceChecksTest(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory(prefix="manjian-checks-")
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name) / "workspace with spaces"
        self.root.mkdir()
        (self.root / "tools").mkdir()
        shutil.copyfile(CHECKER, self.root / "tools/check_comicnotes.sh")
        (self.root / "pubspec.yaml").write_text(
            "name: fixture_workspace\nworkspace:\n"
            "  - 'packages/*' # all packages\n  - apps/*\n"
            "environment:\n  sdk: '>=3.11.1 <4.0.0'\n"
        )
        self.member("packages/base", "base")
        self.member("apps/comicnotes", "comicnotes", flutter=True)
        self.bin = self.root / "fake-bin"
        self.bin.mkdir()
        self.log = self.root / "commands.jsonl"
        script = f"""#!{sys.executable}
import json, os, pathlib, sys
with open(os.environ['CHECK_TEST_LOG'], 'a') as stream:
    stream.write(json.dumps({{'tool': pathlib.Path(sys.argv[0]).name,
        'args': sys.argv[1:], 'cwd': os.getcwd()}}) + '\\n')
if os.environ.get('CHECK_TEST_FAIL') == pathlib.Path(sys.argv[0]).name + ' ' + sys.argv[1]:
    sys.exit(17)
"""
        for name in ("dart", "flutter", "node", "git"):
            executable = self.bin / name
            executable.write_text(script)
            executable.chmod(0o755)
        (self.bin / "python3").symlink_to(sys.executable)
        # The wrapper uses dirname before reaching Python. No other external
        # command is needed; an isolated PATH keeps tests independent of SDKs.
        (self.bin / "dirname").symlink_to(shutil.which("dirname"))
        self.environment = {
            **os.environ,
            "PATH": str(self.bin),
            "CHECK_TEST_LOG": str(self.log),
        }

    def member(self, path, name, *, flutter=False, tests=True):
        member = self.root / path
        member.mkdir(parents=True)
        manifest = f"name: {name}\nresolution: workspace\n"
        if flutter:
            manifest += "dependencies:\n  flutter:\n    sdk: 'flutter'\n"
        (member / "pubspec.yaml").write_text(manifest)
        (member / "lib").mkdir()
        (member / "lib/main.dart").write_text("void main() {}\n")
        if tests:
            (member / "test").mkdir()
            (member / "test/main_test.dart").write_text("void main() {}\n")
        return member

    def check(self, *args):
        return subprocess.run(
            [BASH, str(self.root / "tools/check_comicnotes.sh"), *args],
            cwd=self.root.parent,
            env=self.environment,
            capture_output=True,
            text=True,
            timeout=20,
        )

    def commands(self):
        if not self.log.exists():
            return []
        return [json.loads(line) for line in self.log.read_text().splitlines()]

    def write_graph(self, dependencies):
        graph = self.root / ".dart_tool/package_graph.json"
        graph.parent.mkdir(exist_ok=True)
        graph.write_text(json.dumps({
            "roots": list(dependencies),
            "packages": [
                {"name": name, "dependencies": deps, "devDependencies": dev}
                for name, (deps, dev) in dependencies.items()
            ],
        }))
        return graph

    def ci_suites(self, *args):
        if self.log.exists():
            self.log.unlink()
        result = self.check("--ci-workspace", *args)
        self.assertEqual(result.returncode, 0, result.stderr)
        return [Path(c["cwd"]).name for c in self.commands() if c["args"][0] == "test"]

    def test_list_discovers_new_members_and_classifies_runners_without_sdk(self):
        self.member("packages/catalogs", "comicnotes_catalogs")
        self.member("packages/translation", "comicnotes_translation")
        self.member("packages/ipad", "comicnotes_ipad", flutter=True)
        for name in ("dart", "flutter", "node", "git"):
            (self.bin / name).unlink()
        result = self.check("--list")
        self.assertEqual(result.returncode, 0, result.stderr)
        rows = {row.split("\t")[0]: row.split("\t")[1:] for row in result.stdout.splitlines()}
        self.assertEqual(rows["comicnotes_catalogs"], ["dart", "packages/catalogs"])
        self.assertEqual(rows["comicnotes_translation"], ["dart", "packages/translation"])
        self.assertEqual(rows["comicnotes_ipad"], ["flutter", "packages/ipad"])
        self.assertEqual(len(rows), 5)
        self.assertEqual(self.commands(), [])

    def test_full_check_routes_each_package_once_and_keeps_native_opt_in(self):
        self.member("packages/no_tests", "no_tests", tests=False)
        native = self.member("packages/native", "comicnotes_editorial_native", flutter=True)
        for filename in ("epub_bridge_test.cjs", "epub_browser_test.cjs", "epub_interactions_test.cjs"):
            (native / "test" / filename).write_text("// fixture\n")
        tool = self.root / "apps/comicnotes/tool"
        tool.mkdir()
        (tool / "helper.dart").write_text("void main() {}\n")
        integration = self.root / "apps/comicnotes/integration_test"
        integration.mkdir()
        (integration / "native_test.dart").write_text("void main() {}\n")
        result = self.check()
        self.assertEqual(result.returncode, 0, result.stderr)
        calls = self.commands()
        self.assertEqual(sum(call["args"] == ["pub", "get"] for call in calls), 1)
        formatted = next(call["args"] for call in calls if call["args"][0] == "format")
        self.assertIn("apps/comicnotes/integration_test", formatted)
        self.assertIn("apps/comicnotes/tool", formatted)
        self.assertNotIn("packages/no_tests/test", formatted)
        analyzed = next(call["args"] for call in calls if call["args"][0] == "analyze")
        self.assertEqual(analyzed, ["analyze", "--no-pub", "packages/base", "packages/native", "packages/no_tests", "apps/comicnotes"])
        tests = [call for call in calls if call["args"][0] == "test"]
        self.assertEqual(len(tests), 3)
        self.assertEqual([(Path(call["cwd"]).name, call["tool"]) for call in tests],
                         [("base", "dart"), ("native", "flutter"), ("comicnotes", "flutter")])
        self.assertTrue(all("--no-pub" in call["args"] for call in tests if call["tool"] == "flutter"))
        self.assertEqual([call["args"] for call in calls if call["tool"] == "node"],
                         [["packages/native/test/epub_browser_test.cjs", "--preflight"],
                          ["packages/native/test/epub_bridge_test.cjs"]])
        self.assertFalse(any("build" in call["args"] or "-d" in call["args"] for call in calls))
        self.assertEqual(calls[-1]["args"], ["diff", "--check"])

    def test_scoped_checks_accept_names_and_paths_and_skip_pub_and_unselected_suites(self):
        self.member("packages/extra", "extra", flutter=True)
        self.member("packages/ignored", "ignored")
        result = self.check("--package", "base", "--package", "packages/extra/", "--package", "base", "--no-pub")
        self.assertEqual(result.returncode, 0, result.stderr)
        calls = self.commands()
        self.assertFalse(any(call["args"][0] == "pub" for call in calls))
        analyzed = next(call["args"] for call in calls if call["args"][0] == "analyze")
        self.assertEqual(analyzed, ["analyze", "--no-pub", "packages/base", "packages/extra"])
        tests = [call for call in calls if call["args"][0] == "test"]
        self.assertEqual(len(tests), 2)

    def test_ci_separates_only_main_app_tests_and_keeps_workspace_checks(self):
        self.member("apps/other", "other", flutter=True)
        self.member("packages/native", "comicnotes_editorial_native", flutter=True)
        self.assertEqual(self.ci_suites(), ["base", "native", "other"])
        calls = self.commands()
        self.assertEqual(sum(c["args"] == ["pub", "get"] for c in calls), 1)
        self.assertEqual(sum(c["tool"] == "node" for c in calls), 2)
        self.assertEqual(calls[-1]["args"], ["diff", "--check"])

    def test_ci_walks_reverse_dependencies_including_dev_dependencies(self):
        self.member("packages/native", "comicnotes_editorial_native", flutter=True)
        self.member("packages/service", "service")
        self.member("packages/unrelated", "unrelated")
        self.write_graph({
            "base": ([], []),
            "service": (["base"], []),
            "comicnotes_editorial_native": ([], ["service"]),
            "comicnotes": (["unrelated", "comicnotes_editorial_native"], []),
            "unrelated": ([], []),
        })
        self.assertEqual(self.ci_suites("--changed-packages", "apps/comicnotes,packages/base"),
                         ["base", "native", "service"])
        calls = self.commands()
        self.assertEqual(sum(c["tool"] == "node" for c in calls), 2)
        formatted = next(c["args"] for c in calls if c["args"][0] == "format")
        analyzed = next(c["args"] for c in calls if c["args"][0] == "analyze")
        for path in ("apps/comicnotes", "packages/unrelated"):
            self.assertIn(path + "/test", formatted)
            self.assertIn(path, analyzed)
        self.assertEqual(self.ci_suites("--changed-packages", "packages/unrelated"), ["unrelated"])
        self.assertFalse(any(c["tool"] == "node" for c in self.commands()))
        self.assertEqual(self.ci_suites("--changed-packages", "apps/comicnotes"), [])

    def test_ci_falls_back_to_all_package_tests_when_scope_is_uncertain(self):
        self.assertEqual(self.ci_suites("--changed-packages", "apps/comicnotes"), ["base"])
        graph = self.write_graph({"comicnotes": ([], []), "base": ([], [])})
        self.assertEqual(self.ci_suites("--changed-packages", "packages/deleted"), ["base"])
        graph.write_text("not json")
        self.assertEqual(self.ci_suites("--changed-packages", "apps/comicnotes"), ["base"])
        self.write_graph({"comicnotes": ([], [])})
        self.assertEqual(self.ci_suites("--changed-packages", "apps/comicnotes"), ["base"])
        self.write_graph({"comicnotes": ([], []), "base": ([], ["missing"])})
        self.assertEqual(self.ci_suites("--changed-packages", "apps/comicnotes"), ["base"])

    def test_invalid_options_fail_before_any_sdk_command(self):
        for args in (("--typo",), ("--package", "missing"), ("--package",),
                     ("--ci-workspace", "--package", "base"), ("--ci-workspace", "--macos"),
                     ("--ci-workspace", "--list"), ("--changed-packages", "packages/base"),
                     ("--package", "base", "--macos")):
            with self.subTest(args=args):
                result = self.check(*args)
                self.assertEqual(result.returncode, 2, result.stderr)
        self.assertEqual(self.commands(), [])

    def test_check_failure_is_preserved_and_stops_later_commands(self):
        self.environment["CHECK_TEST_FAIL"] = "dart test"
        result = self.check("--no-pub")
        self.assertEqual(result.returncode, 17, result.stderr)
        calls = self.commands()
        self.assertEqual(calls[-1]["tool"], "dart")
        self.assertEqual(calls[-1]["args"][0], "test")
        self.assertFalse(any(call["tool"] == "git" for call in calls))

    def test_missing_runtime_has_clear_error_before_work(self):
        (self.bin / "flutter").unlink()
        result = self.check()
        self.assertEqual(result.returncode, 2, result.stderr)
        self.assertIn("required executable(s) not found: flutter", result.stderr)
        self.assertEqual(self.commands(), [])

    def test_missing_workspace_resolution_is_not_silently_omitted(self):
        (self.root / "packages/base/pubspec.yaml").write_text("name: base\n")
        result = self.check("--list")
        self.assertEqual(result.returncode, 2, result.stderr)
        self.assertIn("resolution:", result.stderr)

    def test_duplicate_package_name_fails(self):
        self.member("packages/duplicate", "base")
        result = self.check("--list")
        self.assertEqual(result.returncode, 2, result.stderr)
        self.assertIn("duplicate workspace package name", result.stderr)

    def test_empty_or_unsupported_manifest_fails_instead_of_checking_partial_workspace(self):
        for manifest in ("workspace:\n  - missing/*\n", "workspace: [packages/*]\n", "workspace:\n"):
            with self.subTest(manifest=manifest):
                (self.root / "pubspec.yaml").write_text(manifest)
                result = self.check("--list")
                self.assertEqual(result.returncode, 2, result.stderr)

    def test_overlapping_globs_do_not_run_a_member_twice(self):
        with (self.root / "pubspec.yaml").open("w") as stream:
            stream.write("workspace:\n  - packages/*\n  - packages/base\n  - apps/*\n")
        result = self.check("--list")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(len(result.stdout.splitlines()), 2)

    def test_manifest_cannot_select_outside_repository(self):
        (self.root / "pubspec.yaml").write_text("workspace:\n  - ../outside\n")
        result = self.check("--list")
        self.assertEqual(result.returncode, 2, result.stderr)
        self.assertIn("inside the repository", result.stderr)


if __name__ == "__main__":
    unittest.main(verbosity=2)
