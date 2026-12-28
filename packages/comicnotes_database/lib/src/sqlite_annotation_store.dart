import 'dart:convert';

import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:sqlite3/sqlite3.dart';

import 'annotation_sync_state.dart';
import 'database_schema.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

class SqliteAnnotationStore implements AnnotationStore {
  SqliteAnnotationStore(Database database, {this.isSeriesPublic})
    : _database = database,
      isCatalogSync = false {
    migrateComicNotesDatabase(_database);
    // Early migrations retained tags_json without populating its query index.
    // Repair only missing relations, including partially indexed annotations.
    _database.execute(
      '''INSERT OR IGNORE INTO annotation_tags (annotation_id, tag)
      SELECT a.id, trim(j.value) FROM annotations a, json_each(a.tags_json) j
      WHERE j.type = 'text' AND trim(j.value) <> '' AND NOT EXISTS (
        SELECT 1 FROM annotation_tags t
        WHERE t.annotation_id = a.id AND t.tag = trim(j.value)
      )''',
    );
  }

  // A separate view keeps all legacy callers isolated from OPDS records,
  // including permanent deletions and unresolved conflict variants.
  SqliteAnnotationStore._catalog(SqliteAnnotationStore owner)
    : _database = owner._database,
      isSeriesPublic = owner.isSeriesPublic,
      isCatalogSync = true,
      onChanged = owner.onCatalogChanged;

  final bool isCatalogSync;
  SqliteAnnotationStore get catalogSync =>
      isCatalogSync ? this : SqliteAnnotationStore._catalog(this);

  final Database _database;
  final bool Function(SeriesId)? isSeriesPublic;
  void Function()? onChanged;
  void Function()? onCatalogChanged;

  String get _scopeNot => isCatalogSync ? '' : 'NOT';

  Set<AnnotationId> permanentDeletions() => {
    for (final row in _database.select(
      '''SELECT annotation_id FROM annotation_deletions d
        WHERE $_scopeNot EXISTS (SELECT 1 FROM catalog_local_annotation_ids l
          WHERE l.annotation_id=d.annotation_id)''',
    ))
      AnnotationId(row['annotation_id'] as String),
  };

  /// Scope is captured before deleting the last copy of the note. Recheck
  /// the current library scope as well, including the original source IDs.
  Map<AnnotationId, String> accountDeletions({
    required Set<String> documents,
    required Set<String> publications,
    required Set<String> series,
  }) => {
    for (final row in _database.select(
      '''SELECT s.* FROM account_annotation_deletions s
      JOIN annotation_deletions d ON d.annotation_id=s.annotation_id
      WHERE s.document_id IS NOT NULL AND $_scopeNot EXISTS (
        SELECT 1 FROM catalog_local_annotation_ids l WHERE l.annotation_id=s.annotation_id
      )''',
    ))
      if (documents.contains(row['document_id']) &&
          (row['publication_id'] == null ||
              publications.contains(row['publication_id'])) &&
          (row['series_id'] == null || series.contains(row['series_id'])))
        AnnotationId(row['annotation_id'] as String):
            row['document_id'] as String,
  };

  /// An ID-only account deletion is ambiguous. Keep its evidence locally,
  /// outside both permanent deletions and folder sync, until a scoped
  /// deletion or an explicit local decision supplies the missing evidence.
  Set<AnnotationId> pendingAccountDeletions() => {
    for (final row in _database.select(
      'SELECT annotation_id FROM account_annotation_deletions WHERE document_id IS NULL',
    ))
      AnnotationId(row['annotation_id'] as String),
  };

  void deferAccountDeletions(Iterable<AnnotationId> ids) {
    if (ids.isEmpty) return;
    _database.execute(
      '''INSERT OR IGNORE INTO account_annotation_deletions (annotation_id)
      SELECT value FROM json_each(?) WHERE NOT EXISTS (
        SELECT 1 FROM annotation_deletions d WHERE d.annotation_id=value
      ) AND NOT EXISTS (
        SELECT 1 FROM catalog_local_annotation_ids l WHERE l.annotation_id=value
      )''',
      [jsonEncode(ids.map((id) => id.value).toList())],
    );
  }

