from pathlib import Path
import plistlib
import sys
import tempfile
import unittest
from unittest.mock import patch
import zipfile

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import build_ipad_beta as build


class IosReleaseTests(unittest.TestCase):
    def setUp(self):
        workspace = tempfile.TemporaryDirectory(prefix='manjian-ios-release-test-')
        self.addCleanup(workspace.cleanup)
        self.root = Path(workspace.name)
        self.ipa = self.root / 'release.ipa'
        self.info = {
            'CFBundleIdentifier': 'com.manjian.preview.ipad',
            'CFBundleExecutable': 'Runner',
            'CFBundleSupportedPlatforms': ['iPhoneOS'],
            'CFBundleShortVersionString': '1.2.3',
            'CFBundleVersion': '45',
            'UIDeviceFamily': [1, 2],
        }

    def write_archive(self, path, extra=None):
        with zipfile.ZipFile(path, 'w') as archive:
            archive.writestr(build.APP + 'Info.plist', plistlib.dumps(self.info))
            for binary in ('Runner', 'Frameworks/App.framework/App', 'Frameworks/Flutter.framework/Flutter'):
                archive.writestr(build.APP + binary, b'fixture')
            if extra:
                archive.writestr(build.APP + extra, b'fixture')

    def test_universal_requires_both_device_families_and_legacy_default_accepts_only_ipad(self):
        self.write_archive(self.ipa)
        build.verify_archive(self.ipa, '1.2.3', '45', 'universal')
        with self.assertRaisesRegex(RuntimeError, 'UIDeviceFamily'):
            build.verify_archive(self.ipa, '1.2.3', '45')
        for families in ([1], [2], [1, 2, 3]):
            self.info['UIDeviceFamily'] = families
            self.write_archive(self.ipa)
            with self.subTest(families=families), self.assertRaisesRegex(RuntimeError, 'UIDeviceFamily'):
                build.verify_archive(self.ipa, '1.2.3', '45', 'universal')
        self.info['UIDeviceFamily'] = [2]
        self.write_archive(self.ipa)
        build.verify_archive(self.ipa, '1.2.3', '45')

    def test_universal_rejects_changed_identity_version_and_simulator(self):
        for key, value in {
            'CFBundleIdentifier': 'com.example.other',
            'CFBundleShortVersionString': '1.2.2',
            'CFBundleVersion': '44',
            'CFBundleSupportedPlatforms': ['iPhoneSimulator'],
        }.items():
            with self.subTest(key=key), patch.dict(self.info, {key: value}):
                self.write_archive(self.ipa)
                with self.assertRaisesRegex(RuntimeError, key):
                    build.verify_archive(self.ipa, '1.2.3', '45', 'universal')

    def test_universal_rejects_private_files(self):
        for name in ('embedded.mobileprovision', 'signing.p12', 'comicnotes.sqlite-wal', 'ManjianCredentials'):
            self.write_archive(self.ipa, name)
            with self.subTest(name=name), self.assertRaisesRegex(RuntimeError, 'private file'):
                build.verify_archive(self.ipa, '1.2.3', '45', 'universal')

    def test_universal_build_keeps_private_quick_auth_in_beta(self):
        self._check_universal_build('true')

    def test_public_ipa_disables_private_quick_auth_and_cloud_preview(self):
        self._check_universal_build('false', channel='release')

    def _check_universal_build(self, private_test, **options):
        app = self.root / 'apps/comicnotes'
        app.mkdir(parents=True)
        (app / 'pubspec.yaml').write_text('version: 1.2.3+45\n')
        policy = self.root / 'tools/release/policy.json'
        policy.parent.mkdir(parents=True)
        policy.write_text('{"flutter_version":"test-sdk"}')

        def fake_run(command, **kwargs):
            if command[0] == 'flutter':
                env = kwargs['env']
                config = Path(env['XCODE_XCCONFIG_FILE']).read_text()
                self.assertEqual(config.strip(), 'TARGETED_DEVICE_FAMILY = 1,2')
                self.assertNotIn('DART_DEFINES', env)
                self.assertIn('--no-codesign', command)
                self.assertEqual([arg for arg in command if 'MANJIAN_IPAD_PRIVATE_TEST=' in arg],
                                 [f'--dart-define=MANJIAN_IPAD_PRIVATE_TEST={private_test}'])
                self.assertIn('--dart-define=MANJIAN_CLOUD_AUTH_PREVIEW=false', command)
                self.assertNotIn('--dart-define=MANJIAN_CLOUD_AUTH_PREVIEW=true', command)
                self.assertIn('--dart-define=MANJIAN_REVISION=abc123', command)
                self.assertIn('--dart-define=MANJIAN_VERSION=1.2.3', command)
                self.assertIn('--dart-define=MANJIAN_BUILD=45', command)
            elif '-k' in command:
                self.write_archive(command[-1])

        with (
            patch.object(build.sys, 'platform', 'darwin'),
            patch.object(build, 'clean_head', return_value='abc123'),
            patch.object(build.shutil, 'which', return_value='flutter'),
            patch.object(build, 'output_of', return_value='{"frameworkVersion":"test-sdk"}'),
            patch.dict(build.os.environ, {'DART_DEFINES': 'unexpected'}),
            patch.object(build.subprocess, 'run', side_effect=fake_run) as run,
            patch.object(build, 'inspect_payload'),
        ):
            commit, digest = build.build_ipa(self.root, self.ipa, 'universal', **options)
            self.assertEqual(run.call_args_list[0].args[0][:4], ['flutter', 'build', 'ios', '--release'])
            self.assertEqual(commit, 'abc123')
            self.assertEqual(build.sha256(self.ipa), digest)
            self.info['UIDeviceFamily'] = [2]
            rejected = self.root / 'wrong-family.ipa'
            with self.assertRaisesRegex(RuntimeError, 'UIDeviceFamily'):
                build.build_ipa(self.root, rejected, 'universal', **options)
            self.assertFalse(rejected.exists())


if __name__ == '__main__':
    unittest.main()
