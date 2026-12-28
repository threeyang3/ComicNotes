import 'dart:async';
import 'dart:convert';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:crypto/crypto.dart';
import 'package:sqlite3/sqlite3.dart';

import 'database_schema.dart';
import 'catalog_sync_scope.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

final personalDataKinds = {
  'personal-review',
  'reading-time',
  'vocabulary',
  'translation-correction',
};

/// A valid local journal has reached its configured storage budget. Corrupt
/// rows and malformed imported values remain ordinary format errors.
final class PersonalDataCapacityException extends FormatException {
  PersonalDataCapacityException([String? message])
    : super(message ?? tr('个人资料同步记录超过上限，未覆盖已有内容。'));
}

bool _scopeExcludes(
  CatalogLocalScope scope,
  String kind,
  String id,
  Map<String, Object?>? value,
) {
  if (kind == 'personal-review') {
    final target = _scopeIdentity(id);
    if (target is List && target.length == 2) {
      if (target[1] case final String key
          when key.startsWith('external-view-')) {
        return true;
      }
      if (target[0] == 'series' && scope.series.contains(target[1]))
        return true;
      if (target[0] == 'publication' && scope.publications.contains(target[1]))
        return true;
    }
  }
  if (kind == 'translation-correction') {
    final target = _scopeIdentity(id);
    if (target is List &&
        target.isNotEmpty &&
        scope.documents.contains(target[0]))
      return true;
  }
  return value != null &&
      (scope.documents.contains(value['documentId']) ||
          scope.publications.contains(value['publicationId']) ||
          scope.series.contains(value['seriesId']));
}

Object? _scopeIdentity(String id) {
  try {
    return jsonDecode(id);
  } on FormatException {
    return null;
  }
}

final class PersonalDataConflictException implements Exception {
  PersonalDataConflictException([String? message])
    : message = message ?? tr('资料已在别处修改，请核对保留的版本后再保存。');
  final String message;
  @override
  String toString() => message;
}

/// One immutable personal edit. The domain validates its whitelisted payload;
/// this layer preserves causal evidence without transmitting device secrets.
final class PersonalDataVersion {
  PersonalDataVersion({
    required this.kind,
    required this.id,
    required Map<String, int> clock,
    required DateTime updatedAt,
    required Map<String, Object?>? value,
  }) : clock = Map.unmodifiable(clock),
       updatedAt = updatedAt.toUtc(),
       value = value == null
           ? null
           : _freeze(value, 0) as Map<String, Object?> {
    _validateIdentity(kind, id);
    _validateClock(this.clock);
    final encoded = utf8.encode(personalDataCanonical(toJson()));
    if (encoded.length > maximumBytes) {
      throw FormatException(tr('个人资料单条记录超过上限。'));
    }
    byteCount = encoded.length;
    key = sha256.convert(encoded).toString();
  }

  static const maximumBytes = 512 * 1024;
  final String kind, id;
  final Map<String, int> clock;
  final DateTime updatedAt;
  final Map<String, Object?>? value;
  bool get deleted => value == null;
  late final int byteCount;
  late final String identityKey = jsonEncode([kind, id]);
  late final String contentKey = personalDataCanonical(value);
  late final String revisionKey = personalDataCanonical(clock);
  late final String key;

  Map<String, Object?> toJson() => {
    'kind': kind,
    'id': id,
    'clock': {
      for (final actor in clock.keys.toList()..sort()) actor: clock[actor],
    },
    'updatedAt': updatedAt.toIso8601String(),
    'value': value,
  };

  factory PersonalDataVersion.fromJson(Object? raw) {
    if (raw is! Map ||
        raw.length != 5 ||
        !raw.containsKey('value') ||
        raw['kind'] is! String ||
        raw['id'] is! String ||
        raw['clock'] is! Map ||
        raw['value'] != null && raw['value'] is! Map<String, Object?>) {
      throw const FormatException('Invalid personal data record');
    }
    final clock = <String, int>{};
    for (final entry in (raw['clock'] as Map).entries) {
      if (entry.key is! String || entry.value is! int) {
        throw const FormatException('Invalid personal data clock');
      }
      clock[entry.key as String] = entry.value as int;
    }
    return PersonalDataVersion(
      kind: raw['kind'] as String,
      id: raw['id'] as String,
      clock: clock,
      updatedAt: _timestamp(raw['updatedAt']),
      value: raw['value'] as Map<String, Object?>?,
    );
  }
}

final class PersonalDataChange {
  PersonalDataChange(Iterable<String> kinds, {required this.local})
    : kinds = Set.unmodifiable(kinds);
  final Set<String> kinds;
  final bool local;
}

