import 'dart:convert';

import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';

/// A bounded immutable accumulator. Every peer publishes a full snapshot;
/// repeated mirrored records are folded immediately, without joining clocks.
final class PersonalDataSnapshot {
  PersonalDataSnapshot._(this._records, this._bytes, this._count);
  factory PersonalDataSnapshot.empty() => PersonalDataSnapshot._({}, 0, 0);

  final Map<String, List<PersonalDataVersion>> _records;
  final int _bytes, _count;
  Iterable<PersonalDataVersion> get versions sync* {
    for (final key in _records.keys.toList()..sort()) {
      yield* _records[key]!;
    }
  }

  PersonalDataSnapshot merge(Iterable<PersonalDataVersion> incoming) {
    final records = {..._records};
    var bytes = _bytes;
    var count = _count;
    for (final row in incoming) {
      final old = records[row.identityKey] ?? const <PersonalDataVersion>[];
      final next = reducePersonalDataVersions([...old, row]);
      bytes +=
          next.fold(0, (n, row) => n + _size(row)) -
          old.fold(0, (n, row) => n + _size(row));
      count += next.length - old.length;
      if (count > SqlitePersonalDataStore.maximumRecords ||
          bytes > SqlitePersonalDataStore.maximumBytes) {
        throw const FormatException('个人资料同步记录超过上限。');
      }
      records[row.identityKey] = next;
    }
    return PersonalDataSnapshot._(Map.unmodifiable(records), bytes, count);
  }

  static int _size(PersonalDataVersion row) =>
      utf8.encode(personalDataCanonical(row.toJson())).length;
}

/// The four domain stores own validation and SQL projections. Transport only
/// exchanges their explicit personal records, never caches or account tokens.
final class PersonalDataSyncData {
  PersonalDataSyncData(
    this.store, {
    int Function()? untrackedCorrections,
    String? unavailableReason,
    String? Function()? readingCheckpointMessage,
  }) : _untrackedCorrections = untrackedCorrections,
       _unavailableReason = unavailableReason,
       _readingCheckpointMessage = readingCheckpointMessage;
  final SqlitePersonalDataStore store;
  final String? _unavailableReason;
  final String? Function()? _readingCheckpointMessage;
  String? get unavailableReason =>
      _unavailableReason ??
      _readingCheckpointMessage?.call() ??
      (store.hasPendingReadingTime ? '等待补记阅读统计的同步记录，个人资料同步已暂停。' : null);
  bool get available => unavailableReason == null;
  final int Function()? _untrackedCorrections;
  int get untrackedCorrections =>
      available ? _untrackedCorrections?.call() ?? 0 : 0;
  Stream<PersonalDataChange> get changes => store.changes;
  int _conflictRevision = -1;
  List<List<PersonalDataVersion>> _conflicts = const [];

  bool get hasRecords => available && store.exportVersions().isNotEmpty;

  List<List<PersonalDataVersion>> get conflicts {
    // Runtime recovery keeps the journal attached. Resolving a conflict
    // locally may free space without removing existing deletion records.
    if (_unavailableReason != null) return const [];
    if (_conflictRevision != store.revision) {
      _conflicts = store.conflicts();
      _conflictRevision = store.revision;
    }
    return _conflicts;
  }

  List<PersonalDataVersion> decode(String text) {
    _requireAvailable();
    if (utf8.encode(text).length > WebDavSyncStorage.maximumManifestBytes) {
      throw const FormatException('个人资料同步文件过大。');
    }
    final raw = jsonDecode(text);
    if (raw is! Map<String, Object?> ||
        raw.length != 3 ||
        raw['format'] != 'manjian-personal-data' ||
        raw['version'] != 1 ||
        raw['records'] is! List) {
      throw const FormatException('无法识别个人资料同步版本。');
    }
    final values = raw['records'] as List;
    if (values.length > SqlitePersonalDataStore.maximumRecords) {
      throw const FormatException('个人资料同步记录过多。');
    }
    final rows = values.map(PersonalDataVersion.fromJson).toList();
    // Reject a whole malformed peer file before any of it joins the batch.
    store.validateVersions(rows);
    return rows;
  }

  String encode() {
    _requireAvailable();
    final rows = store.exportVersions();
    store.validateVersions(rows);
    final text = personalDataCanonical({
      'format': 'manjian-personal-data',
      'version': 1,
      'records': rows.map((row) => row.toJson()).toList(),
    });
    if (utf8.encode(text).length > WebDavSyncStorage.maximumManifestBytes) {
      throw const FormatException('个人资料超过单次同步上限，已完整保留在本机。');
    }
    return text;
  }

  bool merge(Iterable<PersonalDataVersion> rows) {
    _requireAvailable();
    return store.merge(rows);
  }

  void resolve(PersonalDataVersion selected, {required String expectedToken}) {
    if (_unavailableReason case final reason?) throw StateError(reason);
    store.resolve(
      selected.kind,
      selected.id,
      selected.key,
      expectedToken: expectedToken,
    );
  }

  void _requireAvailable() {
    if (unavailableReason case final reason?) throw StateError(reason);
  }
}
