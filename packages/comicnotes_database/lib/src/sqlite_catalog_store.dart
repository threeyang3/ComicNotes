import 'dart:convert';

import 'package:comicnotes_catalogs/comicnotes_catalogs.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:sqlite3/sqlite3.dart';

import 'database_schema.dart';
import 'sqlite_document_store.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

part 'catalog_series.dart';
part 'catalog_sync.dart';
part 'catalog_sync_merge.dart';

/// A retained observation, independent of collection membership and downloads.
final class CatalogSavedEntry {
  const CatalogSavedEntry({
    required this.connectionId,
    required this.entry,
    required this.favorite,
    required this.snapshotRevision,
    required this.createdAt,
    required this.updatedAt,
    this.localTitle,
    this.localSummary,
    this.localCoverUri,
    this.localCoverSet = false,
    this.lastReadDocumentId,
  });

  final String connectionId;
  String get entryId => entry.id;
  final CatalogEntry entry;
  final bool favorite;
  final int snapshotRevision;
  final DateTime createdAt;
  final DateTime updatedAt;
  final String? localTitle;
  final String? localSummary;
  final Uri? localCoverUri;
  final bool localCoverSet;

  /// The concrete version most recently read, independent of which version
  /// was prepared most recently. Resolving it never loads document pages.
  final DocumentId? lastReadDocumentId;
  String get title => localTitle ?? entry.title;
  String? get summary => localSummary ?? entry.summary;
  Uri? get coverUri => localCoverSet ? localCoverUri : null;
}

/// One concrete reading version. Different formats and observations own
/// different documents; a source entry is never a sufficient page identity.
final class CatalogResource {
  const CatalogResource({
    required this.documentId,
    required this.connectionId,
    required this.entryId,
    required this.resourceKey,
    required this.contentVersion,
    required this.format,
    required this.pageCount,
    required this.createdAt,
    this.fingerprint,
  });

  final DocumentId documentId;
  final String connectionId;
  final String entryId;
  final String resourceKey;

  /// Local observation identity, not an Atom update or a signed URL.
  final String contentVersion;
  final DocumentFormat format;
  final int pageCount;
  final String? fingerprint;
  final DateTime createdAt;
}

/// Collection privacy attaches to concrete documents. Favorite flags and
/// local overrides, however, belong to the source entry shared by versions.
final class CatalogVisibility {
  const CatalogVisibility._(this._documents, this._entries);
  static const unrestricted = CatalogVisibility._({}, {});
  final Set<String> _documents;
  final Set<(String, String)> _entries;

  bool isVisible(DocumentId id) => !_documents.contains(id.value);
  bool sharesPrivateData(String connectionId, String entryId) =>
      _entries.contains((connectionId, entryId));

  // Numbered parameter one is shared by the history sort and resume lookup.
  String _exclude(String column) => _documents.isEmpty
      ? ''
      : 'AND $column NOT IN (SELECT value FROM json_each(?1))';
  List<String> get _arguments => [
    if (_documents.isNotEmpty) jsonEncode(_documents.toList()),
  ];
}

/// Retained OPDS personal records in the existing library database.
///
/// No browse operation calls this store. Reading can register a document
/// without manufacturing a series or a publication. Existing progress,
/// annotations and managed offline files remain the authoritative stores.
final class SqliteCatalogStore {
  SqliteCatalogStore(this._db, {this.onLibraryChanged}) {
    migrateComicNotesDatabase(_db);
  }

  final Database _db;
  final void Function()? onLibraryChanged;
  Future<void> Function({required void Function() guard})? backfillSyncFeedUris;
  late final _documents = SqliteDocumentStore(_db);

  CatalogVisibility visibility(bool Function(SeriesId)? isSeriesVisible) {
    if (isSeriesVisible == null) return CatalogVisibility.unrestricted;
    final documents = <String>{};
    final entries = <(String, String)>{};
    for (final row in _db.select(
      '''
      SELECT r.document_id,r.connection_id,r.entry_id,p.series_id
      FROM catalog_resources r
      JOIN publication_documents pd ON pd.document_id=r.document_id
      JOIN publications p ON p.id=pd.publication_id
      UNION ALL
      SELECT r.document_id,r.connection_id,r.entry_id,h.series_id
      FROM catalog_previous_memberships h JOIN catalog_resources r USING(document_id)''',
    )) {
      if (!isSeriesVisible(SeriesId(row['series_id'] as String))) {
        documents.add(row['document_id'] as String);
        entries.add((
          row['connection_id'] as String,
          row['entry_id'] as String,
        ));
      }
    }
    return CatalogVisibility._(documents, entries);
  }