typedef PersonalDataValidator =
    void Function(String id, Map<String, Object?>? value);
typedef PersonalDataProjector =
    void Function(String id, List<PersonalDataVersion> versions);

/// SQLite journal for explicitly authored data. Local edits, tombstones and
/// imported projections commit together. Callers must use [transaction] as
/// their outer transaction so notifications cannot precede an external commit.
final class SqlitePersonalDataStore {
  SqlitePersonalDataStore(
    this.database, {
    DateTime Function()? now,
    this.maximumStoredBytes = maximumBytes,
    this.maximumStoredVersions = maximumRecords,
  }) : _now = now ?? DateTime.now {
    if (maximumStoredBytes < 1 ||
        maximumStoredBytes > maximumBytes ||
        maximumStoredVersions < 1 ||
        maximumStoredVersions > maximumRecords) {
      throw ArgumentError('Invalid personal data storage budget');
    }
    migrateComicNotesDatabase(database);
    database.execute(
      'INSERT OR IGNORE INTO personal_data_state(singleton,writer_id) VALUES(1,?)',
      [generateUuidV4()],
    );
    writerId; // Validate restored local metadata before accepting edits.
    _capacityUnavailable = capacityPaused;
    _exportUpdates = database.updatesSync.listen((update) {
      _observedUpdates++;
      if (update.tableName == 'personal_data_versions') _journalUpdates++;
      if (_exportTables.contains(update.tableName)) _exportRevision++;
      if (update.tableName == 'translation_regions')
        _legacyCorrectionRevision++;
    });
  }

  static const maximumRecords = 50000;
  static const maximumVersionsPerRecord = 16;
  static const maximumBytes = 32 * 1024 * 1024;
  static const _maximumIndexedBudgetIdentities = 64;
  final Database database;
  final int maximumStoredBytes, maximumStoredVersions;
  final DateTime Function() _now;
  final _bindings = <String, _KindBinding>{};
  final _changes = StreamController<PersonalDataChange>.broadcast();
  Stream<PersonalDataChange> get changes => _changes.stream;
  final _pendingKinds = <String>{};
  bool _pendingLocal = false, _disposed = false, _projecting = false;
  bool _capacityUnavailable = false;
  int _depth = 0, _savepoint = 0, _revision = 0;
  CatalogLocalScope? _transactionScope;
  _JournalBudget? _committedBudget;
  final _journalBefore = <({String kind, String id}), _JournalSize>{};
  int _journalUpdates = 0, _budgetWrites = 0;
  int get revision => _revision;
  int _exportRevision = 0, _validationRevision = 0, _observedUpdates = 0;
  int _legacyCorrectionRevision = 0;
  late final StreamSubscription<SqliteUpdate> _exportUpdates;
  static const _exportTables = {
    'personal_data_versions',
    'personal_data_local_only',
    'catalog_resources',
    'catalog_local_objects',
    'publications',
    'publication_documents',
  };

  int get validationRevision => _validationRevision;

  /// Null while the connection can see an uncommitted edit. The same value
  /// identifies a reusable export and merge outcome within this store.
  Object? get exportRevision {
    _requireExchangeAvailable();
    if (!database.autocommit) return null;
    final row = database
        .select('SELECT data_version, total_changes() FROM pragma_data_version')
        .single;
    // SQLite's update hook can omit some bulk deletes and REPLACE deletes.
    // Do not reuse a cached export after an unexplained write.
    final unobserved = (row[1] as int) - _observedUpdates;
    return (_exportRevision, _validationRevision, row[0], unobserved);
  }

  Object? get mergeRevision {
    final revision = exportRevision;
    // The translation owner may bind a legacy correction during merge.
    return revision == null ? null : (revision, _legacyCorrectionRevision);
  }

  /// A locally saved checkpoint must reach the causal journal before older
  /// personal snapshots may be exchanged again.
  bool get hasPendingReadingTime => database
      .select('SELECT 1 FROM reading_time_pending_sync LIMIT 1')
      .isNotEmpty;

  void readingTimeRecoveryChanged({required bool retrySync}) {
    _checkOpen();
    _changes.add(PersonalDataChange({'reading-time'}, local: retrySync));
  }

  /// An existing journal cannot resume publishing after untracked local edits.
  /// Only a deliberate reconciliation may clear this durable pause marker.
  bool get capacityPaused {
    _checkOpen();
    final rows = database.select('SELECT reason FROM personal_data_pause');
    if (rows.isEmpty) return false;
    if (rows.length != 1 || rows.single['reason'] != 'capacity') {
      throw const FormatException('Invalid personal data pause metadata');
    }
    return true;
  }

