import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_sources/comicnotes_sources_testing.dart';
import 'package:test/test.dart';

void main() {
  test(
    'foreground commit and first page can precede chapter discovery',
    () async {
      final observed = <ComicInfo>[];
      final fixture = _Fixture(
        onPreparedMetadata: (_, _, info) => observed.add(info),
      );
      fixture.source.sidecarGate = Completer<void>();
      final pending = await fixture.register();
      final opened = await fixture
          .prepare(deferCompanion: true)
          .timeout(const Duration(seconds: 2));
      addTearDown(opened.document.close);
      expect(opened.result.entry.document.id, pending.entry.document.id);
      expect(opened.result.entry.document.needsPreparation, isFalse);
      expect(await opened.document.readPage(0), [1, 2, 3]);
      expect(fixture.source.sidecarOpens, 0);
      expect(fixture.memory.chapterCache(opened.document.id), isNull);
      expect(observed, isEmpty);

      fixture.source.sidecarGate!.complete();
      final info = await opened.document.loadComicInfo();
      expect(info?.chapters.single.title, 'Second chapter');
      expect(fixture.source.siblingLookups, 1);
      expect(fixture.source.sidecarOpens, 1);
      expect(observed.single.writer, 'Sidecar author');
      expect(fixture.memory.chapterCache(opened.document.id), isNull);
    },
  );

  test(
    'failed deferred lookup retries on the same archive and shares pending work',
    () async {
      final observed = <ComicInfo>[];
      final fixture = _Fixture(
        onPreparedMetadata: (_, _, info) => observed.add(info),
      );
      fixture.source.failFirstLookup = true;
      final opened = await fixture.prepare(deferCompanion: true);
      final document = opened.document;
      addTearDown(document.close);
      final pageReads = List.of(fixture.inspector.opened!.pageReads);
      final rangeReads = fixture.remote.requestCount;

      final failed = await document.loadComicInfoResult();
      expect(failed.status, ComicInfoLoadStatus.failed);
      expect(failed.info?.chapters ?? [], isEmpty);
      expect(await document.loadComicInfoResult(), failed);
      expect(fixture.source.siblingLookups, 1);
      expect(fixture.source.sidecarOpens, 0);
      expect(observed, isEmpty);

      final gate = fixture.source.sidecarGate = Completer<void>();
      final first = document.loadComicInfoResult(retry: true);
      final second = document.loadComicInfoResult(retry: true);
      await Future<void>.delayed(Duration.zero);
      expect(fixture.source.siblingLookups, 2);
      expect(fixture.source.sidecarOpens, 0);
      gate.complete();
      final loaded = await first;
      expect(await second, loaded);
      expect(loaded.status, ComicInfoLoadStatus.loaded);
      expect(loaded.info?.chapters.single.title, 'Second chapter');
      expect(document.embeddedComicInfo, loaded.info);
      expect(await document.loadComicInfoResult(retry: true), loaded);
      expect(observed, [loaded.info]);
      expect(fixture.source.siblingLookups, 2);
      expect(fixture.source.sidecarOpens, 1);
      expect(fixture.source.archiveOpens, 1);
      expect(fixture.inspector.opens, 1);
      expect(fixture.inspector.opened!.pageReads, pageReads);
      expect(fixture.remote.requestCount - rangeReads, 1);
    },
  );

  test(
    'a missing deferred companion is confirmed once and keeps embedded chapters',
    () async {
      final fixture = _Fixture(withSidecar: false);
      fixture.source.deterministicSibling = true;
      fixture.inspector.embedded = const ComicInfo(
        chapters: [ComicChapter(title: 'Embedded chapter', pageIndex: 0)],
      );
      final opened = await fixture.prepare(deferCompanion: true);
      addTearDown(opened.document.close);
      final missing = await opened.document.loadComicInfoResult();
      expect(missing.status, ComicInfoLoadStatus.absent);
      expect(missing.info?.chapters.single.title, 'Embedded chapter');
      expect(await opened.document.loadComicInfoResult(retry: true), missing);
      expect(fixture.source.siblingLookups, 1);
      expect(fixture.source.sidecarOpens, 0);
    },
  );

  test(
    'a malformed deferred companion is reported separately from absence',
    () async {
      final fixture = _Fixture(withSidecar: false);
      fixture.remote.addFile(
        SourceLocator('${_locator.value}$mangaTagSidecarSuffix'),
        utf8.encode('{'),
      );
      final opened = await fixture.prepare(deferCompanion: true);
      addTearDown(opened.document.close);
      expect(
        (await opened.document.loadComicInfoResult()).status,
        ComicInfoLoadStatus.failed,
      );

      fixture.addSidecar();
      final loaded = await opened.document.loadComicInfoResult(retry: true);
      expect(loaded.status, ComicInfoLoadStatus.loaded);
      expect(loaded.info?.chapters.single.title, 'Second chapter');
    },
  );

  test(
    'retry checks the original body binding before looking up a companion',
    () async {
      final fixture = _Fixture();
      fixture.source.versioned = true;
      fixture.source.failFirstLookup = true;
      final opened = await fixture.prepare(deferCompanion: true);
      addTearDown(opened.document.close);
      expect(
        (await opened.document.loadComicInfoResult()).status,
        ComicInfoLoadStatus.failed,
      );
      fixture.source.archiveRevision = 'archive-new-version';
      final cancelled = await opened.document.loadComicInfoResult(retry: true);
      expect(cancelled.status, ComicInfoLoadStatus.cancelled);
      expect(fixture.source.siblingLookups, 1);
      expect(fixture.source.sidecarOpens, 0);
    },
  );

  test('closing the document cancels a pending companion retry', () async {
    final fixture = _Fixture();
    fixture.source.failFirstLookup = true;
    final opened = await fixture.prepare(deferCompanion: true);
    addTearDown(opened.document.close);
    expect(
      (await opened.document.loadComicInfoResult()).status,
      ComicInfoLoadStatus.failed,
    );
    fixture.source.sidecarGate = Completer<void>();
    final pending = opened.document.loadComicInfoResult(retry: true);
    await Future<void>.delayed(Duration.zero);
    expect(fixture.source.siblingLookups, 2);
    await opened.document.close();
    expect((await pending).status, ComicInfoLoadStatus.cancelled);
    expect(
      (await opened.document.loadComicInfoResult(retry: true)).status,
      ComicInfoLoadStatus.cancelled,
    );
    expect(fixture.source.sidecarOpens, 0);
    expect(fixture.inspector.opened!.closes, 1);
  });

  test(
    'foreground preparation hands off one archive and its validated first page',
    () async {
      final fixture = _Fixture();
      final pending = await fixture.register();
      final prepared = await fixture.prepare();
      addTearDown(prepared.document.close);

      expect(prepared.result.entry.document.id, pending.entry.document.id);
      expect(fixture.source.archiveOpens, 1);
      expect(fixture.inspector.opens, 1);
      expect(fixture.inspector.opened!.closes, 0);
      expect(fixture.inspector.opened!.pageReads, [0]);
      expect(prepared.document.embeddedComicInfo?.writer, 'Sidecar author');
      expect(prepared.document.embeddedComicInfo?.chapters.single.pageIndex, 1);
      expect(
        prepared.document.documentPages.map((page) => page.id),
        fixture.catalog
            .pagesForDocument(pending.entry.document.id)
            .map((page) => page.id),
      );
      final leased = prepared.document as LeasedDocument;
      expect(leased.replicaKind, DocumentReplicaKind.remote);
      expect(leased.replicaLocator, _locator);
      final replica = prepared.result.entry.replica!;
      expect(
        () => fixture.usage.deleting(replica.id),
        throwsA(isA<OfflineException>()),
      );

      final requests = fixture.remote.requestCount;
      expect(await prepared.document.readPage(0), [1, 2, 3]);
      expect(fixture.inspector.opened!.pageReads, [0]);
      expect(fixture.remote.requestCount, requests);
      expect(await prepared.document.readPage(1), [4, 5, 6]);
      expect(fixture.inspector.opened!.pageReads, [0, 1]);
      await prepared.document.close();
      await prepared.document.close();
      expect(fixture.inspector.opened!.closes, 1);
      fixture.usage.deleting(replica.id)();
    },
  );

  test(
    'ordinary preparation still closes the document before returning',
    () async {
      final fixture = _Fixture();
      await fixture.register();
      final result = await fixture.importer.execute(
        binding: fixture.binding,
        entry: fixture.entry,
        title: 'Volume',
        newSeriesTitle: 'Series',
        cancellation: fixture.cancellation.token,
      );
      expect(result.entry.document.needsPreparation, isFalse);
      expect(fixture.inspector.opened!.closes, 1);
      expect(fixture.source.archiveOpens, 1);
    },
  );

  test(
    'a catalog without chapter cache support still receives companion metadata',
    () async {
      final fixture = _Fixture(withChapterCache: false);
      final prepared = await fixture.prepare();
      addTearDown(prepared.document.close);
      expect(prepared.document.embeddedComicInfo?.writer, 'Sidecar author');
      expect(
        prepared.document.embeddedComicInfo?.chapters.single.title,
        'Second chapter',
      );
      expect(fixture.source.archiveOpens, 1);
    },
  );

  test(
    'background remote import passes the companion fields after preparation',
    () async {
      final observed = <(DocumentId, String, ComicInfo)>[];
      final fixture = _Fixture(
        withChapterCache: false,
        onPreparedMetadata: (id, fingerprint, info) =>
            observed.add((id, fingerprint, info)),
      );
      final pending = await fixture.register();
      expect(observed, isEmpty);
      final result = await fixture.importer.execute(
        binding: fixture.binding,
        entry: fixture.entry,
        title: 'Volume',
        newSeriesTitle: 'Series',
        cancellation: fixture.cancellation.token,
      );
      expect(observed.single.$1, pending.entry.document.id);
      expect(observed.single.$2, result.entry.document.fingerprint);
      expect(observed.single.$3.writer, 'Sidecar author');
      expect(fixture.source.archiveOpens, 1);
      expect(fixture.source.sidecarOpens, 1);
    },
  );

  test('reading a sidecar for backfill never opens the remote comic', () async {
    final fixture = _Fixture();
    fixture.source.versioned = true;
    final pending = await fixture.register();
    final stored = MemoryDocumentStore(
      documents: [pending.entry.document],
      replicas: [pending.entry.replica!],
    );
    final opener = OpenDocumentUseCase(
      documents: stored,
      replicas: stored,
      pageMaps: fixture.memory,
      sources: fixture.binding.registry,
    );
    final info = await opener.readMangaTagMetadata(pending.entry.document.id);
    expect(info?.writer, 'Sidecar author');
    expect(fixture.source.sidecarOpens, 1);
    expect(fixture.source.archiveOpens, 0);
  });

  test('revoking the source also rejects the retained first page', () async {
    final fixture = _Fixture();
    final prepared = await fixture.prepare();
    addTearDown(prepared.document.close);
    fixture.source.session.revoke();
    await expectLater(
      prepared.document.readPage(0),
      throwsA(isA<SourceException>()),
    );
    expect(fixture.inspector.opened!.pageReads, [0]);
  });

  for (final hasSidecar in [false, true]) {
    test(
      'versioned preparation discovers ${hasSidecar ? 'existing' : 'absent'} sidecar only before and after reading',
      () async {
        final fixture = _Fixture(withSidecar: hasSidecar);
        fixture.source.versioned = true;
        final prepared = await fixture.prepare();
        addTearDown(prepared.document.close);
        expect(fixture.source.siblingLookups, 2);
        expect(fixture.source.sidecarOpens, hasSidecar ? 1 : 0);
        expect(
          prepared.document.embeddedComicInfo?.writer,
          hasSidecar ? 'Sidecar author' : null,
        );
      },
    );
  }

  for (final wasPresent in [false, true]) {
    test(
      'independent after-check rejects ${wasPresent ? 'changed' : 'newly created'} sidecar',
      () async {
        final fixture = _Fixture(withSidecar: wasPresent);
        fixture.source.versioned = true;
        fixture.onValidate = () {
          if (wasPresent) {
            fixture.source.sidecarRevision = 'sidecar-replaced';
          } else {
            fixture.addSidecar();
          }
        };
        final pending = await fixture.register();
        await expectLater(
          fixture.prepare(),
          throwsA(
            isA<RemoteImportException>().having(
              (error) => error.code,
              'code',
              'versionChanged',
            ),
          ),
        );
        expect(fixture.source.siblingLookups, 2);
        expect(fixture.source.sidecarOpens, wasPresent ? 1 : 0);
        expect(fixture.inspector.opened!.closes, 1);
        expect(
          fixture.catalog
              .findRemote(fixture.source.id, _locator)!
              .document
              .needsPreparation,
          isTrue,
        );
        fixture.usage.deleting(pending.entry.replica!.id)();
      },
    );
  }

  test(
    'a path-based provider does not reopen a companion confirmed missing by stat',
    () async {
      final fixture = _Fixture(withSidecar: false);
      fixture.source
        ..versioned = true
        ..deterministicSibling = true;
      final prepared = await fixture.prepare();
      addTearDown(prepared.document.close);
      expect(fixture.source.siblingLookups, 2);
      expect(fixture.source.sidecarOpens, 0);
      expect(prepared.document.embeddedComicInfo?.writer, isNull);
    },
  );

  test(
    'failed before-discovery is not reused as a missing companion',
    () async {
      final fixture = _Fixture();
      fixture.source
        ..versioned = true
        ..failFirstLookup = true;
      final prepared = await fixture.prepare();
      addTearDown(prepared.document.close);
      expect(fixture.source.siblingLookups, 2);
      expect(fixture.source.sidecarOpens, 1);
      expect(prepared.document.embeddedComicInfo?.writer, 'Sidecar author');
    },
  );

  test('an unversioned companion is discovered afresh for the read', () async {
    final fixture = _Fixture();
    fixture.source
      ..versioned = true
      ..sidecarRevision = null;
    final prepared = await fixture.prepare();
    addTearDown(prepared.document.close);
    expect(fixture.source.siblingLookups, 3);
    expect(fixture.source.sidecarOpens, 1);
    expect(prepared.document.embeddedComicInfo?.writer, 'Sidecar author');
  });

  for (final failure in ['cancel', 'validation', 'version']) {
    test(
      '$failure before commit closes the prepared archive and keeps registration pending',
      () async {
        final fixture = _Fixture();
        fixture.onValidate = () {
          switch (failure) {
            case 'cancel':
              fixture.cancellation.cancel();
            case 'validation':
              throw StateError('Invalid first page');
            case 'version':
              fixture.remote.addFile(_locator, [...fixture.bytes, 1]);
          }
        };
        final pending = await fixture.register();
        await expectLater(fixture.prepare(), throwsA(anything));
        expect(fixture.inspector.opened!.closes, 1);
        expect(
          fixture.catalog
              .findRemote(fixture.source.id, _locator)!
              .document
              .needsPreparation,
          isTrue,
        );
        fixture.usage.deleting(pending.entry.replica!.id)();
      },
    );
  }

  test(
    'cancellation after commit closes input without rolling back prepared data',
    () async {
      final fixture = _Fixture();
      final pending = await fixture.register();
      await expectLater(
        fixture.prepare(
          onCoverPrepared: (document, bytes) async {
            expect(document.needsPreparation, isFalse);
            fixture.cancellation.cancel();
          },
        ),
        throwsA(isA<SourceException>()),
      );
      expect(fixture.inspector.opened!.closes, 1);
      expect(
        fixture.catalog
            .findRemote(fixture.source.id, _locator)!
            .document
            .needsPreparation,
        isFalse,
      );
      fixture.usage.deleting(pending.entry.replica!.id)();
    },
  );
}