  List<CatalogConnection> get connections => [
    for (final row in _db.select(
      'SELECT * FROM catalog_connections ORDER BY name,id',
    ))
      _connection(row),
  ];

  CatalogConnection? connectionById(String id) {
    final row = _db.select('SELECT * FROM catalog_connections WHERE id=?', [
      id,
    ]).firstOrNull;
    return row == null ? null : _connection(row);
  }

  bool isConnected(String id) =>
      _db.select('SELECT connected FROM catalog_connections WHERE id=?', [
        id,
      ]).firstOrNull?['connected'] ==
      1;

  void saveConnection(CatalogConnection connection, {bool connected = true}) {
    _validateConnection(connection);
    final previous = connectionById(connection.id);
    if (previous != null &&
        (previous.uri != connection.uri ||
            previous.accountScope != connection.accountScope)) {
      throw StateError(tr('更换服务器地址或账号需要建立新的连接，原个人记录将保留。'));
    }
    final now = DateTime.now().toUtc().toIso8601String();
    _db.execute(
      '''INSERT INTO catalog_connections
      (id,name,uri,account_scope,allow_insecure_http,connected,created_at,updated_at)
      VALUES (?,?,?,?,?,?,?,?) ON CONFLICT(id) DO UPDATE SET
        updated_at=CASE WHEN catalog_connections.name<>excluded.name THEN excluded.updated_at
          ELSE catalog_connections.updated_at END,
        name=excluded.name,allow_insecure_http=excluded.allow_insecure_http,
        connected=excluded.connected''',
      [
        connection.id,
        connection.name.trim(),
        connection.uri.toString(),
        connection.accountScope,
        connection.allowInsecureHttp ? 1 : 0,
        connected ? 1 : 0,
        now,
        now,
      ],
    );
    if ((previous == null || previous.name != connection.name) &&
        connection.id != _builtinId)
      onLibraryChanged?.call();
  }

  /// Credential deletion belongs to the platform vault. Disconnect only
  /// changes availability; it never deletes retained metadata or reading data.
  void disconnect(String id) => _db.execute(
    'UPDATE catalog_connections SET connected=0 WHERE id=?',
    [id],
  );

  CatalogSavedEntry remember(
    CatalogConnection connection,
    CatalogEntry entry, {
    bool? favorite,
  }) => _transaction(() {
    _requireConnection(connection);
    if (entry.id.isEmpty ||
        entry.id.length > 8192 ||
        entry.title.length > 4096) {
      throw ArgumentError(tr('目录条目标识或标题超出存储限制'));
    }
    final current = savedEntry(connection.id, entry.id);
    // Access URLs can contain temporary secrets. Only display metadata enters
    // SQLite; the application keeps the full access snapshot in Keychain.
    final observed = _metadataOnly(connection, entry);
    final metadata = current?.entry.mergeDetails(observed) ?? observed;
    final snapshot = jsonEncode(metadata.toJson());
    final feed = _safeFeed(connection, entry.sourceUri);
    final metadataChanged =
        current == null ||
        snapshot != jsonEncode(current.entry.toJson()) ||
        (feed != null && feed != syncFeedUri(connection.id, entry.id));
    if (utf8.encode(snapshot).length > 128 * 1024) {
      throw ArgumentError(tr('目录条目元数据过大'));
    }
    final now = DateTime.now().toUtc().toIso8601String();
    _db.execute(
      '''INSERT INTO catalog_entries
      (connection_id,entry_id,snapshot_json,snapshot_revision,favorite,created_at,updated_at)
      VALUES (?,?,?,1,?,?,?) ON CONFLICT(connection_id,entry_id) DO UPDATE SET
        snapshot_revision=catalog_entries.snapshot_revision +
          CASE WHEN catalog_entries.snapshot_json<>excluded.snapshot_json THEN 1 ELSE 0 END,
        snapshot_json=excluded.snapshot_json,
        favorite=COALESCE(?,catalog_entries.favorite),updated_at=excluded.updated_at''',
      [
        connection.id,
        entry.id,
        snapshot,
        favorite == true ? 1 : 0,
        now,
        now,
        favorite == null ? null : (favorite ? 1 : 0),
      ],
    );
    _db.execute(
      '''INSERT INTO catalog_entry_sync
       (connection_id,entry_id,favorite_at,metadata_at,feed_uri,feed_checked)
       VALUES(?,?,?,?,?,1) ON CONFLICT(connection_id,entry_id) DO UPDATE SET
         favorite_at=CASE WHEN ? THEN excluded.favorite_at ELSE favorite_at END,
         feed_uri=COALESCE(excluded.feed_uri,feed_uri),feed_checked=1''',
      [
        connection.id,
        entry.id,
        favorite == null ? _unspecifiedTime : now,
        _unspecifiedTime,
        feed?.toString(),
        favorite == null ? 0 : 1,
      ],
    );
    if (metadataChanged || favorite != null) _notifyCatalogAfterCommit();
    return savedEntry(connection.id, entry.id)!;
  });

