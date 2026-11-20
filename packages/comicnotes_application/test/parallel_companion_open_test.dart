import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_sources/comicnotes_sources_testing.dart';
import 'package:test/test.dart';

void main() {
  for (final scenario in ['complete', 'replace', 'close', 'detach']) {
    test(
      'reader request does not wait for companion discovery ($scenario)',
      () async {
        final source = _Remote(DocumentFormat.cbz)..gateCompanion = true;
        final factory = _Factory();
        final opener = _useCase(source, factory, DocumentFormat.cbz);
        final opening = opener.openForReading(_id);
        await factory.started.future;
        factory.release.complete();
        final document = await opening.timeout(const Duration(seconds: 2));
        addTearDown(document.close);
        await source.companionStarted.future;

        expect(await document.readPage(0), [1, 2, 3]);
        expect(source.companionFinished.isCompleted, isFalse);
        expect(document.embeddedComicInfo?.writer, isNull);
        switch (scenario) {
          case 'close':
            await document.close();
          case 'detach':
            opener.sources.unregister(source.id);
          case 'replace':
            source.archiveRevision = 'other';
            source.releaseCompanion.complete();
          default:
            source.releaseCompanion.complete();
        }
        final info = await document.loadComicInfo().timeout(
          const Duration(seconds: 2),
        );
        await source.companionFinished.future;
        expect(info?.writer, scenario == 'complete' ? '侧车作者' : null);
        if (scenario == 'close' || scenario == 'detach') {
          expect(source.companionToken?.isCancelled, isTrue);
        }
      },
    );
  }

  for (final format in [DocumentFormat.cbz, DocumentFormat.epub]) {
    test(
      '$format companion lookup overlaps parsing but is not discarded',
      () async {
        final source = _Remote(format);
        final factory = _Factory();
        final open = _useCase(source, factory, format).execute(_id);
        await factory.started.future;
        // Capture the observation before releasing parsing, but release and close
        // work before asserting so a regression cannot strand the fake IO gate.
        final lookupsWhileParsing = source.lookups;
        factory.release.complete();
        final document = await open;
        try {
          // Previously EPUB lookup did not begin until the factory returned.
          expect(lookupsWhileParsing, 1);
          expect(document.embeddedComicInfo?.writer, '侧车作者');
          expect(document.id, _id);
          expect(document.pageCount, 1);
        } finally {
          await document.close();
        }
        expect(factory.document!.closed, isTrue);
      },
    );
  }

  test('explicit no-sidecar opening performs no companion discovery', () async {
    final source = _Remote(DocumentFormat.epub);
    final factory = _Factory();
    final open = _useCase(
      source,
      factory,
      DocumentFormat.epub,
    ).execute(_id, includeSidecar: false);
    await factory.started.future;
    final lookupsWhileParsing = source.lookups;
    factory.release.complete();
    final document = await open;
    try {
      expect(lookupsWhileParsing, 0);
      expect(source.lookups, 0);
      expect(document.embeddedComicInfo?.writer, isNull);
    } finally {
      await document.close();
    }
  });

  test('companion discovery overlaps obtaining the archive source', () async {
    final source = _Remote(DocumentFormat.cbz)..gateArchive = true;
    final factory = _Factory();
    final open = _useCase(source, factory, DocumentFormat.cbz).execute(_id);
    await source.archiveStarted.future;
    final lookupsBeforeSourceReady = source.lookups;
    source.releaseArchive.complete();
    await factory.started.future;
    factory.release.complete();
    final document = await open;
    try {
      expect(lookupsBeforeSourceReady, 1);
      expect(document.embeddedComicInfo?.writer, '侧车作者');
    } finally {
      await document.close();
    }
  });

  test(
    'failure obtaining the archive cancels its concurrent companion lookup',
    () async {
      final source = _Remote(DocumentFormat.cbz)
        ..gateArchive = true
        ..failArchive = true
        ..gateCompanion = true;
      final factory = _Factory();
      final open = _useCase(source, factory, DocumentFormat.cbz).execute(_id);
      final rejected = expectLater(open, throwsA(isA<SourceException>()));
      await source.archiveStarted.future;
      final lookupStarted = source.lookups;
      source.releaseArchive.complete();
      await rejected;
      await source.companionFinished.future;
      expect(lookupStarted, 1);
      expect(source.companionToken?.isCancelled, isTrue);
      expect(factory.started.isCompleted, isFalse);
    },
  );

  test(
    'cancelled parsing cancels companion work and closes the rejected document',
    () async {
      final source = _Remote(DocumentFormat.epub);
      final factory = _Factory();
      final cancellation = CancellationController();
      final open = _useCase(
        source,
        factory,
        DocumentFormat.epub,
      ).execute(_id, cancellation: cancellation.token);
      final rejected = expectLater(open, throwsA(isA<SourceException>()));
      await factory.started.future;
      final lookupsWhileParsing = source.lookups;
      cancellation.cancel();
      final companionCancelled = source.companionToken?.isCancelled;
      factory.release.complete();
      await rejected;
      expect(lookupsWhileParsing, 1);
      expect(companionCancelled, isTrue);
      expect(factory.document!.closed, isTrue);
    },
  );
}

