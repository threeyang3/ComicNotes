import 'dart:convert';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:sqlite3/sqlite3.dart';

import 'database_schema.dart';

class SqliteLibraryCatalog with ShelfBatchOperations implements LibraryCatalog {
  SqliteLibraryCatalog(Database database) : _database = database {
    migrateComicNotesDatabase(_database);
    _database.execute('PRAGMA foreign_keys = ON');
  }

  final Database _database;

  /// Used by the optional progress sync to schedule an outbound snapshot.
  void Function()? onLocalProgressChanged;
  void Function()? onLocalLibraryChanged;

  @override
  List<LibraryEntry> get entries => _readEntries();

  /// Include mirrors when carrying the library to another sync provider.
  Iterable<LibraryEntry> exportLibraryEntries({bool includeSynced = false}) =>
      _readEntries(forSync: true, includeSynced: includeSynced);

  List<LibraryEntry> _readEntries({
    bool forSync = false,
    bool includeSynced = false,
  }) {
    final originLocations = <String, List<String>>{};
    for (final row in _database.select(
      'SELECT document_id, location FROM library_import_locations ORDER BY location',
    )) {
      originLocations
          .putIfAbsent(row['document_id'] as String, () => [])
          .add(row['location'] as String);
    }
    final rows = _database.select('''
      SELECT s.*, de.label AS document_edition, de.manual AS edition_manual, p.id AS publication_id, p.title AS publication_title,
             p.type AS publication_type, p.number AS publication_number,
             p.sort_order AS publication_sort_order, p.release_date, p.cover_uri AS publication_cover,
             d.id AS document_id, d.format, d.title AS document_title, d.page_count,
             d.created_at AS document_created_at, d.updated_at AS document_updated_at,
             d.preparation_error, d.expected_remote_size, d.expected_remote_revision, d.fingerprint, r.id AS replica_id, r.source_id, r.location AS replica_location,
             r.kind AS replica_kind, r.availability AS replica_availability,
             r.fingerprint AS replica_fingerprint, r.cached_at AS replica_cached_at,
             r.updated_at AS replica_updated_at, rp.page_id, rp.page_index,
             rp.completed, rp.updated_at AS progress_updated_at,
             synced.document_id IS NOT NULL AND COALESCE(r.availability, '') != 'available' AS is_synced_only,
             bu.account_key AS baidu_upload_account_key, bu.fsid AS baidu_upload_fsid
      FROM publications p
      JOIN series s ON s.id = p.series_id
      JOIN publication_documents pd ON pd.publication_id = p.id
      JOIN documents d ON d.id = pd.document_id
      LEFT JOIN document_editions de ON de.document_id=d.id
      LEFT JOIN document_replicas r ON r.id = (
          SELECT r2.id FROM document_replicas r2
          LEFT JOIN library_baidu_uploads upload ON upload.document_id = r2.document_id
          WHERE r2.document_id = d.id
        ORDER BY CASE r2.availability WHEN 'available' THEN 0 ELSE 1 END,
                   CASE WHEN upload.document_id IS NOT NULL
                   THEN CASE r2.kind WHEN 'managedLocal' THEN 0 WHEN 'local' THEN 1 ELSE 2 END
                 ELSE 0 END,
                 r2.updated_at DESC LIMIT 1
      )
      LEFT JOIN reading_progress rp ON rp.document_id = d.id
      LEFT JOIN library_synced_documents synced ON synced.document_id = d.id
      LEFT JOIN library_baidu_uploads bu ON bu.document_id = d.id
      ${forSync && !includeSynced ? 'WHERE synced.document_id IS NULL' : ''}
      ORDER BY COALESCE(rp.updated_at, d.created_at) DESC, p.sort_order, p.title COLLATE NOCASE
    ''');
    return rows.map((row) {
      final documentId = row['document_id'] as String;
      final pages = forSync
          ? const <DocumentPage>[]
          : _pagesForDocument(documentId);
      return LibraryEntry(
        originLocations: List.unmodifiable(
          originLocations[documentId] ?? const <String>[],
        ),
        isSyncedOnly: row['is_synced_only'] == 1,
        baiduUpload: row['baidu_upload_account_key'] == null
            ? null
            : BaiduUploadedReplica(
                accountKey: row['baidu_upload_account_key'] as String,
                fsid: row['baidu_upload_fsid'] as String,
              ),
        edition: row['document_edition'] as String?,
        editionIsManual: row['edition_manual'] == 1,
        series: Series(
          id: SeriesId(row['id'] as String),
          title: row['title'] as String,
          sortTitle: row['sort_title'] as String?,
          originalTitle: row['original_title'] as String?,
          author: row['author'] as String?,
          coverUri: forSync ? null : _uriOrNull(row['cover_uri'] as String?),
          description: row['description'] as String?,
          createdAt: DateTime.parse(row['created_at'] as String),
          updatedAt: DateTime.parse(row['updated_at'] as String),
        ),
        publication: Publication(
          id: PublicationId(row['publication_id'] as String),
          seriesId: SeriesId(row['id'] as String),
          title: row['publication_title'] as String,
          type: PublicationType.values.byName(
            row['publication_type'] as String,
          ),
          number: row['publication_number'] as int?,
          sortOrder: row['publication_sort_order'] as int,
          releaseDate: _dateOrNull(row['release_date'] as String?),
          coverUri: forSync
              ? null
              : _uriOrNull(row['publication_cover'] as String?),
        ),
        document: Document(
          id: DocumentId(documentId),
          format: DocumentFormat.values.byName(row['format'] as String),
          title: row['document_title'] as String?,
          pageCount: row['page_count'] as int,
          preparationError: forSync
              ? null
              : row['preparation_error'] as String?,
          expectedRemoteSize: forSync
              ? null
              : row['expected_remote_size'] as int?,
          expectedRemoteRevision: forSync
              ? null
              : row['expected_remote_revision'] as String?,
          fingerprint: row['fingerprint'] as String?,
          createdAt: DateTime.parse(row['document_created_at'] as String),
          updatedAt: DateTime.parse(row['document_updated_at'] as String),
          pages: pages,
        ),
        documentPages: pages,
        replica: forSync || row['replica_id'] == null
            ? null
            : DocumentReplica(
                id: DocumentReplicaId(row['replica_id'] as String),
                documentId: DocumentId(row['document_id'] as String),
                sourceId: SourceId(row['source_id'] as String),
                locator: SourceLocator(row['replica_location'] as String),
                kind: DocumentReplicaKind.values.byName(
                  row['replica_kind'] as String,
                ),
                availability: DocumentAvailability.values.byName(
                  row['replica_availability'] as String,
                ),
                fingerprint: row['replica_fingerprint'] as String?,
                cachedAt: _dateOrNull(row['replica_cached_at'] as String?),
                updatedAt: DateTime.parse(row['replica_updated_at'] as String),
              ),
        progress: forSync || row['page_index'] == null
            ? null
            : DocumentProgress(
                documentId: DocumentId(row['document_id'] as String),
                pageId: row['page_id'] == null
                    ? null
                    : PageId(row['page_id'] as String),
                pageIndex: row['page_index'] as int,
                updatedAt: DateTime.parse(row['progress_updated_at'] as String),
                completed: (row['completed'] as int) == 1,
              ),
      );
    }).toList();
  }

