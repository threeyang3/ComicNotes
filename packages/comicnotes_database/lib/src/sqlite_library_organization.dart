import 'dart:convert';
import 'dart:isolate';

import 'package:sqlite3/sqlite3.dart';

import 'catalog_sync_scope.dart';

part 'organization_conflict_review.dart';

/// Read a flat sequence of JSON values without retaining an entire decoded
/// array. Only delimiters outside strings and nested objects are cut points.
/// Consume to completion to validate the whole input. Individual values and
/// all JSON syntax (including escapes and numbers) use the standard decoder.
Iterable<Object?> decodeLibraryJsonArray(String text) sync* {
  const batchSize = 64 * 1024;
  const invalid = FormatException('Invalid library JSON array');
  List<Object?> parse(String source) {
    final values = jsonDecode(source);
    if (values is! List<Object?>) throw invalid;
    return values;
  }

  if (text.length < batchSize) {
    yield* parse(text);
    return;
  }
  bool space(int c) => c == 32 || c == 9 || c == 10 || c == 13;
  var left = 0, right = text.length - 1;
  while (left < right && space(text.codeUnitAt(left))) {
    left++;
  }
  while (right > left && space(text.codeUnitAt(right))) {
    right--;
  }
  if (text.codeUnitAt(left) != 0x5b || text.codeUnitAt(right) != 0x5d) {
    throw invalid;
  }
  var start = left + 1, depth = 0;
  var quoted = false;
  for (var i = start; i < right; i++) {
    final c = text.codeUnitAt(i);
    if (quoted) {
      if (c == 0x5c) {
        i++; // An escaped quote or backslash cannot end the string.
      } else if (c == 0x22) {
        quoted = false;
      }
    } else if (c == 0x22) {
      quoted = true;
    } else if (c == 0x5b || c == 0x7b) {
      depth++;
    } else if (c == 0x5d || c == 0x7d) {
      if (--depth < 0) throw invalid;
    } else if (c == 0x2c && depth == 0 && i - start >= batchSize) {
      final batch = parse('[${text.substring(start, i)}]');
      if (batch.isEmpty) throw invalid;
      yield* batch;
      start = i + 1;
    }
  }
  if (start == left + 1) {
    yield* parse(text);
  } else {
    final last = parse('[${text.substring(start, right)}]');
    // A comma at the exact cut point must not hide an empty last item.
    if (last.isEmpty) throw invalid;
    yield* last;
  }
}

/// Organization fields are independent registers. Each head carries the edits
/// it has observed, so an old device snapshot cannot revive a removed value.
final class OrganizationSnapshot {
  const OrganizationSnapshot.empty() : this._(const {});
  const OrganizationSnapshot._(
    this._fields, {
    List<_Field>? order,
    bool? validatedRemarks,
    String? encoded,
  }) : _encoded = encoded,
       _order = order,
       _validatedRemarks = validatedRemarks;
  final Map<_Field, List<_Version>> _fields;
  final List<_Field>? _order;
  final String? _encoded;

  /// The just-written journal is already canonical. Filtering or remapping
  /// creates a new snapshot without this text, so excluded fields stay local.
  /// Otherwise encode one field at a time, without a second object graph.
  String encodeJson() =>
      _encoded ??
      jsonEncode(
        _keys,
        toEncodable: (key) => _entry(key as _Field, detach: false),
      );
  // Only snapshots decoded from the wire (or subsets) have passed every path,
  // clock and value check for this particular journal.
  final bool? _validatedRemarks;
  bool get isEmpty => _fields.isEmpty;

  factory OrganizationSnapshot.fromJson(Object? json, {bool remarks = false}) {
    if (json is! List<Object?>) {
      throw const FormatException('Invalid organization snapshot');
    }
    return OrganizationSnapshot._parse(json, remarks);
  }

  factory OrganizationSnapshot.fromJsonText(
    String text, {
    bool remarks = false,
  }) => OrganizationSnapshot._parse(decodeLibraryJsonArray(text), remarks);

  factory OrganizationSnapshot._parse(Iterable<Object?> json, bool remarks) {
    final fields = <_Field, List<_Version>>{};
    Map<String, int>? singleWriter;
    _Field? previous;
    for (final entry in json) {
      if (entry case [
        final List<Object?> path,
        final List<Object?> heads,
      ] when heads.isNotEmpty) {
        final field = _Field.parse(path, remarks: remarks, previous: previous);
        previous = field;
        if (fields.containsKey(field)) {
          throw const FormatException('Duplicate organization field');
        }
        if (heads.length == 1) {
          final version = _Version.parse(field, heads.single, singleWriter);
          if (version.clock.length == 1) singleWriter = version.clock;
          fields[field] = List.filled(1, version);
        } else {
          fields[field] = _mergeHeads(
            [],
            heads.map((head) => _Version.parse(field, head, singleWriter)),
          );
        }
      } else {
        throw const FormatException('Invalid organization field');
      }
    }
    return OrganizationSnapshot._(fields, validatedRemarks: remarks);
  }

  OrganizationSnapshot _ordered() => OrganizationSnapshot._(
    _fields,
    order: _keys,
    validatedRemarks: _validatedRemarks,
  );

  OrganizationSnapshot _withEncoding(String encoded) => OrganizationSnapshot._(
    _fields,
    order: _order,
    validatedRemarks: _validatedRemarks,
    encoded: encoded,
  );

  List<_Field> get _keys =>
      _order ?? (_fields.keys.toList(growable: false)..sort());

  Object toJson() => [for (final key in _keys) _entry(key, detach: true)];

  // Private journal encoding is synchronous and read-only. For single-writer
  // clocks it can reuse the canonical map and any existing link pairs.
  Object _entry(_Field key, {required bool detach}) => [
    key.path,
    [
      for (final v in _fields[key]!)
        if (detach || v.clock.length != 1)
          v.toJson()
        else
          [v.clock, v.value, v.manual],
    ],
  ];

  Map<String, String> get seriesCreationTimes => {
    for (final entry in _fields.entries)
      if (entry.key.table.name == 'series' && entry.key.name == 'created_at')
        entry.key.ids.single: entry.value.first.value as String,
  };

  Map<String, String> get publicationSeries => {
    for (final entry in _fields.entries)
      if (entry.key.table.name == 'publications' &&
          entry.key.name == 'series_id')
        entry.key.ids.single: entry.value.first.value as String,
  };

