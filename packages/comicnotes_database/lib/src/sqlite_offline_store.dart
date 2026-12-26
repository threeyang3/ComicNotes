import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:sqlite3/sqlite3.dart';
import 'database_schema.dart';
import 'sqlite_document_store.dart';

class SqliteOfflineStore implements OfflineStore {
  SqliteOfflineStore(this.db) {
    migrateComicNotesDatabase(db);
  }
  final Database db;
  OfflineOperation _row(Row r) => OfflineOperation(
    id: r['id'] as String,
    documentId: DocumentId(r['document_id'] as String),
    sourceReplicaId: DocumentReplicaId(r['source_replica_id'] as String),
    sourceId: SourceId(r['source_id'] as String),
    fingerprint: r['fingerprint'] as String,
    pageMap: r['page_map'] as String,
    size: r['size'] as int,
    locationId: r['location_id'] as String?,
    revision: r['revision'] as String?,
    phase: OfflinePhase.values.byName(r['phase'] as String),
    written: r['written'] as int,
    digest: r['digest'] as String?,
    ownsStage: r['owns_stage'] == 1,
    ownsFinal: r['owns_final'] == 1,
    error: r['error'] as String?,
  );
  @override
  List<OfflineOperation> all() => db
      .select('SELECT * FROM offline_operations ORDER BY updated_at,id')
      .map(_row)
      .toList();
  @override
  OfflineOperation? latest(DocumentId id) {
    final rows = db.select(
      'SELECT * FROM offline_operations WHERE document_id=? ORDER BY rowid DESC LIMIT 1',
      [id.value],
    );
    return rows.isEmpty ? null : _row(rows.first);
  }

  @override
  OfflineStatus? summary(DocumentId id) {
    final rows = db.select(
      'SELECT id,document_id,phase,size,written,owns_final,error FROM offline_operations WHERE document_id=? ORDER BY rowid DESC LIMIT 1',
      [id.value],
    );
    if (rows.isEmpty) return null;
    final r = rows.single;
    return OfflineStatus(
      id: r['id'] as String,
      documentId: id,
      phase: OfflinePhase.values.byName(r['phase'] as String),
      size: r['size'] as int,
      written: r['written'] as int,
      ownsFinal: r['owns_final'] == 1,
      error: r['error'] as String?,
    );
  }

  @override
  void save(OfflineOperation o) => db.execute(
    '''INSERT INTO offline_operations
    (id,document_id,source_replica_id,source_id,fingerprint,page_map,size,revision,phase,written,digest,owns_stage,owns_final,error,updated_at,location_id)
    VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?) ON CONFLICT(id) DO UPDATE SET
    fingerprint=excluded.fingerprint,page_map=excluded.page_map,
    phase=excluded.phase,written=excluded.written,digest=excluded.digest,size=excluded.size,revision=excluded.revision,
    owns_stage=excluded.owns_stage,owns_final=excluded.owns_final,error=excluded.error,updated_at=excluded.updated_at''',
    [
      o.id,
      o.documentId.value,
      o.sourceReplicaId.value,
      o.sourceId.value,
      o.fingerprint,
      o.pageMap,
      o.size,
      o.revision,
      o.phase.name,
      o.written,
      o.digest,
      o.ownsStage ? 1 : 0,
      o.ownsFinal ? 1 : 0,
      o.error,
      DateTime.now().toUtc().toIso8601String(),
      o.locationId,
    ],
  );
  void _transaction(void Function() action) {
    db.execute('BEGIN IMMEDIATE');
    try {
      action();
      db.execute('COMMIT');
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    }
  }

  @override
  void publish(OfflineOperation o, String localPath, void Function() check) =>
      _transaction(() {
        check();
        final store = SqliteDocumentStore(db);
        final document = store.documentById(o.documentId);
        final current = latest(o.documentId);
        if (document == null ||
            document.fingerprint != o.fingerprint ||
            document.pageCount != document.pages.length ||
            pageMapSignature(document.pages) != o.pageMap ||
            current?.id != o.id ||
            current?.locationId != o.locationId ||
            current?.phase != OfflinePhase.publishing) {
          throw const OfflineException('versionChanged');
        }
        store.saveReplica(
          DocumentReplica(
            id: o.replicaId,
            documentId: o.documentId,
            sourceId: const SourceId('local'),
            location: localPath,
            kind: DocumentReplicaKind.managedLocal,
            fingerprint: o.fingerprint,
            cachedAt: DateTime.now().toUtc(),
          ),
        );
        save(o.change(phase: OfflinePhase.completed));
        check();
      });
  void _unavailable(
    OfflineOperation o,
    DocumentAvailability state,
  ) => db.execute(
    'UPDATE document_replicas SET availability=? WHERE id=? AND document_id=?',
    [state.name, o.replicaId.value, o.documentId.value],
  );
  @override
  void beginDelete(OfflineOperation o) => _transaction(() {
    _unavailable(o, DocumentAvailability.unavailable);
    save(o.change(phase: OfflinePhase.deleting));
  });
  @override
  void finishDelete(OfflineOperation o) => _transaction(() {
    db.execute('DELETE FROM document_replicas WHERE id=? AND document_id=?', [
      o.replicaId.value,
      o.documentId.value,
    ]);
    save(
      o.change(phase: OfflinePhase.deleted, ownsFinal: false, ownsStage: false),
    );
  });
  @override
  void quarantine(OfflineOperation o) => _transaction(() {
    _unavailable(o, DocumentAvailability.unavailable);
    save(o.change(phase: OfflinePhase.quarantined, error: 'inspectionFailed'));
  });
  @override
  void locationUnavailable(OfflineOperation o) => _transaction(() {
    _unavailable(o, DocumentAvailability.offline);
    save(o.change(error: 'storageUnavailable'));
  });

  @override
  void locationRestored(OfflineOperation o) => _transaction(() {
    _unavailable(o, DocumentAvailability.available);
    save(o.change());
  });

  @override
  void missing(OfflineOperation o) => _transaction(() {
    _unavailable(o, DocumentAvailability.missing);
    save(o.change(phase: OfflinePhase.missing));
  });
}