  @override
  LibraryEntry? findRemote(SourceId sourceId, SourceLocator locator) {
    final rows = _database.select(
      'SELECT DISTINCT document_id FROM document_replicas WHERE source_id = ? AND location = ?',
      [sourceId.value, locator.value],
    );
    final ids = rows.map((r) => DocumentId(r['document_id'] as String)).toSet();
    final matches = entries.where((e) => ids.contains(e.document.id)).toList();
    if (matches.length > 1 || ids.length > 1)
      throw const RemoteImportException('ambiguous');
    if (ids.isNotEmpty && matches.isEmpty)
      throw const RemoteImportException('ambiguous');
    return matches.isEmpty ? null : matches.single;
  }

  @override
  RemoteImportResult importRemote(
    RemoteImport data, {
    required void Function() beforeCommit,
  }) {
    data.validate();
    late final LibraryEntry entry;
    _database.execute('BEGIN IMMEDIATE');
    try {
      final existing = findRemote(data.replica.sourceId, data.replica.locator);
      if (existing != null) {
        if (existing.document.fingerprint != data.document.fingerprint) {
          throw const RemoteImportException('versionChanged');
        }
        beforeCommit();
        _database.execute('COMMIT');
        return RemoteImportResult(existing, created: false);
      }
      final series = data.seriesId == null
          ? Series(
              id: SeriesId(generateUuidV4()),
              title: data.newSeriesTitle!.trim(),
            )
          : entries
                .where((e) => e.series.id == data.seriesId)
                .firstOrNull
                ?.series;
      if (series == null) throw const RemoteImportException('seriesMissing');
      entry = data.entry(series);
      _writeEntry(entry, existingSeries: data.seriesId != null);
      beforeCommit();
      _database.execute('COMMIT');
    } catch (_) {
      _database.execute('ROLLBACK');
      rethrow;
    }
    onLocalLibraryChanged?.call();
    return RemoteImportResult(entry, created: true);
  }

  @override
  void completePreparation(Document document, List<DocumentPage> pages) {
    if (document.pageCount < 1 || pages.length != document.pageCount)
      throw const RemoteImportException('invalidImport');
    var changed = false;
    _database.execute('BEGIN IMMEDIATE');
    try {
      final pending = _database.select(
        'SELECT id FROM documents WHERE id=? AND page_count=0',
        [document.id.value],
      );
      if (pending.isNotEmpty) {
        changed = true;
        _replaceDocumentPages(document.id, pages);
        _database.execute(
          'UPDATE documents SET page_count=?, fingerprint=?, preparation_error=NULL, expected_remote_size=NULL, expected_remote_revision=NULL, updated_at=? WHERE id=?',
          [
            document.pageCount,
            document.fingerprint,
            DateTime.now().toUtc().toIso8601String(),
            document.id.value,
          ],
        );
        _database.execute(
          "UPDATE document_replicas SET fingerprint=? WHERE document_id=? AND kind='remote'",
          [document.fingerprint, document.id.value],
        );
      }
      _database.execute('COMMIT');
    } catch (_) {
      _database.execute('ROLLBACK');
      rethrow;
    }
    if (changed) onLocalLibraryChanged?.call();
  }

  @override
  void setPreparationError(DocumentId id, String? message) => _database.execute(
    'UPDATE documents SET preparation_error=? WHERE id=? AND page_count=0',
    [message, id.value],
  );

  @override
  List<SeriesSummary> get seriesSummaries => summarizeSeries(entries);

  @override
  Series? findSeries(SeriesId id) {
    final row = _database.select('SELECT * FROM series WHERE id = ?', [
      id.value,
    ]).firstOrNull;
    return row == null ? null : _seriesFromRow(row);
  }

  @override
  DocumentId allocateDocumentId() => DocumentId(generateUuidV4());

  @override
  void saveDocumentPages(DocumentId documentId, Iterable<DocumentPage> pages) {
    final incoming = pages.toList();
    final existing = pagesForDocument(documentId);
    if (incoming.length == existing.length &&
        List.generate(incoming.length, (i) => i).every(
          (i) =>
              incoming[i].id == existing[i].id &&
              incoming[i].pageIndex == existing[i].pageIndex &&
              incoming[i].sourceName == existing[i].sourceName &&
              incoming[i].fingerprint == existing[i].fingerprint &&
              jsonEncode(incoming[i].locator.toJson()) ==
                  jsonEncode(existing[i].locator.toJson()),
        ))
      return;
    _database.execute('BEGIN IMMEDIATE');
    try {
      _replaceDocumentPages(documentId, incoming);
      _database.execute('COMMIT');
    } catch (_) {
      _database.execute('ROLLBACK');
      rethrow;
    }
  }

  void _replaceDocumentPages(
    DocumentId documentId,
    Iterable<DocumentPage> pages,
  ) {
    _database.execute('DELETE FROM document_pages WHERE document_id = ?', [
      documentId.value,
    ]);
    for (final page in pages) {
      _database.execute(
        '''INSERT INTO document_pages
        (document_id, page_id, page_index, source_name, fingerprint, locator_json)
        VALUES (?, ?, ?, ?, ?, ?)''',
        [
          documentId.value,
          page.id.value,
          page.pageIndex,
          page.sourceName,
          page.fingerprint,
          jsonEncode(page.locator.toJson()),
        ],
      );
    }
  }