  OrganizationSnapshot remapCatalogIdentities({
    required Map<String, String> series,
    required Map<String, String> publications,
    Map<String, String> documents = const {},
    Map<String, String> seriesCreation = const {},
  }) {
    final fields = <_Field, List<_Version>>{};
    for (final entry in _fields.entries) {
      final field = entry.key;
      final table = field.table.name;
      final ids = [...field.ids];
      final seriesIndex = table == 'series'
          ? 0
          : field.table.ids.indexOf('series_id');
      if (seriesIndex >= 0)
        ids[seriesIndex] = series[ids[seriesIndex]] ?? ids[seriesIndex];
      final publicationIndex = table == 'publications'
          ? 0
          : field.table.ids.indexOf('publication_id');
      if (publicationIndex >= 0) {
        ids[publicationIndex] =
            publications[ids[publicationIndex]] ?? ids[publicationIndex];
      }
      final key = _Field(field.table, ids, field.name).remapDocument(documents);
      final heads = entry.value.map((head) {
        var value = head.value;
        if (table == 'series' && field.name == 'created_at') {
          // Creation evidence belongs to the ID's original namespace.
          value = seriesCreation[ids.single] ?? value;
        } else if (table == 'publications' && field.name == 'series_id') {
          value = series[value] ?? value;
        } else if (field.table == _documentLinks) {
          final ordered = <String, int>{};
          for (final link in value as List<Object?>) {
            final pair = link as List<Object?>;
            final id = pair[0] as String;
            ordered[publications[id] ?? id] = pair[1] as int;
          }
          value = [
            for (final id in ordered.keys.toList()..sort()) [id, ordered[id]],
          ];
        }
        return _Version(
          head.clock,
          value,
          head.manual,
        ).remapDocument(key, documents);
      });
      fields[key] = _mergeHeads(fields[key] ?? [], heads);
    }
    return OrganizationSnapshot._(fields);
  }

  /// Retain the causal heads without serializing and re-parsing each field.
  /// A rejected URL also excludes all companion fields of the same link.
  OrganizationSnapshot filtered({
    required bool Function(List<String>) allow,
    required bool Function(Object?) allowRelatedUrl,
  }) {
    final blocked = <(String, String)>{
      for (final entry in _fields.entries)
        if (entry.key.table.name == 'series_related_links' &&
            entry.key.name == 'url' &&
            entry.value.any((v) => !allowRelatedUrl(v.value)))
          (entry.key.ids[0], entry.key.ids[1]),
    };
    bool keep(_Field key) =>
        allow(key.path) &&
        (key.table.name != 'series_related_links' ||
            !blocked.contains((key.ids[0], key.ids[1])));
    Map<_Field, List<_Version>>? selected;
    for (final field in _fields.keys) {
      if (!keep(field)) (selected ??= Map.of(_fields)).remove(field);
    }
    if (selected == null) return this;
    return OrganizationSnapshot._(
      selected,
      order: _order?.where(selected.containsKey).toList(),
      validatedRemarks: _validatedRemarks,
    );
  }

  OrganizationSnapshot excludingDocuments(Set<String> excluded) =>
      OrganizationSnapshot._({
        for (final entry in _fields.entries)
          if (!excluded.contains(entry.key.documentId)) entry.key: entry.value,
      });

  Iterable<String> get coverDigests sync* {
    for (final MapEntry(key: field, value: versions) in _fields.entries) {
      for (final version in versions) {
        if (field.name == 'cover_uri') {
          final digest = organizationCoverDigest(version.value);
          if (digest != null) yield digest;
        } else if (field.table.name == 'series_metadata' &&
            field.name == 'data') {
          final value =
              jsonDecode(version.value as String) as Map<String, Object?>;
          final applied = value['applied'];
          for (final cover in [
            value['coverLocal'],
            if (applied is Map) applied['cover_uri'],
          ]) {
            final digest = organizationCoverDigest(cover);
            if (digest != null) yield digest;
          }
        }
      }
    }
  }
}

String? organizationCoverDigest(Object? value) =>
    value is String && _coverReference.hasMatch(value)
    ? value.substring('manjian-cover:'.length)
    : null;

final _coverReference = RegExp(r'^manjian-cover:[a-f0-9]{64}$');

final class OrganizationConflict {
  const OrganizationConflict._(this._field, this.values);
  final _Field _field;
  final List<Object?> values;

  String get table => _field.table.name;
  String get field => _field.name;
  String get objectId => _field.ids.join(' / ');
}

typedef OrganizationCoverEncoder = String? Function(String);
typedef OrganizationCoverDecoder = String Function(String);

typedef _JournalText = ({String materialized, String revisions});
typedef _JournalState = ({
  Map<_Field, _Cell> baseline,
  OrganizationSnapshot snapshot,
  bool exists,
});

_JournalState _decodeJournal(_JournalText text, bool remarks) => (
  baseline: {
    for (final value in decodeLibraryJsonArray(text.materialized).cast<List>())
      _Field.parse(value[0] as List<Object?>, remarks: remarks): _Cell(
        value[1],
        value[2] as bool,
      ),
  },
  snapshot: OrganizationSnapshot.fromJsonText(text.revisions, remarks: remarks),
  exists: true,
);

// Keep the SQLite handle on its owning isolate.
Future<_JournalState> _decodeJournalInBackground(
  _JournalText text,
  bool remarks,
) => Isolate.run(
  () => _decodeJournal(text, remarks),
  debugName: 'Decode organization journal',
);

// ResultSet is fully materialized, unlike a cursor. No native handle or
// connection-owning object may be captured by the isolate entry point.
typedef _OrganizationRows = ({
  CatalogLocalScope local,
  Map<String, ResultSet> tables,
});

/// Captures local changes before a catalog import without publishing an
/// intermediate journal. Only valid for the same writer and transaction.
final class PreparedOrganizationMerge {
  PreparedOrganizationMerge._(
    this._owner,
    this._device,
    this._expected,
    this._state,
    this._changed,
  );
  final Object _owner;
  final String _device;
  final _JournalText? _expected;
  final _JournalState _state;
  final bool _changed;
}

/// A one-shot destination for the final journal rows of a disposable
/// in-memory merge. The writer binds these strings in the same transaction
/// as the catalog. Avoid copying a multi-MiB journal into SQLite just to
/// read it back out of that workspace.
final class StagedOrganizationJournals {
  final _rows = <String, _JournalText>{};
  Database? _owner;

  void _put(Database db, String table, _JournalText text) {
    if (_owner == null) {
      final main = db
          .select('PRAGMA database_list')
          .firstWhere((row) => row['name'] == 'main');
      if ((main['file'] as String?)?.isNotEmpty == true) {
        throw StateError('Expected an in-memory import workspace');
      }
      _owner = db;
    }
    if (!identical(_owner, db) || _rows.containsKey(table)) {
      throw StateError('Journal already staged or owned by a different import');
    }
    _rows[table] = text;
  }

  Map<String, ({String materialized, String revisions})> rowsFor(Database db) {
    if (_owner != null && !identical(_owner, db)) {
      throw StateError('Journal owned by a different import');
    }
    return Map.unmodifiable(_rows);
  }
}

/// A detached journal candidate. The caller owns the read version of the
/// product tables and must verify it before committing this capture.
final class PreparedOrganizationCapture {
  PreparedOrganizationCapture._(
    this._remarks,
    this._expected,
    this._replacement,
    this._captured,
    this.files,
    this.projection,
  );

  final bool _remarks;
  final OrganizationSnapshot? _captured;
  final _JournalText? _expected, _replacement;
  late final Object _owner;
  final Map<String, String?> files;
  final Object? projection;

  /// Projected exchanges need not transfer or rebuild the entire field graph.
  late final OrganizationSnapshot snapshot =
      _captured ??
      OrganizationSnapshot.fromJsonText(
        (_replacement ?? _expected)!.revisions,
        remarks: _remarks,
      );
}