  Annotation? noteForSync(AnnotationId id) => readForSync(id)?.note;

  AnnotationSyncState? readForSync(AnnotationId id) => _database
      .select('$_syncSelect WHERE a.id = ? AND $_syncable', [id.value])
      .map(_decodeSyncState)
      .firstOrNull;

  List<AnnotationSyncState> readAllForSync() => _database
      .select('$_syncSelect WHERE $_syncable ORDER BY a.id')
      .map(_decodeSyncState)
      .toList();

  static const _syncSelect = '''SELECT a.*, s.content, s.trash
    FROM annotations a LEFT JOIN annotation_sync_state s ON s.annotation_id = a.id''';

  String get _syncable => isCatalogSync
      ? 'EXISTS (SELECT 1 FROM catalog_resources r WHERE r.document_id=a.document_id)'
      : '''NOT EXISTS (
      SELECT 1 FROM catalog_resources r WHERE r.document_id=a.document_id
    ) AND NOT EXISTS (
      SELECT 1 FROM catalog_local_annotation_ids l WHERE l.annotation_id=a.id
    )''';

  static const _onCapturedPage = '''(a.page_id = ?
    OR json_extract(a.style_json, '\$.spread.left.pageId') = ?
    OR json_extract(a.style_json, '\$.spread.right.pageId') = ?)''';

  AnnotationSyncState _decodeSyncState(Row row) => AnnotationSyncState(
    _decode(row),
    content: _decodeRevision(row['content'] as String?),
    trash: _decodeRevision(row['trash'] as String?),
  );

  static AnnotationSyncRevision? _decodeRevision(String? value) =>
      value == null ? null : AnnotationSyncRevision.fromJson(jsonDecode(value));

  Map<AnnotationId, String> conflictsForSync() => {
    for (final row in _database.select(
      '''SELECT annotation_id, variants FROM annotation_sync_conflicts c
        WHERE $_scopeNot EXISTS (SELECT 1 FROM catalog_local_annotation_ids l
          WHERE l.annotation_id=c.annotation_id) ORDER BY annotation_id''',
    ))
      AnnotationId(row['annotation_id'] as String): row['variants'] as String,
  };

  String? conflictForSync(AnnotationId id) =>
      _isDeviceLocalNote(id) != isCatalogSync
      ? null
      : _database.select(
              'SELECT variants FROM annotation_sync_conflicts WHERE annotation_id = ?',
              [id.value],
            ).firstOrNull?['variants']
            as String?;

  bool saveSyncConflict(AnnotationId id, String variants) {
    if (isPermanentlyDeleted(id)) return false;
    if (isCatalogSync) {
      if (_hasOrdinaryNote(id)) return false;
      _markCatalogNote(id);
    } else if (_isDeviceLocalNote(id)) {
      return false;
    }
    _database.execute(
      '''INSERT INTO annotation_sync_conflicts (annotation_id, variants) VALUES (?, ?)
      ON CONFLICT(annotation_id) DO UPDATE SET variants = excluded.variants
      WHERE variants <> excluded.variants''',
      [id.value, variants],
    );
    return true;
  }

  /// Local restores must respect every deletion, including catalog-only notes
  /// that are never exposed by the sync export.
  bool isPermanentlyDeleted(AnnotationId id) => _database.select(
    'SELECT 1 FROM annotation_deletions WHERE annotation_id = ?',
    [id.value],
  ).isNotEmpty;