final _locator = SourceLocator('/books/volume.cbz');

class _Fixture {
  _Fixture({
    bool withChapterCache = true,
    bool withSidecar = true,
    void Function(DocumentId, String, ComicInfo)? onPreparedMetadata,
  }) {
    remote.addFile(_locator, bytes);
    if (withSidecar) addSidecar();
    catalog = withChapterCache ? memory : _BareCatalog(memory);
    importer = AddRemotePublication(
      catalog: catalog,
      inspector: inspector,
      onPreparedMetadata: onPreparedMetadata,
      validateFirstPage: (_) async {
        onValidate?.call();
      },
    );
  }

  void addSidecar() {
    remote.addFile(
      SourceLocator('${_locator.value}$mangaTagSidecarSuffix'),
      utf8.encode(
        jsonEncode({
          'version': 1,
          'format': 'cbz',
          'metadata': {'author': 'Sidecar author'},
          'chapters': [
            {
              'title': 'Second chapter',
              'start': {'index': 1, 'resource': '2.png'},
            },
          ],
        }),
      ),
    );
  }

  final bytes = Uint8List.fromList(
    ZipEncoder().encode(
      Archive()
        ..addFile(ArchiveFile.bytes('1.png', [1, 2, 3]))
        ..addFile(ArchiveFile.bytes('2.png', [4, 5, 6])),
    ),
  );
  final remote = FakeRemoteStorageSource();
  late final source = _Source(remote);
  late final binding = SourceBinding(SourceRegistry([source]), source);
  late final entry = SourceEntry(
    locator: _locator,
    name: 'volume.cbz',
    kind: SourceEntryKind.file,
    size: bytes.length,
  );
  final memory = MemoryLibraryCatalog();
  late final LibraryCatalog catalog;
  final inspector = _Inspector();
  final cancellation = CancellationController();
  final usage = ReplicaUsage();
  late final AddRemotePublication importer;
  void Function()? onValidate;

