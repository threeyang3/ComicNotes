#!/usr/bin/env python3
"""Build a macOS DMG and a public-channel update PKG without installing or publishing.

Maintainer tool (Python 3.9+); end users need neither Python nor Flutter. All
native operations run on macOS. Pure validation functions are tested separately.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile
import xml.etree.ElementTree as ET


class ReleaseError(RuntimeError):
    pass


def run(argv, *, cwd=None, env=None, check=True):
    result = subprocess.run(argv, cwd=cwd, env=env, capture_output=True, check=False)
    if check and result.returncode:
        # These commands contain no credentials. Keep diagnostics local.
        raise ReleaseError(
            f"{Path(str(argv[0])).name} failed ({result.returncode}):\n"
            + result.stderr.decode('utf-8', errors='replace')[-6000:]
        )
    return result


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open('rb') as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b''):
            digest.update(chunk)
    return digest.hexdigest()


def version_parts(value: str) -> tuple[str, str]:
    match = re.fullmatch(r'(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\+([1-9][0-9]*)', value)
    if not match:
        raise ReleaseError('Use an explicit X.Y.Z+positive-build version.')
    return value.split('+', 1)[0], match[4]


def is_inside(path: Path, root: Path) -> bool:
    return path.resolve().is_relative_to(root.resolve())


def check_payload(app: Path, policy: dict, version: str, build: str, *,
                  cloud_quick_auth: bool = False) -> dict:
    """Reject wrong identities, development entrypoints and private payloads.

    This is a targeted leak check, not proof that arbitrary compiled code has no
    secrets. The clean-worktree build and a dependency/license review are also
    required. Legitimate, internal framework symlinks are preserved.
    """
    if not app.is_dir() or app.is_symlink():
        raise ReleaseError('Expected a real application bundle.')
    forbidden = {
        'ManjianCredentials', 'comicnotes.sqlite', 'note-attachments',
        'organization-covers', 'app-preferences.json', 'reader-preferences.json',
        'nutstore-sync.json', 'agent-enabled', 'kernel_blob.bin',
        'local-signing-cert.pem', 'ManjianSigning', '.env', '.git',
        '.manjian-library-established', 'upgrade-recovery',
    }
    for item in app.rglob('*'):
        if (item.name in forbidden or item.name.startswith('comicnotes.sqlite-')
                or item.suffix.lower() in {'.sqlite', '.p12', '.pfx', '.key', '.mobileprovision'}):
            raise ReleaseError(f'Unexpected private/development payload: {item.relative_to(app)}')
        if item.is_symlink():
            if not item.exists() or not is_inside(item, app):
                raise ReleaseError('Application contains an external or broken symlink.')
            continue
        if item.is_file() and item.stat().st_size < 2 * 1024 * 1024:
            if item.suffix.lower() in {'.pem', '.json', '.plist', '.txt', '.yaml', '.yml', '.env'}:
                body = item.read_bytes()
                if re.search(rb'-----BEGIN (?:RSA |EC |OPENSSH |ENCRYPTED )?PRIVATE KEY-----', body):
                    raise ReleaseError('A private key was found in the application.')
    info_path = app / 'Contents/Info.plist'
    try:
        info = plistlib.loads(info_path.read_bytes())
    except (OSError, ValueError, plistlib.InvalidFileException) as error:
        raise ReleaseError('Invalid application Info.plist.') from error
    expected = {
        'CFBundleIdentifier': policy['bundle_id'],
        'CFBundleExecutable': policy['executable'],
        'CFBundleShortVersionString': version,
        'CFBundleVersion': build,
    }
    for key, value in expected.items():
        if str(info.get(key, '')) != value:
            raise ReleaseError(f'{key} does not match the frozen release policy.')
    for key in ('ManjianCloudAuthLocalInstall', 'ManjianQuarkLocalInstall'):
        if info.get(key) not in (None, False, 'NO'):
            raise ReleaseError('Personal-machine cloud authorization must not be enabled.')
    beta = info.get('ManjianCloudAuthBeta')
    if (cloud_quick_auth and beta != 'YES') or (
        not cloud_quick_auth and beta not in (None, False, 'NO')
    ):
        raise ReleaseError('The signed bundle does not match the requested cloud authorization mode.')
    stamp = app / 'Contents/Resources/ManjianEntrypoint'
    if not stamp.is_file() or stamp.read_text().strip() != 'lib/main.dart':
        raise ReleaseError('Not the production lib/main.dart entrypoint.')
    executable = app / 'Contents/MacOS' / policy['executable']
    if not executable.is_file():
        raise ReleaseError('Main executable is missing.')
    minimum = str(info.get('LSMinimumSystemVersion', ''))
    if not re.fullmatch(r'[0-9]+(?:\.[0-9]+){1,2}', minimum):
        raise ReleaseError('Minimum macOS version is missing or invalid.')
    if tuple(map(int, minimum.split('.'))) < tuple(map(int, policy['minimum_macos'].split('.'))):
        raise ReleaseError('Bundle minimum macOS version unexpectedly decreased.')
    return info


def signed_entitlements(app: Path) -> dict:
    entitlement_result = run(['/usr/bin/codesign', '-d', '--entitlements', ':-', str(app)])
    payload = entitlement_result.stdout
    start = payload.find(b'<?xml')
    if start < 0:
        start = payload.find(b'<plist')
    end = payload.find(b'</plist>')
    if start < 0 or end < start:
        raise ReleaseError('Could not inspect signed entitlements.')
    return plistlib.loads(payload[start:end + len(b'</plist>')])


def verify_native(app: Path, required_arches: set[str]) -> dict:
    run(['/usr/bin/codesign', '--verify', '--deep', '--strict', '--all-architectures', str(app)])
    details = run(['/usr/bin/codesign', '-d', '--verbose=4', str(app)])
    if b'Signature=adhoc' not in details.stderr + details.stdout:
        raise ReleaseError('Candidate is not ad-hoc signed; do not reuse the personal signing path.')
    entitlements = signed_entitlements(app)
    required = {
        'com.apple.security.app-sandbox',
        'com.apple.security.network.client',
        'com.apple.security.network.server',
        'com.apple.security.files.user-selected.read-write',
        'com.apple.security.files.bookmarks.app-scope',
    }
    if any(entitlements.get(key) is not True for key in required):
        raise ReleaseError('Release lost an existing required entitlement.')
    if entitlements.get('com.apple.security.get-task-allow') or entitlements.get('com.apple.security.cs.allow-jit'):
        raise ReleaseError('Debug/JIT entitlement in Release candidate.')
    magics = {b'\xfe\xed\xfa\xce', b'\xce\xfa\xed\xfe', b'\xfe\xed\xfa\xcf',
              b'\xcf\xfa\xed\xfe', b'\xca\xfe\xba\xbe', b'\xbe\xba\xfe\xca',
              b'\xca\xfe\xba\xbf', b'\xbf\xba\xfe\xca'}
    binaries = {}
    for item in app.rglob('*'):
        if not item.is_file() or item.is_symlink():
            continue
        with item.open('rb') as stream:
            magic = stream.read(4)
        if magic not in magics:
            continue
        arches = set(run(['/usr/bin/lipo', '-archs', str(item)]).stdout.decode().split())
        if not required_arches.issubset(arches):
            raise ReleaseError(f'Architecture missing from {item.relative_to(app)}')
        binaries[str(item.relative_to(app))] = {'architectures': sorted(arches), 'sha256': sha256(item)}
    if not binaries:
        raise ReleaseError('No Mach-O binaries found.')
    return {'entitlements': entitlements, 'binaries': binaries}


def cleanup_workspace(temp: Path, source: Path, repo: Path, registered: bool,
                      attached: bool, mount: Path) -> None:
    # On any uncertainty, retain the owned temporary directory rather than
    # risk recursive deletion through a still-mounted volume.
    if attached:
        result = run(['/usr/bin/hdiutil', 'detach', str(mount)], check=False)
        if result.returncode:
            raise ReleaseError(f'Detach the DMG before cleaning this retained workspace: {temp}')
    if registered:
        run(['git', 'worktree', 'remove', '--force', str(source)], cwd=repo)
    shutil.rmtree(temp)


def build_update_package(app: Path, output: Path, policy: dict, version: str, build: str) -> None:
    """Package the same checked bundle as the DMG. No installer scripts or user data."""
    version_parts(f'{version}+{build}')
    bundle_id = policy['bundle_id']
    if (app.name != policy['application_name'] or app.is_symlink() or
            set(app.parent.iterdir()) != {app} or os.path.lexists(output)):
        raise ReleaseError('Expected only the app in the package root and a fresh target.')
    check_payload(app, policy, version, build)
    component_id = bundle_id + '.update'
    with tempfile.TemporaryDirectory(prefix='update-', dir=output.parent) as tmp:
        workspace = Path(tmp)
        plist = workspace / 'components.plist'
        # upgrade atomically replaces the complete bundle (including stale
        # frameworks), while preserving the sandbox and all out-of-bundle data.
        plist.write_bytes(plistlib.dumps([{
            'RootRelativeBundlePath': app.name,
            'BundleIsRelocatable': False,
            'BundleIsVersionChecked': True,
            'BundleHasStrictIdentifier': True,
            'BundleOverwriteAction': 'upgrade',
        }]))
        component = workspace / 'Manjian.pkg'
        run(['/usr/bin/pkgbuild', '--root', str(app.parent),
             '--component-plist', str(plist), '--identifier', component_id,
             '--version', f'{version}.{build}', '--install-location', '/Applications',
             str(component)])
        distribution = workspace / 'Distribution'
        root = ET.Element('installer-gui-script', {'minSpecVersion': '2'})
        ET.SubElement(root, 'title').text = f'漫笺 {version}'
        ET.SubElement(root, 'options', {'customize': 'never', 'require-scripts': 'false',
                                       'hostArchitectures': 'arm64,x86_64'})
        ET.SubElement(root, 'domains', {'enable_anywhere': 'false',
                                       'enable_currentUserHome': 'false',
                                       'enable_localSystem': 'true'})
        os_versions = ET.SubElement(ET.SubElement(root, 'volume-check'), 'allowed-os-versions')
        ET.SubElement(os_versions, 'os-version', {'min': policy['minimum_macos']})
        ET.SubElement(ET.SubElement(root, 'choices-outline'), 'line', {'choice': 'app'})
        choice = ET.SubElement(root, 'choice', {'id': 'app', 'visible': 'false'})
        ET.SubElement(choice, 'pkg-ref', {'id': component_id})
        ET.SubElement(root, 'pkg-ref', {'id': component_id}).text = '#' + component.name
        ref = ET.SubElement(root, 'pkg-ref', {'id': component_id})
        ET.SubElement(ET.SubElement(ref, 'must-close'), 'app', {'id': bundle_id})
        ET.ElementTree(root).write(distribution, encoding='utf-8', xml_declaration=True)
        package = workspace / 'installer.pkg'
        run(['/usr/bin/productbuild', '--distribution', str(distribution),
             '--package-path', str(workspace), str(package)])
        extracted = workspace / 'expanded'
        run(['/usr/sbin/pkgutil', '--expand-full', str(package), str(extracted)])
        payload = extracted / component.name / 'Payload'
        installed = payload / app.name
        if set(payload.iterdir()) != {installed}:
            raise ReleaseError('Unexpected update package contents.')
        check_payload(installed, policy, version, build)
        verify_native(installed, {'arm64', 'x86_64'})
        package.rename(output)


def build_release(source: Path, temp: Path, flutter: str, version: str, build: str,
                  required_arches: set[str], *, revision: str, cloud_quick_auth: bool = False,
                  offline: bool = False) -> Path:
    """Compile only the production entrypoint in the caller's isolated source tree."""
    if not re.fullmatch(r'[0-9a-f]{40}(?:-dirty)?', revision):
        raise ReleaseError('Expected a Git commit for the Release build.')
    xcconfig = temp / 'Release.xcconfig'
    xcconfig.write_text(
        'CODE_SIGN_IDENTITY = -\nCODE_SIGN_STYLE = Manual\nDEVELOPMENT_TEAM =\n'
        'CODE_SIGNING_ALLOWED = YES\nCODE_SIGNING_REQUIRED = YES\n'
        'CODE_SIGN_INJECT_BASE_ENTITLEMENTS = NO\n'
        'PROVISIONING_PROFILE_SPECIFIER =\nONLY_ACTIVE_ARCH = NO\n'
        f'ARCHS = {" ".join(sorted(required_arches))}\n'
        'MANJIAN_CLOUD_AUTH_LOCAL_INSTALL = NO\nMANJIAN_QUARK_LOCAL_INSTALL = NO\n'
        f'MANJIAN_CLOUD_AUTH_BETA = {"YES" if cloud_quick_auth else "NO"}\n'
    )
    env = os.environ.copy()
    for variable in ('DART_DEFINES', 'FLUTTER_TARGET', 'FLUTTER_BUILD_NAME', 'FLUTTER_BUILD_NUMBER'):
        env.pop(variable, None)
    env['XCODE_XCCONFIG_FILE'] = str(xcconfig)
    app_root = source / 'apps/comicnotes'
    if offline:
        run([flutter, 'pub', 'get', '--offline', '--enforce-lockfile'], cwd=source, env=env)
    else:
        run([flutter, 'pub', 'get'], cwd=source, env=env)
        run(['git', 'diff', '--exit-code', '--', 'pubspec.lock'], cwd=source)
    pub_options = ['--no-pub'] if offline else []
    run([flutter, 'build', 'macos', '--release', *pub_options, '--target', 'lib/main.dart',
         '--no-tree-shake-icons', f'--build-name={version}', f'--build-number={build}',
         f'--dart-define=MANJIAN_REVISION={revision}', f'--dart-define=MANJIAN_VERSION={version}',
         f'--dart-define=MANJIAN_BUILD={build}',
         '--dart-define=MANJIAN_CLOUD_AUTH_LOCAL_INSTALL=false',
         '--dart-define=MANJIAN_CLOUD_AUTH_PREVIEW=false',
         '--dart-define=MANJIAN_QUARK_LOCAL_INSTALL=false',
         '--dart-define=MANJIAN_QUARK_EXPERIMENT=false'], cwd=app_root, env=env)
    return app_root / 'build/macos/Build/Products/Release/comicnotes.app'