  void verifyCapacity() {
    _checkOpen();
    _validateBudget(_readJournalSize());
  }

  /// Startup calls this only after all four domain backfills rolled back.
  /// Even a first migration must remain paused: a local-only physical deletion
  /// cannot be reconstructed by a later scan, and a peer may retain that ID.
  void pauseAfterCapacityFailure() {
    _checkOpen();
    if (_depth != 0) {
      throw StateError('Cannot pause an active personal transaction');
    }
    transaction(() {
      database.execute(
        "INSERT OR REPLACE INTO personal_data_pause(singleton,reason) VALUES(1,'capacity')",
      );
    });
    _capacityUnavailable = true;
    _bindings.clear();
  }

  String get writerId {
    final rows = database.select(
      'SELECT writer_id FROM personal_data_state WHERE singleton=1',
    );
    if (rows.length != 1 ||
        !_device.hasMatch(rows.single['writer_id'] as String)) {
      throw const FormatException('Invalid personal data writer');
    }
    return rows.single['writer_id'] as String;
  }

  void registerKind(
    String kind, {
    required PersonalDataValidator validate,
    required PersonalDataProjector project,
    bool Function(List<PersonalDataVersion>)? isConflict,
    void Function(String id)? prepareMerge,
  }) {
    _requireAvailable();
    if (!personalDataKinds.contains(kind)) throw ArgumentError.value(kind);
    _bindings[kind] = _KindBinding(validate, project, isConflict, prepareMerge);
    _validationRevision++;
  }

  T transaction<T>(T Function() action) {
    _checkOpen();
    final outer = _depth == 0;
    final ownsTransaction = outer && database.autocommit;
    if (outer) {
      _transactionScope = CatalogLocalScope(database);
      _budgetWrites = 0;
    }
    final kindsBefore = {..._pendingKinds};
    final localBefore = _pendingLocal;
    final savepoint = 'personal_data_${++_savepoint}';
    database.execute('SAVEPOINT $savepoint');
    _depth++;
    late T result;
    try {
      result = action();
      final checked = outer && _pendingKinds.isNotEmpty
          ? _checkTransactionBudget(ownsTransaction)
          : null;
      database.execute('RELEASE SAVEPOINT $savepoint');
      if (ownsTransaction && checked != null) _committedBudget = checked;
    } catch (_) {
      database.execute('ROLLBACK TO SAVEPOINT $savepoint');
      database.execute('RELEASE SAVEPOINT $savepoint');
      _pendingKinds
        ..clear()
        ..addAll(kindsBefore);
      _pendingLocal = localBefore;
      rethrow;
    } finally {
      _depth--;
      if (outer) {
        _transactionScope = null;
        _journalBefore.clear();
      }
    }
    if (outer && _pendingKinds.isNotEmpty) {
      final event = PersonalDataChange(_pendingKinds, local: _pendingLocal);
      _pendingKinds.clear();
      _pendingLocal = false;
      _revision++;
      _changes.add(event);
    }
    return result;
  }

  List<PersonalDataVersion> versions(String kind, String id) {
    _validateIdentity(kind, id);
    return [for (final row in _versionRows(kind, id)) _read(row)];
  }

  ResultSet _versionRows(String kind, String id) => database.select(
    'SELECT * FROM personal_data_versions WHERE kind=? AND record_id=? '
    'ORDER BY version_key',
    [kind, id],
  );

  List<PersonalDataVersion> allVersions({String? kind}) {
    _checkOpen();
    if (kind != null && !personalDataKinds.contains(kind)) {
      throw ArgumentError.value(kind);
    }
    return [
      for (final row in database.select(
        'SELECT * FROM personal_data_versions '
        '${kind == null ? '' : 'WHERE kind=? '}'
        'ORDER BY kind,record_id,version_key',
        [if (kind != null) kind],
      ))
        _read(row),
    ];
  }

  PersonalDataVersion? selected(String kind, String id) {
    final rows = versions(kind, id);
    return rows.isEmpty ? null : selectPersonalDataVersion(rows);
  }

  // Apply the same identity-wide filter in SQL for both protocols. An OPDS
  // word or timer must not force a second decode of the ordinary journal.
  static const _scopeCte =
      '''
      WITH local_publications(id) AS (${CatalogLocalScope.publicationIdsSql}),
           local_series(id) AS (${CatalogLocalScope.seriesIdsSql})
    ''';