  Future<RemoteImportResult> register() => importer.register(
    binding: binding,
    entry: entry,
    title: 'Volume',
    newSeriesTitle: 'Series',
    cancellation: cancellation.token,
  );
  Future<({RemoteImportResult result, ComicDocument document})> prepare({
    Future<void> Function(Document, Uint8List)? onCoverPrepared,
    bool deferCompanion = false,
  }) => importer.prepareForReading(
    binding: binding,
    entry: entry,
    title: 'Volume',
    newSeriesTitle: 'Series',
    usage: usage,
    onCoverPrepared: onCoverPrepared,
    cancellation: cancellation.token,
    deferCompanion: deferCompanion,
  );
}

class _Source extends SessionStorageSource {
  _Source(FakeRemoteStorageSource inner) : super(inner, SourceSession());
  int archiveOpens = 0;
  int sidecarOpens = 0;
  int siblingLookups = 0;
  bool versioned = false;
  bool failFirstLookup = false;
  bool deterministicSibling = false;
  String? archiveRevision = 'archive-original';
  String? sidecarRevision = 'sidecar-original';
  Completer<void>? sidecarGate;

  @override
  Future<SourceStat> stat(
    SourceLocator locator, {
    CancellationToken? cancellation,
  }) async {
    final metadata = await super.stat(locator, cancellation: cancellation);
    return SourceStat(
      locator: locator,
      kind: metadata.kind,
      size: metadata.size,
      revision: !versioned
          ? null
          : locator == _locator
          ? archiveRevision
          : sidecarRevision,
    );
  }