  CatalogSavedEntry? savedEntry(
    String connectionId,
    String entryId, {
    CatalogVisibility visibility = CatalogVisibility.unrestricted,
  }) {
    final shared = visibility.sharesPrivateData(connectionId, entryId);
    final row = _db
        .select(
          '''SELECT e.*,${_lastReadDocumentId(visibility)} AS last_read_document_id
      FROM catalog_entries e WHERE e.connection_id=? AND e.entry_id=?
      ${shared ? '''AND EXISTS (SELECT 1 FROM catalog_resources r
        WHERE r.connection_id=e.connection_id AND r.entry_id=e.entry_id
        ${visibility._exclude('r.document_id')})''' : ''}''',
          [...visibility._arguments, connectionId, entryId],
        )
        .firstOrNull;
    return row == null ? null : _saved(row, visibility);
  }

  List<CatalogSavedEntry> savedEntries({
    String? connectionId,
    bool favoritesOnly = false,
    bool recentOnly = false,
    CatalogVisibility visibility = CatalogVisibility.unrestricted,
    int limit = 80,
    int offset = 0,
  }) {
    _validatePage(limit, offset);
    final visible = visibility._exclude('r.document_id');
    final filters = <String>[
      if (visibility._documents.isNotEmpty && (favoritesOnly || !recentOnly))
        '''NOT EXISTS (SELECT 1 FROM catalog_resources r
          WHERE r.connection_id=e.connection_id AND r.entry_id=e.entry_id
          AND r.document_id IN (SELECT value FROM json_each(?1)))''',
      if (connectionId != null) 'e.connection_id=?',
      if (favoritesOnly) 'e.favorite=1',
      if (recentOnly)
        '''EXISTS (SELECT 1 FROM catalog_resources r JOIN reading_progress p
          ON p.document_id=r.document_id
          WHERE r.connection_id=e.connection_id AND r.entry_id=e.entry_id $visible)''',
    ];
    final order =
        '${recentOnly ? 'last_read_at DESC,' : ''}'
        'e.updated_at DESC,e.connection_id,e.entry_id';
    return [
      for (final row in _db.select(
        '''SELECT e.*,${_lastReadDocumentId(visibility)} AS last_read_document_id
        FROM (
          SELECT e.*${recentOnly ? ''',(SELECT MAX(p.updated_at)
            FROM catalog_resources r JOIN reading_progress p ON p.document_id=r.document_id
            WHERE r.connection_id=e.connection_id AND r.entry_id=e.entry_id $visible) AS last_read_at''' : ''}
          FROM catalog_entries e
          ${filters.isEmpty ? '' : 'WHERE ${filters.join(' AND ')}'}
          ORDER BY $order LIMIT ? OFFSET ?
        ) e ORDER BY $order''',
        [
          ...visibility._arguments,
          if (connectionId != null) connectionId,
          limit,
          offset,
        ],
      ))
        _saved(row, visibility),
    ];
  }

  void setFavorite(
    String connectionId,
    String entryId,
    bool favorite,
  ) => _transaction(() {
    final now = DateTime.now().toUtc().toIso8601String();
    _db.execute(
      '''UPDATE catalog_entries SET favorite=?,updated_at=?
        WHERE connection_id=? AND entry_id=?''',
      [favorite ? 1 : 0, now, connectionId, entryId],
    );
    _db.execute(
      'UPDATE catalog_entry_sync SET favorite_at=? WHERE connection_id=? AND entry_id=?',
      [now, connectionId, entryId],
    );
    _notifyCatalogAfterCommit();
  });