  static const _catalogIdentity = r'''
      EXISTS (
        SELECT 1 FROM personal_data_local_only o
        WHERE o.kind=v.kind AND o.record_id=v.record_id
      ) OR EXISTS (
        SELECT 1 FROM personal_data_versions peer
        WHERE peer.kind=v.kind AND peer.record_id=v.record_id AND (
          CASE WHEN json_valid(peer.record_id) THEN
            CASE peer.kind
              WHEN 'personal-review' THEN json_array_length(peer.record_id)=2 AND (
                json_extract(peer.record_id,'$[1]') GLOB 'external-view-*'
                OR (json_extract(peer.record_id,'$[0]')='series' AND
                 json_extract(peer.record_id,'$[1]') IN (SELECT id FROM local_series))
                OR (json_extract(peer.record_id,'$[0]')='publication' AND
                 json_extract(peer.record_id,'$[1]') IN (SELECT id FROM local_publications))
              )
              WHEN 'translation-correction' THEN json_extract(peer.record_id,'$[0]')
                IN (SELECT document_id FROM catalog_resources)
            END
          END OR CASE WHEN json_valid(peer.value_json) THEN (
            json_extract(peer.value_json,'$.documentId')
              IN (SELECT document_id FROM catalog_resources)
            OR json_extract(peer.value_json,'$.publicationId')
              IN (SELECT id FROM local_publications)
            OR json_extract(peer.value_json,'$.seriesId')
              IN (SELECT id FROM local_series)
          ) END
        )
      )
    ''';

  bool get hasExportableRecords {
    _requireExchangeAvailable();
    return database
        .select(
          '$_scopeCte SELECT 1 FROM personal_data_versions v '
          'WHERE NOT ($_catalogIdentity) LIMIT 1',
        )
        .isNotEmpty;
  }

  /// Catalog personal records travel exclusively with verified OPDS resources.
  /// Re-check live scope so catalog records registered after an edit are safe.
  List<PersonalDataVersion> exportVersions({bool catalogOnly = false}) {
    _requireExchangeAvailable();
    final filter = catalogOnly ? _catalogIdentity : 'NOT ($_catalogIdentity)';
    return [
      for (final row in database.select(
        '$_scopeCte SELECT v.* FROM personal_data_versions v '
        'WHERE $filter ORDER BY kind,record_id,version_key',
      ))
        _read(row),
    ];
  }

  /// A deleted vocabulary entry has no payload carrying its document ID.
  Map<String, String> catalogVocabularyOwners() => {
    for (final row in database.select(
      'SELECT record_id,document_id FROM catalog_vocabulary_owners',
    ))
      row['record_id'] as String: row['document_id'] as String,
  };

  void _rememberCatalogVocabularyOwner(String id, String document) {
    database.execute(
      'INSERT OR IGNORE INTO catalog_vocabulary_owners (record_id,document_id) '
      'SELECT ?,document_id FROM catalog_resources WHERE document_id=?',
      [id, document],
    );
    if (database.select(
      'SELECT 1 FROM catalog_vocabulary_owners WHERE record_id=? AND document_id=?',
      [id, document],
    ).isEmpty) {
      throw const FormatException('Mismatched OPDS vocabulary document');
    }
  }

  /// Pure preflight for one remote file, before it joins the incoming snapshot.
  void validateVersions(Iterable<PersonalDataVersion> rows) {
    for (final row in rows) {
      _binding(row.kind).validate(row.id, row.value);
    }
  }

  String token(String kind, String id) =>
      versions(kind, id).map((row) => row.key).join(',');

  bool needsBootstrap(String kind) {
    _checkOpen();
    if (!personalDataKinds.contains(kind)) throw ArgumentError.value(kind);
    return database.select(
      'SELECT kind FROM personal_data_bootstrap WHERE kind=?',
      [kind],
    ).isEmpty;
  }

  /// Invoke in the same outer [transaction] as the complete legacy backfill.
  void markBootstrapped(String kind) {
    _checkOpen();
    if (!personalDataKinds.contains(kind)) throw ArgumentError.value(kind);
    database.execute(
      'INSERT OR IGNORE INTO personal_data_bootstrap(kind) VALUES(?)',
      [kind],
    );
  }

