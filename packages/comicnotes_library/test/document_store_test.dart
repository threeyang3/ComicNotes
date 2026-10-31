import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:test/test.dart';

void main() {
  test('stores multiple replicas under one document identity', () {
    final document = Document(
      id: const DocumentId('doc'),
      format: DocumentFormat.cbz,
      pageCount: 10,
    );
    final local = DocumentReplica(
      id: const DocumentReplicaId('local-replica'),
      documentId: document.id,
      sourceId: const SourceId('local'),
      location: '/managed/book.cbz',
      kind: DocumentReplicaKind.managedLocal,
    );
    final remote = DocumentReplica(
      id: const DocumentReplicaId('remote-replica'),
      documentId: document.id,
      sourceId: const SourceId('remote'),
      location: '/books/book.cbz',
      kind: DocumentReplicaKind.remote,
    );
    final store = MemoryDocumentStore(
      documents: [document],
      replicas: [local, remote],
    );

    expect(store.documentById(document.id)?.id, document.id);
    expect(store.replicasForDocument(document.id), hasLength(2));
    expect(remote.locator, SourceLocator('/books/book.cbz'));
  });

  test('updating a replica preserves document identity', () {
    final document = Document(
      id: const DocumentId('doc'),
      format: DocumentFormat.cbz,
      pageCount: 10,
    );
    final store = MemoryDocumentStore(documents: [document]);
    final replica = DocumentReplica(
      id: const DocumentReplicaId('replica'),
      documentId: document.id,
      sourceId: const SourceId('remote'),
      location: '/old/book.cbz',
      kind: DocumentReplicaKind.remote,
    );
    store.saveReplica(replica);
    store.saveReplica(
      DocumentReplica(
        id: replica.id,
        documentId: document.id,
        sourceId: replica.sourceId,
        location: '/new/book.cbz',
        kind: replica.kind,
      ),
    );

    final saved = store.replicasForDocument(document.id).single;
    expect(saved.documentId, document.id);
    expect(saved.location, '/new/book.cbz');
  });
}