  @override
  Future<SourceLocator?> siblingWithSuffix(
    SourceLocator file,
    String suffix, {
    CancellationToken? cancellation,
  }) async {
    siblingLookups++;
    if (sidecarGate case final gate?) {
      await (cancellation?.wait(gate.future) ?? gate.future);
    }
    if (failFirstLookup && siblingLookups == 1) {
      return Future.error(
        const SourceException(
          kind: SourceErrorKind.unavailable,
          message: 'Temporary discovery failure',
          retryable: true,
        ),
      );
    }
    if (deterministicSibling) {
      return Future.value(SourceLocator('${file.value}$suffix'));
    }
    return super.siblingWithSuffix(file, suffix, cancellation: cancellation);
  }

  @override
  Future<RandomAccessDataSource> openRandomAccess(
    SourceLocator locator, {
    CancellationToken? cancellation,
  }) {
    if (locator == _locator) {
      archiveOpens++;
    } else {
      sidecarOpens++;
    }
    return super.openRandomAccess(locator, cancellation: cancellation);
  }
}

class _Inspector implements DocumentInspector {
  int opens = 0;
  _Document? opened;
  ComicInfo? embedded;
  @override
  Future<ComicDocument> inspect({
    required DocumentId id,
    required DocumentFormat format,
    required RandomAccessDataSource source,
    List<DocumentPage> pageMap = const [],
    String? expectedFingerprint,
  }) async {
    opens++;
    return opened = _Document(
      await const DefaultDocumentFactory().inspect(
        id: id,
        format: format,
        source: source,
        pageMap: pageMap,
        expectedFingerprint: expectedFingerprint,
      ),
      embedded: embedded,
    );
  }
}

