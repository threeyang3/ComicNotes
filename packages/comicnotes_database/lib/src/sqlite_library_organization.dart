import 'dart:convert';

import 'package:sqlite3/sqlite3.dart';

import 'catalog_sync_scope.dart';

/// Organization fields are independent registers. Each head carries the edits
/// it has observed, so an old device snapshot cannot revive a removed value.
final class OrganizationSnapshot {
  const OrganizationSnapshot.empty() : _fields = const {};
  const OrganizationSnapshot._(this._fields);
  final Map<_Field, List<_Version>> _fields;
  bool get isEmpty => _fields.isEmpty;

  factory OrganizationSnapshot.fromJson(Object? json, {bool remarks = false}) {
    if (json is! List<Object?>) {
      throw const FormatException('Invalid organization snapshot');
    }
    final fields = <_Field, List<_Version>>{};
    for (final entry in json) {
      if (entry case [
        final List<Object?> path,
        final List<Object?> heads,
      ] when heads.isNotEmpty) {
        final field = _Field.parse(path, remarks: remarks);
        final versions = heads.map((v) => _Version.parse(field, v)).toList();
        if (fields.containsKey(field)) {
          throw const FormatException('Duplicate organization field');
        }
        fields[field] = _mergeHeads([], versions);
      } else {
        throw const FormatException('Invalid organization field');
      }
    }
    return OrganizationSnapshot._(fields);
  }

  Object toJson() {
    final keys = _fields.keys.toList()..sort();
    return [
      for (final key in keys)
        [key.path, _fields[key]!.map((v) => v.toJson()).toList()],
    ];
  }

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
      final key = _Field(field.table, ids, field.name);
      final heads = entry.value.map((head) {
        var value = head.value;
        if (table == 'publications' && field.name == 'series_id') {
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
        return _Version(head.clock, value, head.manual);
      });
      fields[key] = _mergeHeads(fields[key] ?? [], heads);
    }
    return OrganizationSnapshot._(fields);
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

/// Reads the product tables directly so existing UI, Agent and discovery
/// writes enter the same journal. The baseline is the last materialized view,
/// including explicit nulls. Changes are recorded before applying incoming data.
final class SqliteLibraryOrganization {
  SqliteLibraryOrganization(this._db) : _remarks = false;
  SqliteLibraryOrganization.remarks(this._db) : _remarks = true;
  final Database _db;
  final bool _remarks;
  Map<String, _Table> get _activeTables => _remarks ? _remarkTables : _tables;
  String get _journal =>
      _remarks ? 'library_remarks_sync' : 'library_organization_sync';

  OrganizationSnapshot capture(
    String device, {
    required OrganizationCoverEncoder encodeCover,
  }) => _transaction(() {
    final previous = _load();
    final current = _read(encodeCover);
    final local = CatalogLocalScope(_db);
    final fields = {
      for (final entry in previous.snapshot._fields.entries)
        if (!_excludedField(local, entry.key)) entry.key: entry.value,
    };
    for (final field in {...previous.baseline.keys, ...current.keys}) {
      if (_excludedField(local, field)) continue;
      final before = previous.baseline[field];
      final after = current[field];
      if (before?.json == after?.json ||
          after == null && field.name != _exists) {
        continue;
      }
      final heads = fields[field] ?? [];
      fields[field] = [
        _Version.next(
          device,
          heads,
          after == null ? false : after.value,
          after?.manual ?? false,
        ),
      ];
    }
    final snapshot = OrganizationSnapshot._(fields);
    _save(current, snapshot);
    return snapshot;
  });

  /// Call capture before a V1 bootstrap or any other incoming database writes.
  /// After materialization, rows introduced by V1 get a revision on publication.
  int merge(
    Iterable<OrganizationSnapshot> incoming, {
    required OrganizationCoverEncoder encodeCover,
    required OrganizationCoverDecoder decodeCover,
    Map<String, String> documentAliases = const {},
    Set<String> retiredDocuments = const {},
  }) => _transaction(() {
    final previous = _load();
    final local = CatalogLocalScope(_db);
    final fields = {
      for (final entry in previous.snapshot._fields.entries)
        if (!_excludedField(local, entry.key)) entry.key: entry.value,
    };
    final localBefore = _read(encodeCover);
    for (final snapshot in incoming) {
      for (final MapEntry(key: original, value: versions)
          in snapshot._fields.entries) {
        final field = original.remapDocument(documentAliases);
        if (_excludedField(local, field)) continue;
        final mapped = versions.map(
          (version) => version.remapDocument(field, documentAliases),
        );
        fields[field] = _mergeHeads(fields[field] ?? [], mapped);
      }
    }
    _materialize(fields, encodeCover, decodeCover, retiredDocuments);
    final current = _read(encodeCover);
    final baseline = {
      for (final MapEntry(key: field, value: value) in current.entries)
        if (fields.containsKey(field) || previous.baseline.containsKey(field))
          field: value,
    };
    _save(baseline, OrganizationSnapshot._(fields));
    return {
      for (final field in {...current.keys, ...localBefore.keys})
        if (current[field]?.json != localBefore[field]?.json)
          (field.table.name, jsonEncode(field.ids)),
    }.length;
  });

