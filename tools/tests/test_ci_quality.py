#!/usr/bin/env python3
"""Offline regression checks for the workflow's selection and reuse decisions."""

from http.client import IncompleteRead
import json
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import ci_quality as ci


BASE, HEAD, TREE = "1" * 40, "2" * 40, "3" * 40
FULL = ["dart", "app-0", "app-1"]


class SelectionTest(unittest.TestCase):
    def test_documentation_and_packaged_assets(self):
        self.assertEqual(ci.select(["docs/a.md", "apps/comicnotes/README.md", "website/README.md"]),
                         ([], False, ""))
        self.assertEqual(ci.select(["apps/comicnotes/assets/cloud_providers/README.md"]),
                         (FULL, False, "apps/comicnotes"))

    def test_site_sources_trigger_only_the_website_check(self):
        for path in [
            "website/index.html", "website/styles.css", "website/site.js", "website/build.mjs",
            "website/check.mjs", "website/vendor/marked.mjs", "website/assets/app-icon.png",
            "docs/guide/features.md", "docs/media/cover.WEBP", "docs/project-status.md",
            "docs/manjian-agent.md", "docs/third-party-notices.md",
        ]:
            with self.subTest(path=path):
                self.assertEqual(ci.select([path]), (["website"], False, ""))
        self.assertEqual(ci.select(["docs/media/README.md", "docs/validation/session.md"]),
                         ([], False, ""))

    def test_mixed_changes_preserve_both_plans_in_any_order(self):
        paths = ["tools/ci_quality.py", "docs/guide/features.md", "website/site.js"]
        for changes in [paths, reversed(paths)]:
            self.assertEqual(ci.select(changes), ([*FULL, "website"], True, ""))
        self.assertEqual(ci.select(["website/site.js", "packages/x/test/x_test.dart"]),
                         (["dart", "website"], False, "packages/x"))

    def test_packages_and_app(self):
        self.assertEqual(ci.select(["packages/x/test/x_test.dart"]), (["dart"], False, "packages/x"))
        self.assertEqual(ci.select(["packages/x/lib/x.dart", "packages/x/test/x_test.dart",
                                    "apps/comicnotes/lib/y.dart"]),
                         (FULL, False, "apps/comicnotes,packages/x"))
        self.assertEqual(ci.select(["apps/comicnotes/test/reader_test.dart"]),
                         (FULL, False, "apps/comicnotes"))

    def test_native_and_shared_paths(self):
        for path in [
            "apps/comicnotes/lib/main.dart", "apps/comicnotes/lib/app/app_dependencies_base.dart",
            "apps/comicnotes/macos/Runner/MainFlutterWindow.swift", "apps/comicnotes/lib/platform/auth.dart",
            "packages/comicnotes_source_115/lib/api.dart", "packages/comicnotes_source_baidu/lib/api.dart",
            "apps/comicnotes/integration_test/keychain_smoke_test.dart", "tools/check_cloud_auth_macos.sh",
        ]:
            with self.subTest(path=path):
                self.assertTrue(ci.select([path])[1])
        for path in [*ci.SHARED, "packages/x/pubspec.yaml", "apps/bad,name/lib/a.dart",
                     "packages/bad\nname/test/x.dart"]:
            with self.subTest(path=path):
                self.assertEqual(ci.select([path]), (FULL, True, ""))
        self.assertEqual(ci.select(["apps/comicnotes/pubspec.yaml"]), ([*FULL, "website"], True, ""))
        self.assertEqual(ci.select(None), ([*FULL, "website"], True, ""))
        self.assertEqual(ci.select([], False), (FULL, False, ""))
        self.assertEqual(ci.select([], True), (FULL, True, ""))

    def test_real_merge_matches_only_identical_pr(self):
        def planned(event, tree=TREE, base=BASE, parents=(BASE, HEAD), pool="", path="lib/a.dart"):
            with patch.object(ci, "git", side_effect=[
                " ".join((tree, *parents)), "apps/comicnotes/" + path + "\0"
            ]):
                return ci.plan(event, base, False, pool)

        pr = planned("pull_request")
        push = planned("push")
        self.assertEqual(push["fingerprint"], pr["fingerprint"])
        self.assertEqual(push["pr_head"], HEAD)
        self.assertFalse(pr["pr_head"])
        self.assertFalse(planned("push", parents=(BASE,))["pr_head"])
        self.assertFalse(planned("push", base="")["pr_head"])
        self.assertFalse(planned("push", parents=())["pr_head"])
        for changed in [planned("push", tree="4" * 40), planned("push", base=""),
                        planned("push", parents=(BASE, "5" * 40)), planned("workflow_dispatch"),
                        planned("push", pool="self-hosted"), planned("push", path="macos/Runner/A.swift")]:
            self.assertNotEqual(pr["fingerprint"], changed["fingerprint"])


