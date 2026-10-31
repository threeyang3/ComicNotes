import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:test/test.dart';

void main() {
  const resolver = ReplicaResolver();
  const documentId = DocumentId('document');

  DocumentReplica replica(
    String id,
    DocumentReplicaKind kind, {
    DocumentAvailability availability = DocumentAvailability.available,
  }) => DocumentReplica(
    id: DocumentReplicaId(id),
    documentId: documentId,
    sourceId: SourceId('source-$id'),
    locator: SourceLocator('/$id.cbz'),
    kind: kind,
    availability: availability,
    updatedAt: DateTime.utc(2026),
  );

  test('prefers managed local, then local, then remote', () {
    final remote = replica('remote', DocumentReplicaKind.remote);
    final local = replica('local', DocumentReplicaKind.local);
    final managed = replica('managed', DocumentReplicaKind.managedLocal);

    expect(resolver.resolve([remote, local, managed]).id, managed.id);
    expect(resolver.resolve([remote, local]).id, local.id);
    expect(resolver.resolve([remote]).id, remote.id);
  });

  test('skips unavailable higher-priority replicas', () {
    final missing = replica(
      'managed',
      DocumentReplicaKind.managedLocal,
      availability: DocumentAvailability.missing,
    );
    final remote = replica('remote', DocumentReplicaKind.remote);

    expect(resolver.resolve([missing, remote]).id, remote.id);
  });

  test('returns typed offline error when nothing usable is online', () {
    final offline = replica(
      'remote',
      DocumentReplicaKind.remote,
      availability: DocumentAvailability.offline,
    );

    expect(
      () => resolver.resolve([offline]),
      throwsA(
        isA<SourceException>().having(
          (error) => error.kind,
          'kind',
          SourceErrorKind.offline,
        ),
      ),
    );
  });
}
