"""Finalize synthetic multi-platform packages only. Never install or publish."""

import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import finalize_release as release


def digest(data):
    return hashlib.sha256(data).hexdigest()


class FinalizeTests(unittest.TestCase):
    def setUp(self):
        workspace = tempfile.TemporaryDirectory(prefix='manjian-release-inventory-')
        self.addCleanup(workspace.cleanup)
        root = Path(workspace.name)
        self.folder = root / 'Manjian-1.0.6+65'
        self.folder.mkdir()
        self.manifest = self.folder / release.MANIFEST
        self.sums = self.folder / release.SUMS
        self.sums.write_bytes(b'previous sums')
        self.mac_manifest = root / 'mac-build.json'
        common = {
            'format': 1, 'version': '1.0.6', 'build': '65', 'commit': 'a' * 40,
            'flutter': '3.44.9', 'lockfileSha256': 'b' * 64,
        }
        self.packages = {}
        records = {}
        for key, suffix in {
            'android': 'android-arm64.apk', 'ios': 'iOS-iPadOS-arm64-unsigned.ipa',
            'macos': 'macOS-universal.dmg', 'macosUpdate': 'macOS-universal.pkg',
            'windows': 'windows-x64-setup.exe',
        }.items():
            name = 'Manjian-1.0.6+65-' + suffix
            data = b'xar!test-only-package' if key == 'macosUpdate' else name.encode()
            path = self.folder / name
            path.write_bytes(data)
            self.packages[key] = path
            records[key] = {'name': name, 'size': len(data), 'sha256': digest(data)}
        records['macos']['bundleId'] = 'com.example.comicnotes'
        records['android'].update(applicationId='com.manjian.preview.android', versionCode=2065)
        self.update = dict(records.pop('macosUpdate'), bundleId='com.example.comicnotes', signing='unsigned')
        self.info = dict(common, tag='v1.0.6', repository='https://github.com/threeyang3/ComicNotes',
                         artifacts=records, verification={'limits': {'安装': '未验收'}})
        self.mac = dict(common, bundleId='com.example.comicnotes', requestedArchitectures=['arm64', 'x86_64'],
                        openListQuickAuthorizationEnabled=False, pkgSigning='unsigned',
                        pkgSha256=self.update['sha256'], dmgSha256=records['macos']['sha256'])
        self.save()

    def save(self):
        self.mac_manifest.write_bytes(json.dumps(self.mac).encode())
        self.manifest.write_bytes(json.dumps(self.info).encode())

    def files(self):
        return {p.name: p.read_bytes() for p in self.folder.iterdir()}

    def test_mac_only_is_explicit_and_rejects_mixed_builds(self):
        self.info['platforms'] = ['macos']
        self.info['artifacts'] = {'macos': self.info['artifacts']['macos']}
        self.save()
        self.rejected()
        for key in ('windows', 'ios', 'android'):
            self.packages[key].unlink()
        release.finalize(self.folder, self.mac_manifest)
        release.finalize(self.folder, check=True)
        self.assertEqual(set(json.loads(self.manifest.read_bytes())['artifacts']), {'macos', 'macosUpdate'})
        self.assertEqual(len(self.sums.read_text().splitlines()), 3)

    def rejected(self):
        before = self.files()
        with self.assertRaises(ValueError):
            release.finalize(self.folder, self.mac_manifest)
        self.assertEqual(self.files(), before)

    def test_cli_adds_update_retains_evidence_and_checks_final_bytes(self):
        cmd = [sys.executable, '-B', release.__file__, str(self.folder)]
        subprocess.run(cmd + ['--macos-manifest', str(self.mac_manifest)], capture_output=True, check=True)
        finished = self.files()
        self.info['artifacts']['macosUpdate'] = self.update
        self.assertEqual(json.loads(finished[release.MANIFEST]), self.info)
        expected = ''.join(f'{digest(data)}  {name}\n' for name, data in sorted(finished.items())
                           if name != release.SUMS)
        self.assertEqual(self.sums.read_bytes(), expected.encode())
        subprocess.run(cmd + ['--check'], capture_output=True, check=True)
        self.assertEqual(self.files(), finished)
        release.finalize(self.folder, self.mac_manifest)
        self.assertEqual(self.files(), finished)
        self.manifest.write_bytes(self.manifest.read_bytes() + b'\n')
        with self.assertRaises(ValueError):
            release.finalize(self.folder, check=True)

    def test_every_package_must_match_its_original_digest(self):
        for key, file in self.packages.items():
            data = file.read_bytes()
            with self.subTest(key=key):
                file.write_bytes(data[:-1] + b'!')
                self.rejected()
                file.unlink()
                self.rejected()
                file.write_bytes(data)

    def test_rejects_renames_wrong_sizes_and_wrong_build_identity(self):
        for owner, key, value in [
            (self.info, 'tag', 'v1.0.5'), (self.info, 'repository', 'https://example.invalid'),
            (self.info['artifacts']['ios'], 'name', '../other.ipa'),
            (self.info['artifacts']['android'], 'versionCode', 65),
            (self.info['artifacts']['macos'], 'bundleId', 'wrong.id'),
            (self.info['artifacts']['windows'], 'size', 42),
            (self.mac, 'commit', 'c' * 40), (self.mac, 'pkgSigning', 'other'),
            (self.mac, 'openListQuickAuthorizationEnabled', True),
            (self.mac, 'dmgSha256', 'd' * 64), (self.mac, 'requestedArchitectures', ['arm64']),
        ]:
            with self.subTest(field=key):
                original = owner[key]
                owner[key] = value
                self.save()
                self.rejected()
                owner[key] = original

    def test_missing_build_evidence_or_mislabeled_pkg_cannot_be_added(self):
        with self.assertRaises(ValueError):
            release.finalize(self.folder)
        package = self.packages['macosUpdate']
        package.write_bytes(b'nothing to install')
        self.mac['pkgSha256'] = digest(package.read_bytes())
        self.save()
        self.rejected()

    def test_no_extra_installer_and_no_duplicate_manifest_keys(self):
        extra = self.folder / 'other.apk'
        extra.write_bytes(b'stale')
        self.rejected()
        extra.unlink()
        self.manifest.write_bytes(b'{"format":1,' + self.manifest.read_bytes()[1:])
        self.rejected()

    def test_rolls_back_manifest_if_sums_replace_fails(self):
        previous = self.files()
        rename = os.replace

        def broken(src, dest):
            if dest == self.sums:
                raise OSError('Simulated replacement failure')
            rename(src, dest)

        with patch.object(os, 'replace', side_effect=broken), self.assertRaises(OSError):
            release.finalize(self.folder, self.mac_manifest)
        self.assertEqual(self.files(), previous)

    def test_does_not_follow_symlinks(self):
        file = self.packages['macosUpdate']
        duplicate = self.folder.parent / 'backup'
        file.rename(duplicate)
        try:
            file.symlink_to(duplicate)
        except OSError:
            self.skipTest('Host does not allow creating symlinks.')
        self.rejected()
        file.unlink()
        duplicate.rename(file)
        self.sums.unlink()
        self.sums.symlink_to(self.mac_manifest)
        self.rejected()
