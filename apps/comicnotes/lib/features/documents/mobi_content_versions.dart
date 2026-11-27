import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

/// Locally verified content versions for MOBI archives with full-file hashes.
final class MobiContentVersions {
  MobiContentVersions(this.directory);

  final Directory directory;

  static final _fingerprint = RegExp(r'mobi-sha256:([0-9a-f]{64})');
  static final _md5 = RegExp(r'^[0-9a-f]{32}$');
  static const _maxRecordBytes = 512;

  File? _record(String fingerprint) {
    final match = _fingerprint.matchAsPrefix(fingerprint);
    if (match == null || match.end != fingerprint.length) return null;
    return File(p.join(directory.path, '${match[1]}.json'));
  }

  Future<({String md5, int size})?> find(String fingerprint) async {
    final record = _record(fingerprint);
    if (record == null) return null;
    try {
      final type = await FileSystemEntity.type(record.path, followLinks: false);
      if (type != FileSystemEntityType.file) return null;
      final file = await record.open();
      try {
        final length = await file.length();
        if (length == 0 || length > _maxRecordBytes) return null;
        final bytes = await file.read(length);
        if (bytes.length != length) return null;
        final data = jsonDecode(utf8.decode(bytes));
        if (data
            case {
              'version': final int version,
              'fingerprint': final String storedFingerprint,
              'md5': final String md5,
              'size': final int size,
            }
            when version == 1 &&
                storedFingerprint == fingerprint &&
                _md5.hasMatch(md5) &&
                size > 0) {
          return (md5: md5, size: size);
        }
      } finally {
        await file.close();
      }
    } on FileSystemException {
      // Missing or unavailable proof leaves the regular reading path usable.
    } on FormatException {
      // Unreadable records do not establish a source version.
    }
    return null;
  }

  Future<void> remember(
    String fingerprint, {
    required String md5,
    required int size,
  }) async {
    final record = _record(fingerprint);
    final digest = md5.toLowerCase();
    if (record == null || !_md5.hasMatch(digest) || size <= 0) return;
    Directory? staging;
    try {
      await directory.create(recursive: true);
      staging = await directory.createTemp('.mobi-version-');
      final pending = File(p.join(staging.path, 'record.json'));
      await pending.writeAsString(
        jsonEncode({
          'version': 1,
          'fingerprint': fingerprint,
          'md5': digest,
          'size': size,
        }),
        flush: true,
      );
      await pending.rename(record.path);
    } on FileSystemException {
      // Recording a proof is optional when the local directory is unavailable.
    } finally {
      try {
        await staging?.delete(recursive: true);
      } on FileSystemException {
        // Temporary files are never used as proof records.
      }
    }
  }
}