Future<PreparedOrganizationCapture> _prepareCapture(
  String device,
  bool remarks,
  _JournalText? text,
  _OrganizationRows source,
  OrganizationCoverEncoder encodeCover,
  Object? Function(OrganizationSnapshot)? project,
) => Isolate.run(() {
  final files = <String, String?>{};
  String? encode(String path) => path.startsWith('file:')
      ? files.putIfAbsent(path, () => encodeCover(path))
      : encodeCover(path);

  final current = SqliteLibraryOrganization._fields(source, remarks, encode);
  final previous = SqliteLibraryOrganization._decode(text, remarks);
  final snapshot = SqliteLibraryOrganization._capture(
    device,
    previous,
    current,
    source.local,
  );
  final changed = !identical(snapshot, previous.snapshot);
  final ordered = changed && project != null ? snapshot._ordered() : snapshot;
  final replacement = changed
      ? SqliteLibraryOrganization._encode(current, ordered)
      : null;
  return PreparedOrganizationCapture._(
    remarks,
    text,
    replacement,
    project == null ? snapshot : null,
    files,
    project?.call(
      replacement == null
          ? ordered
          : ordered._withEncoding(replacement.revisions),
    ),
  );
}, debugName: 'Prepare organization sync');

/// Reads the product tables directly so existing UI, Agent and discovery
/// writes enter the same journal. The baseline is the last materialized view,
/// including explicit nulls. Changes are recorded before applying incoming data.
final class SqliteLibraryOrganization {
  SqliteLibraryOrganization(Database db) : this._(db, false);
  SqliteLibraryOrganization.remarks(Database db) : this._(db, true);
  SqliteLibraryOrganization._(this._db, this._remarks, [this._prepared]);
  final Database _db;
  final bool _remarks;
  final Object _owner = Object();
  final ({_JournalText text, _JournalState state})? _prepared;
  Map<String, _Table> get _activeTables => _remarks ? _remarkTables : _tables;
  String get _journal =>
      _remarks ? 'library_remarks_sync' : 'library_organization_sync';

  /// For the successive capture, merge and capture in one sync exchange.
  /// Each transaction still compares the actual persisted journal before reuse.
  Future<SqliteLibraryOrganization> prepareForExchange() async {
    final text = _readJournal();
    if (text == null) return this;
    try {
      final state = await _decodeJournalInBackground(text, _remarks);
      return SqliteLibraryOrganization._(_db, _remarks, (
        text: text,
        state: state,
      ));
    } catch (_) {
      // Recheck the authoritative row inside the transaction, including errors.
      return this;
    }
  }

  /// Read one consistent set of rows, then release SQLite before sorting,
  /// hashing covers, encoding the journal and computing the wire projection.
  /// Both callbacks must be isolate-sendable and must not access the database.
  Future<PreparedOrganizationCapture> prepareCapture(
    String device, {
    required OrganizationCoverEncoder encodeCover,
    Object? Function(OrganizationSnapshot)? project,
  }) async {
    final (text, source) = _transaction(() => (_readJournal(), _rows()));
    final prepared = await _prepareCapture(
      device,
      _remarks,
      text,
      source,
      encodeCover,
      project,
    );
    prepared._owner = _owner;
    return prepared;
  }

  /// Compare against both original journal columns inside the write transaction.
  /// An intervening folder sync or conflict resolution must win over stale work.
  void commitCapture(PreparedOrganizationCapture prepared) => _transaction(() {
    if (!identical(prepared._owner, _owner) ||
        prepared._expected != _readJournal()) {
      throw StateError('Organization journal changed during capture');
    }
    if (prepared._replacement case final text?) _write(text);
  });

  OrganizationSnapshot capture(
    String device, {
    required OrganizationCoverEncoder encodeCover,
  }) => _transaction(() {
    final previous = _load();
    final source = _rows();
    final current = _fields(source, _remarks, encodeCover);
    final snapshot = _capture(device, previous, current, source.local);
    if (!identical(snapshot, previous.snapshot)) _save(current, snapshot);
    return snapshot;
  });

  static OrganizationSnapshot _capture(
    String device,
    _JournalState previous,
    Map<_Field, _Cell> current,
    CatalogLocalScope local,
  ) {
    // A new library has one identical, immutable clock for every initial
    // register. The rows have already been filtered by CatalogLocalScope.
    if (!previous.exists) return _initialCapture(device, current);
    // Most receivers have no local edits. Compare the two views directly
    // and copy the causal map only on the first change.
    final prior = previous.snapshot._fields;
    Map<_Field, List<_Version>>? fields;
    if (_hasExclusions(local)) {
      for (final field in prior.keys) {
        if (_excludedField(local, field)) {
          (fields ??= Map.of(prior)).remove(field);
        }
      }
    }
    void record(_Field field, _Cell? after) {
      // Losing an optional field (e.g. an unavailable cover) changes the
      // baseline even if the remote head must remain intact.
      final updated = fields ??= Map.of(prior);
      if (_excludedField(local, field) ||
          after == null && field.name != _exists) {
        return;
      }
      updated[field] = [
        _Version.next(
          device,
          updated[field] ?? const [],
          after == null ? false : after.value,
          after?.manual ?? false,
        ),
      ];
    }

    for (final entry in previous.baseline.entries) {
      final after = current[entry.key];
      if (!entry.value.sameValue(after)) record(entry.key, after);
    }
    for (final entry in current.entries) {
      if (!previous.baseline.containsKey(entry.key))
        record(entry.key, entry.value);
    }
    return fields == null ? previous.snapshot : OrganizationSnapshot._(fields!);
  }

  static OrganizationSnapshot _initialCapture(
    String device,
    Map<_Field, _Cell> current,
  ) {
    final clock = {device: 1};
    return OrganizationSnapshot._({
      for (final entry in current.entries)
        entry.key: [_Version(clock, entry.value.value, entry.value.manual)],
    });
  }

  /// Call inside the transaction that imports the catalog. The captured
  /// heads must be merged before releasing that transaction.
  PreparedOrganizationMerge prepareMerge(
    String device, {
    required OrganizationCoverEncoder encodeCover,
  }) {
    if (_db.autocommit) throw StateError('Expected an import transaction');
    final text = _readJournal();
    final previous = _stateFor(text);
    final source = _rows();
    final current = _fields(source, _remarks, encodeCover);
    final snapshot = _capture(device, previous, current, source.local);
    final changed = !identical(snapshot, previous.snapshot);
    // The ordinary capture -> merge path re-parses local changes from disk.
    // Validate newly authored heads here too, without a JSON round trip.
    if (changed) {
      for (final entry in snapshot._fields.entries) {
        if (identical(previous.snapshot._fields[entry.key], entry.value))
          continue;
        final key = _Field.parse(entry.key.path, remarks: _remarks);
        _Version.parse(key, entry.value.single.toJson(), null);
      }
    }
    return PreparedOrganizationMerge._(_owner, device, text, (
      baseline: current,
      snapshot: snapshot,
      exists: true,
    ), changed);
  }

