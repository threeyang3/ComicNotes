part of 'sqlite_library_catalog.dart';

mixin _SqliteSeriesBatch implements LibrarySeriesBatchOperations {
  Database get _database;
  T commitOrganizationChanges<T>(T Function() changes, {bool notify = true});

  @override
  void setSeriesDocumentsRead(
    SeriesId seriesId,
    Iterable<DocumentId> ids,
    bool isRead,
  ) => commitOrganizationChanges(() {
    for (final id in ids.toSet()) {
      _database.execute(
        '''
        INSERT INTO document_read_overrides(document_id,is_read)
        SELECT ?,? WHERE EXISTS(
          SELECT 1 FROM publication_documents pd
          JOIN publications p ON p.id=pd.publication_id
          WHERE pd.document_id=? AND p.series_id=?
        )
        ON CONFLICT(document_id) DO UPDATE SET is_read=excluded.is_read
      ''',
        [id.value, isRead ? 1 : 0, id.value, seriesId.value],
      );
      if (_database.updatedRows != 1) {
        throw StateError(tr('所选文件已离开当前系列，请重新选择。'));
      }
    }
  });

  @override
  void moveSeriesPublications(
    SeriesId source,
    SeriesId target,
    Iterable<PublicationId> publications, {
    bool merge = false,
  }) {
    final ids = publications.toSet();
    if (source == target || ids.isEmpty) {
      throw ArgumentError(tr('请选择另一个系列和至少一卷。'));
    }
    commitOrganizationChanges(() {
      final sourceIds = _publicationIds(source);
      if (!sourceIds.containsAll(ids) ||
          (merge && sourceIds.length != ids.length)) {
        throw StateError(tr('源系列的卷册已变化，请重新选择。'));
      }
      if (_publicationIds(target).isEmpty) {
        throw StateError(tr('目标系列已不在书库，请重新选择。'));
      }
      for (final id in ids) {
        _database.execute('UPDATE publications SET series_id=? WHERE id=?', [
          target.value,
          id.value,
        ]);
      }
      if (merge) _mergeSeriesOrganization(source, target);
    });
  }

  Set<PublicationId> _publicationIds(SeriesId series) => {
    for (final row in _database.select(
      '''SELECT p.id FROM publications p WHERE p.series_id=?
         AND EXISTS(SELECT 1 FROM publication_documents pd WHERE pd.publication_id=p.id)''',
      [series.value],
    ))
      PublicationId(row['id'] as String),
  };

  void _mergeSeriesOrganization(SeriesId source, SeriesId target) {
    final targetAndSource = [target.value, source.value];
    _database.execute('''
      INSERT OR IGNORE INTO shelf_series(shelf_id,series_id,sort_order)
      SELECT shelf_id,?,sort_order FROM shelf_series WHERE series_id=?
    ''', targetAndSource);
    _database.execute('DELETE FROM shelf_series WHERE series_id=?', [
      source.value,
    ]);
    _database.execute('''
      INSERT OR IGNORE INTO want_to_read_series(series_id)
      SELECT ? FROM want_to_read_series WHERE series_id=?
    ''', targetAndSource);
    _database.execute('DELETE FROM want_to_read_series WHERE series_id=?', [
      source.value,
    ]);
    _database.execute(
      'UPDATE comic_scan_rules SET series_id=? WHERE series_id=?',
      targetAndSource,
    );
    _database.execute('''
      UPDATE comic_scan_items SET data=json_set(data,'\$.target',?)
      WHERE CASE WHEN json_valid(data)
        THEN json_extract(data,'\$.target')=? ELSE 0 END
    ''', targetAndSource);
    // Preserve source series metadata and remarks under their existing identity.
    // The merged series' former identity has no current volumes and is not listed.
  }
}
