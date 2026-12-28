import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:isolate';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart'
    show
        SourceEntryKind,
        SourceStat,
        isPortableQuarkPinVerifier,
        quarkLocalAuthProfileId;
import 'package:crypto/crypto.dart';
import 'package:sqlite3/sqlite3.dart';

import 'database_schema.dart';
import 'personal_data_store.dart';
import 'editorial_model.dart';
import 'library_chapter_directory.dart';
import 'library_remote_reference.dart';
import 'library_remote_relocation.dart';
import 'library_browse_observer.dart';
import 'sqlite_library_organization.dart';
import 'sqlite_translation_store.dart';
import 'sqlite_vocabulary_store.dart';
import 'sqlite_catalog_store.dart';
import 'catalog_sync_scope.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

part 'sqlite_editorial_catalog.dart';
part 'sqlite_series_batch.dart';
part 'library_sync_revision.dart';
part 'account_library_rows.dart';
part 'sqlite_empty_library_import.dart';
part 'sqlite_staged_library.dart';
part 'sqlite_staged_commit.dart';
part 'sqlite_staged_merge.dart';

typedef _RemoteVersionKey = ({
  String provider,
  String accountId,
  String fileId,
  int size,
  String revision,
});

typedef ManagedComicArchive = ({
  String id,
  String seriesId,
  String series,
  String title,
  String filename,
  int pageCount,
  int? localPage,
  DateTime? lastRead,
  String path,
  String fingerprint,
});