  List<OrganizationConflict> get conflicts {
    final fields = _load().snapshot._fields;
    return [
      for (final field in fields.keys.toList()..sort())
        if (_distinctValues(fields[field]!).length > 1)
          OrganizationConflict._(field, _distinctValues(fields[field]!)),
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

  ({Map<_Field, _Cell> baseline, OrganizationSnapshot snapshot}) _load() {
    final row = _db
        .select(
          'SELECT materialized,revisions FROM $_journal WHERE singleton=1',
        )
        .firstOrNull;
    if (row == null) {
      return (baseline: {}, snapshot: const OrganizationSnapshot.empty());
    }
    return (
      baseline: {
        for (final value in jsonDecode(row['materialized'] as String) as List)
          _Field.parse(value[0] as List<Object?>, remarks: _remarks): _Cell(
            value[1],
            value[2] as bool,
          ),
      },
      snapshot: OrganizationSnapshot.fromJson(
        jsonDecode(row['revisions'] as String),
        remarks: _remarks,
      ),
    );
  }

  void _save(Map<_Field, _Cell> baseline, OrganizationSnapshot snapshot) {
    _db.execute(
      '''INSERT INTO $_journal VALUES (1,?,?)
         ON CONFLICT(singleton) DO UPDATE SET
         materialized=excluded.materialized,revisions=excluded.revisions''',
      [
        jsonEncode([
          for (final entry in baseline.entries)
            [entry.key.path, entry.value.value, entry.value.manual],
        ]),
        jsonEncode(snapshot.toJson()),
      ],
    );
  }

  Map<_Field, _Cell> _read(OrganizationCoverEncoder encodeCover) {
    final local = CatalogLocalScope(_db);
    final locked = _remarks
        ? const <(String, String)>{}
        : <(String, String)>{
            for (final row in _db.select(
              'SELECT series_id,field FROM series_field_locks',
            ))
              (row['series_id'] as String, row['field'] as String),
          };
    final result = <_Field, _Cell>{};
    for (final table in _activeTables.values) {
      for (final row in _db.select('SELECT * FROM ${table.name}')) {
        if (local.excludes(table.name, row)) continue;
        final ids = [for (final id in table.ids) row[id] as String];
        result[_Field(table, ids, _exists)] = const _Cell(true, false);
        for (final name in table.fields.keys) {
          var value = row[name];
          if (name == 'cover_uri' && value is String) {
            value = encodeCover(value);
            if (value == null) continue;
          }
          if (table.name == 'series_metadata' && name == 'data') {
            value = _metadataJson(value as String, encodeCover: encodeCover);
          }
          final manual =
              _remarks ||
              (table.name == 'series' && locked.contains((ids.single, name))) ||
              (table.name == 'document_editions' && row['manual'] == 1);
          result[_Field(table, ids, name)] = _Cell(value, manual);
        }
      }
    }
    if (_remarks) return result;
    final links = <String, List<List<Object?>>>{};
    for (final row in _db.select(
      'SELECT * FROM publication_documents ORDER BY publication_id',
    )) {
      if (local.excludes('publication_documents', row)) continue;
      links.putIfAbsent(row['document_id'] as String, () => []).add([
        row['publication_id'],
        row['sort_order'],
      ]);
    }
    for (final row in _db.select('SELECT id FROM documents')) {
      final id = row['id'] as String;
      if (local.documents.contains(id)) continue;
      result[_Field(_documentLinks, [id], 'links')] = _Cell(
        links[id] ?? [],
        false,
      );
    }
    return result;
  }

  void _materialize(
    Map<_Field, List<_Version>> fields,
    OrganizationCoverEncoder encodeCover,
    OrganizationCoverDecoder decodeCover,
    Set<String> retiredDocuments,
  ) {
    final local = CatalogLocalScope(_db);
    for (final table in _activeTables.values) {
      final rows = <String, Map<String, Object?>>{};
      for (final MapEntry(key: field, value: heads) in fields.entries) {
        if (field.table != table) continue;
        rows.putIfAbsent(
          jsonEncode(field.ids),
          () => {
            for (var i = 0; i < table.ids.length; i++)
              table.ids[i]: field.ids[i],
          },
        )[field.name] = heads.first.value;
      }
      for (final row in rows.values) {
        if (local.excludes(table.name, row)) continue;
        final exists = row.remove(_exists);
        if (exists == false) {
          if (table.deletable) _delete(table, row);
          continue;
        }
        if (exists != true) continue;
        if (table.name == 'documents' && !_existsIn('documents', row['id'])) {
          // V1 reading data validates document format, identity, page count
          // and fingerprint before the editable fields may be materialized.
          continue;
        }
        if (!_parentsExist(table, row)) continue;
        if (row['cover_uri'] case final String cover) {
          row['cover_uri'] = decodeCover(cover);
        }
        if (row['data'] case final String data
            when table.name == 'series_metadata') {
          row['data'] = _metadataJson(data, decodeCover: decodeCover);
        }
        final keys = row.keys.toList();
        final updates = keys.where((key) => !table.ids.contains(key)).toList();
        final filter = table.ids.map((k) => '$k=?').join(' AND ');
        final ids = table.ids.map((id) => row[id]).toList();
        final previous = _db
            .select('SELECT * FROM ${table.name} WHERE $filter', ids)
            .firstOrNull;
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
          _db.execute(
            'UPDATE ${table.name} SET ${changed.map((k) => "$k=?").join(",")} WHERE $filter',
            [...changed.map((k) => row[k]), ...ids],
          );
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
    if (_remarks) return;
    for (final MapEntry(key: field, value: heads) in fields.entries) {
      if (field.table != _documentLinks) continue;
      final id = field.ids.single;
      if (local.documents.contains(id)) continue;
      final links = heads.first.value as List<Object?>;
      if (retiredDocuments.contains(id) || !_existsIn('documents', id))
        continue;
      if (!links.every((link) => _existsIn('publications', (link as List)[0])))
        continue;
      final prior = [
        for (final row in _db.select(
          'SELECT publication_id,sort_order FROM publication_documents WHERE document_id=? ORDER BY publication_id',
          [id],
        ))
          [row['publication_id'], row['sort_order']],
      ];
      if (jsonEncode(prior) == jsonEncode(links)) continue;
      _db.execute('DELETE FROM publication_documents WHERE document_id=?', [
        id,
      ]);
      for (final link in links) {
        final values = link as List;
        _db.execute('INSERT INTO publication_documents VALUES (?,?,?)', [
          values[0],
          id,
          values[1],
        ]);
      }
    }
  }

  bool _existsIn(String table, Object? id) =>
      _db.select('SELECT 1 FROM $table WHERE id=?', [id]).isNotEmpty;

  static bool _excludedField(CatalogLocalScope local, _Field field) =>
      local.excludes(field.table.name, {
        for (var i = 0; i < field.table.ids.length; i++)
          field.table.ids[i]: field.ids[i],
      });

  bool _parentsExist(_Table table, Map<String, Object?> row) {
    final shelf = row['shelf_id'];
    final series = row['series_id'];
    final document = row['document_id'];
    final publication = row['publication_id'];
    return (shelf == null || _existsIn('shelves', shelf)) &&
        (series == null || _existsIn('series', series)) &&
        (publication == null || _existsIn('publications', publication)) &&
        (document == null || _existsIn('documents', document));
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
  String get json => jsonEncode([value, manual]);
}

final class _Field implements Comparable<_Field> {
  _Field(this.table, this.ids, this.name);
  final _Table table;
  final List<String> ids;
  final String name;

  factory _Field.parse(List<Object?> path, {bool remarks = false}) {
    if (path.length < 3 || path.any((id) => id is! String)) {
      throw const FormatException('Invalid organization identity');
    }
    final table = (remarks
        ? _remarkTables
        : {..._tables, _documentLinks.name: _documentLinks})[path.first];
    final ids = path.sublist(1, path.length - 1).cast<String>();
    final name = path.last as String;
    if (table == null ||
        ids.length != table.ids.length ||
        ids.any(
          (id) => id.isEmpty || id.length > 512 || id.contains('\u0000'),
        ) ||
        !(table.fields.containsKey(name) ||
            name == _exists && table != _documentLinks)) {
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
  late final _key = jsonEncode(path);

  @override
  bool operator ==(Object other) => other is _Field && other._key == _key;
  @override
  int get hashCode => _key.hashCode;
  @override
  int compareTo(_Field other) => _key.compareTo(other._key);
}

final class _Version {
  const _Version(this.clock, this.value, this.manual);
  final Map<String, int> clock;
  final Object? value;
  final bool manual;

  factory _Version.parse(_Field field, Object? json) {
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
      return _Version(clock.cast<String, int>(), value, manual);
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
    {for (final key in clock.keys.toList()..sort()) key: clock[key]},
    value,
    manual,
  ];

  bool observes(_Version other) =>
      other.clock.entries.every((e) => (clock[e.key] ?? 0) >= e.value);

  _Version remapDocument(_Field field, Map<String, String> aliases) {
    if (field.name != 'cover_uri' || value is! String) return this;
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

List<_Version> _mergeHeads(Iterable<_Version> a, Iterable<_Version> b) {
  final distinct = {
    for (final version in [...a, ...b]) jsonEncode(version.toJson()): version,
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

String _metadataJson(
  String json, {
  OrganizationCoverEncoder? encodeCover,
  OrganizationCoverDecoder? decodeCover,
}) {
  final value = jsonDecode(json) as Map<String, Object?>;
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