  /// Merge and immediately publish the post-import state in one savepoint.
  /// As with [merge], capture local edits *before* importing any peer rows.
  /// Other writers and conflict resolution still use the full journal path.
  OrganizationSnapshot mergeAndCapture(
    Iterable<OrganizationSnapshot> incoming, {
    required String device,
    required OrganizationCoverEncoder encodeCover,
    required OrganizationCoverDecoder decodeCover,
    Map<String, String> documentAliases = const {},
    Set<String> retiredDocuments = const {},
    PreparedOrganizationMerge? prepared,
    StagedOrganizationJournals? journals,
  }) {
    if (prepared != null &&
        (_db.autocommit ||
            !identical(_owner, prepared._owner) ||
            prepared._device != device)) {
      throw StateError('Organization merge does not belong to this import');
    }
    return _transaction(() {
      final peer =
          incoming is List<OrganizationSnapshot> && incoming.length == 1
          ? incoming.single
          : null;
      final text = _readJournal();
      if (prepared != null && prepared._expected != text) {
        throw StateError('Organization journal changed during import');
      }
      if (peer != null &&
          peer._validatedRemarks == _remarks &&
          documentAliases.isEmpty) {
        final previous = prepared?._state ?? _stateFor(text);
        // Only unmodified, already validated paths can skip the journal
        // round trip. Remapped IDs still go through the regular validators.
        return _merge(
          incoming,
          previous: previous,
          encodeCover: encodeCover,
          decodeCover: decodeCover,
          documentAliases: documentAliases,
          retiredDocuments: retiredDocuments,
          countChanges: false,
          publishAs: device,
          forceSave: prepared?._changed ?? false,
          journals: journals,
        ).snapshot;
      }
      if (prepared != null && prepared._changed) {
        _save(prepared._state.baseline, prepared._state.snapshot);
      }
      merge(
        incoming,
        encodeCover: encodeCover,
        decodeCover: decodeCover,
        documentAliases: documentAliases,
        retiredDocuments: retiredDocuments,
        countChanges: false,
      );
      return capture(device, encodeCover: encodeCover);
    });
  }

  /// Call capture before a V1 bootstrap or any other incoming database writes.
  /// After materialization, rows introduced by V1 get a revision on publication.
  /// Set [countChanges] to false to omit the pre-merge comparison and return 0.
  int merge(
    Iterable<OrganizationSnapshot> incoming, {
    required OrganizationCoverEncoder encodeCover,
    required OrganizationCoverDecoder decodeCover,
    Map<String, String> documentAliases = const {},
    Set<String> retiredDocuments = const {},
    bool countChanges = true,
  }) => _transaction(
    () => _merge(
      incoming,
      previous: _load(),
      encodeCover: encodeCover,
      decodeCover: decodeCover,
      documentAliases: documentAliases,
      retiredDocuments: retiredDocuments,
      countChanges: countChanges,
    ).changes,
  );

  ({int changes, OrganizationSnapshot snapshot}) _merge(
    Iterable<OrganizationSnapshot> incoming, {
    required _JournalState previous,
    required OrganizationCoverEncoder encodeCover,
    required OrganizationCoverDecoder decodeCover,
    required Map<String, String> documentAliases,
    required Set<String> retiredDocuments,
    required bool countChanges,
    String? publishAs,
    bool forceSave = false,
    StagedOrganizationJournals? journals,
  }) {
    final source = _rows(materializeOnly: !countChanges);
    final local = source.local;
    final fields = Map.of(previous.snapshot._fields);
    if (_hasExclusions(local)) {
      fields.removeWhere((key, _) => _excludedField(local, key));
    }
    var headsChanged = fields.length != previous.snapshot._fields.length;
    final localBefore = countChanges
        ? _fields(source, _remarks, encodeCover)
        : null;
    for (final snapshot in incoming) {
      for (final MapEntry(key: original, value: versions)
          in snapshot._fields.entries) {
        final field = documentAliases.isEmpty
            ? original
            : original.remapDocument(documentAliases);
        if (_excludedField(local, field)) continue;
        final heads = fields[field] ?? const <_Version>[];
        if (heads.isEmpty && documentAliases.isEmpty) {
          fields[field] = versions;
          headsChanged = true;
          continue;
        }
        final mapped = documentAliases.isEmpty
            ? versions
            : versions.map(
                (version) => version.remapDocument(field, documentAliases),
              );
        final merged = _mergeHeads(heads, mapped);
        if (!identical(heads, merged)) headsChanged = true;
        fields[field] = merged;
      }
    }
    _materialize(
      fields,
      encodeCover,
      decodeCover,
      retiredDocuments,
      before: source,
    );
    final after = _rows();
    final current = _fields(after, _remarks, encodeCover);
    if (publishAs != null) {
      // An immediate capture would see the materialized values as its
      // baseline. Only fields introduced by the book import, absent from
      // both the old baseline and all heads, need a new local clock.
      if (_hasExclusions(after.local)) {
        final before = fields.length;
        fields.removeWhere((key, _) => _excludedField(after.local, key));
        if (fields.length != before) headsChanged = true;
      }
      final clock = {publishAs: 1};
      for (final entry in current.entries) {
        if (fields.containsKey(entry.key) ||
            previous.baseline.containsKey(entry.key))
          continue;
        fields[entry.key] = [
          _Version(clock, entry.value.value, entry.value.manual),
        ];
        headsChanged = true;
      }
    }
    final baseline = publishAs != null
        ? current
        : {
            for (final MapEntry(key: field, value: value) in current.entries)
              if (fields.containsKey(field) ||
                  previous.baseline.containsKey(field))
                field: value,
          };
    final snapshot = OrganizationSnapshot._(fields);
    var output = publishAs == null ? snapshot : snapshot._ordered();
    if (forceSave ||
        !previous.exists ||
        headsChanged ||
        baseline.length != previous.baseline.length ||
        !baseline.entries.every(
          (entry) => entry.value.sameValue(previous.baseline[entry.key]),
        )) {
      final text = _encode(baseline, output);
      if (journals == null) {
        _write(text);
      } else {
        journals._put(_db, _journal, text);
      }
      if (publishAs != null) {
        output = output._withEncoding(text.revisions);
      }
    }
    final changes = localBefore == null
        ? 0
        : {
            for (final field in {...current.keys, ...localBefore.keys})
              if (current[field]?.sameValue(localBefore[field]) != true)
                (field.table.name, field.rowKey),
          }.length;
    return (changes: changes, snapshot: output);
  }

  List<OrganizationConflict> get conflicts {
    final candidates = _db.select('''
      SELECT register.value AS payload
      FROM $_journal AS journal, json_each(journal.revisions) AS register
      WHERE journal.singleton=1 AND json_array_length(register.value, '\$[1]') > 1
    ''');
    final fields = OrganizationSnapshot.fromJson([
      for (final row in candidates) jsonDecode(row['payload'] as String),
    ], remarks: _remarks)._fields;
    return [
      for (final field in fields.keys.toList()..sort())
        if (_distinctValues(fields[field]!) case final values
            when values.length > 1)
          OrganizationConflict._(field, values),
    ];
  }