  @override
  List<DocumentPage> pagesForDocument(DocumentId documentId) =>
      _pagesForDocument(documentId.value);

  @override
  Set<SeriesId> get wantToReadSeriesIds => Set.unmodifiable({
    for (final row in _database.select(
      'SELECT series_id FROM want_to_read_series ORDER BY series_id',
    ))
      SeriesId(row['series_id'] as String),
  });

  @override
  void setWantToRead(SeriesId seriesId, bool included) {
    if (included) {
      _database.execute(
        '''INSERT INTO want_to_read_series (series_id)
        SELECT id FROM series WHERE id = ? ON CONFLICT(series_id) DO NOTHING''',
        [seriesId.value],
      );
    } else {
      _database.execute('DELETE FROM want_to_read_series WHERE series_id = ?', [
        seriesId.value,
      ]);
    }
  }

  @override
  List<Shelf> get shelves => [
    for (final row in _database.select(
      'SELECT * FROM shelves ORDER BY sort_order, title COLLATE NOCASE',
    ))
      Shelf(
        id: ShelfId(row['id'] as String),
        title: row['title'] as String,
        sortOrder: row['sort_order'] as int,
        createdAt: DateTime.parse(row['created_at'] as String),
      ),
  ];

  @override
  void saveShelf(Shelf shelf, {SeriesId? initialSeries}) {
    if (initialSeries != null) {
      commitShelfChanges([shelf.id], () {
        saveShelf(shelf);
        setSeriesOnShelf(shelf.id, initialSeries, true);
      });
      return;
    }
    _database.execute(
      '''INSERT INTO shelves (id, title, sort_order, created_at)
      VALUES (?, ?, ?, ?) ON CONFLICT(id) DO UPDATE SET title=excluded.title, sort_order=excluded.sort_order''',
      [
        shelf.id.value,
        shelf.title,
        shelf.sortOrder,
        shelf.createdAt.toUtc().toIso8601String(),
      ],
    );
  }

  @override
  void deleteShelf(ShelfId shelfId) {
    _database.execute('DELETE FROM shelves WHERE id = ?', [shelfId.value]);
  }

  @override
  void commitShelfChanges(Iterable<ShelfId> shelves, void Function() changes) {
    _database.execute('BEGIN IMMEDIATE');
    try {
      changes();
      _database.execute('COMMIT');
    } catch (_) {
      _database.execute('ROLLBACK');
      rethrow;
    }
  }

  @override
  void setSeriesOnShelf(ShelfId shelfId, SeriesId seriesId, bool included) {
    if (included) {
      _database.execute(
        '''INSERT INTO shelf_series (shelf_id, series_id)
        VALUES (?, ?) ON CONFLICT(shelf_id, series_id) DO NOTHING''',
        [shelfId.value, seriesId.value],
      );
    } else {
      _database.execute(
        'DELETE FROM shelf_series WHERE shelf_id = ? AND series_id = ?',
        [shelfId.value, seriesId.value],
      );
    }
  }

  @override
  void setDocumentOnShelf(
    ShelfId shelfId,
    DocumentId documentId,
    bool included,
  ) {
    if (included) {
      _database.execute(
        'INSERT INTO shelf_documents (shelf_id, document_id) VALUES (?, ?) ON CONFLICT DO NOTHING',
        [shelfId.value, documentId.value],
      );
    } else {
      _database.execute(
        'DELETE FROM shelf_documents WHERE shelf_id = ? AND document_id = ?',
        [shelfId.value, documentId.value],
      );
    }
  }

  @override
  Set<DocumentId> excludedFromShelf(ShelfId shelfId) => {
    for (final row in _database.select(
      'SELECT document_id FROM shelf_exclusions WHERE shelf_id=?',
      [shelfId.value],
    ))
      DocumentId(row['document_id'] as String),
  };
  @override
  void setShelfExclusion(
    ShelfId shelfId,
    DocumentId documentId,
    bool excluded,
  ) {
    _database.execute(
      excluded
          ? 'INSERT INTO shelf_exclusions(shelf_id,document_id) VALUES (?,?) ON CONFLICT DO NOTHING'
          : 'DELETE FROM shelf_exclusions WHERE shelf_id=? AND document_id=?',
      [shelfId.value, documentId.value],
    );
  }

  @override
  Set<DocumentId> documentsOnShelf(ShelfId shelfId) => {
    for (final row in _database.select(
      'SELECT document_id FROM shelf_documents WHERE shelf_id = ?',
      [shelfId.value],
    ))
      DocumentId(row['document_id'] as String),
  };

  @override
  List<Series> seriesOnShelf(ShelfId shelfId) => [
    for (final row in _database.select(
      '''SELECT s.* FROM shelf_series ss
          JOIN series s ON s.id = ss.series_id WHERE ss.shelf_id = ?
          ORDER BY ss.sort_order, s.sort_title, s.title COLLATE NOCASE''',
      [shelfId.value],
    ))
      _seriesFromRow(row),
  ];

  static Series _seriesFromRow(Row row) => Series(
    id: SeriesId(row['id'] as String),
    title: row['title'] as String,
    sortTitle: row['sort_title'] as String?,
    originalTitle: row['original_title'] as String?,
    author: row['author'] as String?,
    coverUri: _uriOrNull(row['cover_uri'] as String?),
    description: row['description'] as String?,
    createdAt: DateTime.parse(row['created_at'] as String),
    updatedAt: DateTime.parse(row['updated_at'] as String),
  );

  @override
  void saveDocumentEdition(
    DocumentId id,
    String? edition, {
    bool manual = true,
  }) {
    final label = normalizeDocumentEdition(edition);
    _database.execute(
      'INSERT INTO document_editions(document_id,label,manual) VALUES (?,?,?) ON CONFLICT(document_id) DO UPDATE SET label=excluded.label,manual=excluded.manual WHERE excluded.manual=1 OR document_editions.manual=0',
      [id.value, label, manual ? 1 : 0],
    );
  }