class SqliteLibraryCatalog
    with ShelfBatchOperations, _SqliteSeriesBatch
    implements
        LibraryCatalog,
        LibrarySummaryQueries,
        LibraryDocumentAliases,
        DocumentChapterCacheStore,
        LibraryRemarksStore {
  SqliteLibraryCatalog(
    Database database, {
    SqlitePersonalDataStore? personalData,
  }) : _database = database,
       _personalData = personalData {
    migrateComicNotesDatabase(_database);
    _database.execute('PRAGMA foreign_keys = ON');
  }

  final Database _database;
  final SqlitePersonalDataStore? _personalData;

  late final _LibrarySyncTracker _syncTracker = _LibrarySyncTracker(_database);

  /// Capture before an asynchronous exchange. Null disables reuse while
  /// this connection is in a transaction or cannot install its local tracker.
  LibrarySyncRevision? get librarySyncRevision => _syncTracker.read();

  AccountLibraryRows readAccountRows() => AccountLibraryRows._(_database);

  ({Set<String> documents, Set<String> series, Set<String> publications})
  accountMembership(Set<SeriesId> hidden, Set<String> removed) =>
      AccountLibraryRows._membership(_database, hidden, removed);

  /// A background reader must open its own read-only connection. In-memory
  /// and anonymous temporary databases cannot be reopened from another isolate.
  String? get librarySyncFile {
    final path =
        _database
                .select('PRAGMA database_list')
                .firstWhere((row) => row['name'] == 'main')['file']
            as String?;
    return path == null || path.isEmpty ? null : path;
  }

  /// Subscribe only while a collection view needs a reusable browse snapshot.
  LibraryBrowseObserver observeBrowseChanges(void Function() onChanged) =>
      LibraryBrowseObserver(_database, onChanged);

  LibraryBrowseObserver observeSeriesChanges(
    SeriesId series,
    void Function() onChanged,
  ) {
    final row = _database
        .select(
          '''SELECT series.rowid AS series_rowid, series.revision AS series_revision,
                shelf.revision AS shelf_revision
           FROM shelf_browse_revision shelf
           LEFT JOIN series_browse_revisions series ON series.series_id=?
           WHERE shelf.singleton=1''',
          [series.value],
        )
        .single;
    return LibraryBrowseObserver(
      _database,
      onChanged,
      seriesRowId: row['series_rowid'] as int?,
      seriesStamp: row['series_revision'] as int?,
      shelfStamp: row['shelf_revision'] as int,
    );
  }

  late final _sourceMetadataActor = 'file-metadata-${generateUuidV4()}';
  late final organization = SqliteLibraryOrganization(_database);
  late final remarkOrganization = SqliteLibraryOrganization.remarks(_database);

  /// Created only when the reader explicitly opens its translation panel.
  late final translations = SqliteTranslationStore(
    _database,
    personalData: _personalData,
  );
  late final vocabulary = SqliteVocabularyStore(
    _database,
    personalData: _personalData,
  );
  late final onlineCatalogs = SqliteCatalogStore(
    _database,
    onLibraryChanged: organizationDidChange,
  );
  final _organizationChanges = StreamController<void>.broadcast(sync: true);
  Stream<void> get organizationChanges => _organizationChanges.stream;
  final _chapterDirectoryChanges = StreamController<void>.broadcast(sync: true);
  Stream<void> get chapterDirectoryChanges => _chapterDirectoryChanges.stream;
  int _organizationDepth = 0;
  bool _pendingOrganizationChange = false;
  bool _pendingChapterDirectoryChange = false;
  final _pendingNewSeries = <Series>[];

  /// A batch of existing UI and Agent writers can share this transaction.
  T commitOrganizationChanges<T>(T Function() changes, {bool notify = true}) {
    final savepoint = 'catalog_organization_$_organizationDepth';
    final pendingBefore = _pendingOrganizationChange;
    final pendingChaptersBefore = _pendingChapterDirectoryChange;
    final newSeriesBefore = _pendingNewSeries.length;
    _database.execute('SAVEPOINT $savepoint');
    _organizationDepth++;
    late final T result;
    try {
      result = changes();
      _database.execute('RELEASE $savepoint');
      if (notify) _pendingOrganizationChange = true;
    } catch (_) {
      _database.execute('ROLLBACK TO $savepoint');
      _database.execute('RELEASE $savepoint');
      _pendingOrganizationChange = pendingBefore;
      _pendingChapterDirectoryChange = pendingChaptersBefore;
      _pendingNewSeries.length = newSeriesBefore;
      rethrow;
    } finally {
      _organizationDepth--;
    }
    if (_organizationDepth == 0 && _pendingOrganizationChange) {
      _pendingOrganizationChange = false;
      final newSeries = List<Series>.of(_pendingNewSeries);
      _pendingNewSeries.clear();
      organizationDidChange();
      for (final series in newSeries) {
        _reportNewSeries(series);
      }
    }
    if (_organizationDepth == 0 && _pendingChapterDirectoryChange) {
      _pendingChapterDirectoryChange = false;
      chapterDirectoryDidChange();
    }
    return result;
  }

  void organizationDidChange() {
    if (_organizationDepth != 0) {
      _pendingOrganizationChange = true;
      return;
    }
    _notifyAfterCommit(() => _organizationChanges.add(null));
    _notifyAfterCommit(() => onLocalLibraryChanged?.call());
  }

  void organizationDidMerge() =>
      _notifyAfterCommit(() => _organizationChanges.add(null));

  static void _notifyAfterCommit(void Function() notify) {
    try {
      notify();
    } catch (error, stack) {
      // Persistence already succeeded. Keep each observer independent so a
      // failed follow-up cannot trigger file cleanup or skip later observers.
      developer.log(
        'Library observer failed after a committed change',
        name: 'comicnotes_database',
        error: error,
        stackTrace: stack,
      );
    }
  }

  @override
  String remarkFor(LibraryRemarkTarget target) {
    final (table, identity) = _remarkTable(target);
    return _database.select('SELECT body FROM $table WHERE $identity=?', [
              target.id,
            ]).firstOrNull?['body']
            as String? ??
        '';
  }

  @override
  void saveRemark(
    LibraryRemarkTarget target,
    String text, {
    String? expectedText,
  }) {
    final value = normalizeLibraryRemark(text);
    final (table, identity) = _remarkTable(target);
    final parent = target.kind == LibraryRemarkKind.series
        ? 'series'
        : 'publications';
    commitOrganizationChanges(() {
      if (_database.select('SELECT id FROM $parent WHERE id=?', [
        target.id,
      ]).isEmpty) {
        throw StateError(tr('此作品已不在书库中。'));
      }
      if (expectedText != null && expectedText != remarkFor(target)) {
        throw StateError(tr('备注已在其他位置更新，请重新打开后编辑。'));
      }
      _database.execute(
        'INSERT INTO $table($identity,body) VALUES (?,?) '
        'ON CONFLICT($identity) DO UPDATE SET body=excluded.body',
        [target.id, value],
      );
    });
  }

  static (String, String) _remarkTable(LibraryRemarkTarget target) =>
      switch (target.kind) {
        LibraryRemarkKind.series => ('series_remarks', 'series_id'),
        LibraryRemarkKind.publication => (
          'publication_remarks',
          'publication_id',
        ),
      };

  Map<String, String> organizationDocumentAliases() => {
    for (final row in _database.select(
      'SELECT peer_document_id, document_id FROM library_synced_aliases',
    ))
      row['peer_document_id'] as String: row['document_id'] as String,
  };

  /// Resolves only a previously verified alias for semantic EPUB reading data.
  /// The caller retains its original sync identity; this proof is for local
  /// presentation and edits, never for matching by title or fingerprint alone.
  DocumentId? lookupReadingDataAlias(
    DocumentId peerDocument,
    String fingerprint,
  ) {
    if (!_readingDataFingerprint.hasMatch(fingerprint)) return null;
    final match = _database
        .select(
          '''SELECT d.id FROM library_synced_aliases a
      JOIN documents d ON d.id=a.document_id
      WHERE a.peer_document_id=? AND d.format='epub' AND d.fingerprint=?
        AND NOT EXISTS (SELECT 1 FROM documents WHERE id=a.peer_document_id)
        AND EXISTS (SELECT 1 FROM publication_documents WHERE document_id=d.id)
        AND NOT EXISTS (SELECT 1 FROM catalog_resources
          WHERE document_id IN (a.peer_document_id,d.id))''',
          [peerDocument.value, fingerprint],
        )
        .firstOrNull;
    return match == null ? null : DocumentId(match['id'] as String);
  }

  static final _readingDataFingerprint = RegExp(r'^epub-text-v1:[a-f0-9]{64}$');

  @override
  DocumentId? lookupDocumentAlias(DocumentId peerDocument) {
    final match = _database
        .select(
          '''SELECT d.id, d.format, d.fingerprint, d.page_count
      FROM library_synced_aliases a JOIN documents d ON d.id = a.document_id
      WHERE a.peer_document_id = ?
        AND NOT EXISTS (SELECT 1 FROM documents WHERE id = a.peer_document_id)''',
          [peerDocument.value],
        )
        .firstOrNull;
    if (match == null ||
        !canSyncReadingProgress((
          format: match['format'] as String,
          fingerprint: match['fingerprint'] as String? ?? '',
          pageCount: match['page_count'] as int,
        ))) {
      return null;
    }
    return DocumentId(match['id'] as String);
  }

  /// Used by the optional progress sync to schedule an outbound snapshot.
  void Function()? onLocalProgressChanged;
  void Function()? onCatalogProgressChanged;
  void Function()? onLocalLibraryChanged;

  /// Reports newly imported local series after the outer transaction commits.
  void Function(Series)? onNewSeriesImported;

  void _reportNewSeries(Series series) =>
      _notifyAfterCommit(() => onNewSeriesImported?.call(series));

  @override
  List<LibraryEntry> get entries => _readEntries();

  @override
  List<LibraryEntry> get summaryEntries => _readEntries(loadPages: false);

  List<DocumentId> documentsWithContent(
    DocumentFormat format,
    String fingerprint,
    int pages,
  ) => _database
      .select(
        'SELECT id FROM documents WHERE format=? AND fingerprint=? AND page_count=?',
        [format.name, fingerprint, pages],
      )
      .map((row) => DocumentId(row['id'] as String))
      .toList();

  /// Device-local archives for the visible online favorites. Keep this lookup
  /// independent of full library summaries and their editorial/sync metadata.
  List<ManagedComicArchive> managedWebArchives(
    Set<String> titles,
    Set<String> documents,
  ) {
    if (titles.isEmpty && documents.isEmpty) return [];
    String marks(Set<String> items) => List.filled(items.length, '?').join(',');
    final conditions = [
      if (titles.isNotEmpty)
        trf(
          '(s.title IN ({titles}) AND d.original_filename GLOB \'漫画 *.cbz\')',
          {'titles': marks(titles)},
        ),
      if (documents.isNotEmpty) 'd.id IN (${marks(documents)})',
    ];
    return _database
        .select(
          """
      SELECT d.id, d.title, d.original_filename, d.fingerprint, s.title AS series, s.id AS series_id, r.location,
             d.page_count, progress.page_index, progress.updated_at
      FROM series s JOIN publications p ON p.series_id=s.id
      JOIN publication_documents pd ON pd.publication_id=p.id JOIN documents d ON d.id=pd.document_id
      JOIN document_replicas r ON r.document_id=d.id
      LEFT JOIN reading_progress progress ON progress.document_id=d.id
      WHERE d.format='cbz' AND r.source_id='local' AND r.kind='managedLocal' AND r.availability='available'
        AND (${conditions.join(' OR ')}) ORDER BY d.created_at DESC,d.id
    """,
          [...titles, ...documents],
        )
        .map(
          (r) => (
            id: r['id'] as String,
            seriesId: r['series_id'] as String,
            series: r['series'] as String,
            title: r['title'] as String? ?? '',
            pageCount: r['page_count'] as int,
            localPage: r['page_index'] as int?,
            lastRead: r['updated_at'] == null
                ? null
                : DateTime.parse(r['updated_at'] as String),
            filename: r['original_filename'] as String? ?? '',
            path: r['location'] as String,
            fingerprint: r['fingerprint'] as String? ?? '',
          ),
        )
        .toList(growable: false);
  }

  /// Names eligible for the same series matching as browseEntries, without
  /// materializing every publication, replica, edition and import location.
  List<Series> importableSeries() => _database
      .select('''
    SELECT s.* FROM series s WHERE EXISTS (
      SELECT 1 FROM publications p JOIN publication_documents pd ON pd.publication_id=p.id
      WHERE p.series_id=s.id)
  ''')
      .map(_seriesFromRow)
      .toList();

  @override
  LibraryEntry? summaryForDocument(DocumentId id) =>
      _readEntries(
        loadPages: false,
        filters: ['d.id = ?'],
        parameters: [id.value],
        limit: 1,
      ).firstOrNull ??
      onlineCatalogs.readingEntry(id);

  List<LibraryEntry> summariesForSeries(SeriesId id) => _readEntries(
    loadPages: false,
    filters: ['s.id = ?'],
    parameters: [id.value],
  );

  /// Keep this predicate aligned with Document.isReflowableEpub.
  static const _hasReflowableEpub = '''
    EXISTS (
      SELECT 1 FROM publication_documents pd
      JOIN documents d ON d.id=pd.document_id
      WHERE pd.publication_id=p.id AND d.format='epub'
        AND d.fingerprint GLOB 'epub-text-v1:*'
    )
  ''';

  /// Current series with text editions, without reading document summaries.
  List<Series> reflowableEpubSeries() => [
    for (final row in _database.select('''
      SELECT s.* FROM series s WHERE EXISTS (
        SELECT 1 FROM publications p
        WHERE p.series_id=s.id AND $_hasReflowableEpub
      )
    '''))
      _seriesFromRow(row),
  ];

  /// A second publication with the same number makes the match ambiguous.
  Publication? findReflowableEpubVolume(SeriesId id, int number) {
    final rows = _database.select(
      '''SELECT p.* FROM publications p
        WHERE p.series_id=? AND p.number=? AND p.type='volume'
          AND $_hasReflowableEpub
        LIMIT 2''',
      [id.value, number],
    );
    if (rows.length != 1) return null;
    final row = rows.single;
    return Publication(
      id: PublicationId(row['id'] as String),
      seriesId: id,
      title: row['title'] as String,
      number: number,
      sortOrder: row['sort_order'] as int,
      releaseDate: _dateOrNull(row['release_date'] as String?),
      coverUri: _uriOrNull(row['cover_uri'] as String?),
      fullTitle: row['full_title'] as String?,
      hasDisplayTitle: row['custom_display_title'] == 1,
    );
  }

  List<LibraryEntry> searchSummaries(
    String query,
    int limit,
    int offset, {
    SeriesId? seriesId,
    Set<SeriesId> excludedSeries = const {},
  }) {
    final term = query.trim();
    return _readEntries(
      loadPages: false,
      filters: [
        if (seriesId != null) 's.id = ?',
        if (excludedSeries.isNotEmpty)
          's.id NOT IN (SELECT value FROM json_each(?))',
        if (term.isNotEmpty)
          '''(
        instr(lower(s.title), lower(?)) > 0 OR
        instr(lower(COALESCE(s.original_title,'')), lower(?)) > 0 OR
        instr(lower(COALESCE(s.author,'')), lower(?)) > 0 OR
        instr(lower(p.title), lower(?)) > 0 OR
        instr(lower(COALESCE(p.full_title,'')), lower(?)) > 0 OR
        instr(lower(COALESCE(d.original_filename,'')), lower(?)) > 0 OR
        instr(lower(COALESCE(d.title,'')), lower(?)) > 0 OR
        instr(lower(COALESCE(de.label,'')), lower(?)) > 0
      )''',
      ],
      parameters: [
        if (seriesId != null) seriesId.value,
        if (excludedSeries.isNotEmpty)
          jsonEncode(excludedSeries.map((id) => id.value).toList()),
        if (term.isNotEmpty) ...List.filled(8, term),
      ],
      limit: limit,
      offset: offset,
    );
  }

  /// Include mirrors when carrying the library to another sync provider.
  Iterable<LibraryEntry> exportLibraryEntries({bool includeSynced = false}) =>
      _readEntries(forSync: true, includeSynced: includeSynced);

  List<Series> readSeriesMetadata({bool includeCatalogOnly = true}) {
    final excluded = includeCatalogOnly
        ? const <String>{}
        : CatalogLocalScope(_database).series;
    return _database
        .select('SELECT * FROM series ORDER BY id')
        .where((row) => !excluded.contains(row['id']))
        .map(_seriesFromRow)
        .toList();
  }

  List<Publication> readPublicationsWithoutDocuments({
    bool includeCatalogOnly = true,
  }) => [
    for (final row in _database.select('''
      SELECT id, series_id, type, title, number, sort_order, release_date,
             full_title, custom_display_title
      FROM publications p WHERE NOT EXISTS (
        SELECT 1 FROM publication_documents WHERE publication_id=p.id
      )
      ${includeCatalogOnly ? '' : '''AND NOT EXISTS (
        SELECT 1 FROM catalog_local_objects o WHERE o.kind='publication' AND o.id=p.id
      )'''}
      ORDER BY p.series_id,p.sort_order,p.id
    '''))
      Publication(
        id: PublicationId(row['id'] as String),
        seriesId: SeriesId(row['series_id'] as String),
        type: PublicationType.values.byName(row['type'] as String),
        title: row['title'] as String,
        number: row['number'] as int?,
        sortOrder: row['sort_order'] as int,
        releaseDate: _dateOrNull(row['release_date'] as String?),
        fullTitle: row['full_title'] as String?,
        hasDisplayTitle: row['custom_display_title'] == 1,
      ),
  ];

  List<LibraryEntry> _readEntries({
    bool forSync = false,
    bool includeSynced = false,
    bool loadPages = true,
    List<String> filters = const [],
    List<Object?> parameters = const [],
    int? limit,
    int offset = 0,
  }) {
    final conditions = [
      ...filters,
      if (forSync && !includeSynced) 'synced.document_id IS NULL',
      if (forSync)
        'NOT EXISTS (SELECT 1 FROM catalog_resources cr WHERE cr.document_id=d.id)',
    ];
    final rows = _database.select(
      '''
      SELECT s.*, de.label AS document_edition, de.manual AS edition_manual, p.id AS publication_id, p.title AS publication_title,
             ${forSync ? 'NULL' : r'''
             json_extract(editorial.state, '$.heads[' || COALESCE((
                 SELECT revision.key
                 FROM json_each(editorial.state, '$.heads') AS revision
                 WHERE json_extract(revision.value, '$.id') = editorial.selected_head
                 LIMIT 1
             ), 0) || '].content.metadata.publisher')
             '''} AS edition_publisher,
             p.full_title AS publication_full_title, p.custom_display_title, d.original_filename,
             p.type AS publication_type, p.number AS publication_number,
             p.sort_order AS publication_sort_order, p.release_date, p.cover_uri AS publication_cover,
             d.id AS document_id, d.format, d.title AS document_title, d.page_count,
             d.created_at AS document_created_at, d.updated_at AS document_updated_at,
             d.preparation_error, d.expected_remote_size, d.expected_remote_revision, d.fingerprint, r.id AS replica_id, r.source_id, r.location AS replica_location,
             r.kind AS replica_kind, r.availability AS replica_availability,
             r.fingerprint AS replica_fingerprint, r.cached_at AS replica_cached_at,
             r.updated_at AS replica_updated_at, rp.page_id, rp.page_index,
             rp.completed, rp.updated_at AS progress_updated_at, dro.is_read,
             synced.document_id IS NOT NULL AND COALESCE(r.availability, '') != 'available' AS is_synced_only,
             bu.account_key AS baidu_upload_account_key, bu.fsid AS baidu_upload_fsid
      FROM publications p
      JOIN series s ON s.id = p.series_id
      JOIN publication_documents pd ON pd.publication_id = p.id
      JOIN documents d ON d.id = pd.document_id
      LEFT JOIN document_editions de ON de.document_id=d.id
      ${forSync ? '' : '''LEFT JOIN document_editorial_state editorial
          ON editorial.document_id = d.id AND editorial.fingerprint = d.fingerprint'''}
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
      LEFT JOIN document_read_overrides dro ON dro.document_id = d.id
      LEFT JOIN library_synced_documents synced ON synced.document_id = d.id
      LEFT JOIN library_baidu_uploads bu ON bu.document_id = d.id
      ${conditions.isEmpty ? '' : 'WHERE ${conditions.join(' AND ')}'}
      ORDER BY COALESCE(rp.updated_at, d.created_at) DESC, p.sort_order, p.title COLLATE NOCASE, d.id, p.id
      ${limit == null ? '' : 'LIMIT ? OFFSET ?'}
    ''',
      [
        ...parameters,
        if (limit != null) ...[limit, offset],
      ],
    );
    final originLocations = <String, List<String>>{};
    void addOrigins(ResultSet origins) {
      for (final row in origins) {
        originLocations
            .putIfAbsent(row['document_id'] as String, () => [])
            .add(row['location'] as String);
      }
    }

    if (conditions.isEmpty && limit == null || forSync) {
      addOrigins(
        _database.select(
          'SELECT document_id, location FROM library_import_locations ORDER BY location',
        ),
      );
    } else {
      final ids = rows.map((row) => row['document_id'] as String).toSet();
      if (ids.isNotEmpty) {
        addOrigins(
          _database.select(
            '''SELECT document_id, location
          FROM library_import_locations
          WHERE document_id IN (SELECT value FROM json_each(?))
          ORDER BY location''',
            [jsonEncode(ids.toList())],
          ),
        );
      }
    }
    final pagesByDocument = <String, List<DocumentPage>>{};
    if (!forSync && loadPages && rows.isNotEmpty) {
      final ids = rows.map((row) => row['document_id'] as String).toSet();
      for (final pageRow in _database.select(
        '''SELECT * FROM document_pages
        WHERE document_id IN (SELECT value FROM json_each(?))
        AND locator_json IS NOT NULL
        ORDER BY document_id, page_index''',
        [jsonEncode(ids.toList())],
      )) {
        pagesByDocument
            .putIfAbsent(pageRow['document_id'] as String, () => [])
            .add(_pageFromRow(pageRow));
      }
    }
    return rows.map((row) {
      final documentId = row['document_id'] as String;
      final pages = forSync || !loadPages
          ? const <DocumentPage>[]
          : (pagesByDocument[documentId] ?? const <DocumentPage>[]);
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
        editionPublisher: row['edition_publisher'] as String?,
        series: Series(
          id: SeriesId(row['id'] as String),
          title: row['title'] as String,
          sortTitle: row['sort_title'] as String?,
          originalTitle: row['original_title'] as String?,
          author: row['author'] as String?,
          coverUri: forSync ? null : _uriOrNull(row['cover_uri'] as String?),
          description: row['description'] as String?,
          publicationStatus: PublicationStatus.fromName(
            row['publication_status'],
          ),
          createdAt: DateTime.parse(row['created_at'] as String),
          updatedAt: DateTime.parse(row['updated_at'] as String),
        ),
        publication: Publication(
          id: PublicationId(row['publication_id'] as String),
          seriesId: SeriesId(row['id'] as String),
          title: row['publication_title'] as String,
          fullTitle: row['publication_full_title'] as String?,
          hasDisplayTitle: row['custom_display_title'] == 1,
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
          originalFilename: row['original_filename'] as String?,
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
        readOverride: forSync || row['is_read'] == null
            ? null
            : row['is_read'] == 1,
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
  LibraryEntry? findRemote(SourceId sourceId, SourceLocator locator) =>
      _findRemote(sourceId, locator, loadPages: true);

  LibraryEntry? findRemoteSummary(SourceId sourceId, SourceLocator locator) =>
      _findRemote(sourceId, locator, loadPages: false);

  LibraryEntry? _findRemote(
    SourceId sourceId,
    SourceLocator locator, {
    required bool loadPages,
  }) {
    final rows = _database.select(
      'SELECT DISTINCT document_id FROM document_replicas WHERE source_id = ? AND location = ?',
      [sourceId.value, locator.value],
    );
    if (rows.isEmpty) return null;
    if (rows.length > 1) throw const RemoteImportException('ambiguous');
    final matches = _readEntries(
      loadPages: loadPages,
      filters: ['d.id = ?'],
      parameters: [rows.single['document_id']],
      limit: 2,
    );
    if (matches.isEmpty) {
      final external = onlineCatalogs.readingEntry(
        DocumentId(rows.single['document_id'] as String),
        loadPages: loadPages,
      );
      if (external != null) return external;
    }
    if (matches.length != 1) throw const RemoteImportException('ambiguous');
    return matches.single;
  }

  @override
  RemoteImportResult importRemote(
    RemoteImport data, {
    required void Function() beforeCommit,
  }) {
    data.validate();
    return commitOrganizationChanges(() {
      final existing = findRemote(data.replica.sourceId, data.replica.locator);
      if (existing != null) {
        if (!data.deferred &&
            existing.document.fingerprint != data.document.fingerprint) {
          throw const RemoteImportException('versionChanged');
        }
        beforeCommit();
        final result = RemoteImportResult(existing, created: false);
        data.onRegistered?.call(result);
        return result;
      }
      final seriesId = data.seriesId ?? data.newSeriesId;
      final known = seriesId == null ? null : findSeries(seriesId);
      if (known == null && data.seriesId != null) {
        throw const RemoteImportException('seriesMissing');
      }
      final series =
          known ??
          Series(
            id: data.newSeriesId ?? SeriesId(generateUuidV4()),
            title: data.newSeriesTitle!.trim(),
          );
      final publication = data.publicationId == null
          ? null
          : _publicationForRemoteImport(data.publicationId!);
      final entry = data.entry(series, existingPublication: publication);
      _writeEntry(entry, existingSeries: known != null);
      if (entry.edition != null || entry.editionIsManual) {
        _writeDocumentEdition(
          entry.document.id,
          entry.edition,
          manual: entry.editionIsManual,
        );
      }
      beforeCommit();
      final result = RemoteImportResult(entry, created: true);
      data.onRegistered?.call(result);
      if (known == null &&
          data.notifyNewSeries &&
          onNewSeriesImported != null) {
        _pendingNewSeries.add(series);
      }
      organizationDidChange();
      return result;
    }, notify: false);
  }

  Publication? _publicationForRemoteImport(PublicationId id) {
    final row = _database.select('SELECT * FROM publications WHERE id=?', [
      id.value,
    ]).firstOrNull;
    if (row == null) return null;
    return Publication(
      id: id,
      seriesId: SeriesId(row['series_id'] as String),
      title: row['title'] as String,
      fullTitle: row['full_title'] as String?,
      hasDisplayTitle: row['custom_display_title'] == 1,
      type: PublicationType.values.byName(row['type'] as String),
      number: row['number'] as int?,
      sortOrder: row['sort_order'] as int,
      releaseDate: _dateOrNull(row['release_date'] as String?),
      coverUri: _uriOrNull(row['cover_uri'] as String?),
    );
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
        _reprojectEditorial(document.id);
      }
      _database.execute('COMMIT');
    } catch (_) {
      _database.execute('ROLLBACK');
      rethrow;
    }
    if (changed) organizationDidChange();
  }

  @override
  void setPreparationError(DocumentId id, String? message) => _database.execute(
    'UPDATE documents SET preparation_error=? WHERE id=? AND page_count=0',
    [message, id.value],
  );

  @override
  List<SeriesSummary> get seriesSummaries => summarizeSeries(summaryEntries);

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
  DocumentChapterCacheEntry? chapterCache(
    DocumentId id, {
    bool offline = false,
  }) {
    final local = _localChapterCache(id);
    final manual = _manualChapterCache(id, local);
    if (manual != null) return manual;
    if (local != null && !offline) return local;
    final shared = _sharedChapterDirectory(id);
    if (shared == null) return local;
    if (local != null) {
      if (local.fingerprint != null &&
          local.fingerprint != shared.fingerprint) {
        return local;
      }
      final observed =
          _database.select(
                'SELECT observed_at FROM document_chapter_cache WHERE document_id=?',
                [id.value],
              ).single['observed_at']
              as String?;
      if (observed != null &&
          !shared.updatedAt.isAfter(DateTime.parse(observed))) {
        return local;
      }
    }
    return DocumentChapterCacheEntry(
      sourceVersion: '',
      fingerprint: shared.fingerprint,
      pageCount: shared.pageCount,
      chapters: shared.chapters,
    );
  }

  DocumentChapterCacheEntry? _localChapterCache(DocumentId id) {
    final row = _database.select(
      'SELECT * FROM document_chapter_cache WHERE document_id=?',
      [id.value],
    ).firstOrNull;
    if (row == null) return null;
    try {
      return DocumentChapterCacheEntry(
        sourceVersion: row['source_version'] as String,
        fingerprint: row['fingerprint'] as String?,
        pageCount: row['page_count'] as int?,
        chapters: chaptersFromJson(jsonDecode(row['chapters'] as String)),
      );
    } on FormatException {
      return null;
    }
  }

  @override
  void saveChapterCache(DocumentId id, DocumentChapterCacheEntry entry) {
    final published = commitOrganizationChanges(() {
      final published = _saveNativeChapterCache(id, entry);
      _reprojectEditorial(id);
      return published;
    }, notify: false);
    if (published) chapterDirectoryDidChange();
  }

  bool _saveNativeChapterCache(DocumentId id, DocumentChapterCacheEntry entry) {
    final identity = _chapterIdentity(id);
    if (identity == null) return false;
    final previous = _localChapterCache(id);
    final chapters = jsonEncode(chaptersToJson(entry.chapters));
    final now = DateTime.now().toUtc();
    _database.execute(
      '''INSERT INTO document_chapter_cache
          (document_id, source_version, chapters, fingerprint, page_count, observed_at)
        VALUES (?, ?, ?, ?, ?, ?) ON CONFLICT(document_id) DO UPDATE SET
          source_version=excluded.source_version, chapters=excluded.chapters,
          fingerprint=excluded.fingerprint, page_count=excluded.page_count,
          observed_at=excluded.observed_at''',
      [
        id.value,
        entry.sourceVersion,
        chapters,
        entry.fingerprint,
        entry.pageCount,
        now.toIso8601String(),
      ],
    );
    if (entry.fingerprint == null ||
        entry.pageCount == null ||
        identity['fingerprint'] != entry.fingerprint ||
        identity['page_count'] != entry.pageCount) {
      return false;
    }
    final shared = _sharedChapterDirectory(id);
    if (shared != null) {
      if (chapters == jsonEncode(chaptersToJson(shared.chapters))) {
        return false;
      }
      // A first read on a receiving device might see a different or missing
      // companion file. Publish a change only after this device had a baseline.
      if (previous == null ||
          chapters == jsonEncode(chaptersToJson(previous.chapters))) {
        return false;
      }
    }
    final directory = LibraryChapterDirectory(
      documentId: id,
      format: DocumentFormat.values.byName(identity['format'] as String),
      fingerprint: entry.fingerprint!,
      pageCount: entry.pageCount!,
      updatedAt: shared != null && !now.isAfter(shared.updatedAt)
          ? shared.updatedAt.add(const Duration(microseconds: 1))
          : now,
      chapters: entry.chapters,
    );
    if (!directory.valid) return false;
    _writeSharedChapterDirectory(directory, id, chapters);
    return true;
  }

  void chapterDirectoryDidChange() {
    if (_organizationDepth != 0) {
      _pendingChapterDirectoryChange = true;
      return;
    }
    _notifyAfterCommit(() => _chapterDirectoryChanges.add(null));
  }

  Row? _chapterIdentity(DocumentId id) => _database
      .select(
        '''
      SELECT format, fingerprint, page_count FROM documents d WHERE id=?
      AND EXISTS (SELECT 1 FROM publication_documents WHERE document_id=d.id)
    ''',
        [id.value],
      )
      .firstOrNull;

  static const _currentSharedChapterRows = '''
    FROM document_shared_chapters c JOIN documents d ON d.id=c.document_id
    AND d.format=c.format AND d.fingerprint=c.fingerprint AND d.page_count=c.page_count
    WHERE EXISTS (SELECT 1 FROM publication_documents WHERE document_id=d.id)
  ''';

  LibraryChapterDirectory _readSharedChapterDirectory(Row row) =>
      LibraryChapterDirectory.fromJson([
        row['document_id'],
        row['format'],
        row['fingerprint'],
        row['page_count'],
        row['updated_at'],
        jsonDecode(row['chapters'] as String),
      ]);

  LibraryChapterDirectory? _sharedChapterDirectory(DocumentId id) {
    final row = _database.select(
      'SELECT c.* $_currentSharedChapterRows AND d.id=?',
      [id.value],
    ).firstOrNull;
    return row == null ? null : _readSharedChapterDirectory(row);
  }

  List<LibraryChapterDirectory> exportChapterDirectories() {
    final rows = _database.select('''
      SELECT c.*, (SELECT e.state FROM document_editorial_state e
        WHERE e.document_id=c.document_id AND e.fingerprint=c.fingerprint) AS editorial_state
      $_currentSharedChapterRows
      AND NOT EXISTS (SELECT 1 FROM catalog_resources cr WHERE cr.document_id=d.id)
      ORDER BY c.document_id''');
    return [
      for (final row in rows)
        _withEditorialState(
          _readSharedChapterDirectory(row),
          row['editorial_state'] as String?,
        ),
    ];
  }

  int mergeChapterDirectories(Iterable<LibraryChapterDirectory> directories) =>
      commitOrganizationChanges(() {
        var changed = 0;
        final aliases = organizationDocumentAliases();
        for (final directory in directories) {
          final id = DocumentId(
            aliases[directory.documentId.value] ?? directory.documentId.value,
          );
          if (onlineCatalogs.isCatalogDocument(id)) continue;
          final identity = _chapterIdentity(id);
          if (!directory.valid ||
              identity == null ||
              identity['format'] != directory.format.name ||
              identity['fingerprint'] != directory.fingerprint ||
              identity['page_count'] != directory.pageCount)
            continue;
          final current = _editorialStateForIdentity(
            id,
            directory.fingerprint,
            directory.pageCount,
          );
          if (directory.editorial case final incoming?) {
            if (_mergeEditorialDirectory(id, current, incoming)) changed++;
            continue;
          }
          if (current.heads.isNotEmpty) continue;
          final existing = _sharedChapterDirectory(id);
          final chapters = jsonEncode(chaptersToJson(directory.chapters));
          if (existing != null) {
            final byTime = directory.updatedAt.compareTo(existing.updatedAt);
            if (byTime < 0 ||
                (byTime == 0 &&
                    chapters.compareTo(
                          jsonEncode(chaptersToJson(existing.chapters)),
                        ) <=
                        0))
              continue;
          }
          _writeSharedChapterDirectory(directory, id, chapters);
          changed++;
        }
        return changed;
      }, notify: false);

  void _writeSharedChapterDirectory(
    LibraryChapterDirectory directory,
    DocumentId id,
    String chapters,
  ) {
    _database.execute(
      '''
      INSERT INTO document_shared_chapters VALUES (?, ?, ?, ?, ?, ?)
      ON CONFLICT(document_id) DO UPDATE SET format=excluded.format,
        fingerprint=excluded.fingerprint, page_count=excluded.page_count,
        updated_at=excluded.updated_at, chapters=excluded.chapters
    ''',
      [
        id.value,
        directory.format.name,
        directory.fingerprint,
        directory.pageCount,
        directory.updatedAt.toUtc().toIso8601String(),
        chapters,
      ],
    );
  }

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
              _samePageLocator(incoming[i].locator, existing[i].locator),
        ))
      return;
    if (existing.isNotEmpty && onlineCatalogs.isCatalogDocument(documentId)) {
      throw StateError(tr('在线内容的页面映射发生变化，已保留原进度和笔记。请确认新的内容版本。'));
    }
    _database.execute('BEGIN IMMEDIATE');
    try {
      _replaceDocumentPages(documentId, incoming);
      _reprojectEditorial(documentId);
      _database.execute('COMMIT');
    } catch (_) {
      _database.execute('ROLLBACK');
      rethrow;
    }
  }

  static bool _samePageLocator(SourcePageLocator a, SourcePageLocator b) {
    // Requested image width is presentation, not a new logical page. Keep
    // old anchors when reopening the same observation at another rendition.
    if (!a.isArchive && !b.isArchive) return a.matchBaseKey == b.matchBaseKey;
    return jsonEncode(a.toJson()) == jsonEncode(b.toJson());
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

  /// Validate a contiguous page table once, without deserializing locators
  /// for thousands of pages that have no annotations. Zero is a mirror with
  /// no page table, null an incomplete table.
  int? syncPageCount(DocumentId document) {
    final row = _database
        .select(
          '''SELECT count(*), count(locator_json), max(page_index)
         FROM document_pages WHERE document_id=?''',
          [document.value],
        )
        .single;
    final count = row[0] as int;
    if (count == 0) return 0;
    return row[1] == count && row[2] == count - 1 ? count : null;
  }

  /// Both lookups use unique indexes. A foreign page ID has meaning only
  /// after the caller has verified the edition and the locator at its index.
  DocumentPage? syncPage(DocumentId document, PageId id, {int? index}) {
    final row = _database.select(
      index == null
          ? 'SELECT * FROM document_pages WHERE document_id=? AND page_id=?'
          : 'SELECT * FROM document_pages WHERE document_id=? AND page_index=?',
      [document.value, index ?? id.value],
    ).firstOrNull;
    return row == null || row['locator_json'] == null
        ? null
        : _pageFromRow(row);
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
    if (_database.updatedRows > 0) organizationDidChange();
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
    if (_database.updatedRows > 0) organizationDidChange();
  }

  @override
  void deleteShelf(ShelfId shelfId) {
    _database.execute('DELETE FROM shelves WHERE id = ?', [shelfId.value]);
    if (_database.updatedRows > 0) organizationDidChange();
  }

  @override
  void commitShelfChanges(Iterable<ShelfId> shelves, void Function() changes) =>
      commitOrganizationChanges(changes, notify: false);

  @override
  void clearSeriesShelfOverrides(
    ShelfId shelfId,
    Set<SeriesId> series, {
    required bool removeExplicit,
  }) {
    final ids = jsonEncode(series.map((id) => id.value).toList());
    for (final table in [
      'shelf_exclusions',
      if (removeExplicit) 'shelf_documents',
    ]) {
      _database.execute(
        '''DELETE FROM $table WHERE shelf_id=? AND document_id IN (
          SELECT pd.document_id FROM publications p
          JOIN publication_documents pd ON pd.publication_id=p.id
          WHERE p.series_id IN (SELECT value FROM json_each(?))
        )''',
        [shelfId.value, ids],
      );
      if (_database.updatedRows > 0) organizationDidChange();
    }
  }

  @override
  Map<DocumentId, bool> shelfDocumentInheritance(
    ShelfId shelfId,
    Set<DocumentId> documents,
  ) => {
    for (final row in _database.select(
      '''SELECT pd.document_id, MAX(ss.series_id IS NOT NULL) AS inherited
        FROM publication_documents pd
        JOIN publications p ON p.id=pd.publication_id
        LEFT JOIN shelf_series ss ON ss.series_id=p.series_id AND ss.shelf_id=?
        WHERE pd.document_id IN (SELECT value FROM json_each(?))
        GROUP BY pd.document_id''',
      [shelfId.value, jsonEncode(documents.map((id) => id.value).toList())],
    ))
      DocumentId(row['document_id'] as String): row['inherited'] == 1,
  };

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
    if (_database.updatedRows > 0) organizationDidChange();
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
    if (_database.updatedRows > 0) organizationDidChange();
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
    if (_database.updatedRows > 0) organizationDidChange();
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

  @override
  Set<ShelfId> shelfIdsForSeries(SeriesId seriesId) => {
    for (final row in _database.select(
      'SELECT shelf_id FROM shelf_series WHERE series_id=?',
      [seriesId.value],
    ))
      ShelfId(row['shelf_id'] as String),
  };

  @override
  DocumentShelfMembership shelfMembershipForDocument(
    DocumentId documentId, {
    Set<SeriesId> excludedSeries = const {},
  }) {
    // Keep one row for a visible document even if there are no shelves or
    // every shelf excludes it. Only the shelf IDs leave this query.
    final rows = _database.select(
      '''WITH visible AS (
          SELECT p.series_id FROM publication_documents pd
          JOIN publications p ON p.id=pd.publication_id
          WHERE pd.document_id=?1
          ${excludedSeries.isEmpty ? '' : 'AND p.series_id NOT IN (SELECT value FROM json_each(?2))'}
        )
        SELECT s.id, sd.document_id IS NOT NULL AS direct,
          s.id IN (SELECT shelf_id FROM shelf_series
                   WHERE series_id IN (SELECT series_id FROM visible)) AS inherited
        FROM (SELECT 1 FROM visible LIMIT 1)
        LEFT JOIN shelves s ON NOT EXISTS (
          SELECT 1 FROM shelf_exclusions se WHERE se.shelf_id=s.id AND se.document_id=?1
        )
        LEFT JOIN shelf_documents sd ON sd.shelf_id=s.id AND sd.document_id=?1''',
      [
        documentId.value,
        if (excludedSeries.isNotEmpty)
          jsonEncode(excludedSeries.map((id) => id.value).toList()),
      ],
    );
    if (rows.isEmpty) return const DocumentShelfMembership.unavailable();
    return DocumentShelfMembership(
      direct: [
        for (final row in rows)
          if (row['direct'] == 1) ShelfId(row['id'] as String),
      ],
      inherited: [
        for (final row in rows)
          if (row['inherited'] == 1) ShelfId(row['id'] as String),
      ],
    );
  }

  static Series _seriesFromRow(Row row) => Series(
    id: SeriesId(row['id'] as String),
    title: row['title'] as String,
    sortTitle: row['sort_title'] as String?,
    originalTitle: row['original_title'] as String?,
    author: row['author'] as String?,
    coverUri: _uriOrNull(row['cover_uri'] as String?),
    description: row['description'] as String?,
    publicationStatus: PublicationStatus.fromName(row['publication_status']),
    createdAt: DateTime.parse(row['created_at'] as String),
    updatedAt: DateTime.parse(row['updated_at'] as String),
  );

  @override
  void saveDocumentEdition(
    DocumentId id,
    String? edition, {
    bool manual = true,
  }) {
    _writeDocumentEdition(id, edition, manual: manual);
    if (_database.updatedRows > 0) organizationDidChange();
  }

  @override
  void saveDocumentEditions(Iterable<DocumentId> ids, String? edition) {
    final selected = ids.toSet();
    if (selected.isEmpty) return;
    commitOrganizationChanges(() {
      for (final id in selected) {
        if (_database.select(
          'SELECT 1 FROM publication_documents WHERE document_id=? LIMIT 1',
          [id.value],
        ).isEmpty) {
          throw StateError(tr('所选文件已不在书库中'));
        }
        _writeDocumentEdition(id, edition, manual: true);
      }
    });
  }

  void _writeDocumentEdition(
    DocumentId id,
    String? edition, {
    required bool manual,
  }) {
    final label = normalizeDocumentEdition(edition);
    _database.execute(
      'INSERT INTO document_editions(document_id,label,manual) VALUES (?,?,?) ON CONFLICT(document_id) DO UPDATE SET label=excluded.label,manual=excluded.manual WHERE excluded.manual=1 OR document_editions.manual=0',
      [id.value, label, manual ? 1 : 0],
    );
  }

  @override
  void saveSeries(Series series, {Set<String> lockFields = const {}}) {
    if (series.title.trim().isEmpty) {
      throw ArgumentError('Series title required');
    }
    commitOrganizationChanges(() {
      final prior = _database.select('SELECT * FROM series WHERE id=?', [
        series.id.value,
      ]).firstOrNull;
      if (prior == null) return;
      final values = {
        'title': series.title.trim(),
        'sort_title': series.sortTitle,
        'original_title': series.originalTitle,
        'author': series.author,
        'description': series.description,
        'cover_uri': series.coverUri?.toString(),
        'publication_status': series.publicationStatus.name,
      };
      final changed = values.keys.where(
        (field) => lockFields.contains(field) || prior[field] != values[field],
      );
      for (final field in changed) {
        _database.execute(
          'INSERT OR IGNORE INTO series_field_locks VALUES (?,?)',
          [series.id.value, field],
        );
      }
      _database.execute(
        'UPDATE series SET title=?, sort_title=?, original_title=?, author=?, description=?, cover_uri=?, publication_status=?, updated_at=? WHERE id=?',
        [
          ...values.values,
          series.updatedAt.toUtc().toIso8601String(),
          series.id.value,
        ],
      );
    });
  }

  @override
  void savePublicationCover(PublicationId id, Uri? coverUri) {
    commitOrganizationChanges(() {
      _database.execute('UPDATE publications SET cover_uri=? WHERE id=?', [
        coverUri?.toString(),
        id.value,
      ]);
    });
  }

  @override
  void savePublicationTitle(PublicationId id, String title) {
    final value = title.trim();
    if (value.isEmpty) throw ArgumentError('请输入卷名');
    commitOrganizationChanges(() {
      _database.execute(
        'UPDATE publications SET title=?, custom_display_title=0 WHERE id=?',
        [value, id.value],
      );
      if (_database.updatedRows == 0) throw StateError(tr('此卷已不在书库中'));
    });
  }

  @override
  void savePublicationTitles(
    Map<PublicationId, PublicationTitleChange> changes, {
    Map<PublicationId, PublicationFullTitleChange> fullTitles = const {},
    Map<PublicationId, PublicationTypeChange> types = const {},
    bool useAsDisplayTitles = false,
  }) {
    if (changes.isEmpty && fullTitles.isEmpty && types.isEmpty) return;
    final titles = {
      for (final entry in changes.entries) entry.key: entry.value.title.trim(),
    };
    if (titles.values.any((title) => title.isEmpty)) {
      throw ArgumentError('请输入卷名');
    }
    commitOrganizationChanges(() {
      for (final entry in changes.entries) {
        _database.execute(
          'UPDATE publications SET title=?, custom_display_title=? WHERE id=? AND title=?',
          [
            titles[entry.key],
            useAsDisplayTitles ? 1 : 0,
            entry.key.value,
            entry.value.expectedTitle,
          ],
        );
        if (_database.updatedRows == 0) {
          throw StateError(tr('卷名已变化或卷册已移除，请重新打开后再保存。'));
        }
      }
      for (final entry in fullTitles.entries) {
        _database.execute(
          'UPDATE publications SET full_title=? WHERE id=? AND full_title IS ?',
          [
            normalizePublicationFullTitle(entry.value.title),
            entry.key.value,
            entry.value.expectedTitle,
          ],
        );
        if (_database.updatedRows == 0) {
          throw StateError(tr('卷名已变化或卷册已移除，请重新打开后再保存。'));
        }
      }
      for (final entry in types.entries) {
        _database.execute(
          'UPDATE publications SET type=? WHERE id=? AND type=?',
          [
            entry.value.type.name,
            entry.key.value,
            entry.value.expectedType.name,
          ],
        );
        if (_database.updatedRows == 0) {
          throw StateError(tr('内容类型已变化或卷册已移除，请重新打开后再保存。'));
        }
      }
    });
  }

  @override
  void movePublication(PublicationId publicationId, Series target) {
    if (target.title.trim().isEmpty) {
      throw ArgumentError('Series title required');
    }
    commitOrganizationChanges(() {
      if (_database.select('SELECT id FROM publications WHERE id=?', [
        publicationId.value,
      ]).isEmpty) {
        throw StateError('Publication missing');
      }
      _database.execute(
        'INSERT OR IGNORE INTO series (id,title,sort_title,original_title,author,description,cover_uri,publication_status,created_at,updated_at) VALUES (?,?,?,?,?,?,?,?,?,?)',
        [
          target.id.value,
          target.title.trim(),
          target.sortTitle,
          target.originalTitle,
          target.author,
          target.description,
          target.coverUri?.toString(),
          target.publicationStatus.name,
          target.createdAt.toUtc().toIso8601String(),
          target.updatedAt.toUtc().toIso8601String(),
        ],
      );
      _database.execute('UPDATE publications SET series_id=? WHERE id=?', [
        target.id.value,
        publicationId.value,
      ]);
    });
  }

  @override
  void add(LibraryEntry entry) {
    commitOrganizationChanges(() {
      final newSeries =
          onNewSeriesImported != null && findSeries(entry.series.id) == null;
      _writeEntry(entry);
      if (entry.edition != null || entry.editionIsManual)
        _writeDocumentEdition(
          entry.document.id,
          entry.edition,
          manual: entry.editionIsManual,
        );
      if (entry.readOverride case final isRead?) {
        setDocumentRead(entry.document.id, isRead);
      }
      if (newSeries) _pendingNewSeries.add(entry.series);
    });
  }

  Iterable<DocumentId> exportLibraryDeletions() => [
    for (final row in _database.select(
      '''SELECT document_id FROM library_deleted_documents ld
        WHERE NOT EXISTS (SELECT 1 FROM catalog_resources cr WHERE cr.document_id=ld.document_id)
        ORDER BY document_id''',
    ))
      DocumentId(row['document_id'] as String),
  ];

  void permanentlyDeleteLibraryDocument(DocumentId id) {
    if (mergeLibraryDeletions([id], allowCatalogDocuments: true) > 0) {
      organizationDidChange();
    }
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
    if (inserted) organizationDidChange();
    return recorded;
  }

  bool _insertBaiduUpload(DocumentId id, BaiduUploadedReplica link) {
    if (!link.isValid) return false;
    final currentFileId = _currentBaiduUploadFile(id.value, link);
    if (currentFileId == null) return false;
    _database.execute(
      'INSERT OR IGNORE INTO library_baidu_uploads VALUES (?, ?, ?)',
      [id.value, link.accountKey, currentFileId],
    );
    return _database.updatedRows > 0;
  }

  static const _baiduUploadReplicaPrefix = 'baidu-upload-';

  /// Rebind an existing book and record a portable retirement for its old file.
  bool relocateBaiduReplica({
    required DocumentReplica previous,
    required Document verified,
    required SourceLocator location,
    int? size,
    String? revision,
  }) => _relocateRemoteReplica(
    provider: 'baidu',
    previous: previous,
    verified: verified,
    location: location,
    size: size,
    revision: revision,
  );

  /// Replace a verified Quark replica without changing the book or page IDs.
  bool relocateQuarkReplica({
    required DocumentReplica previous,
    required Document verified,
    required SourceStat destination,
    required void Function() beforeCommit,
  }) =>
      destination.kind == SourceEntryKind.file &&
      _relocateRemoteReplica(
        provider: 'quark',
        previous: previous,
        verified: verified,
        location: destination.locator,
        size: destination.size,
        revision: destination.revision,
        beforeCommit: beforeCommit,
      );

  /// Returns other local Quark sources that can receive a verified replica.
  /// The caller also checks the live source registry and session.
  List<SourceId> localQuarkRecoverySources(SourceId previousSourceId) => [
    for (final row in _database.select(
      '''
      SELECT target.id FROM source_accounts previous JOIN source_accounts target
        ON target.provider=previous.provider AND target.auth_profile_id=previous.auth_profile_id
        AND target.id<>previous.id AND target.account_id<>previous.account_id
      WHERE previous.id=? AND previous.provider='quark' AND previous.auth_profile_id=?
        AND previous.account_id GLOB 'local:?*' AND target.account_id GLOB 'local:?*'
        AND target.lifecycle='configured' AND target.enabled=1
      ORDER BY target.created_at,target.id
      ''',
      [previousSourceId.value, quarkLocalAuthProfileId],
    ))
      SourceId(row['id'] as String),
  ];

  /// Attach a verified file on a new local Quark source to the existing book.
  /// Keep the original replica and its device-local account identity.
  bool recoverLocalQuarkReplica({
    required DocumentReplica previous,
    required Document verified,
    required SourceId destinationSourceId,
    required SourceStat destination,
    required void Function() beforeCommit,
  }) {
    if (previous.kind != DocumentReplicaKind.remote ||
        previous.documentId != verified.id ||
        destinationSourceId == previous.sourceId ||
        destination.kind != SourceEntryKind.file ||
        destination.locator != previous.locator ||
        LibraryRemoteReference.fileIdForLocator('quark', previous.location) ==
            null ||
        !_canMatchDocument(verified)) {
      return false;
    }
    var changed = false;
    final recovered = commitOrganizationChanges(() {
      if (!localQuarkRecoverySources(
        previous.sourceId,
      ).contains(destinationSourceId)) {
        return false;
      }
      final current = _database.select(
        '''
        SELECT 1 FROM document_replicas r JOIN documents d ON d.id=r.document_id
        WHERE r.id=? AND r.document_id=? AND r.source_id=? AND r.location=? AND r.kind='remote'
          AND d.format=? AND d.fingerprint=? AND d.page_count=?
          AND EXISTS (SELECT 1 FROM publication_documents WHERE document_id=d.id)
          AND NOT EXISTS (SELECT 1 FROM library_deleted_documents WHERE document_id=d.id)
        ''',
        [
          previous.id.value,
          verified.id.value,
          previous.sourceId.value,
          previous.location,
          verified.format.name,
          verified.fingerprint,
          verified.pageCount,
        ],
      );
      if (current.isEmpty) return false;
      final existing = _database.select(
        'SELECT id,document_id,kind,availability FROM document_replicas WHERE source_id=? AND location=?',
        [destinationSourceId.value, destination.locator.value],
      ).firstOrNull;
      if (existing != null &&
          (existing['document_id'] != verified.id.value ||
              existing['kind'] != 'remote')) {
        return false;
      }
      final latest = _database.select(
        'SELECT id,updated_at FROM document_replicas WHERE document_id=? ORDER BY updated_at DESC,id LIMIT 1',
        [verified.id.value],
      ).single;
      if (existing?['id'] == latest['id'] &&
          existing?['availability'] == DocumentAvailability.available.name) {
        return true;
      }
      final latestUpdate = DateTime.parse(latest['updated_at'] as String);
      final now = DateTime.now().toUtc();
      // Both the SQL library sort and the reader compare the updated time.
      final updatedAt = (latestUpdate.isAfter(now) ? latestUpdate : now).add(
        const Duration(milliseconds: 1),
      );
      final replica = DocumentReplica(
        id: DocumentReplicaId(existing?['id'] as String? ?? generateUuidV4()),
        documentId: verified.id,
        sourceId: destinationSourceId,
        locator: destination.locator,
        kind: DocumentReplicaKind.remote,
        fingerprint: verified.fingerprint,
        updatedAt: updatedAt,
      );
      beforeCommit();
      _writeReplica(replica);
      changed = true;
      return true;
    }, notify: false);
    if (changed) organizationDidChange();
    return recovered;
  }

  bool _relocateRemoteReplica({
    required String provider,
    required DocumentReplica previous,
    required Document verified,
    required SourceLocator location,
    required int? size,
    required String? revision,
    void Function()? beforeCommit,
  }) {
    final oldFile = LibraryRemoteReference.fileIdForLocator(
      provider,
      previous.location,
    );
    final newFile = LibraryRemoteReference.fileIdForLocator(
      provider,
      location.value,
    );
    if (previous.kind != DocumentReplicaKind.remote ||
        previous.documentId != verified.id ||
        !_canMatchDocument(verified) ||
        oldFile == null ||
        newFile == null ||
        oldFile == newFile) {
      return false;
    }
    final changed = commitOrganizationChanges(() {
      final previousRow = _database
          .select(
            '''
        SELECT a.account_id,a.auth_profile_id FROM document_replicas r JOIN source_accounts a
        ON a.id=r.source_id AND a.provider=?
        JOIN documents d ON d.id=r.document_id
        WHERE r.id=? AND r.document_id=? AND r.source_id=? AND r.location=? AND r.kind='remote'
        AND d.format=? AND d.fingerprint=? AND d.page_count=?
        AND EXISTS (SELECT 1 FROM publication_documents WHERE document_id=d.id)
        ''',
            [
              provider,
              previous.id.value,
              verified.id.value,
              previous.sourceId.value,
              previous.location,
              verified.format.name,
              verified.fingerprint,
              verified.pageCount,
            ],
          )
          .firstOrNull;
      if (previousRow == null) return false;
      final accountId = previousRow['account_id'] as String;
      final destination = _database.select(
        'SELECT id,document_id,kind FROM document_replicas WHERE source_id=? AND location=?',
        [previous.sourceId.value, location.value],
      ).firstOrNull;
      if (destination != null &&
          (destination['document_id'] != verified.id.value ||
              destination['kind'] != 'remote')) {
        return false;
      }
      final now = DateTime.now().toUtc();
      final targetId = destination?['id'] as String? ?? previous.id.value;
      if (provider == 'quark' &&
          previousRow['auth_profile_id'] == quarkLocalAuthProfileId) {
        if (!accountId.startsWith('local:')) return false;
        beforeCommit?.call();
        if (destination != null) {
          _database.execute('DELETE FROM document_replicas WHERE id=?', [
            previous.id.value,
          ]);
        }
        // A repaired synced copy belongs to this device. Give it a local ID
        // so reconciliation cannot replace it with the old cloud locator.
        final repairedId = targetId.startsWith('sync-remote-')
            ? 'quark-local-repair-${generateUuidV4()}'
            : targetId;
        _database.execute(
          "UPDATE document_replicas SET id=?,location=?,availability='available',updated_at=? WHERE id=?",
          [repairedId, location.value, now.toIso8601String(), targetId],
        );
        return true;
      }
      final accountKey = _remoteAccountKey(provider, accountId);
      final lastUpdate =
          _database.select(
                'SELECT MAX(updated_at_us) AS newest FROM library_remote_relocations WHERE document_id=? AND account_key=?',
                [verified.id.value, accountKey],
              ).single['newest']
              as int?;
      final relocation = LibraryRemoteRelocation(
        id: generateUuidV4(),
        provider: provider,
        documentId: verified.id,
        accountId: accountId,
        previousFileId: oldFile,
        fileId: newFile,
        format: verified.format,
        fingerprint: verified.fingerprint!,
        pageCount: verified.pageCount,
        updatedAt:
            lastUpdate != null && lastUpdate >= now.microsecondsSinceEpoch
            ? DateTime.fromMicrosecondsSinceEpoch(lastUpdate + 1, isUtc: true)
            : now,
        size: size,
        revision: revision,
      );
      if (!relocation.valid) return false;
      beforeCommit?.call();
      final boundId = provider == 'quark' && targetId.startsWith('sync-remote-')
          ? relocation.destination.boundId
          : targetId;
      _database.execute(
        "UPDATE document_replicas SET id=?,location=?,availability='available',updated_at=? WHERE id=?",
        [boundId, location.value, now.toIso8601String(), targetId],
      );
      _writeRemoteRelocation(relocation, verified.id.value);
      _applyRemoteRelocations(verified.id.value, accountId, [
        oldFile,
        newFile,
      ], provider: provider);
      return true;
    }, notify: false);
    if (changed) organizationDidChange();
    return changed;
  }

  List<LibraryRemoteRelocation> exportRemoteRelocations({
    String provider = 'baidu',
  }) => _database
      .select(
        '''
    SELECT r.* FROM library_remote_relocations r JOIN documents d ON d.id=r.document_id
    AND d.format=r.format AND d.fingerprint=r.fingerprint AND d.page_count=r.page_count
    WHERE EXISTS (SELECT 1 FROM publication_documents WHERE document_id=d.id)
    AND NOT EXISTS (SELECT 1 FROM catalog_resources cr WHERE cr.document_id=d.id)
    AND (r.account_key GLOB 'quark:*') = ?
    ORDER BY r.updated_at_us,r.id
  ''',
        [provider == 'quark' ? 1 : 0],
      )
      .map(_readRemoteRelocation)
      .toList();

  int mergeRemoteRelocations(Iterable<LibraryRemoteRelocation> relocations) =>
      commitOrganizationChanges(() {
        final aliases = organizationDocumentAliases();
        final affected = <(String, String, String), Set<String>>{};
        var added = 0;
        for (final relocation in relocations) {
          final id =
              aliases[relocation.documentId.value] ??
              relocation.documentId.value;
          if (!relocation.valid ||
              !_acceptsRemoteRelocation(relocation, id) ||
              !_writeRemoteRelocation(relocation, id))
            continue;
          affected
              .putIfAbsent((
                id,
                relocation.provider,
                relocation.accountId,
              ), () => {})
              .addAll([relocation.previousFileId, relocation.fileId]);
          added++;
        }
        for (final MapEntry(key: (id, provider, account), value: files)
            in affected.entries) {
          _applyRemoteRelocations(id, account, files, provider: provider);
        }
        return added;
      }, notify: false);

  bool _acceptsRemoteRelocation(
    LibraryRemoteRelocation relocation,
    String documentId,
  ) => _database
      .select(
        '''
        SELECT 1 FROM documents d WHERE d.id=? AND d.format=? AND d.fingerprint=? AND d.page_count=?
        AND EXISTS (SELECT 1 FROM publication_documents WHERE document_id=d.id)
        AND NOT EXISTS (SELECT 1 FROM catalog_resources cr WHERE cr.document_id=d.id)
      ''',
        [
          documentId,
          relocation.format.name,
          relocation.fingerprint,
          relocation.pageCount,
        ],
      )
      .isNotEmpty;

  bool _writeRemoteRelocation(
    LibraryRemoteRelocation relocation,
    String documentId,
  ) {
    _database.execute(
      '''
      INSERT OR IGNORE INTO library_remote_relocations VALUES (?,?,?,?,?,?,?,?,?,?,?,?)
    ''',
      [
        relocation.provider == 'quark'
            ? 'quark:${relocation.id}'
            : relocation.id,
        documentId,
        relocation.accountId,
        _remoteAccountKey(relocation.provider, relocation.accountId),
        relocation.previousFileId,
        relocation.fileId,
        relocation.format.name,
        relocation.fingerprint,
        relocation.pageCount,
        relocation.updatedAt.microsecondsSinceEpoch,
        relocation.size,
        relocation.revision,
      ],
    );
    return _database.updatedRows > 0;
  }

  static String _baiduAccountKey(String accountId) =>
      sha256.convert(utf8.encode('baidu:$accountId')).toString();

  // The existing account_key is a Baidu digest. Its disjoint Quark namespace
  // lets both providers use the relocation table without a schema migration.
  static String _remoteAccountKey(String provider, String accountId) =>
      provider == 'quark' ? 'quark:$accountId' : _baiduAccountKey(accountId);

  LibraryRemoteRelocation _readRemoteRelocation(Row row) {
    final id = row['id'] as String;
    final quark = (row['account_key'] as String).startsWith('quark:');
    return LibraryRemoteRelocation(
      id: quark ? id.substring('quark:'.length) : id,
      provider: quark ? 'quark' : 'baidu',
      documentId: DocumentId(row['document_id'] as String),
      accountId: row['account_id'] as String,
      previousFileId: row['previous_file_id'] as String,
      fileId: row['file_id'] as String,
      format: DocumentFormat.values.byName(row['format'] as String),
      fingerprint: row['fingerprint'] as String,
      pageCount: row['page_count'] as int,
      updatedAt: DateTime.fromMicrosecondsSinceEpoch(
        row['updated_at_us'] as int,
        isUtc: true,
      ),
      size: row['size'] as int?,
      revision: row['revision'] as String?,
    );
  }

  PreparedStatement? _remoteRelocationAtFileStatement;

  Row? _remoteRelocationAtFile(
    String document,
    String accountKey,
    String file,
  ) {
    final statement = _remoteRelocationAtFileStatement ??= _database.prepare('''
        SELECT r.* FROM library_remote_relocations r JOIN documents d ON d.id=r.document_id
        AND d.format=r.format AND d.fingerprint=r.fingerprint AND d.page_count=r.page_count
        WHERE r.document_id=? AND (previous_file_id=? OR file_id=?) AND account_key=?
        ORDER BY updated_at_us DESC,r.id DESC LIMIT 1
      ''');
    return statement.select([document, file, file, accountKey]).firstOrNull;
  }

  Row? _referenceRelocation(
    LibraryRemoteReference reference,
    String document,
  ) => reference.provider == 'baidu' || reference.provider == 'quark'
      ? _remoteRelocationAtFile(
          document,
          _remoteAccountKey(reference.provider, reference.accountId),
          reference.fileId,
        )
      : null;

  bool _isRetiredRemoteReference(
    LibraryRemoteReference reference,
    String document,
  ) =>
      _referenceRelocation(reference, document)?['previous_file_id'] ==
      reference.fileId;

  String? _currentBaiduUploadFile(String document, BaiduUploadedReplica link) {
    var file = link.fsid;
    final visited = <String>{};
    while (visited.add(file)) {
      final latest = _remoteRelocationAtFile(document, link.accountKey, file);
      if (latest == null || latest['previous_file_id'] != file) return file;
      file = latest['file_id'] as String;
    }
    return null;
  }

  void _applyRemoteRelocations(
    String document,
    String account,
    Iterable<String> files, {
    String provider = 'baidu',
  }) {
    final accountKey = _remoteAccountKey(provider, account);
    for (final file in files) {
      final latest = _remoteRelocationAtFile(document, accountKey, file)!;
      if (latest['previous_file_id'] == file) {
        final retired = LibraryRemoteReference(
          documentId: document,
          provider: provider,
          accountId: account,
          fileId: file,
        );
        _database.execute(
          '''
          DELETE FROM library_remote_replicas WHERE document_id=? AND provider=? AND account_id=? AND file_id=?
        ''',
          [document, provider, account, file],
        );
        _database.execute(
          '''
          DELETE FROM document_replicas WHERE document_id=? AND location=? AND kind='remote'
          AND (id=? OR source_id IN (SELECT id FROM source_accounts WHERE provider=? AND account_id=?)
            OR (?='baidu' AND id=? AND EXISTS (SELECT 1 FROM library_baidu_uploads WHERE document_id=? AND account_key=? AND fsid=?)))
        ''',
          [
            document,
            retired.locator,
            retired.boundId,
            provider,
            account,
            provider,
            '$_baiduUploadReplicaPrefix$document',
            document,
            accountKey,
            file,
          ],
        );
      } else {
        _database.execute(
          '''
          INSERT INTO library_remote_replicas VALUES (?,?,?,?,?,?)
          ON CONFLICT(document_id,provider,account_id,file_id) DO UPDATE SET size=excluded.size,revision=excluded.revision
        ''',
          [
            document,
            provider,
            account,
            file,
            latest['size'],
            latest['revision'],
          ],
        );
      }
    }
    if (provider != 'baidu') return;
    final upload = _database
        .select(
          '''
      SELECT fsid FROM library_baidu_uploads WHERE document_id=? AND account_key=?
    ''',
          [document, accountKey],
        )
        .firstOrNull;
    if (upload != null) {
      final previous = upload['fsid'] as String;
      final current = _currentBaiduUploadFile(
        document,
        BaiduUploadedReplica(accountKey: accountKey, fsid: previous),
      );
      if (current == null) {
        _database.execute(
          'DELETE FROM library_baidu_uploads WHERE document_id=? AND account_key=?',
          [document, accountKey],
        );
      } else if (current != previous) {
        _database.execute(
          'UPDATE library_baidu_uploads SET fsid=? WHERE document_id=? AND account_key=?',
          [current, document, accountKey],
        );
      }
    }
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

  bool hasRemoteReferences(String provider) => _database.select(
    'SELECT 1 FROM library_remote_replicas WHERE provider=? LIMIT 1',
    [provider],
  ).isNotEmpty;

  Set<DocumentId> documentsWithRemoteReferences(Iterable<DocumentId> ids) {
    if (ids.isEmpty) return const {};
    return {
      for (final row in _database.select(
        '''SELECT DISTINCT document_id FROM library_remote_replicas
          WHERE document_id IN (SELECT value FROM json_each(?))''',
        [jsonEncode(ids.map((id) => id.value).toList())],
      ))
        DocumentId(row['document_id'] as String),
    };
  }

  /// Export current verified registrations and references received before
  /// this device authorizes the account.
  List<LibraryRemoteReference> exportRemoteReferences({
    bool allowQuarkLocal = false,
  }) {
    // The existing registration is stable within a catalog transaction. A
    // matching Baidu file with no new evidence has nothing to register.
    for (final row in _database.select(
      """
      SELECT a.provider,a.account_id,a.auth_profile_id,a.quark_pin_verifier,
        r.location,r.document_id,d.expected_remote_size,d.expected_remote_revision
      FROM document_replicas r JOIN source_accounts a ON r.source_id=a.id
      JOIN documents d ON d.id=r.document_id
      WHERE r.kind='remote' AND r.id NOT LIKE 'sync-remote-%'
        AND r.id NOT LIKE 'quark-local-repair-%'
        AND r.id NOT LIKE 'baidu-upload-%'
        AND EXISTS (SELECT 1 FROM publication_documents WHERE document_id=d.id)
        AND NOT EXISTS (SELECT 1 FROM catalog_resources cr WHERE cr.document_id=d.id)
        AND (?=0 OR a.provider<>'baidu' OR NOT EXISTS (
          SELECT 1 FROM library_remote_replicas registered
          WHERE registered.document_id=d.id AND registered.provider='baidu'
            AND registered.account_id=a.account_id
            AND substr(r.location,1,5)='file:'
            AND registered.file_id=substr(r.location,6)
            AND (registered.size IS NOT NULL OR d.expected_remote_size IS NULL)
            AND (registered.revision IS NOT NULL OR d.expected_remote_revision IS NULL)
        ))
      """,
      [_organizationDepth],
    )) {
      _recordRemoteReference(row, allowQuarkLocal: allowQuarkLocal);
    }
    return [
      for (final row in _database.select(
        """
        SELECT r.*, a.quark_pin_verifier FROM library_remote_replicas r
        LEFT JOIN source_accounts a ON r.provider='quark' AND a.provider=r.provider
          AND a.account_id=r.account_id AND a.auth_profile_id=?
        WHERE EXISTS (SELECT 1 FROM publication_documents WHERE document_id=r.document_id)
        AND NOT EXISTS (SELECT 1 FROM catalog_resources cr WHERE cr.document_id=r.document_id)
        AND (r.provider NOT IN ('baidu','quark') OR (
          SELECT m.previous_file_id=r.file_id FROM library_remote_relocations m JOIN documents d
            ON d.id=m.document_id AND d.format=m.format AND d.fingerprint=m.fingerprint AND d.page_count=m.page_count
          WHERE m.document_id=r.document_id AND m.account_id=r.account_id
          AND (m.account_key GLOB 'quark:*')=(r.provider='quark')
          AND (m.previous_file_id=r.file_id OR m.file_id=r.file_id)
          ORDER BY m.updated_at_us DESC,m.id DESC LIMIT 1
        ) IS NOT 1)
        ORDER BY r.document_id,r.provider,r.account_id,r.file_id
        """,
        [quarkLocalAuthProfileId],
      ))
        if (LibraryRemoteReference.hasPortableAccount(
          row['provider'] as String,
          row['account_id'] as String,
          allowQuarkLocal:
              allowQuarkLocal &&
              isPortableQuarkPinVerifier(row['quark_pin_verifier'] as String?),
        ))
          LibraryRemoteReference(
            documentId: row['document_id'] as String,
            provider: row['provider'] as String,
            accountId: row['account_id'] as String,
            fileId: row['file_id'] as String,
            size: row['size'] as int?,
            revision: row['revision'] as String?,
          ),
    ];
  }

  void _recordRemoteReference(Row row, {bool allowQuarkLocal = false}) {
    final provider = row['provider'] as String;
    final local =
        provider == 'quark' &&
        row['auth_profile_id'] == quarkLocalAuthProfileId;
    if (local &&
        !(allowQuarkLocal &&
            isPortableQuarkPinVerifier(row['quark_pin_verifier'] as String?))) {
      return;
    }
    final locator = row['location'] as String;
    final file = LibraryRemoteReference.fileIdForLocator(provider, locator);
    if (file == null) return;
    LibraryRemoteReference reference;
    try {
      reference = LibraryRemoteReference.fromJson([
        row['document_id'],
        provider,
        row['account_id'],
        file,
        row['expected_remote_size'],
        row['expected_remote_revision'],
      ], allowQuarkLocal: local && allowQuarkLocal);
    } on FormatException {
      return;
    }
    if ((local && !reference.isQuarkLocal) ||
        _referenceRelocation(reference, reference.documentId) != null) {
      return;
    }
    _saveRemoteReference(reference, reference.documentId);
  }

  PreparedStatement? _saveRemoteReferenceStatement;

  bool _saveRemoteReference(LibraryRemoteReference reference, String document) {
    final statement = _saveRemoteReferenceStatement ??= _database.prepare("""
      INSERT INTO library_remote_replicas
      SELECT ?1,?2,?3,?4,?5,?6
      WHERE EXISTS (SELECT 1 FROM publication_documents WHERE document_id=?1)
        AND NOT EXISTS (SELECT 1 FROM catalog_resources WHERE document_id=?1)
      ON CONFLICT(document_id,provider,account_id,file_id) DO UPDATE SET
        size=COALESCE(library_remote_replicas.size,excluded.size),
        revision=COALESCE(library_remote_replicas.revision,excluded.revision)
      WHERE (library_remote_replicas.size IS NULL AND excluded.size IS NOT NULL)
         OR (library_remote_replicas.revision IS NULL AND excluded.revision IS NOT NULL)
      """);
    statement.execute([
      document,
      reference.provider,
      reference.accountId,
      reference.fileId,
      reference.size,
      reference.revision,
    ]);
    return _database.updatedRows > 0;
  }

  int mergeRemoteReferences(
    Iterable<LibraryRemoteReference> references, {
    bool allowQuarkLocal = false,
  }) => commitOrganizationChanges(() {
    var changed = 0;
    final aliases = organizationDocumentAliases();
    for (final reference in references) {
      if (!LibraryRemoteReference.hasPortableAccount(
        reference.provider,
        reference.accountId,
        allowQuarkLocal: allowQuarkLocal,
      )) {
        continue;
      }
      final document = aliases[reference.documentId] ?? reference.documentId;
      // A verified move supersedes stale size/revision evidence as well as
      // old positive references from snapshots that predate the move.
      if (_referenceRelocation(reference, document) != null) continue;
      // The descriptor's first known version belongs to the registered book.
      // A later version cannot rebind established pages to changed bytes.
      if (_saveRemoteReference(reference, document)) changed++;
    }
    return changed;
  }, notify: false);

  int reconcileRemoteReferences(
    Map<(String, String), SourceId> authorized, {
    bool allowQuarkLocal = false,
  }) => commitOrganizationChanges(
    () => _bindRemoteReferences(
      authorized,
      exportRemoteReferences(allowQuarkLocal: allowQuarkLocal),
    ),
    notify: false,
  );

  ({int bindings, List<LibraryRemoteReference> references})
  reconcileAndExportRemoteReferences(
    Map<(String, String), SourceId> authorized, {
    bool allowQuarkLocal = false,
  }) => commitOrganizationChanges(() {
    final registered = exportRemoteReferences(allowQuarkLocal: allowQuarkLocal);
    final bindings = _bindRemoteReferences(authorized, registered);
    // Binding a pending document can enrich version evidence for its other
    // registrations. With unchanged bindings the first export is already final.
    return (
      bindings: bindings,
      references: bindings == 0
          ? registered
          : exportRemoteReferences(allowQuarkLocal: allowQuarkLocal),
    );
  }, notify: false);

  int _bindRemoteReferences(
    Map<(String, String), SourceId> authorized,
    List<LibraryRemoteReference> registered,
  ) {
    final wanted = <String, (DocumentReplica, LibraryRemoteReference)>{};
    final ambiguous = <(SourceId, String)>{};
    final seen = <(SourceId, String)>{};
    for (final link in registered) {
      final source = authorized[(link.provider, link.accountId)];
      if (source == null) continue;
      final locator = link.locator;
      final object = (source, locator);
      if (!seen.add(object)) ambiguous.add(object);
      if (link.isQuarkLocal &&
          _database
              .select(
                """
          SELECT 1 FROM document_replicas
          WHERE document_id=? AND source_id=? AND kind='remote'
            AND id NOT LIKE 'sync-remote-%' LIMIT 1
          """,
                [link.documentId, source.value],
              )
              .isNotEmpty) {
        // A verified or explicitly registered device-local copy takes
        // precedence over an older snapshot for this source and book.
        continue;
      }
      final row = _database.select(
        'SELECT fingerprint,page_count FROM documents WHERE id=?',
        [link.documentId],
      ).single;
      if (row['page_count'] == 0 &&
          (link.provider == 'quark'
              ? link.revision == null || link.size == null
              : link.revision == null && link.size == null)) {
        // A pending Quark document has no fingerprint. Require both pieces
        // of version evidence before granting its receiving device access.
        continue;
      }
      if (row['page_count'] != 0 && row['fingerprint'] == null) continue;
      final boundId = link.boundId;
      final replica = DocumentReplica(
        id: DocumentReplicaId(boundId),
        documentId: DocumentId(link.documentId),
        sourceId: source,
        locator: SourceLocator(locator),
        kind: DocumentReplicaKind.remote,
        fingerprint: row['fingerprint'] as String?,
      );
      wanted[boundId] = (replica, link);
    }
    wanted.removeWhere(
      (_, value) => ambiguous.contains((value.$1.sourceId, value.$1.location)),
    );
    var changed = 0;
    for (final row in _database.select(
      "SELECT id,source_id,location FROM document_replicas WHERE id LIKE 'sync-remote-%'",
    )) {
      final id = row['id'] as String;
      final existing = wanted[id]?.$1;
      if (existing != null &&
          existing.sourceId.value == row['source_id'] &&
          existing.location == row['location']) {
        wanted.remove(id);
      } else {
        _database.execute('DELETE FROM document_replicas WHERE id=?', [id]);
        changed++;
      }
    }
    for (final (replica, link) in wanted.values) {
      if (_database.select(
        'SELECT 1 FROM document_replicas WHERE source_id=? AND location=?',
        [replica.sourceId.value, replica.location],
      ).isNotEmpty)
        continue;
      _database.execute(
        """
        UPDATE documents SET expected_remote_size=COALESCE(expected_remote_size,?),
          expected_remote_revision=COALESCE(expected_remote_revision,?)
        WHERE id=? AND page_count=0
        """,
        [link.size, link.revision, link.documentId],
      );
      _writeReplica(replica);
      changed++;
    }
    return changed;
  }

  /// Remove library membership and remember every known identity for this
  /// record. The document and its pages stay available for existing notes.
  int mergeLibraryDeletions(
    Iterable<DocumentId> ids, {
    bool allowCatalogDocuments = false,
  }) {
    return commitOrganizationChanges(() {
      var changed = 0;
      for (final id in ids) {
        if (!allowCatalogDocuments && onlineCatalogs.isCatalogDocument(id)) {
          continue;
        }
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
          final catalogDocument = onlineCatalogs.isCatalogDocument(
            DocumentId(value),
          );
          if (catalogDocument)
            onlineCatalogs.retainMemberships(DocumentId(value));
          _database.execute(
            'DELETE FROM publication_documents WHERE document_id=?',
            [value],
          );
          _database.execute(
            'DELETE FROM document_chapter_cache WHERE document_id=?',
            [value],
          );
          _database.execute(
            'DELETE FROM document_shared_chapters WHERE document_id=?',
            [value],
          );
          _database.execute(
            'DELETE FROM document_read_overrides WHERE document_id=?',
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
          _database.execute(
            'DELETE FROM library_remote_replicas WHERE document_id=?',
            [value],
          );
          _database.execute(
            'DELETE FROM library_remote_relocations WHERE document_id=?',
            [value],
          );
          // Free the provider's unique source/location for an explicit
          // reimport. Managed and original files are never touched here.
          if (catalogDocument) {
            onlineCatalogs.markMembership(DocumentId(value));
          } else {
            _database.execute(
              "DELETE FROM document_replicas WHERE document_id=? AND kind='remote'",
              [value],
            );
          }
        }
      }
      return changed;
    }, notify: false);
  }

  bool _libraryRecordDeleted(DocumentId id) => _database.select(
    'SELECT 1 FROM library_deleted_documents WHERE document_id=?',
    [id.value],
  ).isNotEmpty;

  PreparedStatement? _incomingDocumentStatement;

  // A large metadata edit usually brings the same document IDs back. Titles,
  // editions and shelf membership are merged separately by the journals. Skip
  // the per-document lookups only if *no* entry can add a link, introduce an
  // ID or enrich a synced copy. Otherwise replay the whole batch in order:
  // earlier rows can affect later aliases, including portable versions.
  bool _documentsAlreadyMaterialized(List<LibraryEntry> entries) {
    final groups = <(bool, bool), List<String>>{};
    for (final entry in entries) {
      final doc = entry.document;
      if (entry.baiduUpload != null ||
          entry.originLocations.isNotEmpty ||
          _unsafeImportId.hasMatch(doc.id.value)) {
        return false;
      }
      final evidence = (doc.pageCount > 0, doc.fingerprint != null);
      (groups[evidence] ??= []).add(doc.id.value);
    }
    for (final group in groups.entries) {
      final (pages, fingerprint) = group.key;
      if (_database
          .select(
            '''
        SELECT 1 FROM json_each(?) incoming
        LEFT JOIN documents d ON d.id=incoming.value
        WHERE d.id IS NULL OR (
          ((? AND d.page_count=0) OR (? AND d.fingerprint IS NULL))
          AND EXISTS (SELECT 1 FROM library_synced_documents WHERE document_id=d.id)
        ) LIMIT 1
        ''',
            [jsonEncode(group.value), pages, fingerprint],
          )
          .isNotEmpty) {
        return false;
      }
    }
    return true;
  }

  /// Materialize records without granting file access. Imports already owned
  /// by this device keep their metadata and replicas.
  int mergeLibraryEntries(
    Iterable<LibraryEntry> incoming, {
    Map<DocumentId, List<LibraryRemoteReference>> portableReferences = const {},
  }) {
    return commitOrganizationChanges(() {
      if (incoming is List<LibraryEntry> &&
          incoming.length >= _importBatchSize) {
        if (portableReferences.isEmpty &&
            _insertIntoEmptyLibrary(_database, incoming)) {
          return incoming.length;
        }
        if (_documentsAlreadyMaterialized(incoming)) return 0;
      }
      var changed = 0;
      // Portable references are persisted after this catalog merge. Index the
      // accepted entries here so the next peer can match them in this exchange.
      final acceptedRemoteVersions = <_RemoteVersionKey, Set<DocumentId>>{};
      void indexRemoteVersions(
        DocumentId documentId,
        Iterable<LibraryRemoteReference> references,
      ) {
        for (final reference in references) {
          final key = _remoteVersionKey(reference);
          if (key == null ||
              _isRetiredRemoteReference(reference, documentId.value))
            continue;
          acceptedRemoteVersions.putIfAbsent(key, () => {}).add(documentId);
        }
      }

      // Always re-read the row: an earlier entry in this same exchange can
      // insert the document or fill in its previously unknown version.
      final lookup = _incomingDocumentStatement ??= _database.prepare('''
        SELECT d.id, d.format, d.page_count, d.fingerprint,
               synced.document_id IS NOT NULL AS synced
        FROM (SELECT ? AS id) incoming
        LEFT JOIN documents d ON d.id=incoming.id
        LEFT JOIN library_synced_documents synced ON synced.document_id=d.id
        WHERE NOT EXISTS (SELECT 1 FROM library_deleted_documents WHERE document_id=incoming.id)
          AND NOT EXISTS (SELECT 1 FROM catalog_resources WHERE document_id=incoming.id)
      ''');
      for (final entry in incoming) {
        final document = entry.document;
        if (document.pageCount < 0) continue;
        final exact = lookup.select([document.id.value]).firstOrNull;
        if (exact == null) continue;
        final references = portableReferences[document.id] ?? const [];
        if (exact['id'] != null) {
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
          indexRemoteVersions(document.id, references);
          continue;
        }
        final equivalent =
            _equivalentLibraryDocument(document) ??
            _equivalentRemoteDocument(
              document,
              references,
              acceptedRemoteVersions,
            );
        if (equivalent != null) {
          _database.execute(
            'INSERT OR IGNORE INTO library_synced_aliases VALUES (?, ?)',
            [document.id.value, equivalent.value],
          );
          final aliased = _database.updatedRows > 0;
          final linked = _mergeBaiduUpload(equivalent, entry);
          if (_recordOrigins(equivalent, entry.originLocations) ||
              linked ||
              aliased) {
            changed++;
          }
          continue;
        }
        _insertSyncedEntry(entry);
        _mergeBaiduUpload(document.id, entry);
        indexRemoteVersions(document.id, references);
        changed++;
      }
      return changed;
    }, notify: false);
  }

  /// The provider's own object and version identify repeat registrations.
  /// Independent account IDs and ambiguous matches remain separate books.
  DocumentId? _equivalentRemoteDocument(
    Document document,
    Iterable<LibraryRemoteReference> references,
    Map<_RemoteVersionKey, Set<DocumentId>> acceptedRemoteVersions,
  ) {
    final candidates = <String>{};
    final alias = _database
        .select(
          '''
      SELECT document_id FROM library_synced_aliases WHERE peer_document_id=?
    ''',
          [document.id.value],
        )
        .firstOrNull;
    final documentId = alias?['document_id'] as String? ?? document.id.value;
    for (final reference in references) {
      final key = _remoteVersionKey(reference);
      if (key == null || _isRetiredRemoteReference(reference, documentId))
        continue;
      for (final row in _database.select(
        """
        SELECT d.* FROM library_remote_replicas r
        JOIN documents d ON d.id=r.document_id
        WHERE provider=? AND account_id=? AND file_id=? AND size=? AND revision=?
          AND EXISTS (SELECT 1 FROM publication_documents WHERE document_id=d.id)
          AND NOT EXISTS (SELECT 1 FROM catalog_resources cr WHERE cr.document_id=d.id)
        """,
        [key.provider, key.accountId, key.fileId, key.size, key.revision],
      )) {
        if (!_isRetiredRemoteReference(reference, row['id'] as String) &&
            _compatibleSyncDocument(row, document))
          candidates.add(row['id'] as String);
      }
      for (final accepted in acceptedRemoteVersions[key] ?? const {}) {
        if (candidates.contains(accepted.value)) continue;
        final row = _database.select('SELECT * FROM documents WHERE id=?', [
          accepted.value,
        ]).single;
        if (_compatibleSyncDocument(row, document)) {
          candidates.add(accepted.value);
        }
      }
    }
    return candidates.length == 1 ? DocumentId(candidates.single) : null;
  }

  static _RemoteVersionKey? _remoteVersionKey(
    LibraryRemoteReference reference,
  ) {
    final size = reference.size;
    final revision = reference.revision;
    if (size == null ||
        revision == null ||
        !LibraryRemoteReference.hasPortableAccount(
          reference.provider,
          reference.accountId,
        )) {
      return null;
    }
    return (
      provider: reference.provider,
      accountId: reference.accountId,
      fileId: reference.fileId,
      size: size,
      revision: revision,
    );
  }

  bool acceptsOrganizationDocument(
    Document document,
    Map<String, String> aliases,
  ) {
    final id = document.id.value;
    final local = aliases[id] ?? id;
    if (onlineCatalogs.isCatalogDocument(DocumentId(local))) return false;
    final row = _database.select('SELECT * FROM documents WHERE id=?', [
      local,
    ]).firstOrNull;
    return row != null && _compatibleSyncDocument(row, document);
  }

  /// Peer IDs whose local document is missing, belongs to the online catalog,
  /// or has an incompatible version. Keep the peer ID when resolving aliases.
  Set<String> rejectedOrganizationDocuments(
    List<LibraryEntry> entries,
    Map<String, String> aliases,
  ) {
    if (entries.isEmpty) return const {};
    final localIds = {
      for (final entry in entries)
        aliases[entry.document.id.value] ?? entry.document.id.value,
    };
    final known = {
      for (final row in _database.select(
        '''
        SELECT id,format,fingerprint,page_count FROM documents d
        WHERE id IN (SELECT value FROM json_each(?))
          AND NOT EXISTS (SELECT 1 FROM catalog_resources WHERE document_id=d.id)
      ''',
        [jsonEncode(localIds.toList())],
      ))
        row['id'] as String: row,
    };
    final rejected = <String>{};
    for (final entry in entries) {
      final id = entry.document.id.value;
      final row = known[aliases[id] ?? id];
      if (row == null || !_compatibleSyncDocument(row, entry.document)) {
        rejected.add(id);
      }
    }
    return rejected;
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
      WHERE a.peer_document_id=? AND d.format=? AND d.fingerprint=? AND d.page_count=?
      AND NOT EXISTS (SELECT 1 FROM catalog_resources cr WHERE cr.document_id=d.id)''',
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
      AND NOT EXISTS (SELECT 1 FROM catalog_resources cr WHERE cr.document_id=d.id)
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

  // SQLite imports can retain Z while the wire serializer writes .000Z.
  // Distinguish collisions by the creation instant, not its precision.
  static bool _sameCreation(Object? stored, String incoming) {
    if (stored == incoming) return true;
    if (stored is! String) return false;
    final local = DateTime.tryParse(stored), peer = DateTime.tryParse(incoming);
    return local != null && peer != null && local.isAtSameMomentAs(peer);
  }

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
    final seriesId =
        knownSeries == null || _sameCreation(knownSeries['created_at'], created)
        ? series.id.value
        : _mirrorId('series', [series.id.value, created]);
    _database.execute(
      '''INSERT OR IGNORE INTO series
      (id, title, sort_title, original_title, author, description, publication_status, created_at, updated_at)
      VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)''',
      [
        seriesId,
        series.title,
        series.sortTitle,
        series.originalTitle,
        series.author,
        series.description,
        series.publicationStatus.name,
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
      _writeDocumentEdition(
        document.id,
        entry.edition,
        manual: entry.editionIsManual,
      );
    }
    _recordOrigins(document.id, entry.originLocations);
  }

  /// Preserve legacy same-ID collisions using the established mirror
  /// namespaces and the series' immutable creation evidence.
  OrganizationSnapshot remapOrganizationIdentities(
    OrganizationSnapshot snapshot, {
    OrganizationSnapshot? identityEvidence,
  }) {
    final identities = identityEvidence ?? snapshot;
    final localSeries = {
      for (final row in _database.select('SELECT id,created_at FROM series'))
        row['id'] as String: row['created_at'] as String,
    };
    final seriesAliases = <String, String>{};
    for (final entry in identities.seriesCreationTimes.entries) {
      final id = entry.key;
      final created = entry.value;
      final existing = localSeries[id];
      if (existing != null && !_sameCreation(existing, created)) {
        seriesAliases[id] = _mirrorId('series', [id, created]);
        continue;
      }
      final original = _unmirrorId('series', id);
      if (original != null &&
          _sameCreation(original.$2, created) &&
          _sameCreation(localSeries[original.$1], created)) {
        seriesAliases[id] = original.$1;
      }
    }
    if (seriesAliases.isEmpty) return snapshot;
    final localPublications = {
      for (final row in _database.select(
        'SELECT id,series_id FROM publications',
      ))
        row['id'] as String: row['series_id'] as String,
    };
    final publications = <String, String>{};
    for (final entry in identities.publicationSeries.entries) {
      final id = entry.key;
      final series = seriesAliases[entry.value];
      if (series == null || localPublications[id] == series) continue;
      final original = _unmirrorId('publication', id);
      if (original != null && localPublications[original.$1] == series) {
        publications[id] = original.$1;
      } else if (localPublications.containsKey(id)) {
        publications[id] = _mirrorId('publication', [id, series]);
      }
    }
    return snapshot.remapCatalogIdentities(
      series: seriesAliases,
      publications: publications,
    );
  }

  static (String, String)? _unmirrorId(String type, String id) {
    final prefix = 'sync-$type-';
    if (!id.startsWith(prefix)) return null;
    try {
      final value = jsonDecode(
        utf8.decode(base64Url.decode(id.substring(prefix.length))),
      );
      if (value case [final String original, final String evidence]) {
        return (original, evidence);
      }
    } on FormatException {
      return null;
    }
    return null;
  }

  static String _mirrorId(String type, List<String> parts) =>
      'sync-$type-${base64Url.encode(utf8.encode(jsonEncode(parts)))}';

  PreparedStatement? _recordOriginStatement;

  bool _recordOrigins(DocumentId documentId, Iterable<String> locations) {
    var changed = false;
    for (final location in locations) {
      if (location.isEmpty || location.contains('\u0000')) continue;
      final insert = _recordOriginStatement ??= _database.prepare(
        'INSERT OR IGNORE INTO library_import_locations VALUES (?, ?)',
      );
      insert.execute([documentId.value, location]);
      changed |= _database.updatedRows > 0;
    }
    return changed;
  }

  /// Remember additional locations for a copy already verified by the importer.
  void rememberImportLocations(DocumentId id, Iterable<String> locations) =>
      commitOrganizationChanges(() {
        if (_recordOrigins(id, locations)) organizationDidChange();
      });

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

    return commitOrganizationChanges(() {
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
      if (candidates.length != 1) return null;
      final id = DocumentId(candidates.single['id'] as String);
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
      if (document.originalFilename case final filename?) {
        _database.execute(
          'UPDATE documents SET original_filename=? WHERE id=? AND original_filename IS NULL',
          [filename, id.value],
        );
      }
      _database.execute(
        'DELETE FROM library_synced_documents WHERE document_id=?',
        [id.value],
      );
      _reprojectEditorial(id);
      organizationDidChange();
      return id;
    }, notify: false);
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
    final preserveNumber = _hasEditorialPublicationNumber(publication.id)
        ? 1
        : 0;
    if (!existingSeries)
      _database.execute(
        '''INSERT INTO series
        (id, title, original_title, author, cover_uri, description, publication_status, created_at, updated_at)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(id) DO UPDATE SET
          title=CASE WHEN EXISTS(SELECT 1 FROM series_field_locks WHERE series_id=series.id AND field='title')
            THEN series.title ELSE excluded.title END,
          author=CASE WHEN EXISTS(SELECT 1 FROM series_field_locks WHERE series_id=series.id AND field='author')
            THEN series.author ELSE excluded.author END,
          cover_uri=CASE WHEN EXISTS(SELECT 1 FROM series_field_locks WHERE series_id=series.id AND field='cover_uri')
            THEN series.cover_uri ELSE excluded.cover_uri END,
          description=CASE WHEN EXISTS(SELECT 1 FROM series_field_locks WHERE series_id=series.id AND field='description')
            THEN series.description ELSE excluded.description END,
          publication_status=CASE WHEN EXISTS(SELECT 1 FROM series_field_locks WHERE series_id=series.id AND field='publication_status')
            THEN series.publication_status ELSE excluded.publication_status END,
          updated_at=excluded.updated_at''',
        [
          entry.series.id.value,
          entry.series.title,
          entry.series.originalTitle,
          entry.series.author,
          entry.series.coverUri?.toString(),
          entry.series.description,
          entry.series.publicationStatus.name,
          entry.series.createdAt.toUtc().toIso8601String(),
          entry.series.updatedAt.toUtc().toIso8601String(),
        ],
      );
    _database.execute(
      '''INSERT INTO publications
        (id, series_id, type, title, sort_order, number, release_date, cover_uri, full_title, custom_display_title)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(id) DO UPDATE SET series_id=excluded.series_id, type=excluded.type,
          sort_order=CASE WHEN $preserveNumber=1 THEN publications.sort_order ELSE excluded.sort_order END,
          number=CASE WHEN $preserveNumber=1 THEN publications.number ELSE excluded.number END,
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
        normalizePublicationFullTitle(publication.fullTitle),
        publication.hasDisplayTitle ? 1 : 0,
      ],
    );
    _database.execute(
      '''INSERT INTO documents
        (id, format, title, page_count, fingerprint, created_at, updated_at, preparation_error, expected_remote_size, expected_remote_revision, original_filename)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(id) DO UPDATE SET format=excluded.format, title=excluded.title,
          page_count=excluded.page_count,
          original_filename=COALESCE(documents.original_filename, excluded.original_filename),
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
        document.originalFilename,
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
      _reprojectEditorial(document.id);
    }
    if (entry.replica case final replica?) {
      _writeReplica(replica, documentId: document.id);
      if (replica.kind == DocumentReplicaKind.remote) {
        final reference = _database
            .select(
              """
          SELECT a.provider,a.account_id,a.auth_profile_id,r.location,r.document_id,
            d.expected_remote_size,d.expected_remote_revision
          FROM document_replicas r JOIN source_accounts a ON r.source_id=a.id
          JOIN documents d ON d.id=r.document_id WHERE r.id=?
          """,
              [replica.id.value],
            )
            .firstOrNull;
        if (reference != null) _recordRemoteReference(reference);
      }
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
    if (onlineCatalogs.isCatalogDocument(progress.documentId)) {
      onCatalogProgressChanged?.call();
    } else {
      onLocalProgressChanged?.call();
    }
  }

  @override
  void setDocumentRead(DocumentId id, bool isRead) {
    _database.execute(
      '''INSERT INTO document_read_overrides(document_id, is_read)
      SELECT ?, ? WHERE EXISTS (SELECT 1 FROM publication_documents WHERE document_id=?)
      ON CONFLICT(document_id) DO UPDATE SET is_read=excluded.is_read''',
      [id.value, isRead ? 1 : 0, id.value],
    );
    if (onlineCatalogs.isCatalogDocument(id)) {
      onlineCatalogs.markMembership(id, readOnly: true);
      onLocalLibraryChanged?.call();
    }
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

  /// Device history keeps one record per document, including those no longer
  /// linked to a publication or without a signature eligible for merging.
  List<
    ({
      DocumentProgress progress,
      String format,
      String? fingerprint,
      int pageCount,
    })
  >
  readDocumentProgress({bool includeCatalogDocuments = true}) => [
    for (final row in _database.select('''
      SELECT rp.document_id, rp.page_id, rp.page_index, rp.updated_at,
             rp.completed, d.format, d.fingerprint, d.page_count
      FROM reading_progress rp JOIN documents d ON d.id=rp.document_id
      ${includeCatalogDocuments ? '' : '''WHERE NOT EXISTS (
        SELECT 1 FROM catalog_resources cr WHERE cr.document_id=d.id
      )'''}
      ORDER BY rp.document_id
    '''))
      (
        progress: DocumentProgress(
          documentId: DocumentId(row['document_id'] as String),
          pageId: row['page_id'] == null
              ? null
              : PageId(row['page_id'] as String),
          pageIndex: row['page_index'] as int,
          updatedAt: DateTime.parse(row['updated_at'] as String),
          completed: row['completed'] == 1,
        ),
        format: row['format'] as String,
        fingerprint: row['fingerprint'] as String?,
        pageCount: row['page_count'] as int,
      ),
  ];

  /// Titles for reading history without reading the full library export.
  /// Return every publication link so callers can check series visibility.
  List<({DocumentId documentId, SeriesId seriesId, String work, String volume})>
  readProgressTitles() => [
    for (final row in _database.select('''
      SELECT rp.document_id, s.id AS series_id, s.title AS work, p.title AS volume
      FROM reading_progress rp
      JOIN publication_documents pd ON pd.document_id=rp.document_id
      JOIN publications p ON p.id=pd.publication_id
      JOIN series s ON s.id=p.series_id
      WHERE NOT EXISTS (
        SELECT 1 FROM catalog_resources cr WHERE cr.document_id=rp.document_id
      )
      ORDER BY rp.document_id, p.sort_order, p.title COLLATE NOCASE, p.id
    '''))
      (
        documentId: DocumentId(row['document_id'] as String),
        seriesId: SeriesId(row['series_id'] as String),
        work: row['work'] as String,
        volume: row['volume'] as String,
      ),
  ];

  /// Uses the stored content signature and page count, independent of each
  /// installation's document IDs and the paths used to import a comic.
  Map<ProgressSyncIdentity, ProgressSyncValue> exportReadingProgress({
    Set<SeriesId> excludedSeries = const {},
    bool includeStableCatalog = false,
  }) {
    final rows = _progressSyncRows(
      excludedSeries,
      includeStableCatalog: includeStableCatalog,
    );
    return {
      for (final entry in rows.entries)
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
    return mergeMatchingReadingProgress(
      (identity) => incoming[identity],
      excludedSeries: const {},
    );
  }

  /// Resolve external keys only for eligible local editions, including
  /// unread ones. A failed lookup rolls back the entire merge.
  int mergeMatchingReadingProgress(
    ProgressSyncValue? Function(ProgressSyncIdentity) lookup, {
    required Set<SeriesId> excludedSeries,
    bool includeStableCatalog = false,
  }) {
    return commitOrganizationChanges(() {
      var changed = 0;
      final rows = _progressSyncRows(
        excludedSeries,
        includeStableCatalog: includeStableCatalog,
      );
      for (final entry in rows.entries) {
        final value = lookup(entry.key);
        if (value == null ||
            value.pageIndex < 0 ||
            value.pageIndex >= entry.key.pageCount) {
          continue;
        }
        final updatedAt = _dateOrNull(entry.value['updated_at'] as String?);
        if (updatedAt != null) {
          final current = (
            pageIndex: entry.value['page_index'] as int,
            completed: entry.value['completed'] == 1,
            updatedAt: updatedAt,
          );
          if (compareReadingProgressForSync(value, current) <= 0) continue;
        }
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
      return changed;
    }, notify: false);
  }

  Map<ProgressSyncIdentity, Row> _progressSyncRows(
    Set<SeriesId> excludedSeries, {
    required bool includeStableCatalog,
  }) {
    final unique = <ProgressSyncIdentity, Row>{};
    final excluded = <ProgressSyncIdentity>{};
    // Keep hidden rows in the uniqueness check. Hiding one of two identical
    // copies must never make the other copy eligible for sync.
    final visibility = excludedSeries.isEmpty
        ? ''
        : '''
      , d.id IN (
          SELECT pd.document_id FROM publication_documents pd
          JOIN publications p ON p.id=pd.publication_id
          WHERE p.series_id IN (SELECT value FROM json_each(?))
        ) AS hidden''';
    final arguments = [
      if (excludedSeries.isNotEmpty)
        jsonEncode(excludedSeries.map((id) => id.value).toList()),
    ];
    void retain(ProgressSyncIdentity key, Row row, {bool hidden = false}) {
      if (unique.containsKey(key) || hidden) {
        excluded.add(key);
      }
      unique[key] = row;
    }

    for (final row in _database.select('''
      SELECT d.id, d.format, d.fingerprint, d.page_count,
             rp.page_index, rp.completed, rp.updated_at
             $visibility
      FROM documents d LEFT JOIN reading_progress rp ON rp.document_id=d.id
      WHERE d.page_count > 0 AND d.fingerprint IS NOT NULL
        AND EXISTS (SELECT 1 FROM publication_documents pd WHERE pd.document_id=d.id)
        AND NOT EXISTS (SELECT 1 FROM catalog_resources cr WHERE cr.document_id=d.id)
    ''', arguments)) {
      final key = (
        format: row['format'] as String,
        fingerprint: row['fingerprint'] as String,
        pageCount: row['page_count'] as int,
      );
      if (canSyncReadingProgress(key)) {
        retain(
          key,
          row,
          hidden: excludedSeries.isNotEmpty && row['hidden'] == 1,
        );
      }
    }
    if (includeStableCatalog && onlineCatalogs.hasSyncData) {
      final connections = {
        for (final connection in onlineCatalogs.connections)
          connection.id: connection,
      };
      final visible = onlineCatalogs.visibility(
        excludedSeries.isEmpty ? null : (id) => !excludedSeries.contains(id),
      );
      // Scope to an OPDS source and stable Atom entry. Independently opened
      // files need a complete content fingerprint. For PSE, only the exact
      // observation previously transferred with the page map can match.
      for (final row in _database.select('''
        SELECT d.id, d.format, d.fingerprint, d.page_count,
               r.connection_id, r.entry_id, r.resource_key, r.content_version,
               rp.page_index, rp.completed, rp.updated_at
        FROM catalog_resources r
        JOIN documents d ON d.id=r.document_id
        JOIN catalog_entries e ON e.connection_id=r.connection_id AND e.entry_id=r.entry_id
        LEFT JOIN reading_progress rp ON rp.document_id=d.id
        WHERE d.page_count>0 AND d.fingerprint IS NOT NULL
          AND json_extract(e.snapshot_json, '\$.identityIsStable')=1
        ''')) {
        final connection = connections[row['connection_id']];
        final entryId = row['entry_id'] as String;
        if (connection == null ||
            !CatalogSyncStore.canSyncEntry(connection, entryId)) {
          continue;
        }
        final edition = (
          format: row['format'] as String,
          fingerprint: row['fingerprint'] as String,
          pageCount: row['page_count'] as int,
        );
        const observation = 'opds-observation-v1:';
        final pse =
            edition.format == 'remotePages' &&
            row['resource_key'] == 'pse' &&
            edition.fingerprint.startsWith(observation) &&
            _sha256Hex.hasMatch(
              edition.fingerprint.substring(observation.length),
            );
        if (!pse && !canSyncReadingProgress(edition)) continue;
        final identity = [
          'opds-progress-v1',
          connection.uri.toString(),
          connection.accountScope,
          entryId,
          row['resource_key'],
          edition.fingerprint,
          if (pse) ...[row['connection_id'], row['content_version'], row['id']],
        ];
        retain(
          (
            format: 'opds:${edition.format}',
            fingerprint: sha256
                .convert(utf8.encode(jsonEncode(identity)))
                .toString(),
            pageCount: edition.pageCount,
          ),
          row,
          hidden: visible.sharesPrivateData(connection.id, entryId),
        );
      }
    }
    for (final key in excluded) {
      unique.remove(key);
    }
    return unique;
  }

  void close() {
    unawaited(_organizationChanges.close());
    unawaited(_chapterDirectoryChanges.close());
    _remoteRelocationAtFileStatement?.dispose();
    _saveRemoteReferenceStatement?.dispose();
    _incomingDocumentStatement?.dispose();
    _recordOriginStatement?.dispose();
    _database.dispose();
  }

  static Uri? _uriOrNull(String? value) =>
      value == null ? null : Uri.tryParse(value);
  static DateTime? _dateOrNull(String? value) =>
      value == null ? null : DateTime.tryParse(value);

  DocumentPage _pageFromRow(Row row) => DocumentPage(
    id: PageId(row['page_id'] as String),
    pageIndex: row['page_index'] as int,
    sourceName: row['source_name'] as String,
    fingerprint: row['fingerprint'] as String?,
    locator: SourcePageLocator.fromJson(
      Map<String, Object?>.from(
        jsonDecode(row['locator_json'] as String) as Map,
      ),
    ),
  );

  List<DocumentPage> _pagesForDocument(String documentId) => [
    for (final row in _database.select(
      '''SELECT * FROM document_pages WHERE document_id = ?
      AND locator_json IS NOT NULL ORDER BY page_index''',
      [documentId],
    ))
      _pageFromRow(row),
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

/// Device snapshots and the local database use the same tie rule so equal-time
/// edits converge regardless of which snapshot was encountered first.
int compareReadingProgressForSync(ProgressSyncValue a, ProgressSyncValue b) {
  final byTime = a.updatedAt.compareTo(b.updatedAt);
  if (byTime != 0) return byTime;
  if (a.completed != b.completed) return a.completed ? 1 : -1;
  return a.pageIndex.compareTo(b.pageIndex);
}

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