  int resolve(
    OrganizationConflict conflict,
    int choice,
    String device, {
    required OrganizationCoverEncoder encodeCover,
    required OrganizationCoverDecoder decodeCover,
    Set<String> retiredDocuments = const {},
  }) => _transaction(() {
    final previous = _load();
    final field = conflict._field;
    final heads = previous.snapshot._fields[field] ?? [];
    final values = _distinctValues(heads);
    if (jsonEncode(values) != jsonEncode(conflict.values) ||
        values.length < 2 ||
        choice < 0 ||
        choice >= values.length) {
      throw StateError('Organization conflict changed');
    }
    final fields = {
      ...previous.snapshot._fields,
      field: [_Version.next(device, heads, values[choice], true)],
    };
    _materialize(fields, encodeCover, decodeCover, retiredDocuments);
    _save(_read(encodeCover), OrganizationSnapshot._(fields));
    return 1;
  });

  _JournalText? _readJournal() {
    final row = _db
        .select(
          'SELECT materialized,revisions FROM $_journal WHERE singleton=1',
        )
        .firstOrNull;
    return row == null
        ? null
        : (
            materialized: row['materialized'] as String,
            revisions: row['revisions'] as String,
          );
  }

  _JournalState _load() => _stateFor(_readJournal());

  _JournalState _stateFor(_JournalText? text) {
    final prepared = _prepared;
    if (prepared != null && prepared.text == text) return prepared.state;
    return _decode(text, _remarks);
  }

  static _JournalState _decode(_JournalText? text, bool remarks) {
    if (text == null) {
      return (
        baseline: {},
        snapshot: const OrganizationSnapshot.empty(),
        exists: false,
      );
    }
    return _decodeJournal(text, remarks);
  }

  static _JournalText _encode(
    Map<_Field, _Cell> baseline,
    OrganizationSnapshot snapshot,
  ) => (
    materialized: jsonEncode(
      baseline.keys.toList(growable: false),
      toEncodable: (key) {
        final field = key as _Field;
        final cell = baseline[field]!;
        return [field.path, cell.value, cell.manual];
      },
    ),
    revisions: snapshot.encodeJson(),
  );

  void _save(Map<_Field, _Cell> baseline, OrganizationSnapshot snapshot) =>
      _write(_encode(baseline, snapshot));

  void _write(_JournalText text) {
    _db.execute(
      '''INSERT INTO $_journal VALUES (1,?,?)
         ON CONFLICT(singleton) DO UPDATE SET
         materialized=excluded.materialized,revisions=excluded.revisions''',
      [text.materialized, text.revisions],
    );
  }

  static const _indexedTables = {'series', 'publications', 'documents'};

  _OrganizationRows _rows({bool materializeOnly = false}) => (
    local: CatalogLocalScope(_db),
    tables: {
      for (final table in _activeTables.values)
        if (!materializeOnly || _indexedTables.contains(table.name))
          table.name: _db.select(
            'SELECT ${[...table.ids, ...table.fields.keys].join(',')} FROM ${table.name}',
          ),
      if (!_remarks && !materializeOnly) 'publication_documents': _readLinks(),
    },
  );

  ResultSet _readLinks() => _db.select(
    'SELECT publication_id,document_id,sort_order FROM publication_documents ORDER BY publication_id',
  );

  static Map<String, List<List<Object?>>> _groupLinks(
    ResultSet source, [
    CatalogLocalScope? local,
  ]) {
    final links = <String, List<List<Object?>>>{};
    for (final row in source) {
      if (local?.excludes('publication_documents', row) ?? false) continue;
      links.putIfAbsent(row['document_id'] as String, () => []).add([
        row['publication_id'],
        row['sort_order'],
      ]);
    }
    return links;
  }

  Map<_Field, _Cell> _read(OrganizationCoverEncoder encodeCover) =>
      _fields(_rows(), _remarks, encodeCover);

  static Map<_Field, _Cell> _fields(
    _OrganizationRows source,
    bool remarks,
    OrganizationCoverEncoder encodeCover,
  ) {
    final local = source.local;
    final tables = source.tables;
    final locked = remarks
        ? const <(String, String)>{}
        : <(String, String)>{
            for (final row in tables['series_field_locks']!)
              (row['series_id'] as String, row['field'] as String),
          };
    final result = <_Field, _Cell>{};
    for (final table in (remarks ? _remarkTables : _tables).values) {
      final series = table.name == 'series';
      final editions = table.name == 'document_editions';
      final metadata = table.name == 'series_metadata';
      for (final row in tables[table.name]!) {
        if (local.excludes(table.name, row)) continue;
        final ids = [for (final id in table.ids) row[id] as String];
        result[_Field(table, ids, _exists)] = const _Cell(true, false);
        for (final name in table.fields.keys) {
          var value = row[name];
          if (name == 'cover_uri' && value is String) {
            value = encodeCover(value);
            if (value == null) continue;
          }
          if (metadata && name == 'data') {
            value = _metadataJson(value as String, encodeCover: encodeCover);
          }
          final manual =
              remarks ||
              (series && locked.contains((ids.single, name))) ||
              (editions && row['manual'] == 1);
          result[_Field(table, ids, name)] = value == null && !manual
              ? const _Cell(null, false)
              : _Cell(value, manual);
        }
      }
    }
    if (remarks) return result;
    final links = _groupLinks(tables['publication_documents']!, local);
    for (final row in tables['documents']!) {
      final id = row['id'] as String;
      if (local.documents.contains(id)) continue;
      result[_Field(_documentLinks, [id], 'links')] = _Cell(
        links[id] ?? const [],
        false,
      );
    }
    return result;
  }