  @override
  void saveSeries(Series series) {
    if (series.title.trim().isEmpty)
      throw ArgumentError('Series title required');
    final prior = _database.select('SELECT * FROM series WHERE id=?', [
      series.id.value,
    ]);
    if (prior.isNotEmpty) {
      final values = {
        'title': series.title.trim(),
        'author': series.author,
        'description': series.description,
        'cover_uri': series.coverUri?.toString(),
      };
      for (final field in values.keys) {
        if (prior.single[field] != values[field]) {
          _database.execute(
            'INSERT OR IGNORE INTO series_field_locks VALUES (?,?)',
            [series.id.value, field],
          );
        }
      }
    }
    _database.execute(
      'UPDATE series SET title=?, author=?, description=?, cover_uri=?, updated_at=? WHERE id=?',
      [
        series.title.trim(),
        series.author,
        series.description,
        series.coverUri?.toString(),
        series.updatedAt.toUtc().toIso8601String(),
        series.id.value,
      ],
    );
  }

  @override
  void movePublication(PublicationId publicationId, Series target) {
    if (target.title.trim().isEmpty)
      throw ArgumentError('Series title required');
    _database.execute('BEGIN IMMEDIATE');
    try {
      if (_database.select('SELECT id FROM publications WHERE id=?', [
        publicationId.value,
      ]).isEmpty) {
        throw StateError('Publication missing');
      }
      _database.execute(
        'INSERT OR IGNORE INTO series (id,title,author,description,created_at,updated_at) VALUES (?,?,?,?,?,?)',
        [
          target.id.value,
          target.title.trim(),
          target.author,
          target.description,
          target.createdAt.toUtc().toIso8601String(),
          target.updatedAt.toUtc().toIso8601String(),
        ],
      );
      _database.execute('UPDATE publications SET series_id=? WHERE id=?', [
        target.id.value,
        publicationId.value,
      ]);
      _database.execute('COMMIT');
    } catch (_) {
      _database.execute('ROLLBACK');
      rethrow;
    }
  }

  @override
  void add(LibraryEntry entry) {
    _database.execute('BEGIN IMMEDIATE');
    try {
      _writeEntry(entry);
      if (entry.edition != null || entry.editionIsManual)
        saveDocumentEdition(
          entry.document.id,
          entry.edition,
          manual: entry.editionIsManual,
        );
      _database.execute('COMMIT');
    } catch (_) {
      _database.execute('ROLLBACK');
      rethrow;
    }
    onLocalLibraryChanged?.call();
  }

  Iterable<DocumentId> exportLibraryDeletions() => [
    for (final row in _database.select(
      'SELECT document_id FROM library_deleted_documents ORDER BY document_id',
    ))
      DocumentId(row['document_id'] as String),
  ];

  void permanentlyDeleteLibraryDocument(DocumentId id) {
    if (mergeLibraryDeletions([id]) > 0) onLocalLibraryChanged?.call();
  }

  /// Publish a verified upload on the existing book. A queued upload can
  /// finish after its book was removed, so require active library membership.
  bool recordBaiduUpload(DocumentId id, BaiduUploadedReplica link) {
    if (!link.isValid) return false;
    _database.execute('BEGIN IMMEDIATE');
    var inserted = false;
    var recorded = false;
    try {
      final row = _database
          .select(
            '''SELECT d.format, d.fingerprint, d.page_count
            FROM documents d WHERE d.id=?
            AND EXISTS (SELECT 1 FROM publication_documents pd WHERE pd.document_id=d.id)''',
            [id.value],
          )
          .firstOrNull;
      if (row != null &&
          canSyncReadingProgress((
            format: row['format'] as String,
            fingerprint: row['fingerprint'] as String? ?? '',
            pageCount: row['page_count'] as int,
          ))) {
        inserted = _insertBaiduUpload(id, link);
        recorded =
            inserted ||
            _database
                .select(
                  '''SELECT 1 FROM library_baidu_uploads
              WHERE document_id=? AND account_key=? AND fsid=?''',
                  [id.value, link.accountKey, link.fsid],
                )
                .isNotEmpty;
      }
      _database.execute('COMMIT');
    } catch (_) {
      _database.execute('ROLLBACK');
      rethrow;
    }
    if (inserted) onLocalLibraryChanged?.call();
    return recorded;
  }

  bool _insertBaiduUpload(DocumentId id, BaiduUploadedReplica link) {
    if (!link.isValid) return false;
    _database.execute(
      'INSERT OR IGNORE INTO library_baidu_uploads VALUES (?, ?, ?)',
      [id.value, link.accountKey, link.fsid],
    );
    return _database.updatedRows > 0;
  }

  static const _baiduUploadReplicaPrefix = 'baidu-upload-';

  /// Updates only the location of an existing, verified remote replica.
  bool relocateBaiduReplica({
    required DocumentReplica previous,
    required Document verified,
    required SourceLocator location,
  }) {
    if (previous.kind != DocumentReplicaKind.remote ||
        previous.documentId != verified.id ||
        !_canMatchDocument(verified) ||
        !location.value.startsWith('file:')) {
      return false;
    }
    final fsid = location.value.substring('file:'.length);
    if (int.tryParse(fsid) == null ||
        !RegExp(r'^[1-9][0-9]{0,18}$').hasMatch(fsid)) {
      return false;
    }
    _database.execute('BEGIN IMMEDIATE');
    var changed = false;
    try {
      _database.execute(
        '''UPDATE document_replicas SET location=?, availability='available', updated_at=?
        WHERE id=? AND document_id=? AND source_id=? AND location=? AND kind='remote'
        AND EXISTS (SELECT 1 FROM publication_documents pd JOIN documents d ON d.id=pd.document_id
          WHERE d.id=? AND d.format=? AND d.fingerprint=? AND d.page_count=?)
        AND NOT EXISTS (SELECT 1 FROM document_replicas r
          WHERE r.source_id=? AND r.location=? AND r.id!=?)''',
        [
          location.value,
          DateTime.now().toUtc().toIso8601String(),
          previous.id.value,
          previous.documentId.value,
          previous.sourceId.value,
          previous.locator.value,
          verified.id.value,
          verified.format.name,
          verified.fingerprint,
          verified.pageCount,
          previous.sourceId.value,
          location.value,
          previous.id.value,
        ],
      );
      changed = _database.updatedRows == 1;
      if (changed &&
          previous.id.value ==
              '$_baiduUploadReplicaPrefix${verified.id.value}') {
        _database.execute(
          '''UPDATE library_baidu_uploads SET fsid=?
          WHERE document_id=? AND 'file:' || fsid=?''',
          [fsid, verified.id.value, previous.locator.value],
        );
      }
      _database.execute('COMMIT');
    } catch (_) {
      _database.execute('ROLLBACK');
      rethrow;
    }
    if (changed) onLocalLibraryChanged?.call();
    return changed;
  }