  /// Compare after the caller finishes preparing any attachment. This keeps
  /// an in-flight download from overwriting a new edit or a permanent delete.
  bool saveFromSync(
    AnnotationSyncState state, {
    required AnnotationSyncState? expected,
    required String? expectedConflict,
    bool notify = false,
  }) {
    final id = state.note.id;
    if (_isDeviceLocalDocument(state.note.documentId) != isCatalogSync ||
        (isCatalogSync
            ? !allowsCatalogAnchor(state.note)
            : _isDeviceLocalNote(id))) {
      return false;
    }
    _database.execute('SAVEPOINT annotation_sync_merge');
    late final bool changed;
    try {
      final current = readForSync(id);
      changed =
          jsonEncode(current?.toJson()) == jsonEncode(expected?.toJson()) &&
          conflictForSync(id) == expectedConflict &&
          !isPermanentlyDeleted(id);
      if (changed) {
        _save(state.note);
        _saveRevisions(state);
        _deleteSyncConflict(id);
      }
      _database.execute('RELEASE SAVEPOINT annotation_sync_merge');
    } catch (_) {
      _database.execute('ROLLBACK TO SAVEPOINT annotation_sync_merge');
      _database.execute('RELEASE SAVEPOINT annotation_sync_merge');
      rethrow;
    }
    if (changed && notify) onChanged?.call();
    return changed;
  }

  void _saveRevisions(AnnotationSyncState state) {
    if (state.content == null && state.trash == null) return;
    _database.execute(
      '''INSERT INTO annotation_sync_state (annotation_id, content, trash)
      VALUES (?, ?, ?) ON CONFLICT(annotation_id) DO UPDATE SET
        content = excluded.content, trash = excluded.trash''',
      [
        state.note.id.value,
        state.content == null ? null : jsonEncode(state.content!.toJson()),
        state.trash == null ? null : jsonEncode(state.trash!.toJson()),
      ],
    );
  }

  void _deleteSyncConflict(AnnotationId id) => _database.execute(
    'DELETE FROM annotation_sync_conflicts WHERE annotation_id = ?',
    [id.value],
  );

  @override
  List<Annotation> sourceRepresentatives({
    Iterable<AnnotationKind> kinds = const [],
  }) {
    final parameters = <Object?>[];
    final where = _where(
      AnnotationQuery(kinds: kinds, deletion: AnnotationDeletion.all),
      parameters,
    );
    return _database
        .select('''SELECT * FROM (
        SELECT a.*, ROW_NUMBER() OVER (
          PARTITION BY a.document_id
          ORDER BY CASE WHEN json_type(a.source_json, '\$.seriesId') = 'text'
                        AND json_extract(a.source_json, '\$.seriesId') <> ''
                        THEN 0 ELSE 1 END,
                   (a.source_json IS NULL), ${_timestamp('a.updated_at')} DESC, a.id
        ) AS source_rank
        FROM annotations a WHERE $where
      ) WHERE source_rank = 1 ORDER BY document_id''', parameters)
        .map(_decode)
        .toList();
  }

  @override
  List<Annotation> query(AnnotationQuery query) =>
      _selectQuery('a.*', query).map(_decode).toList();

  @override
  List<AnnotationId> queryIds(AnnotationQuery query) => _selectQuery(
    'a.id',
    query,
  ).map((row) => AnnotationId(row['id'] as String)).toList();

  ResultSet _selectQuery(String columns, AnnotationQuery query) {
    final parameters = <Object?>[];
    final where = _where(query, parameters);
    final order = switch (query.sort) {
      AnnotationSort.updatedAt => '${_timestamp('a.updated_at')} DESC, a.id',
      AnnotationSort.createdAt => '${_timestamp('a.created_at')} DESC, a.id',
      AnnotationSort.readingOrder => _readingOrder(query, parameters),
    };
    return _database.select(
      'SELECT $columns FROM annotations a WHERE $where ORDER BY $order LIMIT ? OFFSET ?',
      [...parameters, query.limit, query.offset],
    );
  }

  @override
  int count(AnnotationQuery query) {
    final parameters = <Object?>[];
    final where = _where(query, parameters);
    return _database
            .select(
              'SELECT COUNT(*) AS count FROM annotations a WHERE $where',
              parameters,
            )
            .single['count']
        as int;
  }

