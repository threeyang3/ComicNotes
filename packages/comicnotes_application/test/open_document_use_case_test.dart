import 'dart:typed_data';

import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:test/test.dart';

void main() {
  test('factory owns the source after document creation starts', () async {
    final document = Document(
      id: const DocumentId('document'),
      format: DocumentFormat.cbz,
      pageCount: 1,
    );
    final replica = DocumentReplica(
      id: const DocumentReplicaId('replica'),
      documentId: document.id,
      sourceId: const SourceId('tracked'),
      locator: SourceLocator('/book.cbz'),
      kind: DocumentReplicaKind.local,
    );
    final storage = _TrackingStorageSource();
    final useCase = OpenDocumentUseCase(
      documents: MemoryDocumentStore(
        documents: [document],
        replicas: [replica],
      ),
      replicas: MemoryDocumentStore(replicas: [replica]),
      pageMaps: MemoryLibraryCatalog(),
      sources: SourceRegistry([storage]),
      factory: const _ThrowingDocumentFactory(),
    );

    await expectLater(useCase.execute(document.id), throwsStateError);
    expect(storage.opened.closed, isTrue);
    expect(storage.opened.closeCount, 1);
  });

  test(
    'closes the source when cancelled before factory ownership transfer',
    () async {
      final document = Document(
        id: const DocumentId('document'),
        format: DocumentFormat.cbz,
        pageCount: 1,
      );
      final replica = DocumentReplica(
        id: const DocumentReplicaId('replica'),
        documentId: document.id,
        sourceId: const SourceId('tracked'),
        locator: SourceLocator('/book.cbz'),
        kind: DocumentReplicaKind.local,
      );
      final storage = _TrackingStorageSource();
      final cancellation = CancellationController();
      storage.cancelOnOpen = cancellation;
      final store = MemoryDocumentStore(
        documents: [document],
        replicas: [replica],
      );
      final useCase = OpenDocumentUseCase(
        documents: store,
        replicas: store,
        pageMaps: MemoryLibraryCatalog(),
        sources: SourceRegistry([storage]),
        factory: const _ThrowingDocumentFactory(),
      );

      await expectLater(
        useCase.execute(document.id, cancellation: cancellation.token),
        throwsA(
          isA<SourceException>().having(
            (error) => error.kind,
            'kind',
            SourceErrorKind.cancelled,
          ),
        ),
      );
      expect(storage.opened.closeCount, 1);
    },
  );

  test(
    'preserves the preferred remote notFound if all replicas are gone',
    () async {
      final document = Document(
        id: const DocumentId('document'),
        format: DocumentFormat.cbz,
        pageCount: 1,
      );
      final storage = _TrackingStorageSource();
      const preferred = SourceException(
        kind: SourceErrorKind.notFound,
        message: 'Preferred remote file no longer exists',
        retryable: false,
      );
      const fallback = SourceException(
        kind: SourceErrorKind.notFound,
        message: 'Fallback remote file no longer exists',
        retryable: false,
      );
      final preferredLocator = SourceLocator('/preferred.cbz');
      final fallbackLocator = SourceLocator('/fallback.cbz');
      storage.openErrors.addAll({
        preferredLocator: preferred,
        fallbackLocator: fallback,
      });
      final store = MemoryDocumentStore(
        documents: [document],
        replicas: [
          for (final (locator, age) in [
            (preferredLocator, 2),
            (fallbackLocator, 1),
          ])
            DocumentReplica(
              id: DocumentReplicaId(locator.value),
              documentId: document.id,
              sourceId: storage.id,
              locator: locator,
              kind: DocumentReplicaKind.remote,
              updatedAt: DateTime.utc(2026, 1, age),
            ),
        ],
      );
      final useCase = OpenDocumentUseCase(
        documents: store,
        replicas: store,
        pageMaps: MemoryLibraryCatalog(),
        sources: SourceRegistry([storage]),
      );

      await expectLater(useCase.execute(document.id), throwsA(same(preferred)));
      expect(storage.openAttempts, [preferredLocator, fallbackLocator]);
    },
  );
}

final class _ThrowingDocumentFactory implements DocumentFactory {
  const _ThrowingDocumentFactory();

  @override
  Future<ComicDocument> open({
    required Document document,
    required RandomAccessDataSource source,
    required List<DocumentPage> pageMap,
  }) async {
    await source.close();
    throw StateError('document creation failed');
  }
}

final class _TrackingStorageSource implements StorageSource {
  _TrackingStorageSource() : opened = _TrackingDataSource();

  @override
  final SourceId id = const SourceId('tracked');

  @override
  final String displayName = 'Tracked';

  @override
  final SourceCapabilities capabilities = const SourceCapabilities(
    randomAccess: true,
  );

  final _TrackingDataSource opened;
  final openAttempts = <SourceLocator>[];
  final openErrors = <SourceLocator, SourceException>{};
  CancellationController? cancelOnOpen;

  @override
  Future<List<SourceEntry>> list(
    SourceLocator locator, {
    CancellationToken? cancellation,
  }) async => const [];

  @override
  Future<SourceStat> stat(
    SourceLocator locator, {
    CancellationToken? cancellation,
  }) async {
    throw UnimplementedError();
  }

  @override
  Future<RandomAccessDataSource> openRandomAccess(
    SourceLocator locator, {
    CancellationToken? cancellation,
  }) async {
    openAttempts.add(locator);
    final error = openErrors[locator];
    if (error != null) throw error;
    cancelOnOpen?.cancel();
    return opened;
  }
}

final class _TrackingDataSource implements RandomAccessDataSource {
  bool closed = false;
  int closeCount = 0;

  @override
  String get identifier => 'tracked';

  @override
  bool get supportsRandomAccess => true;

  @override
  Future<int> length() async => 1;

  @override
  Future<Uint8List> read(int offset, int maxLength) async => Uint8List(1);

  @override
  Future<void> close() async {
    closeCount++;
    closed = true;
  }
}