def build_candidate(repo: Path, version: str, build: str, arch: str, *,
                    cloud_quick_auth: bool = False,
                    channel: str = 'beta') -> Path:
    if sys.platform != 'darwin':
        raise ReleaseError('DMG building and native signature validation require macOS; nothing was built.')
    policy = json.loads((repo / 'tools/release/policy.json').read_text())
    version_parts(f'{version}+{build}')
    if policy.get('signing') != 'adhoc' or policy.get('notarized') is not False:
        raise ReleaseError('This script only creates unnotarized ad-hoc builds.')
    if run(['git', 'status', '--porcelain'], cwd=repo).stdout.strip():
        raise ReleaseError('Commit changes first. No reset, clean, or stash will be performed.')
    commit = run(['git', 'rev-parse', 'HEAD'], cwd=repo).stdout.decode().strip()
    flutter = shutil.which('flutter')
    if not flutter:
        raise ReleaseError('Flutter is missing from the maintainer environment.')
    sdk = json.loads(run([flutter, '--version', '--machine'], cwd=repo).stdout)
    if sdk.get('frameworkVersion') != policy['flutter_version']:
        raise ReleaseError('Flutter version differs from tools/release/policy.json.')
    required_arches = {'arm64', 'x86_64'} if arch == 'universal' else {'arm64'}
    output_root = repo / 'build/deliverables'
    if not is_inside(output_root, repo):
        raise ReleaseError('Build output resolves outside the repository.')
    suffix = '' if channel == 'release' else '-candidate'
    name = f'Manjian-{version}+{build}-macOS-{arch}{suffix}'
    output = output_root / name
    if os.path.lexists(output):
        raise ReleaseError('This version/build already exists; increment the build instead of overwriting it.')
    output_root.mkdir(parents=True, exist_ok=True)
    temp = Path(tempfile.mkdtemp(prefix='.manjian-release-', dir=output_root))
    source = temp / 'source'
    registered = False
    attached = False
    mount = temp / 'mount'
    try:
        run(['git', 'worktree', 'add', '--detach', str(source), commit], cwd=repo)
        registered = True
        original = build_release(source, temp, flutter, version, build, required_arches,
                                 revision=commit, cloud_quick_auth=cloud_quick_auth)
        check_payload(original, policy, version, build, cloud_quick_auth=cloud_quick_auth)
        payload = temp / 'payload'
        payload.mkdir()
        app = payload / policy['application_name']
        run(['/usr/bin/ditto', str(original), str(app)])
        info = check_payload(app, policy, version, build, cloud_quick_auth=cloud_quick_auth)
        native = verify_native(app, required_arches)
        artifacts = temp / 'artifacts'
        artifacts.mkdir()
        package = None
        if channel == 'release' and arch == 'universal' and not cloud_quick_auth:
            package = artifacts / f'{name}.pkg'
            build_update_package(app, package, policy, version, build)
        (payload / 'Applications').symlink_to('/Applications')
        shutil.copyfile(source / 'docs/release/INSTALL.zh-CN.md', payload / '安装与更新.md')
        dmg = artifacts / f'{name}.dmg'
        volname = f'漫笺 {version}' if channel == 'release' else f'漫笺 {version} Beta'
        run(['/usr/bin/hdiutil', 'create', '-volname', volname,
             '-srcfolder', str(payload), '-format', 'UDZO', str(dmg)])
        run(['/usr/bin/hdiutil', 'verify', str(dmg)])
        mount.mkdir()
        attached = True
        run(['/usr/bin/hdiutil', 'attach', '-readonly', '-nobrowse', '-noautoopen',
             '-mountpoint', str(mount), str(dmg)])
        mounted_app = mount / policy['application_name']
        check_payload(mounted_app, policy, version, build, cloud_quick_auth=cloud_quick_auth)
        mounted_native = verify_native(mounted_app, required_arches)
        if mounted_native != native or os.readlink(mount / 'Applications') != '/Applications':
            raise ReleaseError('Mounted DMG differs from the verified app.')
        run(['/usr/bin/hdiutil', 'detach', str(mount)])
        attached = False
        assessment = run(['/usr/sbin/spctl', '--assess', '--type', 'execute', str(app)], check=False)
        manifest = {
            'format': 1, 'status': 'candidate-not-approved-for-public-release',
            'version': version, 'build': build, 'commit': commit,
            'bundleId': policy['bundle_id'], 'keychainService': policy['keychain_service'],
            'signing': 'adhoc', 'notarized': False, 'flutter': sdk['frameworkVersion'],
            'lockfileSha256': sha256(source / 'pubspec.lock'),
            'minimumMacOS': info['LSMinimumSystemVersion'], 'requestedArchitectures': sorted(required_arches),
            'openListQuickAuthorizationEnabled': cloud_quick_auth,
            'nativeVerification': native, 'dmgSha256': sha256(dmg),
            'localGatekeeperExitCode': assessment.returncode,
            'freshDownloadedInstall': 'not-tested', 'realDMGUpgrade': 'not-tested',
            'keychainAcrossBuilds': 'not-tested', 'licenseReview': 'not-completed',
        }
        assets = [dmg]
        if package is not None:
            manifest['pkgSha256'] = sha256(package)
            manifest['pkgSigning'] = 'unsigned'
            assets.append(package)
        manifest_file = artifacts / 'release-manifest.json'
        manifest_file.write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + '\n')
        sums = artifacts / 'SHA256SUMS.txt'
        sums.write_text(''.join(f'{sha256(item)}  {item.name}\n' for item in [*assets, manifest_file]))
        # Publishing a local artifact directory is not uploading a Release.
        artifacts.rename(output)
    finally:
        cleanup_workspace(temp, source, repo, registered, attached, mount)
    return output


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--version', required=True, help='Explicit X.Y.Z+build; use a new build for each candidate.')
    parser.add_argument('--arch', choices=['universal', 'arm64'], default='universal')
    parser.add_argument('--channel', choices=['beta', 'release'], default='beta',
                        help='Use release for non-beta DMG naming without -candidate/Beta suffix.')
    parser.add_argument('--cloud-quick-auth', action='store_true',
                        help='Enable existing OpenList quick authorization for a private test distribution.')
    args = parser.parse_args()
    try:
        version, build = version_parts(args.version)
        repo = Path(__file__).resolve().parents[2]
        output = build_candidate(repo, version, build, args.arch,
                                 cloud_quick_auth=args.cloud_quick_auth,
                                 channel=args.channel)
        print(f'Candidate only (not installed or published): {output}')
        print('Complete docs/release/ACCEPTANCE.md before distribution.')
        return 0
    except (ReleaseError, OSError, ValueError) as error:
        print(f'Release preparation stopped: {error}', file=sys.stderr)
        return 1


if __name__ == '__main__':
    raise SystemExit(main())