  String _where(AnnotationQuery query, List<Object?> parameters) {
    if (query.visibility.hideAll) return '0';
    final conditions = <String>[];
    switch (query.deletion) {
      case AnnotationDeletion.active:
        conditions.add('a.deleted_at IS NULL');
      case AnnotationDeletion.deleted:
        conditions.add('a.deleted_at IS NOT NULL');
      case AnnotationDeletion.all:
        break;
    }
    if (query.reviewStatus case final status?) {
      conditions.add('a.review_status = ?');
      parameters.add(status.name);
    }
    void inValues(String column, Iterable<Object> values) {
      final list = values.toList();
      if (list.isEmpty) {
        conditions.add('0');
      } else {
        conditions.add(
          '$column IN (${List.filled(list.length, '?').join(',')})',
        );
        parameters.addAll(list);
      }
    }

    if (query.documentIds case final ids?) {
      inValues('a.document_id', ids.map((id) => id.value));
    }
    if (query.annotationIds case final ids?) {
      inValues('a.id', ids.map((id) => id.value));
    }
    void exclude(String column, Iterable<ValueId> ids) {
      if (ids.isEmpty) return;
      conditions.add(
        "(COALESCE($column, '') NOT IN (SELECT value FROM json_each(?)))",
      );
      parameters.add(jsonEncode(ids.map((id) => id.value).toList()));
    }

    final visibility = query.visibility;
    exclude('a.document_id', visibility.hiddenDocuments);
    exclude('a.publication_id', visibility.hiddenPublications);
    exclude(
      "json_extract(a.source_json, '\$.seriesId')",
      visibility.hiddenSeries,
    );
    if (query.pageId case final page?) {
      conditions.add(_onCapturedPage);
      parameters.addAll([page.value, page.value, page.value]);
    }
    if (query.kinds.isNotEmpty) {
      inValues('a.kind', query.kinds.map((kind) => kind.name));
    }
    if (query.tags.isNotEmpty) {
      if (query.tagMatch == AnnotationTagMatch.all) {
        for (final tag in query.tags) {
          conditions.add(
            'EXISTS (SELECT 1 FROM annotation_tags t '
            'WHERE t.annotation_id = a.id AND t.tag = ?)',
          );
          parameters.add(tag);
        }
      } else {
        conditions.add(
          'EXISTS (SELECT 1 FROM annotation_tags t '
          'WHERE t.annotation_id = a.id AND t.tag IN '
          '(${List.filled(query.tags.length, '?').join(',')}))',
        );
        parameters.addAll(query.tags);
      }
    }
    if (query.text.isNotEmpty) {
      final text = <String>[
        "instr(lower(COALESCE(json_extract(a.source_json, '\$.seriesTitle'), '')), ?) > 0",
        "instr(lower(COALESCE(json_extract(a.source_json, '\$.publicationTitle'), '')), ?) > 0",
        'instr(lower(a.title), ?) > 0',
        'instr(lower(a.body), ?) > 0',
        'EXISTS (SELECT 1 FROM annotation_tags t WHERE t.annotation_id = a.id '
            'AND instr(lower(t.tag), ?) > 0)',
      ];
      parameters.addAll(List.filled(5, query.text));
      if (query.sourceMatchDocumentIds.isNotEmpty) {
        text.add(
          'a.document_id IN '
          '(${List.filled(query.sourceMatchDocumentIds.length, '?').join(',')})',
        );
        parameters.addAll(query.sourceMatchDocumentIds.map((id) => id.value));
      }
      conditions.add('(${text.join(' OR ')})');
    }
    return conditions.isEmpty ? '1' : conditions.join(' AND ');
  }