  /// Build local replica registrations using this device's connected accounts.
  /// A snapshot carries no usable credential or device-specific source ID.
  int reconcileBaiduUploads(Map<String, SourceId> connectedAccounts) {
    _database.execute('BEGIN IMMEDIATE');
    try {
      final wanted = <String, DocumentReplica>{};
      for (final row in _database.select('''
        SELECT bu.*, d.fingerprint FROM library_baidu_uploads bu
        JOIN documents d ON d.id=bu.document_id
        WHERE EXISTS (SELECT 1 FROM publication_documents pd WHERE pd.document_id=d.id)
      ''')) {
        final accountKey = row['account_key'] as String;
        final source = connectedAccounts[accountKey];
        final link = BaiduUploadedReplica(
          accountKey: accountKey,
          fsid: row['fsid'] as String,
        );
        if (source == null || !link.isValid) continue;
        final documentId = row['document_id'] as String;
        final id = '$_baiduUploadReplicaPrefix$documentId';
        wanted[id] = DocumentReplica(
          id: DocumentReplicaId(id),
          documentId: DocumentId(documentId),
          sourceId: source,
          locator: SourceLocator('file:${link.fsid}'),
          kind: DocumentReplicaKind.remote,
          fingerprint: row['fingerprint'] as String?,
        );
      }
      var changed = 0;
      for (final row in _database.select(
        'SELECT * FROM document_replicas WHERE id GLOB ?',
        ['$_baiduUploadReplicaPrefix*'],
      )) {
        final id = row['id'] as String;
        final replica = wanted[id];
        if (replica != null &&
            replica.sourceId.value == row['source_id'] &&
            replica.location == row['location']) {
          wanted.remove(id);
        } else {
          _database.execute('DELETE FROM document_replicas WHERE id=?', [id]);
          changed++;
        }
      }
      for (final replica in wanted.values) {
        final existing = _database.select(
          'SELECT 1 FROM document_replicas WHERE source_id=? AND location=?',
          [replica.sourceId.value, replica.location],
        );
        // A manually registered copy already owns this locator. Do not replace
        // its identity or create a second entry for one file.
        if (existing.isNotEmpty) continue;
        _writeReplica(replica);
        changed++;
      }
      _database.execute('COMMIT');
      return changed;
    } catch (_) {
      _database.execute('ROLLBACK');
      rethrow;
    }
  }

  /// Remove library membership and remember every known identity for this
  /// record. The document and its pages stay available for existing notes.
  int mergeLibraryDeletions(Iterable<DocumentId> ids) {
    _database.execute('BEGIN IMMEDIATE');
    try {
      var changed = 0;
      for (final id in ids) {
        if (_libraryRecordDeleted(id)) continue;
        final related = _database.select(
          '''WITH RECURSIVE related(id) AS (
            VALUES (?)
            UNION
            SELECT CASE WHEN a.peer_document_id=r.id THEN a.document_id ELSE a.peer_document_id END
            FROM library_synced_aliases a JOIN related r
            ON a.peer_document_id=r.id OR a.document_id=r.id
          ) SELECT id FROM related''',
          [id.value],
        );
        for (final row in related) {
          final value = row['id'] as String;
          _database.execute(
            'INSERT OR IGNORE INTO library_deleted_documents VALUES (?)',
            [value],
          );
          if (_database.updatedRows == 0) continue;
          changed++;
          _database.execute(
            'DELETE FROM publication_documents WHERE document_id=?',
            [value],
          );
          _database.execute(
            'DELETE FROM library_import_locations WHERE document_id=?',
            [value],
          );
          _database.execute(
            'DELETE FROM library_baidu_uploads WHERE document_id=?',
            [value],
          );
          // Free the provider's unique source/location for an explicit
          // reimport. Managed and original files are never touched here.
          _database.execute(
            "DELETE FROM document_replicas WHERE document_id=? AND kind='remote'",
            [value],
          );
        }
      }
      _database.execute('COMMIT');
      return changed;
    } catch (_) {
      _database.execute('ROLLBACK');
      rethrow;
    }
  }

  bool _libraryRecordDeleted(DocumentId id) => _database.select(
    'SELECT 1 FROM library_deleted_documents WHERE document_id=?',
    [id.value],
  ).isNotEmpty;

