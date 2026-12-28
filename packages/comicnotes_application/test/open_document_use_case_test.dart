import 'dart:typed_data';

import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:test/test.dart';

void main() {
  Future<LeasedDocument> open(
    _TrackingDataSource raw, {
    DocumentFormat format = DocumentFormat.cbz,
    DocumentReplicaKind kind = DocumentReplicaKind.remote,
    int? configuredBlockSize,
    EpubPublication? publication,
  }) async {
    final storage = _TrackingStorageSource(raw);
    final book = Document(
      id: const DocumentId('archive'),
      format: format,
      pageCount: 1,
    );
    final store = MemoryDocumentStore(
      documents: [book],
      replicas: [
        DocumentReplica(
          id: const DocumentReplicaId('archive-file'),
          documentId: book.id,
          sourceId: storage.id,
          locator: SourceLocator('/archive.${format.name}'),
          kind: kind,
        ),
      ],
    );
    final opener = OpenDocumentUseCase(
      documents: store,
      replicas: store,
      pageMaps: MemoryLibraryCatalog(),
      sources: SourceRegistry([storage]),
      factory: _ProbeFactory(publication),
      remoteCacheBlockSize: configuredBlockSize ?? 256 * 1024,
    );
    final leased = await opener.execute(book.id, includeSidecar: false);
    addTearDown(leased.close);
    return leased as LeasedDocument;
  }

  for (final (format, hint, configured, expected) in [
    (DocumentFormat.cbz, 64, null, 64),
    (DocumentFormat.epub, 32, null, 32),
    (DocumentFormat.cbz, 512, null, 256),
    (DocumentFormat.cbz, 0, null, 256),
    (DocumentFormat.pdf, 64, null, 256),
    (DocumentFormat.cbz, 32, 128, 128),
    (DocumentFormat.epub, 64, 16, 16),
  ]) {
    test(
      'cache alignment for $format hint=$hint configured=$configured',
      () async {
        final raw = _MeteredSource(hint * 1024);
        final leased = await open(
          raw,
          format: format,
          configuredBlockSize: configured == null ? null : configured * 1024,
        );
        // A one-byte access should issue a single aligned miss, then hit RAM.
        await leased.readPage(0);
        await leased.readPage(0);
        expect(raw.readSizes, [expected * 1024]);
      },
    );
  }

  for (final (format, kind, supported) in [
    (DocumentFormat.cbz, DocumentReplicaKind.remote, true),
    (DocumentFormat.epub, DocumentReplicaKind.remote, true),
    (DocumentFormat.epub, DocumentReplicaKind.local, false),
    (DocumentFormat.pdf, DocumentReplicaKind.remote, false),
    (DocumentFormat.cbz, DocumentReplicaKind.local, false),
  ]) {
    test(
      'screen source follows opened $kind $format through nested leases',
      () async {
        final raw = _Screens();
        final first = await open(raw, format: format, kind: kind);
        final outer = LeasedDocument(first, () {});
        expect(first.screenSource, supported ? same(raw) : isNull);
        expect(outer.screenSource, supported ? same(raw) : isNull);
        expect(await outer.readPage(0), [0]);
        await outer.close();
        expect(first.screenSource, isNull);
        expect(outer.screenSource, isNull);
        expect(raw.closeCount, 1);
      },
    );
  }

  test('a text EPUB never exposes archive image renditions', () async {
    final book = await open(
      _Screens(),
      format: DocumentFormat.epub,
      publication: EpubPublication(
        packagePath: 'text.opf',
        title: 'Text',
        rightToLeft: false,
        spine: const [],
        navigation: const [],
      ),
    );
    expect(book.epubPublication?.title, 'Text');
    expect(book.screenSource, isNull);
  });

  test('leases retain a live per-open meter without starting reads', () async {
    final raw = _MeteredSource(64 * 1024);
    final first = await open(raw);
    final wrapped = LeasedDocument(first, () {});
    final other = await open(_MeteredSource(64 * 1024));
    expect(wrapped.recentBytesPerSecond, isNull);
    raw.recentBytesPerSecond = 112 * 1024;
    expect(wrapped.recentBytesPerSecond, 112 * 1024);
    expect(other.recentBytesPerSecond, isNull);
    raw.recentBytesPerSecond = 512 * 1024;
    expect(wrapped.recentBytesPerSecond, 512 * 1024);
    expect(raw.readSizes, isEmpty);
    await wrapped.close();
    expect(wrapped.recentBytesPerSecond, isNull);
    expect(first.recentBytesPerSecond, isNull);
    expect(raw.closeCount, 1);
  });

  test(
    'local and unmetered replicas do not report remote throughput',
    () async {
      final local = _MeteredSource(64 * 1024)..recentBytesPerSecond = 1000;
      final leased = await open(local, kind: DocumentReplicaKind.local);
      expect(leased.recentBytesPerSecond, isNull);
      await leased.readPage(0);
      expect(local.readSizes, [1]);
      final remote = await open(_TrackingDataSource());
      expect(remote.recentBytesPerSecond, isNull);
    },
  );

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
  _TrackingStorageSource([_TrackingDataSource? raw])
    : opened = raw ?? _TrackingDataSource();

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

final class _MeteredSource extends _TrackingDataSource
    implements RangeCacheBlockHint, RemoteReadThroughput {
  _MeteredSource(this.preferredBlockSize);
  @override
  final int preferredBlockSize;
  @override
  int? recentBytesPerSecond;
  final readSizes = <int>[];
  @override
  Future<int> length() async => 1024 * 1024;
  @override
  Future<Uint8List> read(int offset, int maxLength) async {
    readSizes.add(maxLength);
    return Uint8List(maxLength);
  }
}

final class _ProbeFactory implements DocumentFactory {
  _ProbeFactory(this.publication);
  final EpubPublication? publication;

  @override
  Future<ComicDocument> open({
    required Document document,
    required RandomAccessDataSource source,
    required List<DocumentPage> pageMap,
  }) async => _ProbeDocument(document.id, source, publication);
}

final class _ProbeDocument extends ComicDocument
    implements EpubResourceDocument {
  _ProbeDocument(this.id, this.source, this.epubPublication);
  @override
  final EpubPublication? epubPublication;
  @override
  Future<EpubResource> readEpubResource(String path) =>
      throw UnimplementedError();
  final RandomAccessDataSource source;
  @override
  final DocumentId id;
  @override
  String get fingerprint => 'probe';
  @override
  List<ComicPage> get pages => const [];
  @override
  List<DocumentPage> get documentPages => const [];
  @override
  Future<Uint8List> readPage(int index) => source.read(index, 1);
  @override
  Future<void> close() => source.close();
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

final class _Screens extends _TrackingDataSource
    implements ArchiveScreenSource, ArchiveScreenDocument {
  @override
  ArchiveScreenSource get archiveScreenSource => this;
  @override
  Future<Uint8List?> readScreenEntry(
    SourcePageLocator locator,
    int width, {
    CancellationToken? cancellation,
  }) async => throw StateError('Original reads must not fetch screen images');
}