  String _readingOrder(AnnotationQuery query, List<Object?> parameters) {
    final rank = query.documentOrder.isEmpty
        ? ''
        : 'CASE a.document_id ${[for (var index = 0; index < query.documentOrder.length; index++) 'WHEN ? THEN $index'].join(' ')} ELSE ${query.documentOrder.length} END, ';
    parameters.addAll(query.documentOrder.map((id) => id.value));
    return '${rank}a.document_id, COALESCE(a.page_index, 9007199254740992), '
        'COALESCE(a.region_top, 0), COALESCE(a.region_left, 0), '
        '${_timestamp('a.created_at')}, a.id';
  }

  // DateTime emits either three or six fractional digits. Normalize precision
  // before lexical comparison so .000Z sorts before .000001Z.
  String _timestamp(String column) =>
      "(substr($column, 1, 23) || CASE WHEN length($column) = 24 "
      "THEN '000' ELSE substr($column, 24, 3) END)";

  @override
  List<String> recentTags({
    int limit = 24,
    Iterable<AnnotationKind> kinds = const [],
    AnnotationVisibility visibility = const AnnotationVisibility(),
  }) {
    if (limit < 0) throw ArgumentError.value(limit, 'limit');
    final parameters = <Object?>[];
    final where = _where(
      AnnotationQuery(kinds: kinds, visibility: visibility),
      parameters,
    );
    return _database
        .select(
          '''SELECT t.tag FROM annotation_tags t
      JOIN annotations a ON a.id = t.annotation_id WHERE $where
      GROUP BY t.tag ORDER BY MAX(${_timestamp('a.updated_at')}) DESC, t.tag LIMIT ?''',
          [...parameters, limit],
        )
        .map((row) => row['tag'] as String)
        .toList();
  }

  @override
  List<Annotation> forPublication(Object publicationId) {
    final rows = _database.select(
      '''SELECT * FROM annotations
      WHERE publication_id = ? AND deleted_at IS NULL ORDER BY page_index, created_at, id''',
      [publicationId.toString()],
    );
    return rows.map(_decode).toList();
  }

  @override
  List<Annotation> forDocument(Object documentId) {
    final rows = _database.select(
      '''SELECT * FROM annotations
      WHERE document_id = ? AND deleted_at IS NULL ORDER BY page_index, created_at, id''',
      [documentId.toString()],
    );
    return rows.map(_decode).toList();
  }

  @override
  List<Annotation> forPage(Object documentId, Object pageId) {
    final page = asPageId(pageId).value;
    final rows = _database.select(
      '''SELECT a.* FROM annotations a
      WHERE a.document_id = ? AND $_onCapturedPage AND a.deleted_at IS NULL
      ORDER BY a.created_at, a.id''',
      [asDocumentId(documentId).value, page, page, page],
    );
    return rows.map(_decode).toList();
  }

  @override
  void save(Annotation annotation) {
    saveAll([annotation]);
  }

  @override
  void saveAll(Iterable<Annotation> annotations) {
    final notes = annotations.toList();
    _database.execute('SAVEPOINT annotation_batch');
    try {
      for (final note in notes) {
        final previous = _database
            .select('$_syncSelect WHERE a.id = ?', [note.id.value])
            .map(_decodeSyncState)
            .firstOrNull;
        _save(note);
        if (previous == null) continue;
        final contentChanged =
            jsonEncode(AnnotationSyncState.contentSnapshot(previous.note)) !=
            jsonEncode(AnnotationSyncState.contentSnapshot(note));
        final trashChanged =
            AnnotationSyncState.trashSnapshot(previous.note) !=
            AnnotationSyncState.trashSnapshot(note);
        if (contentChanged || trashChanged) {
          _saveRevisions(
            AnnotationSyncState(
              note,
              content: contentChanged
                  ? AnnotationSyncRevision.edit(previous.contentRevision)
                  : previous.content,
              trash: trashChanged
                  ? AnnotationSyncRevision.edit(previous.trashRevision)
                  : previous.trash,
            ),
          );
        }
      }
      _database.execute('RELEASE SAVEPOINT annotation_batch');
    } catch (_) {
      _database.execute('ROLLBACK TO SAVEPOINT annotation_batch');
      _database.execute('RELEASE SAVEPOINT annotation_batch');
      rethrow;
    }
    _notifyEdits(notes.map((note) => note.id));
  }

