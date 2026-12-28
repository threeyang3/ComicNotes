import json
from pathlib import Path
import plistlib
import subprocess
import shutil
import sys
import tempfile
import unittest
from unittest.mock import patch
import xml.etree.ElementTree as ET

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import build_macos_beta as build


class PayloadTests(unittest.TestCase):
    def setUp(self):
        self.workspace = tempfile.TemporaryDirectory(prefix='manjian-release-test-')
        self.addCleanup(self.workspace.cleanup)
        self.root = Path(self.workspace.name)
        self.app = self.root / '漫笺.app'
        self.policy = {'bundle_id': 'com.example.comicnotes', 'executable': 'comicnotes',
                       'minimum_macos': '12.0'}
        self.info = {'CFBundleIdentifier': 'com.example.comicnotes',
                     'CFBundleExecutable': 'comicnotes', 'CFBundleShortVersionString': '0.1.0',
                     'CFBundleVersion': '2', 'LSMinimumSystemVersion': '12.0',
                     'ManjianCloudAuthLocalInstall': 'NO'}
        (self.app / 'Contents/MacOS').mkdir(parents=True)
        (self.app / 'Contents/Resources').mkdir()
        (self.app / 'Contents/MacOS/comicnotes').write_bytes(b'\xcf\xfa\xed\xfefake fixture')
        (self.app / 'Contents/Resources/ManjianEntrypoint').write_text('lib/main.dart\n')
        self.write_info()

    def write_info(self):
        (self.app / 'Contents/Info.plist').write_bytes(plistlib.dumps(self.info))

    def check(self):
        return build.check_payload(self.app, self.policy, '0.1.0', '2')

    def test_normal_payload(self):
        self.assertEqual(self.check(), self.info)

    def test_bundle_identity_change_rejected(self):
        self.info['CFBundleIdentifier'] = 'com.example.other'
        self.write_info()
        with self.assertRaises(build.ReleaseError):
            self.check()

    def test_wrong_version_or_build_rejected(self):
        for key in ['CFBundleVersion', 'CFBundleShortVersionString']:
            old = self.info[key]
            self.info[key] = '999'
            self.write_info()
            with self.subTest(key=key), self.assertRaises(build.ReleaseError):
                self.check()
            self.info[key] = old

    def test_personal_cloud_flag_rejected(self):
        self.info['ManjianCloudAuthLocalInstall'] = 'YES'
        self.write_info()
        with self.assertRaises(build.ReleaseError):
            self.check()

    def test_beta_cloud_flag_must_match_requested_package(self):
        with self.assertRaises(build.ReleaseError):
            build.check_payload(self.app, self.policy, '0.1.0', '2', cloud_quick_auth=True)
        self.info['ManjianCloudAuthBeta'] = 'YES'
        self.write_info()
        with self.assertRaises(build.ReleaseError):
            self.check()
        self.assertEqual(
            build.check_payload(self.app, self.policy, '0.1.0', '2', cloud_quick_auth=True),
            self.info,
        )

    def test_private_and_debug_payloads_rejected(self):
        for name in ['ManjianCredentials', 'comicnotes.sqlite-wal', 'fixture.sqlite',
                     'key.p12', 'key.key', 'kernel_blob.bin', 'note-attachments']:
            item = self.app / 'Contents/Resources' / name
            item.write_bytes(b'not a secret')
            with self.subTest(name=name), self.assertRaises(build.ReleaseError):
                self.check()
            item.unlink()

    def test_private_key_header_in_configuration_rejected(self):
        (self.app / 'Contents/Resources/misc.txt').write_text('-----BEGIN PRIVATE KEY-----\n')
        with self.assertRaises(build.ReleaseError):
            self.check()

    def test_test_entrypoint_rejected(self):
        (self.app / 'Contents/Resources/ManjianEntrypoint').write_text('integration_test/test.dart')
        with self.assertRaises(build.ReleaseError):
            self.check()

    def test_external_symlink_rejected(self):
        external = self.root / 'private.txt'
        external.write_text('private')
        (self.app / 'Contents/Resources/leak').symlink_to(external)
        with self.assertRaises(build.ReleaseError):
            self.check()
        self.assertEqual(external.read_text(), 'private')

    def test_internal_framework_style_symlink_allowed(self):
        resources = self.app / 'Contents/Resources'
        (resources / 'version').write_text('fixture')
        (resources / 'current').symlink_to('version')
        self.check()

    def test_forbidden_helper_cannot_be_hidden_as_internal_symlink(self):
        resources = self.app / 'Contents/Resources'
        (resources / 'ordinary').write_text('fixture')
        (resources / 'ManjianCredentials').symlink_to('ordinary')
        with self.assertRaises(build.ReleaseError):
            self.check()

    def test_invalid_or_missing_info_rejected(self):
        (self.app / 'Contents/Info.plist').write_text('not a plist')
        with self.assertRaises(build.ReleaseError):
            self.check()

    def test_minimum_os_does_not_silently_decrease(self):
        self.info['LSMinimumSystemVersion'] = '10.15'
        self.write_info()
        with self.assertRaises(build.ReleaseError):
            self.check()

    def native_runner(self, *, arch='arm64 x86_64', sandbox=True, adhoc=True):
        entitlements = {key: True for key in [
            'com.apple.security.app-sandbox', 'com.apple.security.network.client',
            'com.apple.security.network.server', 'com.apple.security.files.user-selected.read-write',
            'com.apple.security.files.bookmarks.app-scope',
        ]}
        entitlements['com.apple.security.app-sandbox'] = sandbox

        def call(argv, **kwargs):
            stdout, stderr = b'', b''
            if '-archs' in argv:
                stdout = arch.encode()
            elif '--entitlements' in argv:
                stdout = plistlib.dumps(entitlements)
            elif '--verbose=4' in argv:
                stderr = b'Signature=adhoc' if adhoc else b'Authority=Personal Signing'
            return subprocess.CompletedProcess(argv, 0, stdout, stderr)
        return call

    def test_native_validation_checks_all_binary_architectures(self):
        with patch.object(build, 'run', side_effect=self.native_runner()):
            result = build.verify_native(self.app, {'arm64', 'x86_64'})
        self.assertIn('Contents/MacOS/comicnotes', result['binaries'])
        with patch.object(build, 'run', side_effect=self.native_runner(arch='arm64')):
            with self.assertRaises(build.ReleaseError):
                build.verify_native(self.app, {'arm64', 'x86_64'})

    def test_native_validation_rejects_removed_sandbox_and_personal_signing(self):
        for options in ({'sandbox': False}, {'adhoc': False}):
            with patch.object(build, 'run', side_effect=self.native_runner(**options)):
                with self.subTest(options=options), self.assertRaises(build.ReleaseError):
                    build.verify_native(self.app, {'arm64'})

    def test_failed_detach_keeps_workspace(self):
        temp = self.root / 'owned-temp'
        temp.mkdir()
        (temp / 'keep').write_text('retained')
        result = subprocess.CompletedProcess([], 1, b'', b'busy')
        with patch.object(build, 'run', return_value=result), self.assertRaises(build.ReleaseError):
            build.cleanup_workspace(temp, temp / 'source', self.root, False, True, temp / 'mount')
        self.assertEqual((temp / 'keep').read_text(), 'retained')

    def test_non_macos_build_stops_before_creating_artifacts(self):
        with patch.object(build.sys, 'platform', 'linux'), self.assertRaises(build.ReleaseError):
            build.build_candidate(self.root, '0.1.0', '2', 'universal')
        self.assertFalse((self.root / 'build').exists())

    def test_pkg_refuses_an_extra_payload_or_existing_output(self):
        policy = {**self.policy, 'application_name': self.app.name}
        extra = self.root / 'Applications'
        extra.symlink_to('/Applications')
        target = self.root / 'updater.pkg'
        with self.assertRaises(build.ReleaseError):
            build.build_update_package(self.app, target, policy, '0.1.0', '2')
        extra.unlink()
        target.write_bytes(b'preserved')
        with self.assertRaises(build.ReleaseError):
            build.build_update_package(self.app, target, policy, '0.1.0', '2')
        self.assertEqual(target.read_bytes(), b'preserved')

    @unittest.skipUnless(sys.platform == 'darwin', 'Requires macOS packaging tools')
    def test_pkg_replaces_only_the_expected_app_and_requires_quit(self):
        # Build and inspect a real installer archive. Never run Installer or the fixture app.
        self.info['CFBundlePackageType'] = 'APPL'
        self.write_info()
        policy = {**self.policy, 'application_name': self.app.name}
        with tempfile.TemporaryDirectory(prefix='manjian-package-') as directory:
            output = Path(directory)
            target = output / 'Manjian-0.1.0+2-macOS-universal.pkg'
            with patch.object(build, 'verify_native', return_value={}) as verify:
                build.build_update_package(self.app, target, policy, '0.1.0', '2')
                verify.assert_called_once()
            expanded = output / 'expanded'
            build.run(['/usr/sbin/pkgutil', '--expand', str(target), str(expanded)])
            distribution = ET.parse(expanded / 'Distribution')
            self.assertEqual(distribution.find('pkg-ref/must-close/app').get('id'), policy['bundle_id'])
            self.assertEqual(distribution.find('domains').get('enable_anywhere'), 'false')
            self.assertEqual(distribution.find('domains').get('enable_currentUserHome'), 'false')
            component = expanded / 'Manjian.pkg'
            self.assertFalse((component / 'Scripts').exists())
            descriptor = ET.parse(component / 'PackageInfo').getroot()
            self.assertEqual(descriptor.get('install-location'), '/Applications')
            self.assertEqual(descriptor.get('relocatable'), 'false')
            self.assertEqual(descriptor.find('bundle').get('path'), './漫笺.app')
            for rule in ('bundle-version', 'upgrade-bundle', 'strict-identifier'):
                self.assertEqual(descriptor.find(f'{rule}/bundle').get('id'), policy['bundle_id'])

    def test_candidate_pipeline_keeps_versioned_filename_and_does_not_install(self):
        # Full control-flow simulation, NOT macOS or Gatekeeper evidence.
        policy = {**self.policy, 'signing': 'adhoc', 'notarized': False,
                  'flutter_version': '3.44.9', 'application_name': '漫笺.app',
                  'keychain_service': 'com.example.comicnotes.credentials.v1'}
        policy_dir = self.root / 'tools/release'
        policy_dir.mkdir(parents=True)
        (policy_dir / 'policy.json').write_text(json.dumps(policy))
        calls = []

        def runner(argv, *, cwd=None, **kwargs):
            calls.append(argv)
            stdout = b''
            code = 0
            if argv[:2] == ['git', 'rev-parse']:
                stdout = b'a' * 40
            elif '--machine' in argv:
                stdout = b'{"frameworkVersion":"3.44.9"}'
            elif argv[:3] == ['git', 'worktree', 'add']:
                source = Path(argv[-2])
                (source / 'docs/release').mkdir(parents=True)
                (source / 'docs/release/INSTALL.zh-CN.md').write_text('test instructions')
                (source / 'pubspec.lock').write_text('locked fixture')
                target = source / 'apps/comicnotes/build/macos/Build/Products/Release/comicnotes.app'
                shutil.copytree(self.app, target)
            elif argv[:3] == ['/fake/flutter', 'build', 'macos']:
                self.assertIn('--dart-define=MANJIAN_REVISION=' + 'a' * 40, argv)
                xcconfig = Path(kwargs['env']['XCODE_XCCONFIG_FILE']).read_text()
                self.assertIn('CODE_SIGN_INJECT_BASE_ENTITLEMENTS = NO\n', xcconfig)
            elif argv[0] == '/usr/bin/ditto':
                shutil.copytree(argv[1], argv[2])
            elif argv[:2] == ['/usr/bin/hdiutil', 'create']:
                Path(argv[-1]).write_bytes(b'fake disk image, not a native DMG')
            elif argv[:2] == ['/usr/bin/hdiutil', 'attach']:
                mount = Path(argv[argv.index('-mountpoint') + 1])
                shutil.copytree(mount.parent / 'payload', mount,
                                dirs_exist_ok=True, symlinks=True)
            elif argv[0] == '/usr/sbin/spctl':
                code = 1
            return subprocess.CompletedProcess(argv, code, stdout, b'')

        with patch.object(build.sys, 'platform', 'darwin'), \
                patch.object(build.shutil, 'which', return_value='/fake/flutter'), \
                patch.object(build, 'run', side_effect=runner), \
                patch.object(build, 'verify_native', return_value={'mock': True}):
            output = build.build_candidate(self.root, '0.1.0', '2', 'universal')
        self.assertEqual(output.name, 'Manjian-0.1.0+2-macOS-universal-candidate')
        dmg = output / (output.name + '.dmg')
        self.assertTrue(dmg.is_file())
        manifest = json.loads((output / 'release-manifest.json').read_text())
        self.assertEqual(manifest['dmgSha256'], build.sha256(dmg))
        self.assertEqual(manifest['freshDownloadedInstall'], 'not-tested')
        self.assertEqual(manifest['localGatekeeperExitCode'], 1)
        self.assertEqual(manifest['status'], 'candidate-not-approved-for-public-release')
        self.assertFalse(any(argv[0] in ['open', 'sudo', 'security'] for argv in calls))
        self.assertFalse(list(output.parent.glob('.manjian-release-*')))
        self.assertFalse(list(output.glob('*.pkg')))

        def create_pkg(app, package, policy, version, build_number):
            self.assertEqual(set(app.parent.iterdir()), {app})
            package.write_bytes(b'fake installer')

        with patch.object(build.sys, 'platform', 'darwin'), \
                patch.object(build.shutil, 'which', return_value='/fake/flutter'), \
                patch.object(build, 'run', side_effect=runner), \
                patch.object(build, 'verify_native', return_value={'mock': True}), \
                patch.object(build, 'build_update_package', side_effect=create_pkg):
            public = build.build_candidate(self.root, '0.1.0', '2', 'universal', channel='release')
        pkg = public / 'Manjian-0.1.0+2-macOS-universal.pkg'
        manifest = json.loads((public / 'release-manifest.json').read_text())
        self.assertEqual(manifest['pkgSha256'], build.sha256(pkg))
        self.assertEqual(manifest['pkgSigning'], 'unsigned')
        self.assertIn(f'{build.sha256(pkg)}  {pkg.name}', (public / 'SHA256SUMS.txt').read_text().splitlines())

    def test_versions_are_safe_and_explicit(self):
        self.assertEqual(build.version_parts('0.1.0+2'), ('0.1.0', '2'))
        for value in ['0.1.0', '0.1.0+0', '../../x+1', '1.0.0+2;rm', '01.0.0+1', '1.0.0-beta+2']:
            with self.subTest(value=value), self.assertRaises(build.ReleaseError):
                build.version_parts(value)


if __name__ == '__main__':
    unittest.main()