  /// Materialize records without granting file access. Imports already owned
  /// by this device keep their metadata and replicas.
  int mergeLibraryEntries(Iterable<LibraryEntry> incoming) {
    _database.execute('BEGIN IMMEDIATE');
    try {
      var changed = 0;
      for (final entry in incoming) {
        final document = entry.document;
        if (document.pageCount < 0 || _libraryRecordDeleted(document.id))
          continue;
        final exact = _database
            .select(
              '''SELECT d.*, synced.document_id IS NOT NULL AS synced
          FROM documents d LEFT JOIN library_synced_documents synced
          ON synced.document_id = d.id WHERE d.id = ?''',
              [document.id.value],
            )
            .firstOrNull;
        if (exact != null) {
          if (!_compatibleSyncDocument(exact, document)) continue;
          var enriched = false;
          if (exact['synced'] == 1 &&
              (exact['page_count'] == 0 && document.pageCount > 0 ||
                  exact['fingerprint'] == null &&
                      document.fingerprint != null)) {
            _database.execute(
              'UPDATE documents SET page_count = MAX(page_count, ?), fingerprint = COALESCE(fingerprint, ?), updated_at = ? WHERE id = ?',
              [
                document.pageCount,
                document.fingerprint,
                document.updatedAt.toUtc().toIso8601String(),
                document.id.value,
              ],
            );
            enriched = true;
          }
          final linked = _mergeBaiduUpload(document.id, entry);
          if (_recordOrigins(document.id, entry.originLocations) ||
              enriched ||
              linked) {
            changed++;
          }
          continue;
        }
        final equivalent = _equivalentLibraryDocument(document);
        if (equivalent != null) {
          _database.execute(
            'INSERT OR IGNORE INTO library_synced_aliases VALUES (?, ?)',
            [document.id.value, equivalent.value],
          );
          final linked = _mergeBaiduUpload(equivalent, entry);
          if (_recordOrigins(equivalent, entry.originLocations) || linked) {
            changed++;
          }
          continue;
        }
        _insertSyncedEntry(entry);
        _mergeBaiduUpload(document.id, entry);
        changed++;
      }
      _database.execute('COMMIT');
      return changed;
    } catch (_) {
      _database.execute('ROLLBACK');
      rethrow;
    }
  }

  bool _mergeBaiduUpload(DocumentId id, LibraryEntry entry) {
    final link = entry.baiduUpload;
    return link != null &&
        _canMatchDocument(entry.document) &&
        _insertBaiduUpload(id, link);
  }

  static bool _compatibleSyncDocument(Row known, Document incoming) =>
      known['format'] == incoming.format.name &&
      (known['fingerprint'] == null ||
          incoming.fingerprint == null ||
          known['fingerprint'] == incoming.fingerprint) &&
      (known['page_count'] == 0 ||
          incoming.pageCount == 0 ||
          known['page_count'] == incoming.pageCount);

  DocumentId? _equivalentLibraryDocument(Document document) {
    if (!_canMatchDocument(document)) return null;
    final alias = _database
        .select(
          '''SELECT d.id FROM library_synced_aliases a JOIN documents d ON d.id=a.document_id
      WHERE a.peer_document_id=? AND d.format=? AND d.fingerprint=? AND d.page_count=?''',
          [
            document.id.value,
            document.format.name,
            document.fingerprint,
            document.pageCount,
          ],
        )
        .firstOrNull;
    if (alias != null) return DocumentId(alias['id'] as String);
    final candidates = _database.select(
      '''SELECT d.id FROM documents d WHERE format=? AND fingerprint=? AND page_count=?
      AND EXISTS (SELECT 1 FROM publication_documents pd WHERE pd.document_id=d.id)
      LIMIT 2''',
      [document.format.name, document.fingerprint, document.pageCount],
    );
    return candidates.length == 1
        ? DocumentId(candidates.single['id'] as String)
        : null;
  }

  static bool _canMatchDocument(Document document) =>
      document.fingerprint != null &&
      canSyncReadingProgress((
        format: document.format.name,
        fingerprint: document.fingerprint!,
        pageCount: document.pageCount,
      ));

  void _insertSyncedEntry(LibraryEntry entry) {
    final series = entry.series;
    final publication = entry.publication;
    final document = entry.document;
    final created = series.createdAt.toUtc().toIso8601String();
    final knownSeries = _database.select(
      'SELECT created_at FROM series WHERE id=?',
      [series.id.value],
    ).firstOrNull;
    // Existing rows win. The creation time distinguishes legacy series IDs
    // that were assigned independently and happen to have the same value.
    final seriesId = knownSeries == null || knownSeries['created_at'] == created
        ? series.id.value
        : _mirrorId('series', [series.id.value, created]);
    _database.execute(
      '''INSERT OR IGNORE INTO series
      (id, title, sort_title, original_title, author, description, created_at, updated_at)
      VALUES (?, ?, ?, ?, ?, ?, ?, ?)''',
      [
        seriesId,
        series.title,
        series.sortTitle,
        series.originalTitle,
        series.author,
        series.description,
        created,
        series.updatedAt.toUtc().toIso8601String(),
      ],
    );
    final knownPublication = _database.select(
      'SELECT series_id FROM publications WHERE id=?',
      [publication.id.value],
    ).firstOrNull;
    final publicationId =
        knownPublication == null || knownPublication['series_id'] == seriesId
        ? publication.id.value
        : _mirrorId('publication', [publication.id.value, seriesId]);
    _database.execute(
      '''INSERT OR IGNORE INTO publications
      (id, series_id, type, title, sort_order, number, release_date)
      VALUES (?, ?, ?, ?, ?, ?, ?)''',
      [
        publicationId,
        seriesId,
        publication.type.name,
        publication.title,
        publication.sortOrder,
        publication.number,
        publication.releaseDate?.toUtc().toIso8601String(),
      ],
    );
    _database.execute(
      '''INSERT INTO documents (id, format, title, page_count, fingerprint, created_at, updated_at)
      VALUES (?, ?, ?, ?, ?, ?, ?)''',
      [
        document.id.value,
        document.format.name,
        document.title ?? publication.title,
        document.pageCount,
        document.fingerprint,
        document.createdAt.toUtc().toIso8601String(),
        document.updatedAt.toUtc().toIso8601String(),
      ],
    );
    _database.execute('INSERT INTO publication_documents VALUES (?, ?, 0)', [
      publicationId,
      document.id.value,
    ]);
    _database.execute('INSERT INTO library_synced_documents VALUES (?)', [
      document.id.value,
    ]);
    if (entry.edition != null || entry.editionIsManual) {
      saveDocumentEdition(
        document.id,
        entry.edition,
        manual: entry.editionIsManual,
      );
    }
    _recordOrigins(document.id, entry.originLocations);
  }

  static String _mirrorId(String type, List<String> parts) =>
      'sync-$type-${base64Url.encode(utf8.encode(jsonEncode(parts)))}';

  bool _recordOrigins(DocumentId documentId, Iterable<String> locations) {
    var changed = false;
    for (final location in locations) {
      if (location.isEmpty || location.contains('\u0000')) continue;
      _database.execute(
        'INSERT OR IGNORE INTO library_import_locations VALUES (?, ?)',
        [documentId.value, location],
      );
      changed |= _database.updatedRows > 0;
    }
    return changed;
  }