  void _notifyEdits(Iterable<AnnotationId> ids) {
    if (ids.isEmpty) return;
    if (ids.any((id) => !_isDeviceLocalNote(id))) {
      onChanged?.call();
    } else {
      onCatalogChanged?.call();
    }
  }

  void _save(Annotation annotation) {
    if (isPermanentlyDeleted(annotation.id)) {
      throw StateError(tr('该笔记已永久删除'));
    }
    _database.execute(
      '''INSERT OR IGNORE INTO catalog_local_annotation_ids
      SELECT ? WHERE EXISTS (
        SELECT 1 FROM catalog_resources WHERE document_id=?
      )''',
      [annotation.id.value, annotation.documentId.value],
    );
    final region = annotation.region;
    _database.execute(
      '''INSERT INTO annotations (
      id, document_id, page_id, publication_id, page_index, kind, body,
      region_left, region_top, region_right, region_bottom, style_json,
      coordinate_space_version, tags_json, created_at, updated_at, title,
      review_status, deleted_at, source_json
    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
    ON CONFLICT(id) DO UPDATE SET document_id=excluded.document_id,
      page_id=excluded.page_id, publication_id=excluded.publication_id,
      page_index=excluded.page_index, kind=excluded.kind, body=excluded.body,
      region_left=excluded.region_left, region_top=excluded.region_top,
      region_right=excluded.region_right, region_bottom=excluded.region_bottom,
      style_json=excluded.style_json, coordinate_space_version=excluded.coordinate_space_version,
      tags_json=excluded.tags_json, updated_at=excluded.updated_at,
      title=excluded.title, review_status=excluded.review_status,
      deleted_at=excluded.deleted_at, source_json=excluded.source_json''',
      [
        annotation.id.value,
        annotation.documentId.value,
        annotation.pageId.value,
        annotation.publicationId?.value,
        annotation.pageIndex,
        annotation.kind.name,
        annotation.body,
        region?.left,
        region?.top,
        region?.right,
        region?.bottom,
        // Optional anchor data lives in the existing extensible
        // JSON column. The indexed primary page and legacy fields stay intact.
        jsonEncode({
          ...annotation.style.toJson(),
          if (annotation.point case final point?) 'point': point.toJson(),
          if (annotation.spread case final spread?) 'spread': spread.toJson(),
        }),
        annotation.coordinateSpaceVersion,
        jsonEncode(annotation.tags),
        annotation.createdAt.toUtc().toIso8601String(),
        annotation.updatedAt.toUtc().toIso8601String(),
        annotation.title,
        annotation.reviewStatus.name,
        annotation.deletedAt?.toUtc().toIso8601String(),
        annotation.source == null
            ? null
            : jsonEncode(annotation.source!.toJson()),
      ],
    );
    _database.execute('DELETE FROM annotation_tags WHERE annotation_id = ?', [
      annotation.id.value,
    ]);
    for (final tag in annotation.tags) {
      _database.execute(
        'INSERT INTO annotation_tags (annotation_id, tag) VALUES (?, ?)',
        [annotation.id.value, tag],
      );
    }
  }

  @override
  void delete(Object annotationId) {
    deleteAll([annotationId]);
  }

  @override
  void deleteAll(Iterable<Object> annotationIds) {
    final ids = annotationIds.map(asAnnotationId).toSet();
    if (mergePermanentDeletions(ids, allowCatalogNotes: true) > 0) {
      _notifyEdits(ids);
    }
  }