  /// Null leaves a local choice unchanged. Empty summary is an intentional
  /// clearing; resetLocalMetadata explicitly returns all fields to the source.
  void saveLocalMetadata(
    String connectionId,
    String entryId, {
    String? title,
    String? summary,
    Uri? coverUri,
    bool clearCover = false,
    int? expectedRevision,
  }) => _transaction(() {
    final previous = savedEntry(connectionId, entryId);
    if (previous == null) throw StateError(tr('外部条目不存在'));
    if (expectedRevision != null &&
        previous.snapshotRevision != expectedRevision) {
      throw StateError(tr('条目已变化，请重新打开编辑窗口'));
    }
    if (title != null && (title.trim().isEmpty || title.length > 4096)) {
      throw ArgumentError(tr('标题不能为空或过长'));
    }
    if (summary != null && summary.length > 64000) {
      throw ArgumentError(tr('简介过长'));
    }
    if (coverUri != null &&
        coverUri.scheme != 'file' &&
        coverUri.scheme != 'comicnotes-document') {
      throw ArgumentError(tr('本地封面须使用已保存的本机图片'));
    }
    _db.execute(
      '''UPDATE catalog_entries SET
      local_title=COALESCE(?,local_title),local_summary=COALESCE(?,local_summary),
      local_cover_uri=CASE WHEN ?=1 THEN ? ELSE local_cover_uri END,
      local_cover_set=CASE WHEN ?=1 THEN 1 ELSE local_cover_set END,
      snapshot_revision=snapshot_revision+1,updated_at=?
      WHERE connection_id=? AND entry_id=?''',
      [
        title?.trim(),
        summary,
        clearCover || coverUri != null ? 1 : 0,
        clearCover ? null : coverUri?.toString(),
        clearCover || coverUri != null ? 1 : 0,
        DateTime.now().toUtc().toIso8601String(),
        connectionId,
        entryId,
      ],
    );
    _recordEdit(connectionId, entryId);
  });

  void _recordEdit(String connectionId, String entryId) {
    _db.execute(
      'UPDATE catalog_entry_sync SET metadata_at=? WHERE connection_id=? AND entry_id=?',
      [DateTime.now().toUtc().toIso8601String(), connectionId, entryId],
    );
    _notifyCatalogAfterCommit();
  }

  void resetLocalMetadata(String connectionId, String entryId) =>
      _transaction(() {
        _db.execute(
          '''UPDATE catalog_entries SET local_title=NULL,local_summary=NULL,
      local_cover_uri=NULL,local_cover_set=0,snapshot_revision=snapshot_revision+1,updated_at=?
      WHERE connection_id=? AND entry_id=?''',
          [DateTime.now().toUtc().toIso8601String(), connectionId, entryId],
        );
        _recordEdit(connectionId, entryId);
      });

  CatalogResource? resourceFor(
    String connectionId,
    String entryId,
    String resourceKey,
  ) {
    final row = _db
        .select(
          '''$_resourceSelect WHERE r.connection_id=?
      AND r.entry_id=? AND r.resource_key=?
      ORDER BY r.created_at DESC,r.rowid DESC LIMIT 1''',
          [connectionId, entryId, resourceKey],
        )
        .firstOrNull;
    return row == null ? null : _resource(row);
  }

  CatalogResource? resourceForDocument(DocumentId id) {
    final row = _db.select('$_resourceSelect WHERE r.document_id=?', [
      id.value,
    ]).firstOrNull;
    return row == null ? null : _resource(row);
  }

  List<CatalogResource> resourcesForEntry(
    String connectionId,
    String entryId, {
    int limit = 20,
    int offset = 0,
    CatalogVisibility visibility = CatalogVisibility.unrestricted,
  }) {
    _validatePage(limit, offset);
    return [
      for (final row in _db.select(
        '''$_resourceSelect
        WHERE 1=1 ${visibility._exclude('r.document_id')}
          AND r.connection_id=? AND r.entry_id=?
        ORDER BY r.created_at DESC,r.rowid DESC LIMIT ? OFFSET ?''',
        [...visibility._arguments, connectionId, entryId, limit, offset],
      ))
        _resource(row),
    ];
  }

  bool isCatalogDocument(DocumentId id) => _db.select(
    'SELECT 1 FROM catalog_resources WHERE document_id=?',
    [id.value],
  ).isNotEmpty;

  bool isInCollection(DocumentId id) => _db.select(
    'SELECT 1 FROM publication_documents WHERE document_id=? LIMIT 1',
    [id.value],
  ).isNotEmpty;