  List<List<PersonalDataVersion>> conflicts({String? kind}) {
    _checkOpen();
    if (kind != null && !personalDataKinds.contains(kind)) {
      throw ArgumentError.value(kind);
    }
    final kindFilter = kind == null ? '' : 'WHERE kind=? ';
    final rows = database.select(
      'SELECT v.* FROM personal_data_versions v '
      'JOIN ('
      '  SELECT kind, record_id FROM personal_data_versions '
      '  $kindFilter'
      '  GROUP BY kind, record_id HAVING COUNT(*) > 1'
      ') c ON c.kind = v.kind AND c.record_id = v.record_id '
      'ORDER BY v.kind, v.record_id, v.version_key',
      [if (kind != null) kind],
    );
    final grouped = <String, List<PersonalDataVersion>>{};
    for (final row in rows) {
      final version = _read(row);
      grouped.putIfAbsent(version.identityKey, () => []).add(version);
    }
    return [
      for (final versions in grouped.values)
        if (_isConflict(versions)) List.unmodifiable(versions),
    ];
  }

  PersonalDataVersion write(
    String kind,
    String id,
    Map<String, Object?>? value, {
    String? expectedToken,
    DateTime? updatedAt,
  }) => transaction(() {
    if (_projecting)
      throw StateError('Imported projections cannot write edits');
    final binding = _binding(kind);
    _validateIdentity(kind, id);
    binding.validate(id, value);
    final previous = versions(kind, id);
    if (expectedToken != null && _token(previous) != expectedToken ||
        _isConflict(previous)) {
      throw PersonalDataConflictException();
    }
    if (previous.isNotEmpty &&
        previous.every(
          (row) => row.contentKey == personalDataCanonical(value),
        )) {
      return selectPersonalDataVersion(previous);
    }
    final row = _edit(kind, id, previous, value, updatedAt ?? _now());
    _replace(kind, id, [row], local: true);
    return row;
  });

  /// Existing user data gets deterministic ancestry once. Reading it on a
  /// second device never fabricates a new edit or discards an existing tombstone.
  PersonalDataVersion bootstrap(
    String kind,
    String id,
    Map<String, Object?>? value,
  ) => transaction(() {
    if (_projecting) throw StateError('Cannot bootstrap a projection');
    _binding(kind).validate(id, value);
    final existing = versions(kind, id);
    if (existing.isNotEmpty) return selectPersonalDataVersion(existing);
    final actor = sha256
        .convert(utf8.encode(personalDataCanonical([kind, id, value])))
        .toString();
    final row = PersonalDataVersion(
      kind: kind,
      id: id,
      clock: {'legacy-$actor': 1},
      updatedAt: DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      value: value,
    );
    _replace(kind, id, [row], local: true);
    return row;
  });

  bool merge(Iterable<PersonalDataVersion> incoming) => _merge(incoming);

  bool mergeCatalog(
    Iterable<PersonalDataVersion> incoming, {
    required Map<String, String> vocabularyOwners,
  }) => _merge(incoming, catalogVocabularyOwners: vocabularyOwners);

  /// Each remote record and its materialized view use the same SQLite commit.
  /// Unknown kinds, invalid values, overflow and projection failures roll back.
  bool _merge(
    Iterable<PersonalDataVersion> incoming, {
    Map<String, String>? catalogVocabularyOwners,
  }) => transaction(() {
    _requireExchangeAvailable();
    final grouped = <String, List<PersonalDataVersion>>{};
    var incomingCount = 0;
    var incomingBytes = 0;
    for (final row in incoming) {
      if (++incomingCount > maximumRecords ||
          (incomingBytes += row.byteCount) > maximumBytes) {
        throw PersonalDataCapacityException();
      }
      _binding(row.kind).validate(row.id, row.value);
      grouped.putIfAbsent(row.identityKey, () => []).add(row);
    }
    var changed = false;
    for (final incomingRows in grouped.values) {
      final first = incomingRows.first;
      var old = versions(first.kind, first.id);
      final versionsToCheck = [...old, ...incomingRows];
      if (catalogVocabularyOwners != null) {
        // Never let a forged OPDS session or word ID take over an ordinary
        // record, even when its incoming payload points at an OPDS document.
        if (old.isNotEmpty && !_isLocalOnly(first.kind, first.id, old))
          continue;
        if (first.kind == 'vocabulary') {
          final owner = catalogVocabularyOwners[first.id];
          if (owner == null ||
              versionsToCheck.any(
                (v) => !v.deleted && v.value?['documentId'] != owner,
              )) {
            throw const FormatException('Invalid OPDS vocabulary owner');
          }
          _rememberCatalogVocabularyOwner(first.id, owner);
          database.execute(
            'INSERT OR IGNORE INTO personal_data_local_only(kind,record_id) VALUES(?,?)',
            [first.kind, first.id],
          );
        }
      }
      if (_isLocalOnly(first.kind, first.id, versionsToCheck) !=
          (catalogVocabularyOwners != null))
        continue;
      _binding(first.kind).prepareMerge?.call(first.id);
      old = versions(first.kind, first.id);
      final merged = reducePersonalDataVersions([...old, ...incomingRows]);
      if (_token(old) == _token(merged)) continue;
      _replace(first.kind, first.id, merged, local: false);
      _project(first.kind, first.id, merged);
      changed = true;
    }
    return changed;
  });