const _id = DocumentId('parallel-sidecar-book');
final _locator = SourceLocator('/books/volume');

OpenDocumentUseCase _useCase(
  _Remote source,
  _Factory factory,
  DocumentFormat format,
) {
  final store = MemoryDocumentStore(
    documents: [Document(id: _id, format: format, pageCount: 1)],
    replicas: [
      DocumentReplica(
        id: const DocumentReplicaId('remote'),
        documentId: _id,
        sourceId: source.id,
        locator: _locator,
        kind: DocumentReplicaKind.remote,
      ),
    ],
  );
  return OpenDocumentUseCase(
    documents: store,
    replicas: store,
    pageMaps: MemoryLibraryCatalog(),
    sources: SourceRegistry([source]),
    factory: factory,
  );
}

class _Remote implements StorageSource, SiblingStorageSource {
  _Remote(DocumentFormat format) {
    inner.addFile(_locator, [1, 2, 3]);
    inner.addFile(
      SourceLocator('${_locator.value}$mangaTagSidecarSuffix'),
      utf8.encode(
        jsonEncode({
          'version': 1,
          'format': format.name,
          'metadata': {'author': '侧车作者'},
        }),
      ),
    );
  }
  final inner = FakeRemoteStorageSource();
  int lookups = 0;
  CancellationToken? companionToken;
  bool gateArchive = false, failArchive = false, gateCompanion = false;
  String archiveRevision = 'original';
  final archiveStarted = Completer<void>();
  final releaseArchive = Completer<void>();
  final companionStarted = Completer<void>();
  final releaseCompanion = Completer<void>();
  final companionFinished = Completer<void>();
  @override
  SourceId get id => inner.id;
  @override
  String get displayName => inner.displayName;
  @override
  SourceCapabilities get capabilities => inner.capabilities;
  @override
  Future<List<SourceEntry>> list(
    SourceLocator locator, {
    CancellationToken? cancellation,
  }) => inner.list(locator, cancellation: cancellation);
  @override
  Future<SourceStat> stat(
    SourceLocator locator, {
    CancellationToken? cancellation,
  }) async {
    final metadata = await inner.stat(locator, cancellation: cancellation);
    return SourceStat(
      locator: locator,
      kind: metadata.kind,
      size: metadata.size,
      revision: locator == _locator ? archiveRevision : 'companion',
    );
  }

  @override
  Future<RandomAccessDataSource> openRandomAccess(
    SourceLocator locator, {
    CancellationToken? cancellation,
  }) async {
    if (locator == _locator && gateArchive) {
      archiveStarted.complete();
      await releaseArchive.future;
      if (failArchive) {
        throw const SourceException(
          kind: SourceErrorKind.offline,
          message: 'Source unavailable',
          retryable: true,
        );
      }
    }
    return inner.openRandomAccess(locator, cancellation: cancellation);
  }

  @override
  Future<SourceLocator?> siblingWithSuffix(
    SourceLocator file,
    String suffix, {
    CancellationToken? cancellation,
  }) async {
    lookups++;
    companionToken = cancellation;
    companionStarted.complete();
    try {
      if (gateCompanion) await cancellation!.wait(releaseCompanion.future);
      return await inner.siblingWithSuffix(
        file,
        suffix,
        cancellation: cancellation,
      );
    } finally {
      companionFinished.complete();
    }
  }
}

class _Factory implements DocumentFactory {
  final started = Completer<void>();
  final release = Completer<void>();
  _Document? document;
  @override
  Future<ComicDocument> open({
    required Document document,
    required RandomAccessDataSource source,
    required List<DocumentPage> pageMap,
  }) async {
    started.complete();
    await release.future;
    return this.document = _Document(source);
  }
}

class _Document extends ComicDocument {
  _Document(this.source);
  final RandomAccessDataSource source;
  bool closed = false;
  @override
  DocumentId get id => _id;
  @override
  String get fingerprint => 'test-fingerprint';
  @override
  final List<ComicPage> pages = [
    ComicPage(
      id: const PageId('page'),
      index: 0,
      name: 'page.png',
      size: 3,
      locator: const SourcePageLocator(
        entryName: 'page.png',
        entryOccurrence: 0,
        archiveOrder: 0,
        uncompressedSize: 3,
        crc32: 0,
      ),
    ),
  ];
  @override
  List<DocumentPage> get documentPages => [
    for (final page in pages)
      DocumentPage(
        id: page.id,
        pageIndex: page.index,
        sourceName: page.name,
        locator: page.locator,
      ),
  ];
  @override
  Future<Uint8List> readPage(int index) async => Uint8List.fromList([1, 2, 3]);
  @override
  Future<void> close() async {
    closed = true;
    await source.close();
  }
}
