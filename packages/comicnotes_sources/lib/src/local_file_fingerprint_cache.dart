import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import 'local_file_data_source.dart';
import 'source_exception.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

typedef _FileVersion = ({int size, int modified, int changed});

/// Device-local proof of a previously computed full-file SHA-256. Catalogue
/// fingerprints are compared by callers separately from this path cache.
class LocalFileFingerprintCache {
  const LocalFileFingerprintCache(this.directory);

  final Directory directory;

  static final _hash = RegExp(r'^[a-f0-9]{64}$');
  static const _maximumRecordBytes = 512;

  Future<String> sha256For(
    LocalFileDataSource source,
    Future<String> Function() compute,
  ) async {
    final opening = source.openingStat;
    if (opening == null) return compute();
    final version = _version(opening);
    final path = p.normalize(p.absolute(source.identifier));
    final key = sha256.convert(utf8.encode(path));
    final record = File(p.join(directory.path, '$key.json'));

    Future<void> verifyVersion() async {
      final current = await FileStat.stat(path);
      if (current.type != FileSystemEntityType.file ||
          _version(current) != version) {
        throw SourceException(
          kind: SourceErrorKind.integrity,
          message: tr('漫画文件在打开期间已变化，请重试。'),
          retryable: true,
        );
      }
    }

    final cached = await _read(record, version);
    await verifyVersion();
    if (cached != null) return cached;
    final digest = await compute();
    await verifyVersion();
    if (_hash.hasMatch(digest)) {
      await _write(record, version, digest);
      await verifyVersion();
    }
    return digest;
  }

  static _FileVersion _version(FileStat stat) => (
    size: stat.size,
    modified: stat.modified.microsecondsSinceEpoch,
    // Also catch same-size changes whose modification time was restored.
    changed: stat.changed.microsecondsSinceEpoch,
  );

  Future<String?> _read(File record, _FileVersion version) async {
    try {
      if (await FileSystemEntity.type(record.path, followLinks: false) !=
          FileSystemEntityType.file) {
        return null;
      }
      final file = await record.open();
      try {
        final length = await file.length();
        if (length == 0 || length > _maximumRecordBytes) return null;
        final data = jsonDecode(utf8.decode(await file.read(length)));
        if (data
            case [
              1,
              final int size,
              final int modified,
              final int changed,
              final String digest,
            ]
            when (size: size, modified: modified, changed: changed) ==
                    version &&
                _hash.hasMatch(digest)) {
          return digest;
        }
      } finally {
        await file.close();
      }
    } on FileSystemException {
      // An unavailable cache falls back to hashing the source.
    } on FormatException {
      // Malformed or obsolete records carry no proof.
    }
    return null;
  }

  Future<void> _write(File record, _FileVersion version, String digest) async {
    Directory? staging;
    try {
      await directory.create(recursive: true);
      staging = await directory.createTemp('.fingerprint-');
      final pending = File(p.join(staging.path, 'record.json'));
      await pending.writeAsString(
        jsonEncode([
          1,
          version.size,
          version.modified,
          version.changed,
          digest,
        ]),
        flush: true,
      );
      await pending.rename(record.path);
    } on FileSystemException {
      // Reading works even if this cache directory cannot be written.
    } finally {
      try {
        await staging?.delete(recursive: true);
      } on FileSystemException {
        // A staging file never participates in a lookup.
      }
    }
  }
}