  PersonalDataVersion resolve(
    String kind,
    String id,
    String selectedKey, {
    required String expectedToken,
  }) => transaction(() {
    final rows = versions(kind, id);
    final choice = rows.where((row) => row.key == selectedKey).firstOrNull;
    if (rows.length < 2 || choice == null || _token(rows) != expectedToken) {
      throw PersonalDataConflictException(tr('保留的版本已更新，请重新打开核对。'));
    }
    _binding(kind).validate(id, choice.value);
    final result = _edit(kind, id, rows, choice.value, _now());
    _replace(kind, id, [result], local: true);
    _project(kind, id, [result]);
    return result;
  });

  /// Called only on the verified, isolated restore copy, never a source backup.
  static void rotateWriterForRestore(Database database) {
    final exists = database.select(
      "SELECT name FROM sqlite_master WHERE type='table' AND name='personal_data_state'",
    );
    if (exists.isEmpty) return;
    for (final row in database.select('SELECT * FROM personal_data_versions')) {
      _read(row);
    }
    database.execute(
      'UPDATE personal_data_state SET writer_id=? WHERE singleton=1',
      [generateUuidV4()],
    );
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await _exportUpdates.cancel();
    await _changes.close();
  }

  _KindBinding _binding(String kind) {
    _requireAvailable();
    return _bindings[kind] ??
        (throw StateError('Personal data owner is not attached: $kind'));
  }

  bool _isConflict(List<PersonalDataVersion> rows) {
    if (rows.length < 2) return false;
    return _bindings[rows.first.kind]?.isConflict?.call(rows) ??
        rows.map((row) => row.contentKey).toSet().length > 1;
  }

  void _project(String kind, String id, List<PersonalDataVersion> rows) {
    final wasProjecting = _projecting;
    _projecting = true;
    try {
      _binding(kind).project(id, List.unmodifiable(rows));
    } finally {
      _projecting = wasProjecting;
    }
  }

  PersonalDataVersion _edit(
    String kind,
    String id,
    List<PersonalDataVersion> previous,
    Map<String, Object?>? value,
    DateTime time,
  ) {
    final clock = <String, int>{};
    var timestamp = time.toUtc();
    for (final row in previous) {
      for (final entry in row.clock.entries) {
        if (entry.value > (clock[entry.key] ?? 0))
          clock[entry.key] = entry.value;
      }
      if (!timestamp.isAfter(row.updatedAt)) {
        timestamp = row.updatedAt.add(const Duration(microseconds: 1));
      }
    }
    final writer = writerId;
    clock[writer] = (clock[writer] ?? 0) + 1;
    return PersonalDataVersion(
      kind: kind,
      id: id,
      clock: clock,
      updatedAt: timestamp,
      value: value,
    );
  }

  void _replace(
    String kind,
    String id,
    List<PersonalDataVersion> rows, {
    required bool local,
  }) {
    if (rows.length > maximumVersionsPerRecord) {
      throw PersonalDataCapacityException(tr('个人资料冲突版本过多，请先核对已有版本。'));
    }
    final previous = _versionRows(kind, id);
    if (_journalBefore.length <= _maximumIndexedBudgetIdentities) {
      _journalBefore.putIfAbsent((
        kind: kind,
        id: id,
      ), () => (records: previous.length, bytes: _journalBytes(previous)));
    }
    final versionsToCheck = [...previous.map(_read), ...rows];
    if (_isLocalOnly(kind, id, versionsToCheck)) {
      if (kind == 'vocabulary') {
        for (final owner
            in versionsToCheck
                .map((row) => row.value?['documentId'])
                .whereType<String>()
                .toSet()) {
          _rememberCatalogVocabularyOwner(id, owner);
        }
      }
      database.execute(
        'INSERT OR IGNORE INTO personal_data_local_only(kind,record_id) VALUES(?,?)',
        [kind, id],
      );
    }
    database.execute(
      'DELETE FROM personal_data_versions WHERE kind=? AND record_id=?',
      [kind, id],
    );
    if (database.updatedRows != previous.length) _committedBudget = null;
    for (final row in rows) {
      database.execute(
        'INSERT INTO personal_data_versions '
        '(kind,record_id,version_key,clock_json,updated_at,value_json,byte_count) '
        'VALUES(?,?,?,?,?,?,?)',
        [
          kind,
          id,
          row.key,
          jsonEncode(row.clock),
          row.updatedAt.toIso8601String(),
          row.value == null ? null : jsonEncode(row.value),
          row.byteCount,
        ],
      );
      if (database.updatedRows != 1) _committedBudget = null;
    }
    _budgetWrites += previous.length + rows.length;
    _pendingKinds.add(kind);
    _pendingLocal |= local;
  }

