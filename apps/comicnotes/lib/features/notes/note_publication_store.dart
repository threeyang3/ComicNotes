import 'dart:convert';
import 'dart:io';

import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:path/path.dart' as p;

class NotePublicationTarget {
  const NotePublicationTarget({
    required this.id,
    required this.scopeKey,
    required this.path,
  });

  final String id;
  final String scopeKey;
  final String path;
}

class NotePublicationRecord {
  const NotePublicationRecord({
    required this.annotationId,
    this.contentHash,
    this.blockHash,
  });

  final String annotationId;
  final String? contentHash;
  final String? blockHash;
}

/// Local history belongs to a target identity even when its path changes.
/// A saved path is only a hint for selecting the file again.
class NotePublicationStore {
  NotePublicationStore(String supportDirectory)
    : _directory = Directory(p.normalize(p.absolute(supportDirectory)));

  static const fileName = 'note-publications.json';
  static final _id = RegExp(r'^[A-Za-z0-9_-]{1,128}$');
  static final _hash = RegExp(r'^[a-f0-9]{64}$');
  final Directory _directory;
  File get _file => File(p.join(_directory.path, fileName));
  Map<String, _TargetHistory>? _snapshot;

  Map<String, _TargetHistory> get _histories => _snapshot ??= _read();

  NotePublicationTarget? targetForScope(String scopeKey) => _histories.values
      .where((entry) => entry.target.scopeKey == scopeKey)
      .firstOrNull
      ?.target;

  NotePublicationTarget? targetForPath(String path) {
    final normalized = p.normalize(p.absolute(path));
    return _histories.values
        .where((entry) => p.equals(entry.target.path, normalized))
        .firstOrNull
        ?.target;
  }

  NotePublicationTarget? targetById(String id) => _histories[id]?.target;

  Map<String, NotePublicationRecord> recordsForTarget(String targetId) =>
      _histories[targetId]?.records ?? const {};

  Future<void> save({
    required NotePublicationTarget target,
    required Iterable<NotePublicationRecord> records,
  }) async {
    _validateTarget(target);
    // Read the latest durable snapshot before merging. No async work is
    // interleaved between reading and replacing this small metadata file.
    final histories = _read();
    for (final entry in histories.values) {
      final prior = entry.target;
      if ((prior.id == target.id && prior.scopeKey != target.scopeKey) ||
          (prior.id != target.id &&
              (prior.scopeKey == target.scopeKey ||
                  p.equals(prior.path, target.path)))) {
        throw StateError(tr('随记已与其他目标或来源范围关联'));
      }
    }
    final history = histories[target.id];
    final merged = <String, NotePublicationRecord>{...?history?.records};
    var changed = history?.target.path != target.path;
    for (final record in records) {
      _validateRecord(record);
      final previous = merged[record.annotationId];
      final content = previous?.contentHash ?? record.contentHash;
      final block = previous?.blockHash ?? record.blockHash;
      if (previous == null ||
          previous.contentHash != content ||
          previous.blockHash != block) {
        changed = true;
        merged[record.annotationId] = NotePublicationRecord(
          annotationId: record.annotationId,
          contentHash: content,
          blockHash: block,
        );
      }
    }
    if (!changed) {
      _snapshot = histories;
      return;
    }
    histories[target.id] = _TargetHistory(target, merged);
    _atomicWrite(
      _file,
      utf8.encode(
        jsonEncode({
          'version': 1,
          'targets': [for (final entry in histories.values) entry.toJson()],
        }),
      ),
    );
    _snapshot = histories;
  }

  /// Keep the last pre-publication copy in the app's data directory. Library
  /// backups include the history, never these copies of external documents.
  Future<String> saveRecovery(String targetId, List<int> original) async {
    if (!_id.hasMatch(targetId)) {
      throw const FormatException('Invalid publication target identity');
    }
    final path = p.join(_directory.path, 'publication-recovery');
    final type = FileSystemEntity.typeSync(path, followLinks: false);
    if (type != FileSystemEntityType.notFound &&
        type != FileSystemEntityType.directory) {
      throw FileSystemException('Invalid publication recovery directory', path);
    }
    final copy = File(p.join(path, '$targetId.md'));
    _atomicWrite(copy, original);
    return copy.path;
  }