  void _materialize(
    Map<_Field, List<_Version>> fields,
    OrganizationCoverEncoder encodeCover,
    OrganizationCoverDecoder decodeCover,
    Set<String> retiredDocuments, {
    _OrganizationRows? before,
  }) {
    final local = before?.local ?? CatalogLocalScope(_db);
    final rowsByTable = <_Table, Map<String, Map<String, Object?>>>{};
    final linksByDocument = <String, List<Object?>>{};
    for (final MapEntry(key: field, value: heads) in fields.entries) {
      final table = field.table;
      if (table == _documentLinks) {
        final id = field.ids.single;
        if (!local.documents.contains(id) && !retiredDocuments.contains(id)) {
          linksByDocument[id] = heads.first.value as List<Object?>;
        }
        continue;
      }
      final rows = rowsByTable.putIfAbsent(table, () => {});
      rows.putIfAbsent(
        field.rowKey,
        () => {
          for (var i = 0; i < table.ids.length; i++) table.ids[i]: field.ids[i],
        },
      )[field.name] = heads.first.value;
    }
    final queries = <String, PreparedStatement>{};
    PreparedStatement prepare(String sql) =>
        queries.putIfAbsent(sql, () => _db.prepare(sql));
    bool existsIn(String table, Object? id) =>
        prepare('SELECT 1 FROM $table WHERE id=?').select([id]).isNotEmpty;
    try {
      for (final table in _activeTables.values) {
        final rows = rowsByTable[table];
        if (rows == null) continue;
        final filter = table.ids.map((k) => '$k=?').join(' AND ');
        // These three tables are visited first, once per immutable ID. They
        // cannot be deleted here, and their triggers only update revisions.
        // _rows includes every editable field, with the original cover paths.
        // Other tables can be affected by earlier deletes and need live reads.
        final original = before != null && _indexedTables.contains(table.name)
            ? {
                for (final row in before.tables[table.name]!)
                  row['id'] as String: row,
              }
            : null;
        for (final row in rows.values) {
          if (local.excludes(table.name, row)) continue;
          final exists = row.remove(_exists);
          if (exists == false) {
            if (table.deletable) _delete(table, row);
            continue;
          }
          if (exists != true) continue;
          final ids = table.ids.map((id) => row[id]).toList();
          Row? readRow() {
            if (original != null) return original[ids.single];
            return prepare(
              'SELECT * FROM ${table.name} WHERE $filter',
            ).select(ids).firstOrNull;
          }

          final transformsValues =
              row['cover_uri'] is String || table.name == 'series_metadata';
          final untransformed = transformsValues ? null : readRow();
          if (table.name == 'documents' && untransformed == null) {
            // V1 reading data validates document format, identity, page count
            // and fingerprint before the editable fields may be materialized.
            continue;
          }
          if (untransformed != null &&
              row.entries.every(
                (entry) => untransformed[entry.key] == entry.value,
              )) {
            continue;
          }
          if (!_parentsExist(row, existsIn)) continue;
          if (row['cover_uri'] case final String cover) {
            row['cover_uri'] = decodeCover(cover);
          }
          if (row['data'] case final String data
              when table.name == 'series_metadata') {
            row['data'] = _metadataJson(data, decodeCover: decodeCover);
          }
          final keys = row.keys.toList();
          final updates = keys
              .where((key) => !table.ids.contains(key))
              .toList();
          final previous = transformsValues ? readRow() : untransformed;
          if (previous != null) {
            final changed = updates.where((key) {
              if (previous[key] case final String localCover
                  when key == 'cover_uri' && encodeCover(localCover) == null) {
                // An old local cover could be unavailable or outside the
                // managed store. Keep the existing choice until resolved.
                return false;
              }
              return previous[key] != row[key];
            }).toList();
            if (changed.isEmpty) continue;
            final sql =
                'UPDATE ${table.name} SET ${changed.map((k) => "$k=?").join(",")} WHERE $filter';
            final values = [...changed.map((k) => row[k]), ...ids];
            // Reuse common edits such as restoring null titles after import.
            // Keep the cache bounded independently of peer field order.
            if (changed.length == 1) {
              prepare(sql).execute(values);
            } else {
              _db.execute(sql, values);
            }
          } else {
            if (!table.requiredFields.every(row.containsKey)) continue;
            if (table.name == 'series') {
              row['updated_at'] = row['created_at'];
              keys.add('updated_at');
            }
            _db.execute(
              'INSERT INTO ${table.name}(${keys.join(",")}) VALUES (${keys.map((_) => "?").join(",")})',
              [for (final key in keys) row[key]],
            );
          }
        }
      }
      // All parent updates are complete. Each document has exactly one
      // register, so a full exchange can read its ordered relations once
      // instead of executing an indexed query per volume. For sparse edits
      // keep the indexed lookup to avoid scanning unrelated books.
      final existing = linksByDocument.length >= 256
          ? _groupLinks(_readLinks())
          : null;
      for (final MapEntry(key: id, value: links) in linksByDocument.entries) {
        final prior = existing != null
            ? existing[id] ?? const []
            : [
                for (final row in prepare(
                  'SELECT publication_id,sort_order FROM publication_documents WHERE document_id=? ORDER BY publication_id',
                ).select([id]))
                  [row['publication_id'], row['sort_order']],
              ];
        if (_sameWireValue(prior, links) ||
            !existsIn('documents', id) ||
            !links.every(
              (link) => existsIn('publications', (link as List)[0]),
            )) {
          continue;
        }
        prepare(
          'DELETE FROM publication_documents WHERE document_id=?',
        ).execute([id]);
        for (final link in links) {
          final values = link as List;
          prepare(
            'INSERT INTO publication_documents VALUES (?,?,?)',
          ).execute([values[0], id, values[1]]);
        }
      }
    } finally {
      for (final query in queries.values) {
        query.dispose();
      }
    }
  }

  static bool _hasExclusions(CatalogLocalScope local) =>
      local.series.isNotEmpty ||
      local.publications.isNotEmpty ||
      local.documents.isNotEmpty;

  static bool _excludedField(CatalogLocalScope local, _Field field) =>
      _hasExclusions(local) &&
      local.excludes(field.table.name, {
        for (var i = 0; i < field.table.ids.length; i++)
          field.table.ids[i]: field.ids[i],
      });

  static bool _parentsExist(
    Map<String, Object?> row,
    bool Function(String, Object?) existsIn,
  ) {
    final shelf = row['shelf_id'];
    final series = row['series_id'];
    final document = row['document_id'];
    final publication = row['publication_id'];
    return (shelf == null || existsIn('shelves', shelf)) &&
        (series == null || existsIn('series', series)) &&
        (publication == null || existsIn('publications', publication)) &&
        (document == null || existsIn('documents', document));
  }

  void _delete(_Table table, Map<String, Object?> row) => _db.execute(
    'DELETE FROM ${table.name} WHERE ${table.ids.map((id) => "$id=?").join(" AND ")}',
    [for (final id in table.ids) row[id]],
  );

  T _transaction<T>(T Function() action) {
    _db.execute('SAVEPOINT library_organization_sync');
    try {
      final result = action();
      _db.execute('RELEASE library_organization_sync');
      return result;
    } catch (_) {
      _db.execute('ROLLBACK TO library_organization_sync');
      _db.execute('RELEASE library_organization_sync');
      rethrow;
    }
  }
}

const _exists = 'exists';

final class _Cell {
  const _Cell(this.value, this.manual);
  final Object? value;
  final bool manual;
  bool sameValue(_Cell? other) =>
      other != null &&
      manual == other.manual &&
      _sameWireValue(value, other.value);
}

bool _sameWireValue(Object? a, Object? b) {
  if (identical(a, b)) return true;
  if (a is String) return a == b;
  if (a is List<Object?> && b is List<Object?>) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!_sameWireValue(a[i], b[i])) return false;
    }
    return true;
  }
  return jsonEncode(a) == jsonEncode(b);
}

final class _Field implements Comparable<_Field> {
  _Field(this.table, this.ids, this.name);
  final _Table table;
  final List<String> ids;
  final String name;

