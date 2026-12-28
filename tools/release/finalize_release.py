#!/usr/bin/env python3
"""Verify local public packages, add the macOS updater, and regenerate SHA256SUMS.

No installations, publication, network calls, or changes to package bytes.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import sys
import tempfile

MANIFEST = 'release-manifest.json'
SUMS = 'SHA256SUMS.txt'
REPOSITORY = 'https://github.com/threeyang3/ComicNotes'
MAC_ID = 'com.example.comicnotes'
SUFFIXES = {
    'android': 'android-arm64.apk',
    'ios': 'iOS-iPadOS-arm64-unsigned.ipa',
    'macos': 'macOS-universal.dmg',
    'macosUpdate': 'macOS-universal.pkg',
    'windows': 'windows-x64-setup.exe',
}
MAX_METADATA = 1024 * 1024
MAX_UPDATE = 512 * 1024 * 1024


def require(ok, message):
    if not ok:
        raise ValueError(message)


def unique_fields(pairs):
    fields = dict(pairs)
    require(len(fields) == len(pairs), 'Duplicate JSON field.')
    return fields


def read_metadata(path):
    require(not path.is_symlink() and path.is_file() and 0 < path.stat().st_size <= MAX_METADATA,
            f'Expected a regular metadata file up to 1 MiB: {path}')
    return path.read_bytes()


def manifest(data):
    info = json.loads(data.decode('utf-8'), object_pairs_hook=unique_fields)
    require(isinstance(info, dict) and type(info.get('format')) is int and info['format'] == 1,
            'Expected a version 1 release manifest.')
    return info


def describe(path, key):
    require(not path.is_symlink() and path.is_file(), f'Missing regular file: {path.name}')
    digest = hashlib.sha256()
    with path.open('rb') as source:
        size = os.fstat(source.fileno()).st_size
        require(size > 0 and (key not in ('android', 'macosUpdate', 'windows') or size <= MAX_UPDATE),
                f'Invalid package size: {path.name}')
        if key == 'macosUpdate':
            require(source.read(4) == b'xar!', 'Expected a flat macOS installer package.')
            source.seek(0)
        for block in iter(lambda: source.read(1024 * 1024), b''):
            digest.update(block)
        require(source.tell() == size, f'Size changed while reading {path.name}.')
    return {'name': path.name, 'size': size, 'sha256': digest.hexdigest()}


def replace_metadata(folder, previous, updated, sums):
    # Stage both files on the same filesystem before renaming either one.
    # Sums are published last. Restore the old manifest if the second rename fails.
    with tempfile.TemporaryDirectory(dir=folder, prefix='.finalize-') as temp:
        staging = Path(temp)
        (staging / MANIFEST).write_bytes(updated)
        (staging / SUMS).write_bytes(sums)
        (staging / 'previous').write_bytes(previous)
        os.replace(staging / MANIFEST, folder / MANIFEST)
        try:
            os.replace(staging / SUMS, folder / SUMS)
        except BaseException:
            os.replace(staging / 'previous', folder / MANIFEST)
            raise


def finalize(folder: Path, macos_manifest: Path | None = None, *, check=False):
    require(folder.is_dir() and not folder.is_symlink(), 'Expected a local candidate directory.')
    raw = read_metadata(folder / MANIFEST)
    info = manifest(raw)
    version, build = info.get('version'), str(info.get('build'))
    require(isinstance(version, str) and re.fullmatch(r'(?:0|[1-9][0-9]{0,4})(?:\.(?:0|[1-9][0-9]{0,4})){2}', version)
            and re.fullmatch(r'[1-9][0-9]{0,8}', build)
            and info.get('repository') == REPOSITORY and info.get('tag') == 'v' + version,
            'Invalid repository, tag, version or build.')
    artifacts = info.get('artifacts')
    mac_only = info.get('platforms') == ['macos']
    require('platforms' not in info or mac_only, 'Unsupported release platform subset.')
    release_keys = {'macos', 'macosUpdate'} if mac_only else set(SUFFIXES)
    required = release_keys - {'macosUpdate'}
    require(isinstance(artifacts, dict) and required <= artifacts.keys() <= release_keys
            and all(isinstance(item, dict) for item in artifacts.values()),
            'Expected one record per public platform.')
    require(artifacts['macos'].get('bundleId') == MAC_ID, 'Check the macOS bundle ID.')
    if not mac_only:
        android = artifacts['android']
        require(android.get('applicationId') == 'com.manjian.preview.android' and
                type(android.get('versionCode')) is int and android['versionCode'] == 2000 + int(build),
                'Check the Android application ID and ARM64 version code.')

    packages = {}
    for key, suffix in SUFFIXES.items():
        if key not in release_keys:
            continue
        item = packages[key] = describe(folder / f'Manjian-{version}+{build}-{suffix}', key)
        if key == 'macosUpdate':
            item.update(bundleId=MAC_ID, signing='unsigned')
            if key not in artifacts:
                require(not check and macos_manifest is not None,
                        'Adding the update requires the separate --macos-manifest from build_macos_beta.py.')
                continue
        record = artifacts[key]
        require(type(record.get('size')) is int and all(record.get(k) == v for k, v in item.items()),
                f'{key} does not match its release record.')

    if macos_manifest is not None:
        mac = manifest(read_metadata(macos_manifest))
        require(mac.get('version') == version and str(mac.get('build')) == build
                and mac.get('bundleId') == MAC_ID and mac.get('pkgSigning') == 'unsigned'
                and mac.get('openListQuickAuthorizationEnabled') is False
                and mac.get('requestedArchitectures') == ['arm64', 'x86_64']
                and mac.get('dmgSha256') == packages['macos']['sha256']
                and mac.get('pkgSha256') == packages['macosUpdate']['sha256']
                and all(info.get(k) and mac.get(k) == info[k] for k in ('commit', 'flutter', 'lockfileSha256')),
                'DMG, PKG or provenance does not match the macOS build manifest.')

    combined = raw
    if 'macosUpdate' not in artifacts:
        artifacts['macosUpdate'] = packages['macosUpdate']
        combined = (json.dumps(info, indent=2, ensure_ascii=False, allow_nan=False) + '\n').encode()
    require(len(combined) <= MAX_METADATA, 'Release manifest exceeds the updater limit.')
    digests = {p['name']: p['sha256'] for p in packages.values()}
    extensions = {Path(name).suffix for name in SUFFIXES.values()}
    require(not any(p.suffix.lower() in extensions and p.name not in digests for p in folder.iterdir()),
            'Unexpected extra installer in the candidate directory.')
    digests[MANIFEST] = hashlib.sha256(combined).hexdigest()
    sums = ''.join(f'{digest}  {name}\n' for name, digest in sorted(digests.items())).encode()
    if check:
        require(read_metadata(folder / SUMS) == sums, f'{SUMS} does not match the candidate.')
        return
    path = folder / SUMS
    require(not path.is_symlink() and (not path.exists() or path.is_file()), f'Unsafe target: {path}')
    replace_metadata(folder, raw, combined, sums)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('folder', type=Path, help='Directory with all packages declared for this release.')
    parser.add_argument('--macos-manifest', type=Path, help='Original macOS build manifest. Required when adding PKG.')
    parser.add_argument('--check', action='store_true', help='Check the finished inventory without writing.')
    args = parser.parse_args()
    try:
        finalize(args.folder, args.macos_manifest, check=args.check)
    except (OSError, ValueError, RecursionError) as error:
        print(f'Release validation failed: {error}', file=sys.stderr)
        return 1
    print(('Verified' if args.check else 'Finalized') + f' {args.folder} ({MANIFEST}, {SUMS}).')
    return 0


if __name__ == '__main__':
    sys.exit(main())
