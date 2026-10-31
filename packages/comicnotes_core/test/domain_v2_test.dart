import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:test/test.dart';

void main() {
  test('domain IDs compare by value and remain type-specific', () {
    expect(const SeriesId('series'), const SeriesId('series'));
    expect(const SeriesId('series'), isNot(const PublicationId('series')));
    expect(() => SeriesId(''), throwsA(isA<AssertionError>()));
  });

  test(
    'publication can contain ordered document parts and shared replicas',
    () {
      final publication = const Publication(
        id: PublicationId('p'),
        seriesId: SeriesId('s'),
        title: 'Volume 1',
      );
      final first = Document(
        id: const DocumentId('d1'),
        format: DocumentFormat.cbz,
        pageCount: 12,
      );
      final second = Document(
        id: const DocumentId('d2'),
        format: DocumentFormat.cbz,
        pageCount: 8,
      );
      final links = [
        PublicationDocument(
          publicationId: publication.id,
          documentId: first.id,
          sortOrder: 0,
        ),
        PublicationDocument(
          publicationId: publication.id,
          documentId: second.id,
          sortOrder: 1,
        ),
      ];
      final replicas = [
        DocumentReplica(
          id: const DocumentReplicaId('r1'),
          documentId: first.id,
          sourceId: const SourceId('local'),
          location: '/local/a.cbz',
        ),
        DocumentReplica(
          id: const DocumentReplicaId('r2'),
          documentId: first.id,
          sourceId: const SourceId('nas'),
          location: 'library/a.cbz',
          kind: DocumentReplicaKind.remote,
        ),
      ];
      expect(links.map((link) => link.documentId), [
        const DocumentId('d1'),
        const DocumentId('d2'),
      ]);
      expect(replicas.map((replica) => replica.documentId).toSet(), {
        const DocumentId('d1'),
      });
    },
  );

  test('stable page identity is separate from the current index', () {
    final before = const PageReference(
      documentId: DocumentId('d'),
      pageId: PageId('entry-a'),
      pageIndex: 0,
    );
    final afterReorder = const PageReference(
      documentId: DocumentId('d'),
      pageId: PageId('entry-a'),
      pageIndex: 3,
    );
    expect(before.pageId, afterReorder.pageId);
    expect(before.pageIndex, isNot(afterReorder.pageIndex));
  });
}