  Map<String, _TargetHistory> _read() {
    final file = _file;
    final type = FileSystemEntity.typeSync(file.path, followLinks: false);
    if (type == FileSystemEntityType.notFound) return {};
    if (type != FileSystemEntityType.file) {
      throw FileSystemException('Invalid publication history', file.path);
    }
    final json = jsonDecode(file.readAsStringSync());
    if (json is! Map<String, dynamic> ||
        json['version'] != 1 ||
        json['targets'] is! List) {
      throw const FormatException('Unsupported publication history');
    }
    final histories = <String, _TargetHistory>{};
    final scopes = <String>{};
    final paths = <String>{};
    for (final value in json['targets'] as List) {
      if (value is! Map<String, dynamic> ||
          value['id'] is! String ||
          value['scopeKey'] is! String ||
          value['path'] is! String ||
          value['records'] is! List) {
        throw const FormatException('Invalid publication target');
      }
      final target = NotePublicationTarget(
        id: value['id'] as String,
        scopeKey: value['scopeKey'] as String,
        path: value['path'] as String,
      );
      _validateTarget(target);
      if (histories.containsKey(target.id) ||
          !scopes.add(target.scopeKey) ||
          !paths.add(p.canonicalize(target.path))) {
        throw const FormatException('Duplicate publication target');
      }
      final records = <String, NotePublicationRecord>{};
      for (final entry in value['records'] as List) {
        if (entry is! Map<String, dynamic> ||
            entry['annotationId'] is! String ||
            (entry['contentHash'] != null && entry['contentHash'] is! String) ||
            (entry['blockHash'] != null && entry['blockHash'] is! String)) {
          throw const FormatException('Invalid publication record');
        }
        final record = NotePublicationRecord(
          annotationId: entry['annotationId'] as String,
          contentHash: entry['contentHash'] as String?,
          blockHash: entry['blockHash'] as String?,
        );
        _validateRecord(record);
        if (records.containsKey(record.annotationId)) {
          throw const FormatException('Duplicate publication record');
        }
        records[record.annotationId] = record;
      }
      histories[target.id] = _TargetHistory(target, records);
    }
    return histories;
  }

  static void _validateTarget(NotePublicationTarget target) {
    if (!_id.hasMatch(target.id) ||
        target.scopeKey.trim().isEmpty ||
        !p.isAbsolute(target.path) ||
        p.normalize(target.path) != target.path ||
        p.extension(target.path).toLowerCase() != '.md') {
      throw const FormatException('Invalid publication target');
    }
  }

  static void _validateRecord(NotePublicationRecord record) {
    if (!_id.hasMatch(record.annotationId) ||
        (record.contentHash != null && !_hash.hasMatch(record.contentHash!)) ||
        (record.blockHash != null && !_hash.hasMatch(record.blockHash!))) {
      throw const FormatException('Invalid publication record');
    }
  }

  static void _atomicWrite(File target, List<int> bytes) {
    final type = FileSystemEntity.typeSync(target.path, followLinks: false);
    if (type != FileSystemEntityType.notFound &&
        type != FileSystemEntityType.file) {
      throw FileSystemException(
        'Publication storage is not a file',
        target.path,
      );
    }
    target.parent.createSync(recursive: true);
    final staging = target.parent.createTempSync('.publication-');
    try {
      final temporary = File(p.join(staging.path, 'data'));
      temporary.writeAsBytesSync(bytes, flush: true);
      temporary.renameSync(target.path);
    } finally {
      try {
        staging.deleteSync(recursive: true);
      } on FileSystemException {
        // Cleanup is independent of the durable rename.
      }
    }
  }
}

class _TargetHistory {
  _TargetHistory(this.target, Map<String, NotePublicationRecord> records)
    : records = Map.unmodifiable(records);

  final NotePublicationTarget target;
  final Map<String, NotePublicationRecord> records;

  Map<String, Object?> toJson() => {
    'id': target.id,
    'scopeKey': target.scopeKey,
    'path': target.path,
    'records': [
      for (final record in records.values)
        {
          'annotationId': record.annotationId,
          'contentHash': ?record.contentHash,
          'blockHash': ?record.blockHash,
        },
    ],
  };
}