  /// A tombstone is final for the ID, including when an older peer first
  /// publishes the note after this device has received its deletion.
  int mergePermanentDeletions(
    Iterable<AnnotationId> ids, {
    bool allowCatalogNotes = false,
    Map<AnnotationId, String> accountDocuments = const {},
  }) {
    var changed = 0;
    _database.execute('SAVEPOINT annotation_delete_batch');
    try {
      for (final id in ids) {
        final document = accountDocuments[id];
        if (!allowCatalogNotes &&
            (isCatalogSync
                ? document == null || _hasOrdinaryNote(id)
                : _isDeviceLocalNote(id)))
          continue;
        if (accountDocuments.isNotEmpty && document == null) continue;
        if ((allowCatalogNotes || document != null) &&
            !isPermanentlyDeleted(id)) {
          // A local delete remains valid in private space. An account delete
          // must still match the local scope *inside* this transaction.
          final captured = _captureAccountDeletion(
            id,
            document,
            catalog: allowCatalogNotes ? _isDeviceLocalNote(id) : isCatalogSync,
          );
          if (document != null && !captured) continue;
        }
        _database.execute(
          'INSERT OR IGNORE INTO annotation_deletions (annotation_id) VALUES (?)',
          [id.value],
        );
        if (_database.updatedRows > 0) changed++;
        _database.execute(
          'DELETE FROM annotation_tags WHERE annotation_id = ?',
          [id.value],
        );
        _database.execute('DELETE FROM annotations WHERE id = ?', [id.value]);
        _database.execute(
          'DELETE FROM annotation_sync_state WHERE annotation_id = ?',
          [id.value],
        );
        _deleteSyncConflict(id);
      }
      _database.execute('RELEASE SAVEPOINT annotation_delete_batch');
      return changed;
    } catch (_) {
      _database.execute('ROLLBACK TO SAVEPOINT annotation_delete_batch');
      _database.execute('RELEASE SAVEPOINT annotation_delete_batch');
      rethrow;
    }
  }

  bool _captureAccountDeletion(
    AnnotationId id,
    String? verifiedDocument, {
    required bool catalog,
  }) {
    final note = _database
        .select(
          '''SELECT document_id, publication_id, variants,
        CASE WHEN source_json IS NULL THEN NULL
             WHEN json_valid(source_json) THEN json_extract(source_json, '\$.seriesId')
             ELSE '' END AS series_id
      FROM annotations a LEFT JOIN annotation_sync_conflicts c
        ON c.annotation_id=a.id WHERE a.id=?''',
          [id.value],
        )
        .firstOrNull;
    final document = note?['document_id'] as String? ?? verifiedDocument;
    final publication = note?['publication_id'] as String?;
    final source = note?['series_id'];
    if (document == null ||
        _isDeviceLocalDocument(DocumentId(document)) != catalog ||
        (source != null && (source is! String || source.isEmpty)) ||
        (verifiedDocument != null && verifiedDocument != document)) {
      return false;
    }
    // A single tombstone cannot represent variants with different owners.
    // A local delete is still final, but must not export an ambiguous ID.
    if (note?['variants'] case final String raw) {
      try {
        final variants = jsonDecode(raw);
        if (variants is! List) return false;
        for (final variant in variants) {
          if (variant is! Map || variant['note'] is! Map) return false;
          final other = variant['note'] as Map;
          final origin = other['source'];
          if (other['id'] != id.value ||
              other['documentId'] != document ||
              other['publicationId'] != publication ||
              (origin != null && origin is! Map) ||
              (origin as Map?)?['seriesId'] != source) {
            return false;
          }
        }
      } on FormatException {
        return false;
      }
    }
    // Privacy is not stored in SQLite. Check all memberships while the
    // deletion is committed, before a later unlock or reassignment can
    // make a formerly private tombstone look public.
    if (isSeriesPublic case final visible?) {
      final memberships = _database.select(
        '''SELECT p.series_id FROM publication_documents pd
        JOIN publications p ON p.id=pd.publication_id WHERE pd.document_id=?
        UNION SELECT series_id FROM publications WHERE id=?''',
        [document, publication],
      );
      if ((!catalog && memberships.isEmpty) ||
          (source is String && !visible(SeriesId(source))) ||
          memberships.any(
            (row) => !visible(SeriesId(row['series_id'] as String)),
          )) {
        return false;
      }
    }
    if (catalog) _markCatalogNote(id);
    _database.execute(
      '''INSERT OR REPLACE INTO account_annotation_deletions
      (annotation_id,document_id,publication_id,series_id) VALUES (?,?,?,?)''',
      [id.value, document, publication, source],
    );
    return true;
  }