  bool _isLocalOnly(
    String kind,
    String id,
    Iterable<PersonalDataVersion> rows,
  ) {
    if (database.select(
      'SELECT 1 FROM personal_data_local_only WHERE kind=? AND record_id=?',
      [kind, id],
    ).isNotEmpty)
      return true;
    final scope = _transactionScope ?? CatalogLocalScope(database);
    return rows.any((row) => _scopeExcludes(scope, kind, id, row.value));
  }

  _JournalBudget _checkTransactionBudget(bool ownsTransaction) {
    final revision = database
        .select('SELECT data_version, total_changes() FROM pragma_data_version')
        .single;
    final dataVersion = revision[0] as int;
    final unobserved = (revision[1] as int) - _observedUpdates;
    final previous = _committedBudget;
    // Reuse the committed size only when another connection or an untracked
    // local write cannot have changed it. An external transaction can still
    // roll back after our savepoint has been released.
    final size =
        ownsTransaction &&
            previous != null &&
            previous.dataVersion == dataVersion &&
            previous.journalUpdates + _budgetWrites == _journalUpdates &&
            previous.unobserved == unobserved &&
            _journalBefore.length <= _maximumIndexedBudgetIdentities
        ? _journalSizeAfterTrackedWrites(previous.size)
        : _readJournalSize();
    _validateBudget(size);
    return (
      size: size,
      dataVersion: dataVersion,
      journalUpdates: _journalUpdates,
      unobserved: unobserved,
    );
  }

  _JournalSize _journalSizeAfterTrackedWrites(_JournalSize baseline) {
    var records = baseline.records;
    var bytes = baseline.bytes;
    // Update hooks and total_changes still count edits rolled back by a
    // savepoint. Compare the first and final rows for each touched identity
    // using the (kind, record_id) prefix of the journal's primary key.
    for (final MapEntry(key: identity, value: before)
        in _journalBefore.entries) {
      final after = database.select(
        'SELECT byte_count FROM personal_data_versions WHERE kind=? AND record_id=?',
        [identity.kind, identity.id],
      );
      records += after.length - before.records;
      bytes += _journalBytes(after) - before.bytes;
    }
    return (records: records, bytes: bytes);
  }

  static int _journalBytes(ResultSet rows) =>
      rows.fold(0, (sum, row) => sum + (row['byte_count'] as int));

  _JournalSize _readJournalSize() {
    final row = database
        .select(
          'SELECT COUNT(*) AS records,COALESCE(SUM(byte_count),0) AS bytes FROM personal_data_versions',
        )
        .single;
    return (records: row['records'] as int, bytes: row['bytes'] as int);
  }

  void _validateBudget(_JournalSize size) {
    if (size.records > maximumStoredVersions ||
        size.bytes > maximumStoredBytes) {
      throw PersonalDataCapacityException();
    }
  }

  void _checkOpen() {
    if (_disposed) throw StateError('Personal data store is closed');
  }

  void _requireAvailable() {
    _checkOpen();
    if (_capacityUnavailable) throw StateError(tr('个人资料同步已暂停，本机修改尚未核对。'));
  }

  void _requireExchangeAvailable() {
    _requireAvailable();
    if (hasPendingReadingTime) {
      throw StateError(tr('阅读统计已保存在本机，等待补记个人资料同步记录。'));
    }
  }

  static PersonalDataVersion _read(Row row) {
    final result = PersonalDataVersion.fromJson({
      'kind': row['kind'],
      'id': row['record_id'],
      'clock': jsonDecode(row['clock_json'] as String),
      'updatedAt': row['updated_at'],
      'value': row['value_json'] == null
          ? null
          : jsonDecode(row['value_json'] as String),
    });
    if (result.key != row['version_key'])
      throw const FormatException('Corrupt personal data revision');
    return result;
  }
}

