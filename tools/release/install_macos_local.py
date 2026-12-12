"""Replace the personal Mac installation. No first install, app launch or data migration."""
from __future__ import annotations

import argparse
import ctypes
import json
import os
from pathlib import Path
import plistlib
import re
import shutil
import signal
import sys
import tempfile
from xml.parsers.expat import ExpatError

from build_macos_beta import (
    ReleaseError, build_release, check_payload, is_inside, run, sha256,
    signed_entitlements, verify_native, version_parts,
)

REPO = Path(__file__).resolve().parents[2]
TARGET = Path('/Applications/漫笺.app')
HELPER = Path('Contents/Helpers/ManjianCredentials')
FRAMEWORK = Path('Contents/Frameworks/App.framework')
ARCHES = {'arm64', 'x86_64'}
STAGING = '.manjian-replace'


def snapshot(repo: Path, source: Path) -> tuple[str, str]:
    # Include local edits and new sources. Never reuse generated Xcode settings,
    # ignored products, or a previous preview build in the working directory.
    files = run(['git', 'ls-files', '-z', '--cached', '--others', '--exclude-standard',
                 '--', 'pubspec.yaml', 'pubspec.lock', 'apps', 'packages'], cwd=repo)
    for name in files.stdout.split(b'\0'):
        if not name:
            continue
        relative = Path(os.fsdecode(name))
        item = repo / relative
        if item.is_symlink() or not is_inside(item, repo):
            raise ReleaseError(f'Expected a local source file: {relative}')
        if item.is_file():
            destination = source / relative
            destination.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(item, destination)
    manifest = (source / 'apps/comicnotes/pubspec.yaml').read_text()
    version = re.search(r'^version:[ \t]*(\S+)', manifest, re.MULTILINE)
    return version_parts(version[1] if version else '')


def build_checked(temp: Path, policy: dict) -> tuple[Path, str, str]:
    flutter = shutil.which('flutter')
    if not flutter or json.loads(run([flutter, '--version', '--machine']).stdout).get(
            'frameworkVersion') != policy['flutter_version']:
        raise ReleaseError('Use the Flutter SDK pinned in tools/release/policy.json.')
    source = temp / 'source'
    commit = run(['git', 'rev-parse', 'HEAD'], cwd=REPO).stdout.decode().strip()
    dirty = run(['git', 'status', '--porcelain', '--', 'apps', 'packages',
                 'pubspec.yaml', 'pubspec.lock'], cwd=REPO).stdout
    revision = commit + ('-dirty' if dirty else '')
    version, build = snapshot(REPO, source)
    if run(['git', 'rev-parse', 'HEAD'], cwd=REPO).stdout.decode().strip() != commit:
        raise ReleaseError('HEAD changed during source preparation.')
    app = build_release(source, temp, flutter, version, build, ARCHES, revision=revision, offline=True)
    check_payload(app, policy, version, build)
    native = verify_native(app, ARCHES)
    entitlements = source / 'apps/comicnotes/macos/Runner/Release.entitlements'
    if native['entitlements'] != plistlib.loads(entitlements.read_bytes()):
        raise ReleaseError('Unexpected Release entitlements.')
    for binary in (app / 'Contents/MacOS' / policy['executable'], app / FRAMEWORK / 'App'):
        if not binary.is_file() or not is_inside(binary, app):
            raise ReleaseError(f'Missing Release executable: {binary.name}')
    print(f'Validated universal Release {version}+{build} ({revision}).')
    return app, version, build


def check_destinations(target: Path, policy: dict, temp: Path) -> None:
    stage = target.parent / STAGING
    if os.path.lexists(stage):
        raise ReleaseError(f'Installation in progress or interrupted. Inspect the retained directory: {stage}')
    running = run(['/usr/bin/pgrep', '-x', policy['executable']], check=False)
    if running.returncode != 1:
        raise ReleaseError('Quit Manjian before replacing it. Could not confirm that it is closed.')
    identifier = policy['bundle_id']
    results = run(['/usr/bin/mdfind', '-0', f'kMDItemCFBundleIdentifier == "{identifier}"'])
    indexed = {Path(os.fsdecode(name)) for name in results.stdout.split(b'\0') if name}
    candidates = indexed.copy()
    # Include non-indexed common destinations and locally built bundles.
    for root in (target.parent, Path.home() / 'Applications', Path.home() / '.Trash'):
        candidates.update(root.glob('*.app'))
    products = REPO / 'apps/comicnotes/build/macos/Build/Products'
    candidates.update(products.glob('*/*.app'))
    for item in candidates:
        if not item.is_dir() or is_inside(item, temp) or item.samefile(target):
            continue
        if possible_duplicate(item, identifier, policy['executable'], item in indexed):
            raise ReleaseError(f'Another Manjian bundle exists. Nothing was removed: {item}')


