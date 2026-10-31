import 'dart:typed_data';

import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:test/test.dart';

void main() {
  test('closes the opened source when document creation fails', () async {
    final document = Document(
      id: const DocumentId('document'),
      format: DocumentFormat.cbz,
      pageCount: 1,
    );
    final replica = DocumentReplica(
      id: const DocumentReplicaId('replica'),
      documentId: document.id,
      sourceId: const SourceId('tracked'),
      location: '/book.cbz',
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
  });
}

final class _ThrowingDocumentFactory implements DocumentFactory {
  const _ThrowingDocumentFactory();

  @override
  Future<ComicDocument> open({
    required Document document,
    required RandomAccessDataSource source,
    required List<DocumentPage> pageMap,
  }) async {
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
  }) async => opened;
}

final class _TrackingDataSource implements RandomAccessDataSource {
  bool closed = false;

  @override
  String get identifier => 'tracked';

  @override
  bool get supportsRandomAccess => true;

  @override
  Future<int> length() async => 1;

  @override
  Future<Uint8List> read(int offset, int maxLength) async => Uint8List(1);

  @override
  Future<void> close() async => closed = true;
}
