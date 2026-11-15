import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:sqlite3/sqlite3.dart';

enum DownloadQueueState {
  waiting,
  active,
  needsAttention,
  completed,
  cancelled,
}

class DownloadQueueItem {
  const DownloadQueueItem({
    required this.documentId,
    required this.position,
    required this.state,
    this.sourceReplicaId,
    this.sourceId,
    this.reason,
    this.operationId,
  });

  final DocumentId documentId;
  final int position;
  final DownloadQueueState state;
  final DocumentReplicaId? sourceReplicaId;
  final SourceId? sourceId;
  final String? reason;
  final String? operationId;

  bool get finished =>
      state == DownloadQueueState.completed ||
      state == DownloadQueueState.cancelled;

  bool get canRetry =>
      state == DownloadQueueState.needsAttention ||
      state == DownloadQueueState.cancelled;

  bool get canRemove =>
      state == DownloadQueueState.waiting ||
      state == DownloadQueueState.needsAttention;

  DownloadQueueItem change(
    DownloadQueueState state, {
    String? reason,
    String? operationId,
    int? position,
    DocumentReplica? source,
  }) => DownloadQueueItem(
    documentId: documentId,
    position: position ?? this.position,
    state: state,
    sourceReplicaId: source?.id ?? sourceReplicaId,
    sourceId: source?.sourceId ?? sourceId,
    reason: reason,
    operationId: operationId,
  );
}

abstract interface class DownloadQueueStore {
  List<DownloadQueueItem> load();
  void save(
    Iterable<DownloadQueueItem> items, {
    Iterable<DocumentId> remove = const [],
  });
}

class SqliteDownloadQueueStore implements DownloadQueueStore {
  SqliteDownloadQueueStore(this.db) {
    migrateComicNotesDatabase(db);
  }

  final Database db;

  @override
  List<DownloadQueueItem> load() => [
    for (final row in db.select(
      'SELECT * FROM download_queue_items ORDER BY position, document_id',
    ))
      DownloadQueueItem(
        documentId: DocumentId(row['document_id'] as String),
        position: row['position'] as int,
        sourceReplicaId: switch (row['source_replica_id']) {
          final String id => DocumentReplicaId(id),
          _ => null,
        },
        sourceId: switch (row['source_id']) {
          final String id => SourceId(id),
          _ => null,
        },
        state: DownloadQueueState.values.byName(row['state'] as String),
        reason: row['reason'] as String?,
        operationId: row['operation_id'] as String?,
      ),
  ];

  @override
  void save(
    Iterable<DownloadQueueItem> items, {
    Iterable<DocumentId> remove = const [],
  }) {
    db.execute('SAVEPOINT download_queue_update');
    try {
      for (final id in remove) {
        db.execute('DELETE FROM download_queue_items WHERE document_id = ?', [
          id.value,
        ]);
      }
      for (final item in items) {
        db.execute(
          '''INSERT INTO download_queue_items
             (document_id, position, source_replica_id, source_id, state, reason, operation_id)
             VALUES (?, ?, ?, ?, ?, ?, ?)
             ON CONFLICT(document_id) DO UPDATE SET
               position = excluded.position,
               source_replica_id = excluded.source_replica_id,
               source_id = excluded.source_id,
               state = excluded.state,
               reason = excluded.reason,
               operation_id = excluded.operation_id''',
          [
            item.documentId.value,
            item.position,
            item.sourceReplicaId?.value,
            item.sourceId?.value,
            item.state.name,
            item.reason,
            item.operationId,
          ],
        );
      }
      db.execute('RELEASE SAVEPOINT download_queue_update');
    } catch (_) {
      db.execute('ROLLBACK TO SAVEPOINT download_queue_update');
      db.execute('RELEASE SAVEPOINT download_queue_update');
      rethrow;
    }
  }
}