typedef _JournalSize = ({int records, int bytes});
typedef _JournalBudget = ({
  _JournalSize size,
  int dataVersion,
  int journalUpdates,
  int unobserved,
});

final class _KindBinding {
  const _KindBinding(
    this.validate,
    this.project,
    this.isConflict,
    this.prepareMerge,
  );
  final PersonalDataValidator validate;
  final PersonalDataProjector project;
  final bool Function(List<PersonalDataVersion>)? isConflict;
  final void Function(String id)? prepareMerge;
}

/// Keeps independent clocks even for identical values. Joining them without an
/// actual edit would wrongly dominate a third branch and make merge order matter.
List<PersonalDataVersion> reducePersonalDataVersions(
  Iterable<PersonalDataVersion> values,
) {
  final unique = <String, PersonalDataVersion>{};
  final revisions = <String, String>{};
  String? identity;
  for (final row in values) {
    identity ??= row.identityKey;
    if (identity != row.identityKey)
      throw const FormatException('Mixed personal data identities');
    final previous = revisions[row.revisionKey];
    if (previous != null && previous != row.key)
      throw const FormatException('Conflicting personal data clock');
    revisions[row.revisionKey] = row.key;
    unique[row.key] = row;
  }
  final rows = unique.values.toList();
  final result = [
    for (final row in rows)
      if (!rows.any(
        (other) => other.key != row.key && _dominates(other.clock, row.clock),
      ))
        row,
  ]..sort((a, b) => a.key.compareTo(b.key));
  if (result.length > SqlitePersonalDataStore.maximumVersionsPerRecord) {
    throw PersonalDataCapacityException(tr('个人资料冲突版本过多，请先核对已有版本。'));
  }
  return result;
}

PersonalDataVersion selectPersonalDataVersion(
  Iterable<PersonalDataVersion> values,
) =>
    (values.toList()..sort((a, b) {
          if (a.deleted != b.deleted) return a.deleted ? -1 : 1;
          final time = b.updatedAt.compareTo(a.updatedAt);
          return time == 0 ? a.key.compareTo(b.key) : time;
        }))
        .first;

String _token(Iterable<PersonalDataVersion> rows) =>
    (rows.map((row) => row.key).toList()..sort()).join(',');

bool _dominates(Map<String, int> a, Map<String, int> b) =>
    b.entries.every((entry) => (a[entry.key] ?? 0) >= entry.value) &&
    a.entries.any((entry) => entry.value > (b[entry.key] ?? 0));

void _validateIdentity(String kind, String id) {
  if (!personalDataKinds.contains(kind) ||
      id.isEmpty ||
      id.length > 4096 ||
      RegExp(r'[\x00-\x1f\x7f]').hasMatch(id)) {
    throw const FormatException('Invalid personal data identity');
  }
}

void _validateClock(Map<String, int> clock) {
  if (clock.isEmpty ||
      clock.length > 64 ||
      clock.entries.any(
        (entry) =>
            !_actor.hasMatch(entry.key) ||
            entry.value <= 0 ||
            entry.value >= 9007199254740991,
      )) {
    throw const FormatException('Invalid personal data clock');
  }
}

DateTime _timestamp(Object? value) {
  final parsed = value is String && value.length <= 32
      ? DateTime.tryParse(value)
      : null;
  if (parsed == null || !parsed.isUtc || parsed.toIso8601String() != value) {
    throw const FormatException('Invalid personal data timestamp');
  }
  return parsed;
}

String personalDataCanonical(Object? value) {
  Object? ordered(Object? item) {
    if (item is Map) {
      final keys = item.keys.cast<String>().toList()..sort();
      return {for (final key in keys) key: ordered(item[key])};
    }
    if (item is List) return item.map(ordered).toList();
    return item;
  }

  return jsonEncode(ordered(value));
}

Object? _freeze(Object? value, int depth) {
  if (depth > 12)
    throw const FormatException('Personal data is too deeply nested');
  if (value is Map) {
    if (value.keys.any((key) => key is! String))
      throw const FormatException('Invalid personal data object');
    return Map<String, Object?>.unmodifiable({
      for (final entry in value.entries)
        entry.key as String: _freeze(entry.value, depth + 1),
    });
  }
  if (value is List)
    return List<Object?>.unmodifiable(
      value.map((item) => _freeze(item, depth + 1)),
    );
  if (value == null ||
      value is String ||
      value is bool ||
      value is num && value.isFinite)
    return value;
  throw const FormatException('Invalid personal data value');
}

final _device = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
);
final _actor = RegExp(
  r'^(?:[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}|legacy-[0-9a-f]{64})$',
);