  CatalogResource registerDocument(
    CatalogConnection connection,
    CatalogEntry entry, {
    required String resourceKey,
    required String contentVersion,
    required Document document,
    required List<DocumentPage> pages,
  }) => _transaction(() {
    _requireConnection(connection);
    if (resourceKey.isEmpty ||
        resourceKey.length > 256 ||
        contentVersion.isEmpty ||
        contentVersion.length > 256 ||
        !RegExp(r'^[A-Za-z0-9:_-]+$').hasMatch(resourceKey) ||
        !RegExp(r'^[A-Za-z0-9:_-]+$').hasMatch(contentVersion)) {
      throw ArgumentError(tr('阅读资源和版本须使用不含访问地址的稳定本机标识'));
    }
    if (document.pageCount != pages.length ||
        document.pageCount > 50000 ||
        pages.map((page) => page.id).toSet().length != pages.length ||
        pages.indexed.any((pair) => pair.$1 != pair.$2.pageIndex)) {
      throw ArgumentError(tr('文档页数与稳定页面映射不一致'));
    }
    final existing = _db
        .select(
          '''$_resourceSelect WHERE r.connection_id=?
      AND r.entry_id=? AND r.resource_key=? AND r.content_version=?''',
          [connection.id, entry.id, resourceKey, contentVersion],
        )
        .firstOrNull;
    if (existing != null) {
      final resource = _resource(existing);
      if (resource.format != document.format ||
          resource.pageCount != document.pageCount ||
          resource.fingerprint != document.fingerprint) {
        throw StateError(tr('已保存的内容版本发生变化，请保留旧记录并确认新版本。'));
      }
      return resource;
    }
    if (_documents.documentById(document.id) != null) {
      throw StateError(tr('不能将已有文档改绑到另一个在线条目或内容版本。'));
    }
    remember(connection, entry);
    final now = DateTime.now().toUtc().toIso8601String();
    _db.execute(
      '''INSERT INTO documents
      (id,format,title,page_count,fingerprint,created_at,updated_at,original_filename,
       expected_remote_size,expected_remote_revision)
      VALUES (?,?,?,?,?,?,?,?,?,?)''',
      [
        document.id.value,
        document.format.name,
        document.title ?? entry.title,
        document.pageCount,
        document.fingerprint,
        document.createdAt.toUtc().toIso8601String(),
        document.updatedAt.toUtc().toIso8601String(),
        document.originalFilename,
        document.expectedRemoteSize,
        document.expectedRemoteRevision,
      ],
    );
    for (final page in pages) {
      _db.execute(
        '''INSERT INTO document_pages
        (document_id,page_id,page_index,source_name,fingerprint,locator_json)
        VALUES (?,?,?,?,?,?)''',
        [
          document.id.value,
          page.id.value,
          page.pageIndex,
          page.sourceName,
          page.fingerprint,
          jsonEncode(page.locator.toJson()),
        ],
      );
    }
    _db.execute(
      '''INSERT INTO catalog_resources
      (document_id,connection_id,entry_id,resource_key,content_version,created_at)
      VALUES (?,?,?,?,?,?)''',
      [
        document.id.value,
        connection.id,
        entry.id,
        resourceKey,
        contentVersion,
        now,
      ],
    );
    _notifyCatalogAfterCommit();
    return resourceForDocument(document.id)!;
  });

  /// A view for existing reader/note interfaces. These Series/Publication
  /// objects are presentation-only and are never inserted into catalog tables.
  LibraryEntry? readingEntry(DocumentId id, {bool loadPages = false}) {
    final resource = resourceForDocument(id);
    if (resource == null) return null;
    final saved = savedEntry(resource.connectionId, resource.entryId);
    final connection = connectionById(resource.connectionId);
    final document = loadPages
        ? _documents.documentById(id)
        : _documentSummary(id);
    if (saved == null || connection == null || document == null) return null;
    final seriesId = SeriesId('external-view-${resource.connectionId}');
    return LibraryEntry(
      series: Series(
        id: seriesId,
        title: connection.name,
        createdAt: saved.createdAt,
        updatedAt: saved.updatedAt,
      ),
      publication: Publication(
        id: PublicationId('external-view-${id.value}'),
        seriesId: seriesId,
        title: saved.title,
        type: PublicationType.other,
        coverUri: saved.coverUri,
      ),
      document: document,
      documentPages: document.pages,
      replica: _documents.replicasForDocument(id).firstOrNull,
      progress: progressForDocument(id),
    );
  }

