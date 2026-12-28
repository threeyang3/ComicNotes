part of 'sqlite_catalog_store.dart';

typedef CatalogSeriesVolume = ({
  CatalogEntry entry,
  Publication publication,
  DocumentFormat format,
});

extension CatalogSeriesCollection on SqliteCatalogStore {
  /// Resolve membership by exact source identity. A name, a filename, or a
  /// matching ordinal in a local collection is never evidence of membership.
  Map<String, DocumentId> collectedEntries(
    String connectionId,
    Iterable<String> entryIds, {
    required CatalogVisibility visibility,
    SeriesId? preferredSeries,
  }) {
    final ids = entryIds
        .where((id) => !visibility.sharesPrivateData(connectionId, id))
        .toSet();
    if (ids.isEmpty) return {};
    final result = <String, DocumentId>{};
    for (final row in _db.select(
      '''SELECT r.entry_id,r.document_id FROM catalog_resources r
        JOIN publication_documents pd ON pd.document_id=r.document_id
        JOIN publications p ON p.id=pd.publication_id
        WHERE r.connection_id=? AND r.entry_id IN (SELECT value FROM json_each(?))
        ORDER BY (p.series_id=?) DESC,p.sort_order,r.created_at DESC,r.document_id''',
      [connectionId, jsonEncode(ids.toList()), preferredSeries?.value],
    )) {
      result.putIfAbsent(
        row['entry_id'] as String,
        () => DocumentId(row['document_id'] as String),
      );
    }
    return result;
  }

  /// Create a lazy file binding. The remote locator is an opaque document ID.
  /// The caller resolves the actual acquisition URL under a live session.
  CatalogResource registerCatalogFile(
    CatalogConnection connection,
    CatalogEntry entry, {
    required Document document,
    required String contentVersion,
  }) => _transaction(() {
    final resource = registerDocument(
      connection,
      entry,
      resourceKey: 'file:${document.format.name}',
      contentVersion: contentVersion,
      document: document,
      pages: const [],
    );
    final id = resource.documentId;
    _documents.saveReplica(
      DocumentReplica(
        id: DocumentReplicaId('opds-replica-${id.value}'),
        documentId: id,
        sourceId: SourceId('opds-source-${connection.id}'),
        locator: SourceLocator(id.value),
        kind: DocumentReplicaKind.remote,
      ),
    );
    return resource;
  });

  /// One explicit import, one savepoint and one notification. Neither the
  /// protected vault nor any file is needed. The stable feed reference allows
  /// the reader to recover the exact Atom entry when a book is first opened.
  int collectCloudSeries(
    CatalogConnection connection,
    Series series,
    List<CatalogSeriesVolume> volumes, {
    required bool Function(SeriesId)? isSeriesVisible,
  }) => _transaction(() {
    _requireConnection(connection);
    final scope = visibility(isSeriesVisible);
    final sid = series.id.value;
    final ids = volumes.map((v) => v.entry.id).toSet();
    if (connection.id != _builtinId ||
        !_syncable(connection) ||
        !isConnected(connection.id) ||
        volumes.isEmpty ||
        ids.length != volumes.length ||
        series.title.trim().isEmpty ||
        series.title.length > 4096 ||
        isSeriesVisible?.call(series.id) == false ||
        volumes.any(
          (v) =>
              !v.entry.identityIsStable ||
              !_safeIdentity(v.entry.id) ||
              _safeFeed(connection, v.entry.sourceUri) == null ||
              scope.sharesPrivateData(connection.id, v.entry.id) ||
              !const {
                DocumentFormat.epub,
                DocumentFormat.cbz,
                DocumentFormat.pdf,
              }.contains(v.format) ||
              v.publication.seriesId != series.id ||
              v.publication.title.isEmpty ||
              v.publication.title.length > 4096,
        )) {
      throw StateError(tr('暂时无法加入该系列，请检查当前书库和卷册信息。'));
    }
    final existing = collectedEntries(connection.id, ids, visibility: scope);
    if (existing.length == ids.length) return 0;
    final now = DateTime.now().toUtc().toIso8601String();
    _db.execute(
      '''INSERT OR IGNORE INTO series
         (id,title,author,description,created_at,updated_at) VALUES (?,?,?,?,?,?)''',
      [sid, series.title, series.author, series.description, now, now],
    );
    if (_db.updatedRows > 0) {
      _db.execute(
        "INSERT OR IGNORE INTO catalog_local_objects VALUES ('series',?)",
        [sid],
      );
    }
    var added = 0;
    for (final volume in volumes) {
      final entry = volume.entry;
      // In particular do not move an edition the reader manually filed.
      if (existing.containsKey(entry.id)) continue;
      final saved = savedEntry(connection.id, entry.id);
      final id =
          saved?.lastReadDocumentId ??
          resourcesForEntry(
            connection.id,
            entry.id,
            limit: 1,
          ).firstOrNull?.documentId ??
          registerCatalogFile(
            connection,
            entry,
            document: Document(
              id: DocumentId('opds-${generateUuidV4()}'),
              title: entry.title,
              format: volume.format,
              pageCount: 0,
            ),
            contentVersion: generateUuidV4(),
          ).documentId;
      if (saved != null &&
          syncFeedUri(connection.id, entry.id) !=
              _safeFeed(connection, entry.sourceUri)) {
        remember(connection, entry);
      }
      final publication = volume.publication;
      final pid = publication.id.value;
      _db.execute(
        '''INSERT OR IGNORE INTO publications
           (id,series_id,type,title,number,sort_order,cover_uri)
           VALUES (?,?,?,?,?,?,?)''',
        [
          pid,
          sid,
          publication.type.name,
          saved?.localTitle ?? publication.title,
          publication.number,
          publication.sortOrder,
          saved?.coverUri?.toString(),
        ],
      );
      if (_db.updatedRows > 0) {
        _db.execute(
          "INSERT OR IGNORE INTO catalog_local_objects VALUES ('publication',?)",
          [pid],
        );
      } else if (_db.select(
        'SELECT 1 FROM publications WHERE id=? AND series_id=?',
        [pid, sid],
      ).isEmpty) {
        throw StateError(tr('目标卷册已不存在或已变更归属，请重新选择。'));
      }
      _db.execute('DELETE FROM library_deleted_documents WHERE document_id=?', [
        id.value,
      ]);
      _db.execute(
        'INSERT INTO publication_documents(publication_id,document_id) VALUES (?,?)',
        [pid, id.value],
      );
      markMembership(id);
      added++;
    }
    _notifyCatalogAfterCommit();
    return added;
  });
}