class ReuseTest(unittest.TestCase):
    def setUp(self):
        self.repo = "example/ComicNotes"
        self.key = "a" * 64
        self.tasks = {*FULL, "macos"}
        self.run = dict(id=123, event="pull_request", head_sha=HEAD, status="completed",
                        conclusion="success", head_repository={"full_name": self.repo},
                        path=".github/workflows/comicnotes-quality.yml")
        self.jobs = [dict(name="checks / " + task, conclusion="success",
                          steps=[dict(name="Check out " + self.key, conclusion="success")])
                     for task in sorted(self.tasks)]

    def check(self):
        with patch.object(ci, "api", side_effect=[{"workflow_runs": [self.run]}, {"jobs": self.jobs}]):
            return ci.verified_run(self.repo, HEAD, self.key, self.tasks)

    def test_exact_success_only(self):
        self.assertEqual(self.check(), 123)
        for field, value in [("conclusion", "failure"), ("conclusion", "cancelled"),
                             ("head_repository", {"full_name": "fork/ComicNotes"}),
                             ("head_sha", BASE), ("path", "other"), ("event", "push")]:
            with self.subTest(field=field), patch.dict(self.run, {field: value}):
                self.assertIsNone(self.check())
        for job in self.jobs:
            with patch.dict(job, conclusion="skipped"):
                self.assertIsNone(self.check())
            with patch.dict(job["steps"][0], name="Check out " + "b" * 64):
                self.assertIsNone(self.check())
        self.jobs.pop()
        self.assertIsNone(self.check())

    def test_absent_or_pending_run(self):
        for runs in [[], [dict(self.run, status="in_progress", conclusion=None)]]:
            with patch.object(ci, "api", return_value={"workflow_runs": runs}), patch.object(ci.time, "sleep"):
                self.assertIsNone(ci.verified_run(self.repo, HEAD, self.key, self.tasks))

    def test_website_reuse_requires_the_actual_site_job(self):
        self.tasks.add("website")
        self.assertIsNone(self.check())
        site_job = dict(name="checks / website", conclusion="success",
                        steps=[dict(name="Check out " + self.key, conclusion="success")])
        self.jobs.append(site_job)
        self.assertEqual(self.check(), 123)
        self.tasks = {"website"}
        self.jobs = [site_job]
        self.assertEqual(self.check(), 123)
        site_job["conclusion"] = "skipped"
        self.assertIsNone(self.check())

    def test_recently_completed_run_and_no_macos_required(self):
        tasks = set(FULL)
        responses = [
            {"workflow_runs": [dict(self.run, status="in_progress", conclusion=None)]},
            {"workflow_runs": [self.run]},
            {"jobs": [job for job in self.jobs if not job["name"].endswith("macos")]},
        ]
        with patch.object(ci, "api", side_effect=responses), patch.object(ci.time, "sleep"):
            self.assertEqual(ci.verified_run(self.repo, HEAD, self.key, tasks), 123)

    def test_unavailable_or_incomplete_api_runs_checks(self):
        with tempfile.TemporaryDirectory(prefix="manjian-ci-reuse-") as tmp:
            env = dict(GITHUB_REPOSITORY=self.repo, PR_HEAD=HEAD, FINGERPRINT=self.key,
                       LINUX=json.dumps(FULL), MACOS="true", GITHUB_STEP_SUMMARY=Path(tmp) / "summary")
            for result in (OSError(), KeyError(), ValueError(), IncompleteRead(b"")):
                with patch.object(ci, "api", side_effect=result):
                    self.assertEqual(ci.reuse(env), {"verified": "false"})


class ShardTest(unittest.TestCase):
    def test_disjoint_complete_stable_even_with_nested_paths(self):
        with tempfile.TemporaryDirectory(prefix="manjian-ci-shard-") as tmp:
            root = Path(tmp)
            with patch.object(ci, "APP", root):
                with self.assertRaises(SystemExit):
                    ci.shard("app-0")
                names = ["test/a_test.dart", "test/nested/b test_test.dart", "test/z_test.dart"]
                for name in [*reversed(names), "test/helper.dart", "integration_test/other_test.dart"]:
                    path = root / name
                    path.parent.mkdir(parents=True, exist_ok=True)
                    path.touch()
                self.assertEqual(ci.shard("app-0"), names[::2])
                self.assertEqual(ci.shard("app-1"), names[1::2])


if __name__ == "__main__":
    unittest.main(verbosity=2)