  /// Attach a locally selected, verified edition to an existing record. Use
  /// [target] when relinking a specific book, including a detached local import.
  DocumentId? attachSyncedLocalFile(
    LibraryEntry imported, {
    DocumentId? target,
  }) {
    final document = imported.document;
    final replica = imported.replica;
    final pages = imported.documentPages.isEmpty
        ? document.pages
        : imported.documentPages;
    if (replica == null ||
        replica.sourceId != const SourceId('local') ||
        replica.kind == DocumentReplicaKind.remote ||
        replica.availability != DocumentAvailability.available ||
        replica.documentId != document.id ||
        pages.length != document.pageCount ||
        !_canMatchDocument(document)) {
      return null;
    }

    late final DocumentId id;
    _database.execute('BEGIN IMMEDIATE');
    try {
      final candidates = _database.select(
        '''SELECT d.id FROM documents d WHERE d.format=? AND d.fingerprint=? AND d.page_count=?
        AND EXISTS (SELECT 1 FROM publication_documents pd WHERE pd.document_id=d.id)
        ${target == null ? 'AND EXISTS (SELECT 1 FROM library_synced_documents s WHERE s.document_id=d.id)' : 'AND d.id=?'}
        LIMIT 2''',
        [
          document.format.name,
          document.fingerprint,
          document.pageCount,
          if (target != null) target.value,
        ],
      );
      if (candidates.length != 1) {
        _database.execute('COMMIT');
        return null;
      }
      id = DocumentId(candidates.single['id'] as String);
      if (_pagesForDocument(id.value).isEmpty) {
        _replaceDocumentPages(id, pages);
        _database.execute(
          '''UPDATE reading_progress SET page_id = (
            SELECT dp.page_id FROM document_pages dp
            WHERE dp.document_id=reading_progress.document_id AND dp.page_index=reading_progress.page_index
          ) WHERE document_id=? AND page_id IS NULL''',
          [id.value],
        );
      }
      _writeReplica(
        DocumentReplica(
          id: DocumentReplicaId(generateUuidV4()),
          documentId: id,
          sourceId: replica.sourceId,
          locator: replica.locator,
          kind: replica.kind,
          fingerprint: document.fingerprint,
          updatedAt: replica.updatedAt,
        ),
      );
      _recordOrigins(
        id,
        imported.originLocations.isEmpty
            ? [replica.location]
            : imported.originLocations,
      );
      _database.execute(
        'DELETE FROM library_synced_documents WHERE document_id=?',
        [id.value],
      );
      _database.execute('COMMIT');
    } catch (_) {
      _database.execute('ROLLBACK');
      rethrow;
    }
    onLocalLibraryChanged?.call();
    return id;
  }

  void _writeEntry(LibraryEntry entry, {bool existingSeries = false}) {
    final publication = entry.publication;
    final document = entry.document;
    if (_libraryRecordDeleted(document.id)) {
      throw StateError('A deleted library identity cannot be reused');
    }
    if (document.pageCount < 0 ||
        (document.pageCount == 0 &&
            entry.replica?.kind != DocumentReplicaKind.remote)) {
      throw ArgumentError(
        'A readable document is required when adding a library entry',
      );
    }
    final importedAt = document.createdAt.toUtc().toIso8601String();
    final id = publication.id.value;
    final documentId = document.id.value;
    if (!existingSeries)
      _database.execute(
        '''INSERT INTO series
        (id, title, author, cover_uri, description, created_at, updated_at)
        VALUES (?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(id) DO UPDATE SET title=excluded.title, author=excluded.author,
          cover_uri=excluded.cover_uri, description=excluded.description, updated_at=excluded.updated_at''',
        [
          entry.series.id.value,
          entry.series.title,
          entry.series.author,
          entry.series.coverUri?.toString(),
          entry.series.description,
          entry.series.createdAt.toUtc().toIso8601String(),
          entry.series.updatedAt.toUtc().toIso8601String(),
        ],
      );
    _database.execute(
      '''INSERT INTO publications
        (id, series_id, type, title, sort_order, number, release_date, cover_uri)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(id) DO UPDATE SET series_id=excluded.series_id, type=excluded.type,
          title=excluded.title, sort_order=excluded.sort_order, number=excluded.number,
          release_date=excluded.release_date, cover_uri=excluded.cover_uri''',
      [
        id,
        publication.seriesId.value,
        publication.type.name,
        publication.title,
        publication.sortOrder,
        publication.number,
        publication.releaseDate?.toUtc().toIso8601String(),
        publication.coverUri?.toString(),
      ],
    );
    _database.execute(
      '''INSERT INTO documents
        (id, format, title, page_count, fingerprint, created_at, updated_at, preparation_error, expected_remote_size, expected_remote_revision)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(id) DO UPDATE SET format=excluded.format, title=excluded.title,
          page_count=excluded.page_count,
          fingerprint=COALESCE(excluded.fingerprint, documents.fingerprint),
          updated_at=excluded.updated_at''',
      [
        documentId,
        document.format.name,
        document.title ?? publication.title,
        document.pageCount,
        document.fingerprint,
        importedAt,
        document.updatedAt.toUtc().toIso8601String(),
        document.preparationError,
        document.expectedRemoteSize,
        document.expectedRemoteRevision,
      ],
    );
    _database.execute(
      '''INSERT INTO publication_documents (publication_id, document_id)
        VALUES (?, ?) ON CONFLICT(publication_id, document_id) DO NOTHING''',
      [id, documentId],
    );
    final pages = entry.documentPages.isNotEmpty
        ? entry.documentPages
        : document.pages;
    if (pages.isNotEmpty) {
      _replaceDocumentPages(DocumentId(documentId), pages);
    }
    if (entry.replica case final replica?) {
      _writeReplica(replica, documentId: document.id);
      if (entry.originLocations.isEmpty &&
          !replica.id.value.startsWith('offline-')) {
        _recordOrigins(document.id, [replica.location]);
      }
    }
    _recordOrigins(document.id, entry.originLocations);
    if (entry.progress case final progress?) updateProgress(progress);
  }