class _Document extends ComicDocument
    implements ComicPresentation, ComicInfoDocument {
  _Document(this.inner, {this.embedded});
  final ComicDocument inner;
  final ComicInfo? embedded;
  final pageReads = <int>[];
  int closes = 0;
  @override
  DocumentId get id => inner.id;
  @override
  String get fingerprint => inner.fingerprint;
  @override
  List<ComicPage> get pages => inner.pages;
  @override
  List<DocumentPage> get documentPages => inner.documentPages;
  @override
  ComicInfo? get embeddedComicInfo => embedded ?? inner.embeddedComicInfo;
  @override
  bool get rightToLeft => inner.prefersRightToLeft;
  @override
  Future<Uint8List> readCover() => inner.coverBytes();
  @override
  Future<Uint8List> readPage(int index) {
    pageReads.add(index);
    return inner.readPage(index);
  }

  @override
  Future<void> close() async {
    closes++;
    await inner.close();
  }
}

/// Deliberately excludes DocumentChapterCacheStore to exercise ordinary stores.
class _BareCatalog implements LibraryCatalog {
  _BareCatalog(this.inner);
  final MemoryLibraryCatalog inner;
  @override
  LibraryEntry? findRemote(SourceId sourceId, SourceLocator locator) =>
      inner.findRemote(sourceId, locator);
  @override
  DocumentId allocateDocumentId() => inner.allocateDocumentId();
  @override
  RemoteImportResult importRemote(
    RemoteImport data, {
    required void Function() beforeCommit,
  }) => inner.importRemote(data, beforeCommit: beforeCommit);
  @override
  void completePreparation(Document document, List<DocumentPage> pages) =>
      inner.completePreparation(document, pages);
  @override
  List<DocumentPage> pagesForDocument(DocumentId id) =>
      inner.pagesForDocument(id);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
