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

  @override
  List<LibraryEntry> get entries {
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
             rp.completed, rp.updated_at AS progress_updated_at
      FROM publications p
      JOIN series s ON s.id = p.series_id
      JOIN publication_documents pd ON pd.publication_id = p.id
      JOIN documents d ON d.id = pd.document_id
      LEFT JOIN document_editions de ON de.document_id=d.id
      LEFT JOIN document_replicas r ON r.id = (
        SELECT r2.id FROM document_replicas r2 WHERE r2.document_id = d.id
        ORDER BY CASE r2.availability WHEN 'available' THEN 0 ELSE 1 END,
                 r2.updated_at DESC LIMIT 1
      )
      LEFT JOIN reading_progress rp ON rp.document_id = d.id
      ORDER BY COALESCE(rp.updated_at, d.created_at) DESC, p.sort_order, p.title COLLATE NOCASE
    ''');
    return [
      for (final row in rows)
        LibraryEntry(
          edition: row['document_edition'] as String?,
          editionIsManual: row['edition_manual'] == 1,
          series: Series(
            id: SeriesId(row['id'] as String),
            title: row['title'] as String,
            sortTitle: row['sort_title'] as String?,
            originalTitle: row['original_title'] as String?,
            author: row['author'] as String?,
            coverUri: _uriOrNull(row['cover_uri'] as String?),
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
            coverUri: _uriOrNull(row['publication_cover'] as String?),
          ),
          document: Document(
            id: DocumentId(row['document_id'] as String),
            format: DocumentFormat.values.byName(row['format'] as String),
            title: row['document_title'] as String?,
            pageCount: row['page_count'] as int,
            preparationError: row['preparation_error'] as String?,
            expectedRemoteSize: row['expected_remote_size'] as int?,
            expectedRemoteRevision: row['expected_remote_revision'] as String?,
            fingerprint: row['fingerprint'] as String?,
            createdAt: DateTime.parse(row['document_created_at'] as String),
            updatedAt: DateTime.parse(row['document_updated_at'] as String),
            pages: _pagesForDocument(row['document_id'] as String),
          ),
          documentPages: _pagesForDocument(row['document_id'] as String),
          replica: row['replica_id'] == null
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
                  updatedAt: DateTime.parse(
                    row['replica_updated_at'] as String,
                  ),
                ),
          progress: row['page_index'] == null
              ? null
              : DocumentProgress(
                  documentId: DocumentId(row['document_id'] as String),
                  pageId: row['page_id'] == null
                      ? null
                      : PageId(row['page_id'] as String),
                  pageIndex: row['page_index'] as int,
                  updatedAt: DateTime.parse(
                    row['progress_updated_at'] as String,
                  ),
                  completed: (row['completed'] as int) == 1,
                ),
        ),
    ];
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
      final entry = data.entry(series);
      _writeEntry(entry, existingSeries: data.seriesId != null);
      beforeCommit();
      _database.execute('COMMIT');
      return RemoteImportResult(entry, created: true);
    } catch (_) {
      _database.execute('ROLLBACK');
      rethrow;
    }
  }

  @override
  void completePreparation(Document document, List<DocumentPage> pages) {
    if (document.pageCount < 1 || pages.length != document.pageCount)
      throw const RemoteImportException('invalidImport');
    _database.execute('BEGIN IMMEDIATE');
    try {
      final pending = _database.select(
        'SELECT id FROM documents WHERE id=? AND page_count=0',
        [document.id.value],
      );
      if (pending.isNotEmpty) {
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
  }

  void _writeEntry(LibraryEntry entry, {bool existingSeries = false}) {
    final publication = entry.publication;
    final document = entry.document;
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
      _database.execute(
        '''INSERT INTO document_replicas
          (id, document_id, source_id, location, kind, availability, fingerprint, cached_at, updated_at)
          VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
          ON CONFLICT(id) DO UPDATE SET location=excluded.location, availability=excluded.availability, updated_at=excluded.updated_at''',
        [
          replica.id.value,
          documentId,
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
    if (entry.progress case final progress?) updateProgress(progress);
  }

  @override
  void updateProgress(DocumentProgress progress) {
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