  /// Latest visible reading version per entry, without deserializing saved
  /// snapshots or exposing a private document to the publisher's shelf.
  Map<String, ({DocumentProgress progress, int pages})> readingByEntry(
    String connectionId,
    Iterable<String> entryIds, {
    required CatalogVisibility visibility,
  }) {
    if (entryIds.isEmpty) return const {};
    final result = <String, ({DocumentProgress progress, int pages})>{};
    for (final row in _db.select(
      '''SELECT e.entry_id, p.*, d.page_count FROM catalog_entries e
         JOIN reading_progress p ON p.document_id=${_lastReadDocumentId(visibility)}
         JOIN documents d ON d.id=p.document_id
         WHERE e.connection_id=? AND e.entry_id IN (SELECT value FROM json_each(?))''',
      [...visibility._arguments, connectionId, jsonEncode(entryIds.toList())],
    )) {
      result[row['entry_id'] as String] = (
        progress: _progress(row),
        pages: row['page_count'] as int,
      );
    }
    return result;
  }

  /// One primary-key lookup, without loading metadata, versions or page maps.
  DocumentProgress? progressForDocument(DocumentId id) {
    final row = _db.select(
      'SELECT * FROM reading_progress WHERE document_id=?',
      [id.value],
    ).firstOrNull;
    return row == null ? null : _progress(row);
  }

  DocumentProgress _progress(Row row) {
    return DocumentProgress(
      documentId: DocumentId(row['document_id'] as String),
      pageId: row['page_id'] == null ? null : PageId(row['page_id'] as String),
      pageIndex: row['page_index'] as int,
      updatedAt: DateTime.parse(row['updated_at'] as String),
      completed: row['completed'] == 1,
    );
  }

  Document? _documentSummary(DocumentId id) {
    final row = _db.select('SELECT * FROM documents WHERE id=?', [
      id.value,
    ]).firstOrNull;
    if (row == null) return null;
    return Document(
      id: id,
      format: DocumentFormat.values.byName(row['format'] as String),
      title: row['title'] as String?,
      originalFilename: row['original_filename'] as String?,
      pageCount: row['page_count'] as int,
      fingerprint: row['fingerprint'] as String?,
      preparationError: row['preparation_error'] as String?,
      expectedRemoteSize: row['expected_remote_size'] as int?,
      expectedRemoteRevision: row['expected_remote_revision'] as String?,
      createdAt: DateTime.parse(row['created_at'] as String),
      updatedAt: DateTime.parse(row['updated_at'] as String),
    );
  }

  List<LibraryEntry> recentReadEntries({int limit = 20}) {
    _validatePage(limit, 0);
    return [
      for (final row in _db.select(
        '''SELECT r.document_id
        FROM catalog_resources r JOIN reading_progress p ON p.document_id=r.document_id
        WHERE NOT EXISTS (SELECT 1 FROM publication_documents pd WHERE pd.document_id=r.document_id)
        ORDER BY p.updated_at DESC,r.document_id LIMIT ?''',
        [limit],
      ))
        ?readingEntry(DocumentId(row['document_id'] as String)),
    ];
  }

