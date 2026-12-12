"""Offline checks using a throwaway local repository."""

from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest


class ReferenceOverlapTest(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory(prefix="manjian-overlap-")
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        checker = Path(__file__).resolve().parents[1] / "check_reference_overlap.py"
        (self.root / "tools").mkdir()
        self.script = shutil.copyfile(checker, self.root / "tools" / checker.name)
        self.git("init", "--quiet")
        (self.root / "data.bin").write_bytes(b"\x00\xff")
        self.source = "firstLongLine();\nsecondLongLine();\nthirdLongLine();\nlastLongLine();\n"
        (self.root / "old.dart").write_text(self.source)
        self.git("add", "data.bin", "old.dart")
        self.git("-c", "user.name=Fixture", "-c", "user.email=test@example.invalid",
                 "-c", "commit.gpgSign=false", "commit", "-qm", "reference")

    def git(self, *args):
        return subprocess.check_output(["git", *args], cwd=self.root)

    def run_check(self, *args):
        return subprocess.run([sys.executable, self.script, *args],
                              capture_output=True, text=True, timeout=10)

    def test_reads_worktree_including_new_files_without_writing_to_git(self):
        (self.root / "old.dart").write_text("changedCode();\n")
        (self.root / "new file.dart").write_text(
            "// comment\n" + self.source.replace("();", " ( ) ;"))
        (self.root / "data.bin").rename(self.root / "renamed.bin")
        before = self.git("status", "--porcelain")
        result = self.run_check("HEAD")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("renamed.bin  <->  HEAD:data.bin", result.stdout)
        self.assertIn("new file.dart:2  <->  HEAD:old.dart:1", result.stdout)
        self.assertIn("1 distinct exact blobs. 1 partial source pairs", result.stdout)
        self.assertNotIn("new file.dart", self.run_check("--lines", "5", "HEAD").stdout)
        self.assertEqual(before, self.git("status", "--porcelain"))

    def test_repeated_windows_count_once_and_report_the_first_location(self):
        path = self.root / "old.dart"
        path.write_text(self.source * 2)
        self.git("add", "old.dart")
        self.git("-c", "user.name=Fixture", "-c", "user.email=test@example.invalid",
                 "-c", "commit.gpgSign=false", "commit", "-qm", "repeated lines")
        path.write_text("// changed\n" + self.source * 3)
        result = self.run_check("HEAD")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("    4  old.dart:2  <->  HEAD:old.dart:1", result.stdout)

    def test_missing_local_refs_cannot_pass_as_a_clean_result(self):
        for refs in ([], ["HEAD", "no-such-ref"]):
            result = self.run_check(*refs)
            self.assertEqual(result.returncode, 2)
            self.assertIn("Local Git ref", result.stderr)
            self.assertNotIn("distinct exact blobs", result.stdout)


if __name__ == "__main__":
    unittest.main()
