import 'package:comicnotes/features/library/library_storage.dart';
import 'package:comicnotes/features/library/shelf_filter.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter_test/flutter_test.dart';

import 'offline_replica_test.dart' show OfflineFixture;

void main() {
  late OfflineFixture fixture;
  setUp(() async {
    fixture = OfflineFixture();
    await fixture.init();
  });
  tearDown(() => fixture.close());

  test('remote-only files belong to neither storage shelf', () {
    final storage = _storage(fixture);
    expect(storage.downloaded, isEmpty);
    expect(storage.imported, isEmpty);
    expect(storage.availableLocal, isEmpty);
  });

  test(
    'classification reads all replicas and keeps downloads and imports distinct',
    () async {
      final operation = await fixture.download();
      final id = fixture.entry.document.id;
      expect(_storage(fixture).downloaded, {id});
      expect(_storage(fixture).imported, isEmpty);
      expect(_storage(fixture).availableLocal, {id});

      fixture.documents.saveReplica(
        DocumentReplica(
          id: const DocumentReplicaId('imported-copy'),
          documentId: id,
          sourceId: const SourceId('local'),
          locator: SourceLocator('${fixture.dir.path}/documents/imported.cbz'),
          kind: DocumentReplicaKind.managedLocal,
        ),
      );
      final remote = fixture.entry.replica!;
      fixture.documents.saveReplica(
        DocumentReplica(
          id: remote.id,
          documentId: id,
          sourceId: remote.sourceId,
          locator: remote.locator,
          kind: remote.kind,
          fingerprint: remote.fingerprint,
          updatedAt: DateTime.now().toUtc().add(const Duration(days: 1)),
        ),
      );
      expect(fixture.catalog.entries.single.replica!.id, remote.id);

      final storage = _storage(fixture);
      expect(storage.downloaded, {id});
      expect(storage.imported, {id});
      expect(storage.availableLocal, {id});
      expect(
        fixture.documents
            .replicasForDocument(id)
            .where(
              (replica) => replica.kind == DocumentReplicaKind.managedLocal,
            )
            .map((replica) => replica.id)
            .toSet(),
        {operation.replicaId, const DocumentReplicaId('imported-copy')},
      );
      fixture.documents.removeReplica(operation.replicaId);
      expect(_storage(fixture).downloaded, isEmpty);
      expect(_storage(fixture).availableLocal, {id});
    },
  );

  test(
    'a download needs completed ownership and an available local replica',
    () async {
      final operation = await fixture.download();
      fixture.store.save(operation.change(ownsFinal: false));
      expect(_storage(fixture).downloaded, isEmpty);
      expect(_storage(fixture).imported, isEmpty);
      expect(_storage(fixture).availableLocal, isEmpty);
      fixture.store.save(operation);
      final replica = fixture.documents
          .replicasForDocument(operation.documentId)
          .singleWhere((replica) => replica.id == operation.replicaId);
      fixture.documents.saveReplica(
        DocumentReplica(
          id: replica.id,
          documentId: replica.documentId,
          sourceId: replica.sourceId,
          locator: replica.locator,
          kind: replica.kind,
          availability: DocumentAvailability.missing,
          fingerprint: replica.fingerprint,
        ),
      );
      expect(_storage(fixture).downloaded, isEmpty);
      expect(_storage(fixture).imported, isEmpty);
      expect(_storage(fixture).availableLocal, isEmpty);
    },
  );

  test(
    'unfinished, failed, quarantined and deleted downloads are not imports',
    () async {
      final operation = await fixture.download();
      for (final phase in OfflinePhase.values.where(
        (phase) => phase != OfflinePhase.completed,
      )) {
        fixture.store.save(operation.change(phase: phase));
        final storage = _storage(fixture);
        expect(storage.downloaded, isEmpty, reason: phase.name);
        expect(storage.imported, isEmpty, reason: phase.name);
        expect(storage.availableLocal, isEmpty, reason: phase.name);
      }
    },
  );

  test('missing import registrations stay manageable until detached', () {
    final replica = DocumentReplica(
      id: const DocumentReplicaId('missing-import'),
      documentId: fixture.entry.document.id,
      sourceId: const SourceId('local'),
      locator: SourceLocator('${fixture.dir.path}/missing-original.cbz'),
      kind: DocumentReplicaKind.local,
      availability: DocumentAvailability.missing,
    );
    fixture.documents.saveReplica(replica);
    expect(_storage(fixture).imported, {fixture.entry.document.id});
    expect(_storage(fixture).availableLocal, isEmpty);
    fixture.documents.removeReplica(replica.id);
    expect(_storage(fixture).imported, isEmpty);
    expect(fixture.catalog.entries, hasLength(1));
  });

  test('orphan download identities are never mistaken for local imports', () {
    final entry = fixture.entry;
    final orphan = LibraryEntry(
      series: entry.series,
      publication: entry.publication,
      document: entry.document,
      replica: DocumentReplica(
        id: const DocumentReplicaId('offline-old-operation'),
        documentId: entry.document.id,
        sourceId: const SourceId('local'),
        locator: SourceLocator('${fixture.dir.path}/offline/old.cbz'),
        kind: DocumentReplicaKind.managedLocal,
      ),
    );
    final storage = LibraryStorage([orphan]);
    expect(storage.downloaded, isEmpty);
    expect(storage.imported, isEmpty);
    expect(storage.availableLocal, isEmpty);
  });

  test('storage filters select files before deriving series', () {
    final entry = fixture.entry;
    final another = LibraryEntry(
      series: entry.series,
      publication: Publication(
        id: const PublicationId('other-volume'),
        seriesId: entry.series.id,
        title: 'Other volume',
      ),
      document: Document(
        id: const DocumentId('other-file'),
        format: DocumentFormat.cbz,
        pageCount: 1,
      ),
    );
    final entries = [entry, another];
    final downloaded = filterLibraryEntries(
      entries,
      '已下载',
      downloaded: {entry.document.id},
    );
    final imported = filterLibraryEntries(
      entries,
      '本地导入',
      imported: {another.document.id},
    );
    expect(downloaded.map((entry) => entry.document.id), [entry.document.id]);
    expect(imported.map((entry) => entry.document.id), [another.document.id]);
    expect(summarizeSeries(downloaded).single.documents, downloaded);
    expect(summarizeSeries(imported).single.documents, imported);
    expect(filterLibraryEntries(entries, '已下载'), isEmpty);
    expect(filterLibraryEntries(entries, '本地导入'), isEmpty);
  });
}

LibraryStorage _storage(OfflineFixture fixture) =>
    LibraryStorage(fixture.catalog.entries, offline: fixture.coordinator);