  /// User-confirmed membership only; no weak file matching or page migration.
  /// Existing destination metadata is never updated by a source observation.
  LibraryEntry promote(
    DocumentId id, {
    SeriesId? seriesId,
    PublicationId? publicationId,
    String? newSeriesTitle,
    String? publicationTitle,
    int? expectedSnapshotRevision,
  }) {
    final result = _transaction(() {
      final resource = resourceForDocument(id);
      final reading = readingEntry(id);
      if (resource == null || reading == null)
        throw StateError(tr('外部阅读记录不存在'));
      final saved = savedEntry(resource.connectionId, resource.entryId)!;
      final current = _db
          .select(
            '''SELECT p.* FROM publication_documents pd
        JOIN publications p ON p.id=pd.publication_id WHERE pd.document_id=?
        ORDER BY pd.sort_order,p.id LIMIT 1''',
            [id.value],
          )
          .firstOrNull;
      if (current != null) return _promotedEntry(reading, current);
      if (expectedSnapshotRevision != null &&
          saved.snapshotRevision != expectedSnapshotRevision) {
        throw StateError(tr('条目已更新，请重新确认加入馆藏预览。'));
      }
      Row? publication;
      if (publicationId != null) {
        publication = _db.select('SELECT * FROM publications WHERE id=?', [
          publicationId!.value,
        ]).firstOrNull;
        if (publication == null ||
            (seriesId != null && publication['series_id'] != seriesId!.value)) {
          throw StateError(tr('目标卷册已不存在或已变更归属，请重新选择。'));
        }
        seriesId = SeriesId(publication['series_id'] as String);
      }
      final now = DateTime.now().toUtc().toIso8601String();
      if (seriesId == null) {
        final title = newSeriesTitle?.trim();
        if (title == null || title.isEmpty || title.length > 4096) {
          throw ArgumentError(tr('请确认新作品的名称'));
        }
        seriesId = SeriesId(generateUuidV4());
        _db.execute(
          '''INSERT INTO series
          (id,title,created_at,updated_at) VALUES (?,?,?,?)''',
          [seriesId!.value, title, now, now],
        );
        _db.execute('INSERT INTO catalog_local_objects(kind,id) VALUES (?,?)', [
          'series',
          seriesId!.value,
        ]);
      } else if (_db.select('SELECT 1 FROM series WHERE id=?', [
        seriesId!.value,
      ]).isEmpty) {
        throw StateError(tr('目标作品已不存在，请重新选择。'));
      }
      if (publication == null) {
        final title = publicationTitle?.trim() ?? saved.title;
        if (title.isEmpty || title.length > 4096) {
          throw ArgumentError(tr('请确认条目标题'));
        }
        publicationId = PublicationId(generateUuidV4());
        _db.execute(
          '''INSERT INTO publications
          (id,series_id,type,title,number,sort_order,cover_uri)
          VALUES (?,?,'other',?,NULL,0,?)''',
          [
            publicationId!.value,
            seriesId!.value,
            title,
            saved.coverUri?.toString(),
          ],
        );
        _db.execute('INSERT INTO catalog_local_objects(kind,id) VALUES (?,?)', [
          'publication',
          publicationId!.value,
        ]);
        publication = _db.select('SELECT * FROM publications WHERE id=?', [
          publicationId!.value,
        ]).single;
      }
      // Re-admission is explicit. Existing pages, notes, progress and replicas
      // are retained, including when a user previously removed membership.
      _db.execute('DELETE FROM library_deleted_documents WHERE document_id=?', [
        id.value,
      ]);
      _db.execute(
        '''INSERT INTO publication_documents(publication_id,document_id)
        VALUES (?,?)''',
        [publicationId!.value, id.value],
      );
      markMembership(id);
      return _promotedEntry(reading, publication);
    });
    onLibraryChanged?.call();
    return result;
  }

  LibraryEntry _promotedEntry(LibraryEntry reading, Row publication) {
    final row = _db.select('SELECT * FROM series WHERE id=?', [
      publication['series_id'],
    ]).single;
    final series = Series(
      id: SeriesId(row['id'] as String),
      title: row['title'] as String,
      originalTitle: row['original_title'] as String?,
      author: row['author'] as String?,
      description: row['description'] as String?,
      coverUri: _uri(row['cover_uri'] as String?),
      createdAt: DateTime.parse(row['created_at'] as String),
      updatedAt: DateTime.parse(row['updated_at'] as String),
    );
    return LibraryEntry(
      series: series,
      publication: Publication(
        id: PublicationId(publication['id'] as String),
        seriesId: series.id,
        title: publication['title'] as String,
        type: PublicationType.values.byName(publication['type'] as String),
        number: publication['number'] as int?,
        sortOrder: publication['sort_order'] as int,
        releaseDate: publication['release_date'] == null
            ? null
            : DateTime.tryParse(publication['release_date'] as String),
        coverUri: _uri(publication['cover_uri'] as String?),
        fullTitle: publication['full_title'] as String?,
        hasDisplayTitle: publication['custom_display_title'] == 1,
      ),
      document: reading.document,
      documentPages: reading.documentPages,
      progress: reading.progress,
      replica: reading.replica,
    );
  }

  void _requireConnection(CatalogConnection connection) {
    final saved = connectionById(connection.id);
    if (saved == null ||
        saved.uri != connection.uri ||
        saved.accountScope != connection.accountScope ||
        !isConnected(connection.id)) {
      throw StateError(tr('在线连接已变更，请重新打开目录。'));
    }
  }

  static void _validateConnection(CatalogConnection connection) {
    final uri = connection.uri;
    if (connection.id.isEmpty ||
        connection.id.length > 256 ||
        connection.name.trim().isEmpty ||
        connection.name.length > 4096 ||
        connection.accountScope.isEmpty ||
        connection.accountScope.length > 256 ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasFragment ||
        (uri.scheme != 'https' && uri.scheme != 'http') ||
        (uri.scheme == 'http' && !connection.allowInsecureHttp)) {
      throw ArgumentError(tr('在线连接配置无效；HTTP 须对该连接明确授权。'));
    }
    final sensitive = RegExp(
      r'(token|password|passwd|secret|credential|api[_-]?key|signature|authorization)',
      caseSensitive: false,
    );
    if (uri.queryParameters.keys.any(sensitive.hasMatch)) {
      throw ArgumentError(tr('连接地址不能包含凭据，请使用用户名密码配置。'));
    }
  }