  factory _Field.parse(
    List<Object?> path, {
    bool remarks = false,
    _Field? previous,
  }) {
    if (path.length < 3 || path.any((id) => id is! String)) {
      throw const FormatException('Invalid organization identity');
    }
    final tableName = path.first;
    final table = remarks
        ? _remarkTables[tableName]
        : tableName == _documentLinks.name
        ? _documentLinks
        : _tables[tableName];
    final name = path.last as String;
    if (table == null ||
        path.length != table.ids.length + 2 ||
        !(table.fields.containsKey(name) ||
            name == _exists && table != _documentLinks)) {
      throw const FormatException('Unknown organization identity');
    }
    // Records for a single volume normally arrive together. Reuse the
    // verified ID list and strings, never a view of caller-owned JSON.
    final ids =
        path.length == 3 &&
            previous != null &&
            previous.ids.length == 1 &&
            previous.ids.single == path[1]
        ? previous.ids
        : List<String>.generate(
            path.length - 2,
            (i) => path[i + 1] as String,
            growable: false,
          );
    if (ids.any(
      (id) => id.isEmpty || id.length > 512 || id.contains('\u0000'),
    )) {
      throw const FormatException('Unknown organization identity');
    }
    return _Field(table, ids, name);
  }

  String? get documentId {
    final index = table.name == 'documents'
        ? 0
        : table.ids.indexOf('document_id');
    return index < 0 ? null : ids[index];
  }

  _Field remapDocument(Map<String, String> aliases) {
    final index = table.ids.indexOf('document_id');
    final position = table.name == 'documents' ? 0 : index;
    if (position < 0 || !aliases.containsKey(ids[position])) return this;
    final mapped = [...ids]..[position] = aliases[ids[position]]!;
    return _Field(table, mapped, name);
  }

  List<String> get path => [table.name, ...ids, name];
  String get rowKey => ids.length == 1 ? ids.single : jsonEncode(ids);
  // Table and field names are fixed schema identifiers. Preserve the exact
  // JSON ordering for arbitrary user IDs, including quotes and Unicode.
  static final _plainId = RegExp(r'^[a-zA-Z0-9_.-]+$');
  late final _plain = ids.length == 1 && _plainId.hasMatch(ids.single);
  late final _sortKey = jsonEncode(path);
  late final int _hash = _computeHash();

  int _computeHash() {
    // Prepared journals carry their keys between isolates. The combination
    // stays the same wherever these strings are read.
    const mask = 0x3fffffff;
    var hash = table.name.hashCode;
    for (final id in ids) {
      hash = (31 * hash + id.hashCode) & mask;
    }
    return (31 * hash + name.hashCode) & mask;
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! _Field ||
        other.table.name != table.name ||
        other.name != name ||
        other.ids.length != ids.length) {
      return false;
    }
    for (var index = 0; index < ids.length; index++) {
      if (other.ids[index] != ids[index]) return false;
    }
    return true;
  }

  @override
  int get hashCode => _hash;
  @override
  int compareTo(_Field other) {
    // For plain IDs, each identifier character sorts after a JSON quote,
    // so prefix comparisons preserve the canonical JSON order. Materialize
    // full encoded strings only when escaping or composite IDs require it.
    final byTable = table.name.compareTo(other.table.name);
    if (byTable != 0) return byTable;
    if (identical(ids, other.ids)) return name.compareTo(other.name);
    if (_plain && other._plain) {
      final byId = ids.single.compareTo(other.ids.single);
      return byId != 0 ? byId : name.compareTo(other.name);
    }
    return _sortKey.compareTo(other._sortKey);
  }
}

final class _Version {
  const _Version(this.clock, this.value, this.manual);
  final Map<String, int> clock;
  final Object? value;
  final bool manual;

  factory _Version.parse(
    _Field field,
    Object? json,
    Map<String, int>? singleWriter,
  ) {
    if (json
        case [final Map<String, Object?> clock, final value, final bool manual]
        when clock.isNotEmpty &&
            clock.keys.every(_uuid.hasMatch) &&
            clock.values.every(
              (counter) =>
                  counter is int && counter > 0 && counter < 9007199254740991,
            ) &&
            (field.name == _exists
                ? value is bool
                : field.table.fields[field.name]!(value))) {
      // The caller may retain and mutate the JSON after validation. Keep the
      // verified clocks and document links private to this snapshot. A fresh
      // library typically has the same single-writer clock on every field.
      return _Version(
        clock.length == 1 &&
                singleWriter != null &&
                singleWriter[clock.keys.first] == clock.values.first
            ? singleWriter
            : Map<String, int>.from(clock),
        value is List<Object?>
            ? [
                for (final pair in value) [...pair as List<Object?>],
              ]
            : field.table.name == 'series_metadata' && field.name == 'data'
            ? _portableMetadata(value as String)
            : value,
        manual,
      );
    }
    throw const FormatException('Invalid organization revision');
  }

  factory _Version.next(
    String device,
    List<_Version> parents,
    Object? value,
    bool manual,
  ) {
    final clock = <String, int>{};
    for (final parent in parents) {
      for (final entry in parent.clock.entries) {
        if ((clock[entry.key] ?? 0) < entry.value)
          clock[entry.key] = entry.value;
      }
    }
    clock[device] = (clock[device] ?? 0) + 1;
    return _Version(clock, value, manual);
  }

  Object toJson() => [
    if (clock.length == 1)
      {...clock}
    else
      {for (final key in clock.keys.toList()..sort()) key: clock[key]},
    // Links are the only list-valued register. Give JSON consumers their own pairs.
    if (value case final List<Object?> links)
      [
        for (final link in links) [...link as List<Object?>],
      ]
    else
      value,
    manual,
  ];

  bool observes(_Version other) =>
      other.clock.entries.every((e) => (clock[e.key] ?? 0) >= e.value);

  bool sameRevision(_Version other) =>
      manual == other.manual &&
      clock.length == other.clock.length &&
      clock.entries.every((entry) => other.clock[entry.key] == entry.value) &&
      _sameWireValue(value, other.value);

  _Version remapDocument(_Field field, Map<String, String> aliases) {
    if (aliases.isEmpty || field.name != 'cover_uri' || value is! String) {
      return this;
    }
    final uri = Uri.tryParse(value as String);
    final mapped = aliases[uri?.path];
    if (uri?.scheme != 'comicnotes-document' || mapped == null) return this;
    return _Version(
      clock,
      Uri(scheme: 'comicnotes-document', path: mapped).toString(),
      manual,
    );
  }
}

final _uuid = RegExp(r'^[a-fA-F0-9-]{36}$');

List<_Version> _mergeHeads(List<_Version> a, Iterable<_Version> b) {
  if (a.length == 1 && b is List<_Version> && b.length == 1) {
    final local = a.single, peer = b.single;
    if (local.sameRevision(peer)) return a;
    final seen = local.observes(peer), received = peer.observes(local);
    // Equal clocks with different content are still concurrent heads.
    if (seen != received) return seen ? a : b;
  }
  final versions = [...a, ...b];
  if (versions.length < 2) return versions;
  if (a.length == 1 &&
      versions.length == 2 &&
      a.single.sameRevision(versions.last)) {
    return a;
  }
  final distinct = {
    for (final version in versions) jsonEncode(version.toJson()): version,
  };
  return distinct.values
      .where(
        (candidate) => !distinct.values.any(
          (other) => other.observes(candidate) && !candidate.observes(other),
        ),
      )
      .toList()
    ..sort((a, b) {
      if (a.value == false && b.value != false) return -1;
      if (b.value == false && a.value != false) return 1;
      if (a.manual != b.manual) return a.manual ? -1 : 1;
      return jsonEncode(a.toJson()).compareTo(jsonEncode(b.toJson()));
    });
}

