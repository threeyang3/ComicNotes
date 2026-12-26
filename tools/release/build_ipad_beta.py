#!/usr/bin/env python3
"""Build an unsigned iPad or universal iPhone and iPad Release IPA."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import zipfile


BUNDLE = 'com.manjian.preview.ipad'
APP = 'Payload/Runner.app/'
DEVICE_FAMILIES = {'ipad': [2], 'universal': [1, 2]}
PRIVATE_NAMES = {
    '.env', 'ManjianCredentials', 'comicnotes.sqlite', 'kernel_blob.bin',
    'note-attachments', 'nutstore-sync.json',
}
PRIVATE_SUFFIXES = {'.mobileprovision', '.provisionprofile', '.sqlite', '.key', '.p12', '.pfx'}


def output_of(*args, cwd=None):
    return subprocess.check_output(args, cwd=cwd, text=True).strip()


def clean_head(repo):
    if output_of('git', 'status', '--porcelain', cwd=repo):
        raise RuntimeError('Commit all changes before building the IPA.')
    return output_of('git', 'rev-parse', 'HEAD', cwd=repo)


def release_version(app_root):
    pubspec = (app_root / 'pubspec.yaml').read_text(encoding='utf-8')
    found = re.search(r'^version:\s*(\d+\.\d+\.\d+)\+([1-9]\d*)\s*$', pubspec, re.MULTILINE)
    if not found:
        raise RuntimeError('Expected a version of the form X.Y.Z+positive-build in pubspec.yaml.')
    return found.groups()


def inspect_payload(bundle):
    if not bundle.is_dir() or bundle.is_symlink():
        raise RuntimeError('Expected the compiled iOS Runner.app.')
    for item in bundle.rglob('*'):
        if item.is_symlink() and (not item.exists() or not item.resolve().is_relative_to(bundle.resolve())):
            raise RuntimeError(f'External or broken symlink in Runner.app: {item.relative_to(bundle)}')

    if output_of('/usr/bin/lipo', '-archs', str(bundle / 'Runner')).split() != ['arm64']:
        raise RuntimeError('The iOS executable must have the arm64 device architecture.')
    # Xcode or the linker may leave an ad-hoc seal, but published payloads cannot
    # contain a Personal Team signature or that team's provisioning profile.
    signature = subprocess.run(
        ['/usr/bin/codesign', '-d', '--verbose=4', str(bundle)], capture_output=True, text=True,
    )
    if signature.returncode == 0 and 'Signature=adhoc' not in signature.stderr:
        raise RuntimeError('Runner.app unexpectedly carries a signing identity.')
    if signature.returncode and 'not signed at all' not in signature.stderr:
        raise RuntimeError(f'Could not inspect the iOS signature: {signature.stderr.strip()}')


def verify_archive(ipa, version, build, device_family='ipad'):
    with zipfile.ZipFile(ipa) as archive:
        names = archive.namelist()
        if len(set(names)) != len(names) or any(not name.startswith('Payload/') for name in names):
            raise RuntimeError('Unexpected files at the root of the IPA.')
        for name in names:
            parts = Path(name).parts
            if ('..' in parts or any(part in PRIVATE_NAMES for part in parts)
                    or Path(name).suffix.lower() in PRIVATE_SUFFIXES
                    or Path(name).name.startswith('comicnotes.sqlite-')):
                raise RuntimeError(f'Unexpected development or private file in the IPA: {name}')
        damaged = archive.testzip()
        if damaged:
            raise RuntimeError(f'Corrupt IPA member: {damaged}')
        info = plistlib.loads(archive.read(APP + 'Info.plist'))
        expected = {
            'CFBundleIdentifier': BUNDLE,
            'CFBundleExecutable': 'Runner',
            'CFBundleSupportedPlatforms': ['iPhoneOS'],
            'CFBundleShortVersionString': version,
            'CFBundleVersion': build,
            'UIDeviceFamily': DEVICE_FAMILIES[device_family],
        }
        for key, value in expected.items():
            if info.get(key) != value:
                raise RuntimeError(f'IPA Info.plist does not match expected {key}: {value}')
        for binary in ('Runner', 'Frameworks/App.framework/App', 'Frameworks/Flutter.framework/Flutter'):
            if archive.getinfo(APP + binary).file_size == 0:
                raise RuntimeError(f'Empty executable in IPA: {binary}')


def sha256(path):
    digest = hashlib.sha256()
    with path.open('rb') as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b''):
            digest.update(chunk)
    return digest.hexdigest()


def build_ipa(repo, output, device_family='ipad', *, channel='beta'):
    if channel not in ('beta', 'release'):
        raise ValueError('Unknown iOS distribution channel.')
    private_test = 'true' if channel == 'beta' else 'false'
    if sys.platform != 'darwin':
        raise RuntimeError('An iOS Release build requires macOS and Xcode.')
    if output.suffix != '.ipa' or os.path.lexists(output):
        raise RuntimeError('Choose a new output path with the .ipa extension.')
    commit = clean_head(repo)
    flutter = shutil.which('flutter')
    if not flutter:
        raise RuntimeError('Add the pinned Flutter SDK to PATH.')
    policy = json.loads((repo / 'tools/release/policy.json').read_text(encoding='utf-8'))
    sdk = json.loads(output_of(flutter, '--version', '--machine', cwd=repo))['frameworkVersion']
    if sdk != policy['flutter_version']:
        raise RuntimeError(f'Use Flutter {policy["flutter_version"]}, found {sdk}.')

    app_root = repo / 'apps/comicnotes'
    version, build = release_version(app_root)
    env = os.environ.copy()
    for key in (
        'XCODE_XCCONFIG_FILE', 'DART_DEFINES', 'FLUTTER_TARGET', 'FLUTTER_BUILD_MODE',
        'FLUTTER_BUILD_NAME', 'FLUTTER_BUILD_NUMBER', 'COMICNOTES_DEVELOPMENT_AUTH',
        'BAIDU_CLIENT_ID', 'BAIDU_CLIENT_SECRET', 'BAIDU_SCOPE',
    ):
        env.pop(key, None)
    # Keep the historical iPad-only default, independent of local Xcode settings.
    families = ','.join(map(str, DEVICE_FAMILIES[device_family]))
    with tempfile.TemporaryDirectory(prefix='manjian-ios-build-') as temporary:
        config = Path(temporary) / 'Devices.xcconfig'
        config.write_text(f'TARGETED_DEVICE_FAMILY = {families}\n', encoding='utf-8')
        env['XCODE_XCCONFIG_FILE'] = str(config)
        subprocess.run(
            [flutter, 'build', 'ios', '--release', '--no-codesign', '--no-pub',
             '--target', 'lib/main.dart', f'--build-name={version}', f'--build-number={build}',
             f'--dart-define=MANJIAN_REVISION={commit}', f'--dart-define=MANJIAN_VERSION={version}',
             f'--dart-define=MANJIAN_BUILD={build}',
             f'--dart-define=MANJIAN_IPAD_PRIVATE_TEST={private_test}',
             '--dart-define=MANJIAN_CLOUD_AUTH_PREVIEW=false'],
            cwd=app_root, env=env, check=True,
        )
    if clean_head(repo) != commit:
        raise RuntimeError('HEAD changed during the build.')

    original = app_root / 'build/ios/iphoneos/Runner.app'
    inspect_payload(original)
    output.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix='.manjian-ios-ipa-', dir=output.parent) as temporary:
        stage = Path(temporary)
        payload = stage / 'Payload'
        payload.mkdir()
        subprocess.run(['/usr/bin/ditto', '--norsrc', str(original), str(payload / 'Runner.app')], check=True)
        candidate = stage / 'candidate.ipa'
        subprocess.run(['/usr/bin/ditto', '-c', '-k', '--norsrc', '--keepParent',
                        str(payload), str(candidate)], check=True)
        verify_archive(candidate, version, build, device_family)
        digest = sha256(candidate)
        # Publish only the fully checked archive and never replace an existing file.
        os.link(candidate, output)
    return commit, digest


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--output', type=Path, required=True, help='New path for the unsigned .ipa')
    parser.add_argument('--device-family', choices=DEVICE_FAMILIES, default='ipad',
                        help='Use universal for iPhone and iPad (default: iPad only)')
    parser.add_argument('--channel', choices=('beta', 'release'), default='beta',
                        help='Use release to omit private-test OpenList quick authorization.')
    args = parser.parse_args()
    output = args.output.expanduser().absolute()
    repo = Path(__file__).resolve().parents[2]
    try:
        commit, digest = build_ipa(repo, output, args.device_family, channel=args.channel)
    except (OSError, RuntimeError, ValueError, KeyError, subprocess.CalledProcessError, zipfile.BadZipFile) as error:
        print(f'Could not build iOS IPA: {error}', file=sys.stderr)
        return 1
    print(f'Unsigned iOS IPA ({args.device_family}): {output}')
    print(f'Commit: {commit}')
    print(f'SHA-256: {digest}')
    return 0


def interrupted(_signal, _frame):
    raise KeyboardInterrupt


if __name__ == '__main__':
    signal.signal(signal.SIGTERM, interrupted)
    signal.signal(signal.SIGHUP, interrupted)
    try:
        sys.exit(main())
    except KeyboardInterrupt:
        sys.exit(130)