  static CatalogEntry _metadataOnly(
    CatalogConnection connection,
    CatalogEntry entry,
  ) => CatalogEntry(
    id: entry.id,
    title: entry.title,
    sourceUri: connection.uri,
    authors: entry.authors,
    summary: entry.summary,
    updated: entry.updated,
    published: entry.published,
    identityIsStable: entry.identityIsStable,
  );

  static CatalogConnection _connection(Row row) => CatalogConnection(
    id: row['id'] as String,
    name: row['name'] as String,
    uri: Uri.parse(row['uri'] as String),
    accountScope: row['account_scope'] as String,
    allowInsecureHttp: row['allow_insecure_http'] == 1,
  );

  static CatalogSavedEntry _saved(Row row, CatalogVisibility visibility) {
    final shared = visibility.sharesPrivateData(
      row['connection_id'] as String,
      row['entry_id'] as String,
    );
    return CatalogSavedEntry(
      connectionId: row['connection_id'] as String,
      entry: CatalogEntry.fromJson(
        jsonDecode(row['snapshot_json'] as String) as Map<String, dynamic>,
      ),
      favorite: !shared && row['favorite'] == 1,
      snapshotRevision: row['snapshot_revision'] as int,
      createdAt: DateTime.parse(row['created_at'] as String),
      updatedAt: DateTime.parse(row['updated_at'] as String),
      localTitle: shared ? null : row['local_title'] as String?,
      localSummary: shared ? null : row['local_summary'] as String?,
      localCoverUri: shared ? null : _uri(row['local_cover_uri'] as String?),
      localCoverSet: !shared && row['local_cover_set'] == 1,
      lastReadDocumentId: row['last_read_document_id'] == null
          ? null
          : DocumentId(row['last_read_document_id'] as String),
    );
  }

  // The resource index narrows this lookup to one source entry; progress is
  // joined by its primary key. savedEntries resolves it only after paging,
  // so sorting thousands of entries does not repeat this version lookup.
  static String _lastReadDocumentId(CatalogVisibility visibility) =>
      '''(SELECT r.document_id
    FROM catalog_resources r JOIN reading_progress p ON p.document_id=r.document_id
    WHERE r.connection_id=e.connection_id AND r.entry_id=e.entry_id
    ${visibility._exclude('r.document_id')}
    ORDER BY p.updated_at DESC,p.document_id LIMIT 1)''';

  static const _resourceSelect =
      '''SELECT r.*,d.format,d.page_count,d.fingerprint
    FROM catalog_resources r JOIN documents d ON d.id=r.document_id''';

  static CatalogResource _resource(Row row) => CatalogResource(
    documentId: DocumentId(row['document_id'] as String),
    connectionId: row['connection_id'] as String,
    entryId: row['entry_id'] as String,
    resourceKey: row['resource_key'] as String,
    contentVersion: row['content_version'] as String,
    format: DocumentFormat.values.byName(row['format'] as String),
    pageCount: row['page_count'] as int,
    fingerprint: row['fingerprint'] as String?,
    createdAt: DateTime.parse(row['created_at'] as String),
  );

  static Uri? _uri(String? value) => value == null ? null : Uri.tryParse(value);

  static void _validatePage(int limit, int offset) {
    if (limit < 1 || limit > 200 || offset < 0)
      throw RangeError('Invalid page');
  }

  bool _catalogChanged = false;
  void _notifyCatalogAfterCommit() {
    _catalogChanged = true;
  }

  int _depth = 0;
  T _transaction<T>(T Function() body) {
    final savepoint = 'online_catalog_${_depth++}';
    final pending = _catalogChanged;
    _db.execute('SAVEPOINT $savepoint');
    try {
      final value = body();
      _db.execute('RELEASE SAVEPOINT $savepoint');
      return value;
    } catch (_) {
      _catalogChanged = pending;
      _db.execute('ROLLBACK TO SAVEPOINT $savepoint');
      _db.execute('RELEASE SAVEPOINT $savepoint');
      rethrow;
    } finally {
      _depth--;
      if (_depth == 0 && _catalogChanged) {
        _catalogChanged = false;
        onLibraryChanged?.call();
      }
    }
  }
}