def possible_duplicate(item: Path, identifier: str, executable: str, indexed: bool) -> bool:
    """Only relax parsing for unrelated bundles found while scanning destinations."""
    path = item / 'Contents/Info.plist'
    try:
        data = path.read_bytes()
    except FileNotFoundError:
        data = b''
    if data:
        try:
            info = plistlib.loads(data)
        except (plistlib.InvalidFileException, ExpatError, ValueError, OverflowError):
            # Some launchers still ship OpenStep plists or malformed XML.
            # Ask macOS to read legacy formats before using the remaining clues.
            result = run(['/usr/bin/plutil', '-extract', 'CFBundleIdentifier',
                          'raw', '-o', '-', str(path)], check=False)
            if result.returncode == 0 and result.stdout.strip():
                return result.stdout.strip() == identifier.encode()
        else:
            if isinstance(info, dict) and info.get('CFBundleIdentifier'):
                return info['CFBundleIdentifier'] == identifier
    return (indexed or identifier.encode() in data or
            (item / 'Contents/MacOS' / executable).is_file())


def verify_signer(path: Path, identifier: str, identity: str) -> None:
    requirement = f'=identifier "{identifier}" and certificate leaf = H"{identity}"'
    run(['/usr/bin/codesign', '--verify', '--strict', '--all-architectures',
         '-R', requirement, str(path)])


def verify_local(app: Path, policy: dict, identity: str, helper_hash: str) -> dict:
    if not app.is_dir() or app.is_symlink():
        raise ReleaseError('An existing, real local app bundle is required.')
    helper = app / HELPER
    if helper.is_symlink() or not is_inside(helper, app) or sha256(helper) != helper_hash:
        raise ReleaseError('Credential helper does not match the immutable signing copy.')
    verify_signer(helper, policy['bundle_id'] + '.credentials-helper', identity)
    verify_signer(app, policy['bundle_id'], identity)
    run(['/usr/bin/codesign', '--verify', '--deep', '--strict', '--all-architectures', str(app)])
    info = plistlib.loads((app / 'Contents/Info.plist').read_bytes())
    if (info.get('CFBundleIdentifier') != policy['bundle_id'] or
            info.get('CFBundleExecutable') != policy['executable'] or
            (app / 'Contents/Resources/ManjianEntrypoint').read_text().strip() != 'lib/main.dart'):
        raise ReleaseError('Invalid installed identity or entrypoint.')
    return info


def verify_upgrade(current: dict, version: str, build: str) -> None:
    old, number = version_parts(
        f"{current.get('CFBundleShortVersionString')}+{current.get('CFBundleVersion')}")
    if tuple(map(int, old.split('.'))) > tuple(map(int, version.split('.'))) or int(number) > int(build):
        raise ReleaseError('Refusing to downgrade the installed version or build.')
    for key in ('ManjianCloudAuthLocalInstall', 'ManjianQuarkLocalInstall', 'ManjianCloudAuthBeta'):
        if current.get(key) not in (None, False, 'NO'):
            raise ReleaseError('Refusing to silently change the cloud authorization mode.')


def swap(first: Path, second: Path) -> None:
    # Darwin RENAME_SWAP exchanges both names atomically. Never fall back to
    # deleting the installation or merging files into a live application.
    rename = ctypes.CDLL(None, use_errno=True).renamex_np
    rename.argtypes = (ctypes.c_char_p, ctypes.c_char_p, ctypes.c_uint)
    if rename(os.fsencode(first), os.fsencode(second), 0x00000002) != 0:
        code = ctypes.get_errno()
        raise OSError(code, os.strerror(code))