List<Object?> _distinctValues(List<_Version> versions) => {
  for (final version in versions) jsonEncode(version.value): version.value,
}.values.toList();

typedef _Validator = bool Function(Object?);

final class _Table {
  const _Table(
    this.name,
    this.ids,
    this.fields, {
    this.requiredFields = const [],
    this.deletable = true,
  });
  final String name;
  final List<String> ids;
  final Map<String, _Validator> fields;
  final List<String> requiredFields;
  final bool deletable;
}

bool _text(Object? value) => value is String;
bool _optionalText(Object? value) => value == null || value is String;
bool _publicationStatus(Object? value) =>
    const {'unknown', 'ongoing', 'completed'}.contains(value);
bool _requiredText(Object? value) => value is String && value.trim().isNotEmpty;
bool _integer(Object? value) => value is int;
bool _optionalInteger(Object? value) => value == null || value is int;
bool _bit(Object? value) => value == 0 || value == 1;
bool _date(Object? value) =>
    value is String && DateTime.tryParse(value) != null;
bool _optionalDate(Object? value) => value == null || _date(value);
bool _type(Object? value) => const {
  'volume',
  'chapter',
  'special',
  'fanbook',
  'artbook',
  'other',
}.contains(value);

bool _cover(Object? value) {
  if (value == null || organizationCoverDigest(value) != null) return true;
  if (value is! String) return false;
  final uri = Uri.tryParse(value);
  return uri != null &&
      (uri.scheme == 'comicnotes-document' && uri.path.isNotEmpty);
}

bool _link(Object? value) {
  if (value is! String || RegExp(r'[\s\x00-\x1f\x7f\\]').hasMatch(value))
    return false;
  final uri = Uri.tryParse(value);
  return uri != null &&
      (uri.scheme == 'https' || uri.scheme == 'http') &&
      uri.host.isNotEmpty &&
      uri.userInfo.isEmpty;
}

bool _objectText(Object? value) {
  if (value is! String) return false;
  try {
    return jsonDecode(value) is Map<String, Object?>;
  } on FormatException {
    return false;
  }
}

bool _metadataText(Object? value) {
  if (!_objectText(value)) return false;
  final data = jsonDecode(value as String) as Map<String, Object?>;
  final applied = data['applied'];
  return _cover(data['coverLocal']) &&
      (applied == null || applied is Map && _cover(applied['cover_uri']));
}

bool _publicationLinks(Object? value) {
  if (value is! List<Object?>) return false;
  final ids = <String>{};
  return value.every(
    (row) =>
        row is List<Object?> &&
        row.length == 2 &&
        row[0] is String &&
        ids.add(row[0] as String) &&
        row[1] is int,
  );
}

// Old Japanese cover snapshots stored an absolute path outside the managed
// cover fields. Scrub both local rows and every decoded journal/peer head,
// including concurrent revisions not materialized in the current library.
String _portableMetadata(String json) {
  final value = jsonDecode(json) as Map<String, Object?>;
  return _removeLocalMetadata(value) ? jsonEncode(value) : json;
}

bool _removeLocalMetadata(Map<String, Object?> value) {
  var changed = value.containsKey('localImage');
  value.remove('localImage');
  for (final key in const ['image', 'thumbnail', 'url']) {
    if (value[key] case final String raw) {
      final uri = Uri.tryParse(raw);
      if (uri == null ||
          !{'https', 'http'}.contains(uri.scheme) ||
          uri.host.isEmpty ||
          uri.userInfo.isNotEmpty) {
        value.remove(key);
        changed = true;
      }
    }
  }
  return changed;
}

String _metadataJson(
  String json, {
  OrganizationCoverEncoder? encodeCover,
  OrganizationCoverDecoder? decodeCover,
}) {
  final value = jsonDecode(json) as Map<String, Object?>;
  _removeLocalMetadata(value);
  final applied = value['applied'];
  final cover = value['coverLocal'];
  final convert = encodeCover ?? decodeCover!;
  if (cover is String) {
    value['coverLocal'] = convert(cover);
  }
  if (applied is Map<String, Object?> && applied['cover_uri'] is String) {
    applied['cover_uri'] = convert(applied['cover_uri'] as String);
  }
  return jsonEncode(value);
}

const _documentLinks = _Table(
  'document_publications',
  ['document_id'],
  {'links': _publicationLinks},
);

final _tables = {
  for (final table in const [
    _Table(
      'series',
      ['id'],
      {
        'title': _requiredText,
        'sort_title': _optionalText,
        'original_title': _optionalText,
        'author': _optionalText,
        'description': _optionalText,
        'publication_status': _publicationStatus,
        'cover_uri': _cover,
        'created_at': _date,
      },
      requiredFields: ['title', 'created_at'],
      deletable: false,
    ),
    _Table(
      'publications',
      ['id'],
      {
        'series_id': _requiredText,
        'type': _type,
        'title': _text,
        'number': _optionalInteger,
        'sort_order': _integer,
        'release_date': _optionalDate,
        'cover_uri': _cover,
      },
      requiredFields: ['series_id', 'type', 'title', 'sort_order'],
      deletable: false,
    ),
    _Table('documents', ['id'], {'title': _optionalText}, deletable: false),
    _Table(
      'document_editions',
      ['document_id'],
      {'label': _optionalText, 'manual': _bit},
      requiredFields: ['manual'],
    ),
    _Table(
      'shelves',
      ['id'],
      {'title': _text, 'sort_order': _integer, 'created_at': _date},
      requiredFields: ['title', 'sort_order', 'created_at'],
    ),
    _Table(
      'shelf_series',
      ['shelf_id', 'series_id'],
      {'sort_order': _integer},
      requiredFields: ['sort_order'],
    ),
    _Table('shelf_documents', ['shelf_id', 'document_id'], {}),
    _Table('shelf_exclusions', ['shelf_id', 'document_id'], {}),
    _Table('want_to_read_series', ['series_id'], {}),
    _Table('series_aliases', ['series_id', 'alias'], {}),
    _Table(
      'series_related_links',
      ['series_id', 'id'],
      {'url': _link, 'label': _optionalText, 'position': _integer},
      requiredFields: ['url', 'position'],
    ),
    _Table('series_field_locks', ['series_id', 'field'], {}),
    _Table(
      'series_metadata',
      ['series_id'],
      {'data': _metadataText, 'updated_at': _date},
      requiredFields: ['data', 'updated_at'],
    ),
    _Table(
      'series_wikipedia_publication',
      ['series_id'],
      {'data': _objectText},
      requiredFields: ['data'],
    ),
  ])
    table.name: table,
};

bool _remarkText(Object? value) =>
    value is String && value.length <= 10000 && !value.contains('\u0000');

final _remarkTables = {
  for (final table in const [
    _Table(
      'series_remarks',
      ['series_id'],
      {'body': _remarkText},
      requiredFields: ['body'],
    ),
    _Table(
      'publication_remarks',
      ['publication_id'],
      {'body': _remarkText},
      requiredFields: ['body'],
    ),
  ])
    table.name: table,
};
