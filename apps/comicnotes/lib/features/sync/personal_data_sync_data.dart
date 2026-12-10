import 'dart:convert';
import 'dart:developer' show Timeline;
import 'dart:typed_data';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:crypto/crypto.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

part 'personal_data_publication.dart';

/// A bounded immutable accumulator. Every peer publishes a full snapshot;
/// repeated mirrored records are folded immediately, without joining clocks.
final class PersonalDataSnapshot {
  PersonalDataSnapshot._(this._records, this._bytes, this._count);
  factory PersonalDataSnapshot.empty() => PersonalDataSnapshot._({}, 0, 0);

  final Map<String, List<PersonalDataVersion>> _records;
  final int _bytes, _count;
  int get recordCount => _count;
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
      if (old.any((version) => version.key == row.key)) continue;
      final next = reducePersonalDataVersions([...old, row]);
      bytes +=
          next.fold(0, (n, row) => n + row.byteCount) -
          old.fold(0, (n, row) => n + row.byteCount);
      count += next.length - old.length;
      if (count > SqlitePersonalDataStore.maximumRecords ||
          bytes > SqlitePersonalDataStore.maximumBytes) {
        throw PersonalDataCapacityException();
      }
      records[row.identityKey] = next;
    }
    return PersonalDataSnapshot._(Map.unmodifiable(records), bytes, count);
  }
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
      (store.hasPendingReadingTime ? tr('等待补记阅读统计的同步记录，个人资料同步已暂停。') : null);
  bool get available => unavailableReason == null;
  final int Function()? _untrackedCorrections;
  int get untrackedCorrections =>
      available ? _untrackedCorrections?.call() ?? 0 : 0;
  Stream<PersonalDataChange> get changes => store.changes;
  int _conflictRevision = -1;
  List<List<PersonalDataVersion>> _conflicts = const [];

  Object? _presenceRevision;
  bool _present = false;

  bool get hasRecords {
    if (!available) return false;
    final revision = store.exportRevision;
    if (revision != null && revision == _presenceRevision) return _present;
    final present = store.hasExportableRecords;
    if (revision != null) {
      _present = present;
      _presenceRevision = revision;
    }
    return present;
  }

  Object? _publishedRevision;
  PersonalDataPublication? _publication;
  int? _decodedRevision;
  final _decoded =
      <({Object storageScope, String digest}), VerifiedPersonalDataSnapshot>{};
  static const _decodedBudget = SqlitePersonalDataStore.maximumBytes;

  Future<VerifiedPersonalDataSnapshot> decodePublication(
    Uint8List manifest, {
    required Object storageScope,
    required Future<Uint8List?> Function(String) readChunk,
    required CancellationToken cancellation,
    String? device,
    Future<Uint8List?> Function(String)? readObject,
  }) async {
    _requireAvailable();
    cancellation.throwIfCancelled();
    if (manifest.length > WebDavSyncStorage.maximumManifestBytes) {
      throw PersonalDataCapacityException(tr('个人资料同步文件过大。'));
    }
    final validators = store.validationRevision;
    if (_decodedRevision != validators) {
      _decoded.clear();
      _decodedRevision = validators;
    }
    final digest = sha256.convert(manifest).toString();
    final cacheKey = (storageScope: storageScope, digest: digest);
    final cached = _decoded[cacheKey];
    if (cached != null) {
      if (cached._pointer?.device case final owner? when owner != device) {
        throw FormatException(tr('个人资料分块设备不符。'));
      }
      _decoded.remove(cacheKey);
      _decoded[cacheKey] = cached;
      return cached;
    }
    final raw = _decodeJson(manifest);
    final List<PersonalDataVersion> rows;
    var bytes = manifest.length;
    _PersonalDataPointer? head;
    if (raw is Map<String, Object?> &&
        (raw['version'] == 2 || raw['version'] == 3)) {
      head = _PersonalDataPointer.fromJson(raw, device: device);
      final records = <PersonalDataVersion>[];
      var recordBytes = 0;
      for (final part in head.chunks) {
        final objectId = part.objectId;
        final chunk = objectId == null
            ? await readChunk(part.digest)
            : await readObject?.call(objectId);
        cancellation.throwIfCancelled();
        _requireAvailable();
        if (chunk == null ||
            chunk.length != part.bytes ||
            sha256.convert(chunk).toString() != part.digest) {
          throw FormatException(tr('个人资料分块缺失或校验不符。'));
        }
        final decoded = _decodeRecords(_decodeJson(chunk));
        if (decoded.length != part.records) {
          throw FormatException(tr('个人资料分块记录数不符。'));
        }
        for (final record in decoded) {
          recordBytes += record.byteCount;
        }
        if (recordBytes > SqlitePersonalDataStore.maximumBytes) {
          throw PersonalDataCapacityException();
        }
        records.addAll(decoded);
        bytes += chunk.length;
      }
      rows = records;
    } else {
      rows = _decodeV1(raw);
    }
    // Validate the full new payload before using or caching any prefix.
    _validateVersions(rows);
    // Verify the head's objects in this target before sharing immutable rows
    // with already-verified mirrors in any target.
    final contentDigest = head?.contentDigest ?? digest;
    final shared = _decoded.values
        .where((item) => item.contentDigest == contentDigest)
        .firstOrNull;
    final snapshot = VerifiedPersonalDataSnapshot._(
      digest: digest,
      contentDigest: contentDigest,
      versions: shared?.versions ?? List.unmodifiable(rows),
      bytes: bytes,
      manifestBytes: manifest.length,
      pointer: head,
    );
    if (bytes <= _decodedBudget && store.validationRevision == validators) {
      _decoded.remove(cacheKey);
      _decoded[cacheKey] = snapshot;
      while (_decoded.length > 12 || _decodedSize() > _decodedBudget) {
        _decoded.remove(_decoded.keys.first);
      }
    }
    return snapshot;
  }

  int _decodedSize() {
    final content = <String>{};
    var total = 0;
    for (final snapshot in _decoded.values) {
      total += content.add(snapshot.contentDigest)
          ? snapshot.bytes
          : snapshot.manifestBytes;
    }
    return total;
  }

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
      throw PersonalDataCapacityException(tr('个人资料同步文件过大。'));
    }
    final rows = _decodeV1(jsonDecode(text));
    _validateVersions(rows);
    return rows;
  }

  static List<PersonalDataVersion> _decodeV1(Object? raw) {
    if (raw is! Map<String, Object?> ||
        raw.length != 3 ||
        raw['format'] != 'manjian-personal-data' ||
        raw['version'] != 1 ||
        raw['records'] is! List) {
      throw FormatException(tr('无法识别个人资料同步版本。'));
    }
    return _decodeRecords(raw['records']);
  }

  static List<PersonalDataVersion> _decodeRecords(Object? values) {
    if (values is! List) {
      throw FormatException(tr('无法识别个人资料记录。'));
    }
    if (values.length > SqlitePersonalDataStore.maximumRecords) {
      throw PersonalDataCapacityException(tr('个人资料同步记录过多。'));
    }
    return values.map(PersonalDataVersion.fromJson).toList();
  }

  String encode() {
    final inline = encodePublication()._inline;
    if (inline == null) {
      throw PersonalDataCapacityException(tr('个人资料超过单文件容量，请使用新版分块同步。'));
    }
    return utf8.decode(inline);
  }

  PersonalDataPublication encodePublication() {
    _requireAvailable();
    final revision = store.exportRevision;
    if (revision != null && revision == _publishedRevision) {
      return _publication!;
    }
    final rows = store.exportVersions();
    _validateVersions(rows);
    final publication = Timeline.timeSync(
      'Personal data encoding',
      () => _encodePersonalData(rows),
      arguments: {'records': rows.length},
    );
    if (revision != null) {
      _publication = publication;
      _publishedRevision = revision;
    }
    return publication;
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

  static Object? _decodeJson(Uint8List bytes) => Timeline.timeSync(
    'Personal data decoding',
    () => jsonDecode(utf8.decode(bytes)),
    arguments: {'bytes': bytes.length},
  );

  void _validateVersions(List<PersonalDataVersion> rows) => Timeline.timeSync(
    'Personal data validation',
    () => store.validateVersions(rows),
    arguments: {'records': rows.length},
  );
}