  void _writeReplica(DocumentReplica replica, {DocumentId? documentId}) {
    _database.execute(
      '''INSERT INTO document_replicas
        (id, document_id, source_id, location, kind, availability, fingerprint, cached_at, updated_at)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(id) DO UPDATE SET location=excluded.location, availability=excluded.availability, updated_at=excluded.updated_at''',
      [
        replica.id.value,
        (documentId ?? replica.documentId).value,
        replica.sourceId.value,
        replica.location,
        replica.kind.name,
        replica.availability.name,
        replica.fingerprint,
        replica.cachedAt?.toUtc().toIso8601String(),
        replica.updatedAt.toUtc().toIso8601String(),
      ],
    );
  }

  @override
  void updateProgress(DocumentProgress progress) {
    _writeProgress(progress);
    onLocalProgressChanged?.call();
  }

  void _writeProgress(DocumentProgress progress) {
    _database.execute(
      '''INSERT INTO reading_progress (document_id, page_id, page_index, updated_at, completed)
      VALUES (?, ?, ?, ?, ?)
      ON CONFLICT(document_id) DO UPDATE SET page_id=excluded.page_id,
        page_index=excluded.page_index, updated_at=excluded.updated_at, completed=excluded.completed''',
      [
        progress.documentId.value,
        progress.pageId?.value,
        progress.pageIndex,
        progress.updatedAt.toUtc().toIso8601String(),
        progress.completed ? 1 : 0,
      ],
    );
  }

  /// Uses the stored content signature and page count, independent of each
  /// installation's document IDs and the paths used to import a comic.
  Map<ProgressSyncIdentity, ProgressSyncValue> exportReadingProgress() {
    return {
      for (final entry in _progressSyncRows().entries)
        if (entry.value case {
          'page_index': final int index,
          'completed': final int completed,
          'updated_at': final String time,
        })
          if (index >= 0 && index < entry.key.pageCount)
            entry.key: (
              pageIndex: index,
              completed: completed == 1,
              updatedAt: DateTime.parse(time),
            ),
    };
  }

  int mergeReadingProgress(
    Map<ProgressSyncIdentity, ProgressSyncValue> incoming,
  ) {
    if (incoming.isEmpty) return 0;
    _database.execute('BEGIN IMMEDIATE');
    try {
      var changed = 0;
      for (final entry in _progressSyncRows().entries) {
        final value = incoming[entry.key];
        if (value == null ||
            value.pageIndex < 0 ||
            value.pageIndex >= entry.key.pageCount) {
          continue;
        }
        final current = _dateOrNull(entry.value['updated_at'] as String?);
        if (current != null && !value.updatedAt.isAfter(current)) continue;
        final id = entry.value['id'] as String;
        final pages = _database.select(
          'SELECT page_id FROM document_pages WHERE document_id=? AND page_index=?',
          [id, value.pageIndex],
        );
        _writeProgress(
          DocumentProgress(
            documentId: DocumentId(id),
            pageId: pages.isEmpty
                ? null
                : PageId(pages.single['page_id'] as String),
            pageIndex: value.pageIndex,
            updatedAt: value.updatedAt,
            completed: value.completed,
          ),
        );
        changed++;
      }
      _database.execute('COMMIT');
      return changed;
    } catch (_) {
      _database.execute('ROLLBACK');
      rethrow;
    }
  }

  Map<ProgressSyncIdentity, Row> _progressSyncRows() {
    final unique = <ProgressSyncIdentity, Row>{};
    final duplicates = <ProgressSyncIdentity>{};
    for (final row in _database.select('''
      SELECT d.id, d.format, d.fingerprint, d.page_count,
             rp.page_index, rp.completed, rp.updated_at
      FROM documents d LEFT JOIN reading_progress rp ON rp.document_id=d.id
      WHERE d.page_count > 0 AND d.fingerprint IS NOT NULL
        AND EXISTS (SELECT 1 FROM publication_documents pd WHERE pd.document_id=d.id)
    ''')) {
      final key = (
        format: row['format'] as String,
        fingerprint: row['fingerprint'] as String,
        pageCount: row['page_count'] as int,
      );
      if (!canSyncReadingProgress(key)) continue;
      if (unique.containsKey(key)) duplicates.add(key);
      unique[key] = row;
    }
    for (final key in duplicates) {
      unique.remove(key);
    }
    return unique;
  }

  void close() => _database.dispose();

  static Uri? _uriOrNull(String? value) =>
      value == null ? null : Uri.tryParse(value);
  static DateTime? _dateOrNull(String? value) =>
      value == null ? null : DateTime.tryParse(value);

  List<DocumentPage> _pagesForDocument(String documentId) => [
    for (final row in _database.select(
      '''SELECT * FROM document_pages WHERE document_id = ?
      AND locator_json IS NOT NULL ORDER BY page_index''',
      [documentId],
    ))
      DocumentPage(
        id: PageId(row['page_id'] as String),
        pageIndex: row['page_index'] as int,
        sourceName: row['source_name'] as String,
        fingerprint: row['fingerprint'] as String?,
        locator: SourcePageLocator.fromJson(
          Map<String, Object?>.from(
            jsonDecode(row['locator_json'] as String) as Map,
          ),
        ),
      ),
  ];
}

typedef ProgressSyncIdentity = ({
  String format,
  String fingerprint,
  int pageCount,
});
typedef ProgressSyncValue = ({
  int pageIndex,
  bool completed,
  DateTime updatedAt,
});

final _sha256Hex = RegExp(r'^[a-f0-9]{64}$');

bool canSyncReadingProgress(ProgressSyncIdentity identity) {
  if (identity.pageCount <= 0) return false;
  final prefix = switch (identity.format) {
    'cbz' => '',
    'epub' => 'epub-v1:',
    'mobi' => 'mobi-sha256:',
    'pdf' => 'pdf-sha256:',
    _ => null,
  };
  // Sampled remote PDF fingerprints cannot establish that the middle pages
  // agree. A full-file fingerprint or ordered archive page signature can.
  return prefix != null &&
      identity.fingerprint.startsWith(prefix) &&
      _sha256Hex.hasMatch(identity.fingerprint.substring(prefix.length));
}