def replace_verified(candidate: Path, target: Path, original: os.stat_result, verify) -> None:
    verify(candidate)
    replacement = candidate.stat()
    # Keep the original outside the build workspace until verification passes.
    # A rollback failure must never let temporary cleanup delete the original.
    blocked = signal.pthread_sigmask(signal.SIG_BLOCK, {signal.SIGHUP, signal.SIGINT, signal.SIGTERM})
    try:
        # mkdir both serializes installers and reserves a predictable recovery
        # location. Never reuse a directory left by an interrupted replacement.
        stage = target.parent / STAGING
        stage.mkdir(mode=0o700)
        incoming = stage / target.name
        cleanup = True
        try:
            candidate.rename(incoming)
            swap(incoming, target)
            cleanup = False
            try:
                if not os.path.samestat(original, incoming.lstat()):
                    raise ReleaseError('Installation changed during the exchange.')
                verify(target)
            except BaseException:
                try:
                    if not os.path.samestat(replacement, target.lstat()):
                        raise ReleaseError('Unexpected destination during rollback.')
                    swap(incoming, target)
                except BaseException as error:
                    raise ReleaseError(f'Rollback failed. Original retained at {incoming}') from error
                cleanup = True
                raise
            cleanup = True
        finally:
            if cleanup:
                shutil.rmtree(stage)
    finally:
        signal.pthread_sigmask(signal.SIG_SETMASK, blocked)


def install(app: Path, version: str, build: str, policy: dict, temp: Path) -> None:
    target = TARGET
    signing = Path.home() / 'Library/Application Support/ManjianSigning'
    helper = signing / 'ManjianCredentials'
    fingerprint = run(['/usr/bin/openssl', 'x509', '-in', str(signing / 'local-signing-cert.pem'),
                       '-noout', '-fingerprint', '-sha1']).stdout.decode()
    identity = fingerprint.partition('=')[2].strip().replace(':', '')
    if not re.fullmatch(r'[0-9A-Fa-f]{40}', identity):
        raise ReleaseError('Invalid local signing certificate fingerprint.')
    helper_hash = sha256(helper)
    original = target.stat()
    current = verify_local(target, policy, identity, helper_hash)
    verify_upgrade(current, version, build)
    check_destinations(target, policy, temp)
    entitlements = temp / 'source/apps/comicnotes/macos/Runner/Release.entitlements'
    (app / HELPER).parent.mkdir(exist_ok=True)
    shutil.copy2(helper, app / HELPER)
    sign = ['/usr/bin/codesign', '--force', '--sign', identity]
    run([*sign, '--preserve-metadata=identifier,entitlements,flags', str(app / FRAMEWORK)])
    run([*sign, '--entitlements', str(entitlements), str(app)])
    digest = sha256(app / FRAMEWORK / 'App')

    def verify(bundle):
        info = verify_local(bundle, policy, identity, helper_hash)
        if (info.get('CFBundleShortVersionString') != version or str(info.get('CFBundleVersion')) != build
                or signed_entitlements(bundle) != plistlib.loads(entitlements.read_bytes())
                or sha256(bundle / FRAMEWORK / 'App') != digest):
            raise ReleaseError('Release verification failed.')

        if bundle != target:
            check_destinations(target, policy, temp)
            if target.is_symlink() or not os.path.samestat(original, target.stat()):
                raise ReleaseError('The installed application changed during preparation.')

    replace_verified(app, target, original, verify)
    print(f'Replaced {target} with {version}+{build}. App.framework SHA-256 {digest}')


def interrupt(signum, frame):
    raise KeyboardInterrupt


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--check', action='store_true',
                        help='Build and validate only, without opening the installed app or personal signing files.')
    args = parser.parse_args()
    if sys.platform != 'darwin':
        raise ReleaseError('macOS is required.')
    for sig in (signal.SIGHUP, signal.SIGTERM):
        signal.signal(sig, interrupt)
    policy = json.loads((REPO / 'tools/release/policy.json').read_text())
    with tempfile.TemporaryDirectory(prefix='manjian-release-check-') as workspace:
        temp = Path(workspace)
        app, version, build = build_checked(temp, policy)
        if not args.check:
            install(app, version, build, policy, temp)
    return 0


if __name__ == '__main__':
    try:
        sys.exit(main())
    except KeyboardInterrupt:
        sys.exit('Installation interrupted.')
    except (ReleaseError, OSError, ValueError, plistlib.InvalidFileException) as error:
        sys.exit(str(error))
