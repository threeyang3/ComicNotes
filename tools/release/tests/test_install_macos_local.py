import contextlib
import io
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import build_macos_beta as release
import install_macos_local as local


class LocalReplacementTests(unittest.TestCase):
    def setUp(self):
        workspace = tempfile.TemporaryDirectory(prefix='manjian-replace-test-')
        self.addCleanup(workspace.cleanup)
        self.root = Path(workspace.name)
        self.temp = self.root / 'production'
        self.target = self.root / 'Applications/漫笺.app'
        self.app = self.temp / 'comicnotes.app'
        self.policy = {'executable': 'comicnotes', 'bundle_id': 'com.example.comicnotes'}
        self.info = {'CFBundleIdentifier': self.policy['bundle_id'], 'CFBundleExecutable': 'comicnotes',
                     'CFBundleShortVersionString': '1.0.3', 'CFBundleVersion': '61'}
        for bundle, data in ((self.app, b'new'), (self.target, b'old')):
            (bundle / local.FRAMEWORK).mkdir(parents=True)
            (bundle / local.FRAMEWORK / 'App').write_bytes(data)
            (bundle / 'Contents/Info.plist').write_bytes(plistlib.dumps(self.info))
            (bundle / 'Contents/Resources').mkdir()
            (bundle / 'Contents/Resources/ManjianEntrypoint').write_text('lib/main.dart')
        signed = self.root / 'Library/Application Support/ManjianSigning/ManjianCredentials'
        for helper in (signed, self.target / local.HELPER):
            helper.parent.mkdir(parents=True)
            helper.write_bytes(b'immutable signed fixture')
        entitlements = self.temp / 'source/apps/comicnotes/macos/Runner/Release.entitlements'
        entitlements.parent.mkdir(parents=True)
        entitlements.write_bytes(plistlib.dumps({'sandbox': True}))
        self.commands = []
        self.indexed = b''
        self.legacy_id = b''
        self.pgrep = 1
        for override in (patch.object(local, 'REPO', self.root), patch.object(local, 'TARGET', self.target),
                         patch.object(Path, 'home', return_value=self.root),
                         patch.object(local, 'run', side_effect=self.run_command),
                         patch.object(local, 'signed_entitlements', return_value={'sandbox': True})):
            override.start()
            self.addCleanup(override.stop)

    def run_command(self, argv, **kwargs):
        self.commands.append(argv)
        executable = Path(argv[0]).name
        self.assertIn(executable, ['pgrep', 'openssl', 'mdfind', 'codesign', 'plutil'])
        if executable == 'plutil':
            return subprocess.CompletedProcess(argv, 0 if self.legacy_id else 1, self.legacy_id, b'')
        output = {'openssl': b'SHA1 Fingerprint=' + b'F1:' * 19 + b'F1',
                  'mdfind': self.indexed}.get(executable, b'')
        code = self.pgrep if executable == 'pgrep' else 0
        return subprocess.CompletedProcess(argv, code, output, b'')

    def install(self):
        with contextlib.redirect_stdout(io.StringIO()):
            local.install(self.app, '1.0.3', '61', self.policy, self.temp)

    def assert_only(self, data):
        self.assertEqual((self.target / local.FRAMEWORK / 'App').read_bytes(), data)
        self.assertEqual(list(self.target.parent.iterdir()), [self.target])

    def test_snapshot_includes_working_sources_and_rejects_linked_inputs(self):
        source = self.temp / 'snapshot'
        app = self.root / 'apps/comicnotes'
        app.mkdir(parents=True)
        (app / 'pubspec.yaml').write_text('version: 1.0.3+61\n')
        (app / 'new file.dart').write_text('local fixture')
        listed = b'apps/comicnotes/pubspec.yaml\0apps/comicnotes/new file.dart\0'
        with patch.object(local, 'run', return_value=subprocess.CompletedProcess([], 0, listed)) as command:
            self.assertEqual(local.snapshot(self.root, source), ('1.0.3', '61'))
            self.assertIn('--others', command.call_args.args[0])
            self.assertIn('--exclude-standard', command.call_args.args[0])
            self.assertEqual((source / 'apps/comicnotes/new file.dart').read_text(), 'local fixture')
            self.assertFalse((source / 'Applications').exists())
            (app / 'new file.dart').unlink()
            (app / 'new file.dart').symlink_to(app / 'pubspec.yaml')
            with self.assertRaisesRegex(local.ReleaseError, 'local source'):
                local.snapshot(self.root, source)

    def test_local_build_only_uses_locked_dependencies_and_production_entrypoint(self):
        with patch.object(release, 'run') as run, \
                patch.dict(os.environ, {'FLUTTER_TARGET': 'preview', 'DART_DEFINES': 'preview'}):
            release.build_release(self.temp / 'source', self.temp, 'flutter', '1.0.3', '61',
                                  local.ARCHES, revision='f' * 40 + '-dirty', offline=True)
        fetch, compile_app = run.call_args_list
        self.assertEqual(fetch.args[0], ['flutter', 'pub', 'get', '--offline', '--enforce-lockfile'])
        self.assertIn('--no-pub', compile_app.args[0])
        self.assertIn('--release', compile_app.args[0])
        self.assertIn('--dart-define=MANJIAN_REVISION=' + 'f' * 40 + '-dirty', compile_app.args[0])
        self.assertIn('--dart-define=MANJIAN_BUILD=61', compile_app.args[0])
        self.assertIn('lib/main.dart', compile_app.args[0])
        env = compile_app.kwargs['env']
        self.assertNotIn('FLUTTER_TARGET', env)
        self.assertNotIn('DART_DEFINES', env)
        settings = Path(env['XCODE_XCCONFIG_FILE']).read_text()
        self.assertIn('ARCHS = arm64 x86_64', settings)
        self.assertIn('MANJIAN_CLOUD_AUTH_LOCAL_INSTALL = NO', settings)

    def test_check_build_skips_personal_signing_and_installation(self):
        with patch.object(local.sys, 'platform', 'darwin'), \
                patch.object(local.sys, 'argv', ['installer', '--check']), \
                patch.object(local, 'REPO', Path(__file__).resolve().parents[3]), \
                patch.object(local, 'build_checked', return_value=(self.app, '1.0.3', '61')) as build:
            self.assertEqual(local.main(), 0)
            self.assertFalse(build.call_args.args[0].exists())
            self.assertFalse(self.commands)
            self.assert_only(b'old')

    def test_rejects_downgrade_or_cloud_mode_change(self):
        for key, value in [('CFBundleVersion', '62'), ('CFBundleShortVersionString', '1.0.4'),
                           ('ManjianCloudAuthLocalInstall', 'YES'), ('ManjianCloudAuthBeta', 'YES')]:
            with self.subTest(key=key), self.assertRaises(local.ReleaseError):
                local.verify_upgrade({**self.info, key: value}, '1.0.3', '61')

    def test_rejects_helper_or_entrypoint_change_before_signing(self):
        stamp = self.target / 'Contents/Resources/ManjianEntrypoint'
        stamp.write_text('alternate')
        with self.assertRaisesRegex(local.ReleaseError, 'entrypoint'):
            self.install()
        stamp.write_text('lib/main.dart')
        (self.target / local.HELPER).write_bytes(b'changed')
        with self.assertRaisesRegex(local.ReleaseError, 'helper'):
            self.install()
        self.assertFalse(any('--force' in cmd for cmd in self.commands))
        self.assert_only(b'old')

    def test_running_or_unknown_process_state_stops_replacement(self):
        for self.pgrep in [0, 2]:
            with self.assertRaisesRegex(local.ReleaseError, 'closed'):
                self.install()
            self.assert_only(b'old')

    def test_other_identifier_ignored_but_unindexed_debug_copy_blocks(self):
        other = self.root / 'example.app/Contents'
        other.mkdir(parents=True)
        (other / 'Info.plist').write_bytes(plistlib.dumps({'CFBundleIdentifier': 'different'}))
        self.indexed = b'\0'.join(map(os.fsencode, [self.app, self.target, other.parent]))
        local.check_destinations(self.target, self.policy, self.temp)
        duplicate = self.root / 'apps/comicnotes/build/macos/Build/Products/Debug/demo.app'
        shutil.copytree(self.target, duplicate)
        with self.assertRaisesRegex(local.ReleaseError, 'Another Manjian'):
            self.install()
        self.assertTrue(duplicate.is_dir())
        self.assert_only(b'old')

    def test_unrelated_broken_xml_does_not_hide_a_damaged_duplicate(self):
        other = self.root / 'Applications/launcher.app'
        contents = other / 'Contents'
        contents.mkdir(parents=True)
        path = contents / 'Info.plist'
        broken = b'<?xml version="1.0"?><plist><dict>&</dict></plist>'
        path.write_bytes(broken)
        local.check_destinations(self.target, self.policy, self.temp)
        self.assertEqual(path.read_bytes(), broken)
        self.indexed = os.fsencode(other)
        with self.assertRaisesRegex(local.ReleaseError, 'Another Manjian'):
            local.check_destinations(self.target, self.policy, self.temp)
        self.indexed = b''
        path.write_bytes(broken + self.policy['bundle_id'].encode())
        with self.assertRaisesRegex(local.ReleaseError, 'Another Manjian'):
            local.check_destinations(self.target, self.policy, self.temp)
        path.unlink()
        (contents / 'MacOS').mkdir()
        (contents / 'MacOS/comicnotes').touch()
        with self.assertRaisesRegex(local.ReleaseError, 'Another Manjian'):
            local.check_destinations(self.target, self.policy, self.temp)

    def test_native_legacy_bundle_identifier_is_honored(self):
        other = self.root / 'Applications/legacy.app/Contents'
        other.mkdir(parents=True)
        (other / 'Info.plist').write_bytes(b'{CFBundleIdentifier = legacy;}')
        self.legacy_id = b'legacy\n'
        local.check_destinations(self.target, self.policy, self.temp)
        self.legacy_id = self.policy['bundle_id'].encode() + b'\n'
        with self.assertRaisesRegex(local.ReleaseError, 'Another Manjian'):
            local.check_destinations(self.target, self.policy, self.temp)

    def test_never_reuses_an_existing_staging_directory(self):
        stage = self.target.parent / local.STAGING
        stage.mkdir()
        sentinel = stage / 'in-progress'
        sentinel.write_text('busy')
        with self.assertRaisesRegex(local.ReleaseError, 'interrupted'):
            self.install()
        self.assertEqual(sentinel.read_text(), 'busy')

    @unittest.skipUnless(sys.platform == 'darwin', 'requires real Darwin directory swap')
    def test_application_changed_at_swap_is_restored_not_deleted(self):
        swap = local.swap
        saved = self.root / 'initial'

        def changed(first, second):
            if not saved.exists():
                second.rename(saved)
                second.mkdir()
                (second / 'unrelated').write_text('preserve')
            swap(first, second)

        with patch.object(local, 'swap', side_effect=changed), \
                self.assertRaisesRegex(local.ReleaseError, 'during the exchange'):
            self.install()
        self.assertEqual((self.target / 'unrelated').read_text(), 'preserve')
        self.assertEqual((saved / local.FRAMEWORK / 'App').read_bytes(), b'old')
        self.assertFalse((self.target.parent / local.STAGING).exists())

    def test_staged_signature_failure_never_swaps(self):
        with patch.object(local, 'signed_entitlements', return_value={}), \
                patch.object(local, 'swap') as swap, self.assertRaisesRegex(local.ReleaseError, 'verification'):
            self.install()
        swap.assert_not_called()
        self.assert_only(b'old')

    @unittest.skipUnless(sys.platform == 'darwin', 'requires real Darwin directory swap')
    def test_signed_fixture_exchanged_in_place_without_leftover_backup(self):
        (self.target / 'obsolete').write_bytes(b'old')
        self.install()
        self.assert_only(b'new')
        self.assertFalse(self.app.exists())
        self.assertFalse((self.target / 'obsolete').exists())
        self.assertEqual((self.target / local.HELPER).read_bytes(), b'immutable signed fixture')
        signed = [cmd[-1] for cmd in self.commands if '--force' in cmd]
        self.assertEqual(signed, [str(self.app / local.FRAMEWORK), str(self.app)])

    @unittest.skipUnless(sys.platform == 'darwin', 'requires real Darwin directory swap')
    def test_post_swap_verification_failure_restores_original(self):
        with patch.object(local, 'signed_entitlements', side_effect=[{'sandbox': True}, {}]), \
                self.assertRaisesRegex(local.ReleaseError, 'verification'):
            self.install()
        self.assert_only(b'old')

    @unittest.skipUnless(sys.platform == 'darwin', 'requires real Darwin directory swap')
    def test_failed_rollback_protects_original_from_cleanup(self):
        swap = local.swap

        def fail_second(first, second):
            if (first / local.FRAMEWORK / 'App').read_bytes() == b'old':
                raise OSError('forced rollback failure')
            swap(first, second)

        with patch.object(local, 'swap', side_effect=fail_second), \
                patch.object(local, 'signed_entitlements', side_effect=[{'sandbox': True}, {}]), \
                self.assertRaisesRegex(local.ReleaseError, 'Original retained'):
            self.install()
        saved = self.target.parent / local.STAGING / self.target.name
        with self.assertRaisesRegex(local.ReleaseError, 'interrupted'):
            local.check_destinations(self.target, self.policy, self.temp)
        self.assertEqual((saved / local.FRAMEWORK / 'App').read_bytes(), b'old')
        self.assertFalse(local.is_inside(saved, self.temp))


if __name__ == '__main__':
    unittest.main()