  void _markCatalogNote(AnnotationId id) => _database.execute(
    'INSERT OR IGNORE INTO catalog_local_annotation_ids (annotation_id) VALUES (?)',
    [id.value],
  );

  bool _hasOrdinaryNote(AnnotationId id) =>
      !_isDeviceLocalNote(id) &&
      _database
          .select(
            '''SELECT 1 FROM annotations WHERE id=?1
        UNION ALL SELECT 1 FROM annotation_sync_conflicts WHERE annotation_id=?1
        UNION ALL SELECT 1 FROM annotation_deletions WHERE annotation_id=?1
        UNION ALL SELECT 1 FROM account_annotation_deletions WHERE annotation_id=?1
        LIMIT 1''',
            [id.value],
          )
          .isNotEmpty;

  /// Do not attach a screenshot, a conflict or a note to a guessed page.
  /// An existing annotation ID must belong to this same document.
  bool allowsCatalogAnchor(Annotation note) {
    if (_hasOrdinaryNote(note.id)) return false;
    final id = note.documentId.value;
    if (_database.select(
      'SELECT 1 FROM annotations WHERE id=? AND document_id<>?',
      [note.id.value, id],
    ).isNotEmpty)
      return false;
    bool page(PageId pageId, int? index) => _database
        .select(
          '''SELECT 1 FROM catalog_resources r
      JOIN documents d ON d.id=r.document_id
      JOIN document_pages p ON p.document_id=r.document_id
      WHERE r.document_id=?1 AND p.page_id=?2
      AND (?3 IS NULL OR p.page_index=?3)
      AND (?4 IS NULL OR d.fingerprint IS NULL OR d.fingerprint=?4)''',
          [id, pageId.value, index, note.source?.fingerprint],
        )
        .isNotEmpty;
    if (!page(note.pageId, note.pageIndex)) return false;
    final spread = note.spread;
    return spread == null ||
        (page(spread.left.pageId, spread.left.pageIndex) &&
            page(spread.right.pageId, spread.right.pageIndex));
  }

  bool _isDeviceLocalDocument(DocumentId id) => _database.select(
    'SELECT 1 FROM catalog_resources WHERE document_id=?',
    [id.value],
  ).isNotEmpty;

  bool _isDeviceLocalNote(AnnotationId id) => _database.select(
    'SELECT 1 FROM catalog_local_annotation_ids WHERE annotation_id=?',
    [id.value],
  ).isNotEmpty;

  Annotation _decode(Row row) {
    final style =
        jsonDecode(row['style_json'] as String) as Map<String, Object?>?;
    return Annotation.fromJson({
      'id': row['id'],
      'documentId': row['document_id'],
      'pageId': row['page_id'],
      'publicationId': row['publication_id'],
      'pageIndex': row['page_index'],
      'kind': row['kind'],
      'body': row['body'],
      'title': row['title'],
      'reviewStatus': row['review_status'],
      'deletedAt': row['deleted_at'],
      'source': row['source_json'] == null
          ? null
          : jsonDecode(row['source_json'] as String),
      'region': row['region_left'] == null
          ? null
          : {
              'left': row['region_left'],
              'top': row['region_top'],
              'right': row['region_right'],
              'bottom': row['region_bottom'],
            },
      'style': style,
      'point': style?['point'],
      'spread': style?['spread'],
      'coordinateSpaceVersion': row['coordinate_space_version'],
      'tags': jsonDecode(row['tags_json'] as String),
      'createdAt': row['created_at'],
      'updatedAt': row['updated_at'],
    });
  }
}
