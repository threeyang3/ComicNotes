import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:comicnotes/features/documents/local_document_factory.dart';
import 'package:comicnotes/features/reader/reader_volume_preparation.dart';
import 'package:comicnotes/platform/ipad_original_files.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'support/counting_local_fingerprints.dart';

const _fingerprintRange = 64 * 1024;
const _remoteFileSize = 512 * 1024;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('comicnotes/pdf');
  late Directory directory;
  late File input;
  late List<MethodCall> calls;
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('manjian-pdf-test-');
    addTearDown(() => directory.delete(recursive: true));
    input = await File(
      '${directory.path}/sample.pdf',
    ).writeAsString('%PDF-test');
    calls = [];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          return switch (call.method) {
            'open' || 'openRemote' => {'handle': 'pdf-test', 'pageCount': 6},
            'render' => Uint8List.fromList([
              1,
              2,
              call.arguments['index'] as int,
            ]),
            'close' => true,
            _ => throw StateError(call.method),
          };
        });
  });
  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('local PDF imports native fields and outline parent links', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'close') return true;
          return {
            'handle': 'pdf-test',
            'pageCount': 2,
            'metadata': {
              'title': '上卷',
              'author': '原作',
              'publisher': '出版社',
              'language': 'ja',
              'tags': '科幻',
              'description': '卷册简介',
            },
            'chapters': [
              {'id': 'pdf-0', 'title': '第一部', 'page': 0},
              {'id': 'pdf-1', 'parent': 'pdf-0', 'title': '第一话', 'page': 1},
            ],
          };
        });
    final book = await const LocalDocumentFactory().inspect(
      id: const DocumentId('native-pdf'),
      format: DocumentFormat.pdf,
      source: await LocalFileDataSource.open(input.path),
    );
    addTearDown(book.close);
    final info = book.embeddedComicInfo!;
    expect(info.title, '上卷');
    expect(info.writer, '原作');
    expect(info.summary, '卷册简介');
    expect(info.tags, '科幻');
    expect(info.publisher, '出版社');
    expect(info.languageIso, 'ja');
    expect(info.chapters.first.id, 'pdf-0');
    expect(info.chapters.last.parentId, info.chapters.first.id);
    expect(info.chapters.last.pageIndex, 1);
  });

  test('local PDF reuses a cold cache and rehashes a same-size edit', () async {
    const id = DocumentId('cached-local-pdf');
    final records = Directory(p.join(directory.path, 'fingerprints'));
    final firstCache = CountingLocalFingerprints(records);
    final first = await LocalDocumentFactory(localFingerprints: firstCache)
        .inspect(
          id: id,
          format: DocumentFormat.pdf,
          source: await LocalFileDataSource.open(input.path),
        );
    addTearDown(first.close);
    expect(firstCache.hashes, 1);
    final fingerprint = first.fingerprint;
    final pages = first.documentPages;
    await first.close();

    final coldCache = CountingLocalFingerprints(records);
    final factory = LocalDocumentFactory(localFingerprints: coldCache);
    final saved = Document(
      id: id,
      format: DocumentFormat.pdf,
      pageCount: pages.length,
      fingerprint: fingerprint,
    );
    Future<ComicDocument> reopen() async => factory.open(
      document: saved,
      source: await LocalFileDataSource.open(input.path),
      pageMap: pages,
    );
    final unchanged = await reopen();
    addTearDown(unchanged.close);
    expect(unchanged.fingerprint, fingerprint);
    expect(
      unchanged.documentPages.map((page) => page.id),
      pages.map((page) => page.id),
    );
    expect(coldCache.hashes, 0);
    await unchanged.close();

    final before = await input.stat();
    await input.writeAsString('%PDF-next');
    await input.setLastModified(
      before.modified.add(const Duration(seconds: 2)),
    );
    expect(await input.length(), before.size);
    await expectLater(reopen(), throwsA(isA<ComicDocumentException>()));
    expect(coldCache.hashes, 1);
    expect(calls.where((call) => call.method == 'open'), hasLength(2));
  });

  test(
    'iPad PDF original uses the copied file identity and keeps its lease',
    () async {
      const channel = MethodChannel('test/pdf-original');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final bytes = await input.readAsBytes();
      var releases = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        return switch (call.method) {
          'openOriginalReference' => {
            'path': '/fixtures/coordinated.pdf',
            'lease': 'original-lease',
            'size': bytes.length,
          },
          'readOriginalReference' => Uint8List.sublistView(
            bytes,
            call.arguments['offset'] as int,
            (call.arguments['offset'] as int) +
                (call.arguments['length'] as int),
          ),
          'closeOriginalReference' => releases++,
          _ => throw StateError(call.method),
        };
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      const originals = IPadOriginalFiles(channel: channel);
      const locator = 'ios-bookmark:64751702-5c87-4738-a2f7-af3e2320c14f';
      const id = DocumentId('original-and-copy');
      const factory = LocalDocumentFactory();
      final copy = await factory.inspect(
        id: id,
        format: DocumentFormat.pdf,
        source: await LocalFileDataSource.open(input.path),
      );
      final fingerprint = copy.fingerprint;
      final pageMap = copy.documentPages;
      await copy.close();
      final original = await factory.inspect(
        id: id,
        format: DocumentFormat.pdf,
        source: await originals.openReference(locator),
        expectedFingerprint: fingerprint,
        pageMap: pageMap,
      );
      try {
        expect(original.fingerprint, 'pdf-sha256:${sha256.convert(bytes)}');
        expect(
          original.pages.map((page) => page.id),
          pageMap.map((page) => page.id),
        );
        expect(calls.last.method, 'openRemote');
        expect(await original.readPage(1), [1, 2, 1]);
        expect(releases, 0);
      } finally {
        await original.close();
      }
      expect(releases, 1);
    },
  );

  test(
    'range signature preserves page IDs, checks revisions and opens offline copies',
    () async {
      await input.writeAsBytes(Uint8List(2 * 1024 * 1024));
      final source = _VersionedFile(
        await LocalFileDataSource.open(input.path),
        'v1',
      );
      final first = await const LocalDocumentFactory().inspect(
        id: const DocumentId('range'),
        format: DocumentFormat.pdf,
        source: source,
      );
      expect(source.transferred, 128 * 1024);
      final fingerprint = first.fingerprint;
      final pages = first.documentPages;
      await first.close();
      expect(source.closed, isTrue);
      final changed = _VersionedFile(
        await LocalFileDataSource.open(input.path),
        'v2',
      );
      await expectLater(
        const LocalDocumentFactory().inspect(
          id: const DocumentId('range'),
          format: DocumentFormat.pdf,
          source: changed,
          expectedFingerprint: fingerprint,
        ),
        throwsA(isA<ComicDocumentException>()),
      );
      expect(changed.closed, isTrue);
      final offline = await PdfComicDocument.open(
        await LocalFileDataSource.open(input.path),
        id: const DocumentId('range'),
        pageMap: pages,
        expectedFingerprint: fingerprint,
      );
      expect(offline.fingerprint, fingerprint);
      expect(offline.pages.map((p) => p.id), pages.map((p) => p.id));
      await offline.close();
    },
  );

  for (final catalogDocument in [true, false]) {
    test(
      'a lost full-hash PDF copy ${catalogDocument ? 'requires explicit OPDS download' : 'retains the legacy remote fallback'}',
      () async {
        final id = DocumentId(
          catalogDocument ? 'opds-downloaded-pdf' : 'existing-remote-pdf',
        );
        final remoteFile = await input.copy(
          p.join(directory.path, 'remote.pdf'),
        );
        final cacheDirectory = Directory('${directory.path}/pdf-cache');
        final factory = LocalDocumentFactory(
          pdfCacheDirectory: cacheDirectory.path,
          temporaryDirectory: directory,
        );
        // Explicit offline validation uses the local whole-file fingerprint,
        // even if the remote reader has never opened this document before.
        final local = await factory.inspect(
          id: id,
          format: DocumentFormat.pdf,
          source: await LocalFileDataSource.open(input.path),
        );
        final fingerprint = local.fingerprint;
        final pages = local.documentPages;
        await local.close();
        expect(fingerprint, startsWith('pdf-sha256:'));
        final document = Document(
          id: id,
          format: DocumentFormat.pdf,
          pageCount: pages.length,
          fingerprint: fingerprint,
          pages: pages,
        );
        final remote = _PdfRemoteStorage(remoteFile);
        final replicas = MemoryDocumentStore(
          documents: [document],
          replicas: [
            DocumentReplica(
              id: const DocumentReplicaId('offline-copy'),
              documentId: id,
              sourceId: const SourceId('local'),
              locator: SourceLocator(input.path),
              kind: DocumentReplicaKind.managedLocal,
            ),
            DocumentReplica(
              id: const DocumentReplicaId('remote-original'),
              documentId: id,
              sourceId: remote.id,
              locator: SourceLocator('opaque-pdf'),
              kind: DocumentReplicaKind.remote,
            ),
          ],
        );
        final pageMaps = MemoryLibraryCatalog()..saveDocumentPages(id, pages);
        final opener = OpenDocumentUseCase(
          documents: replicas,
          replicas: replicas,
          pageMaps: pageMaps,
          sources: SourceRegistry([const LocalStorageSource(), remote]),
          factory: factory,
        );
        final available = await opener.execute(id, includeSidecar: false);
        expect(available.pages.map((page) => page.id), pages.map((p) => p.id));
        await available.close();
        expect(remote.opens, 0);

        // Keep the old "available" replica to exercise opener's actual
        // missing-local-to-remote fallback, not a direct factory-only call.
        await input.delete();
        calls.clear();
        final opening = opener.execute(id, includeSidecar: false);
        if (catalogDocument) {
          await expectLater(
            opening,
            throwsA(
              isA<SourceException>().having(
                (error) => error.kind,
                'kind',
                SourceErrorKind.rangeUnsupported,
              ),
            ),
          );
          expect(remote.opened.transferred, 0);
          expect(calls, isEmpty);
          expect(await cacheDirectory.exists(), isFalse);
          expect((await directory.list().toList()).map((entry) => entry.path), [
            remoteFile.path,
          ]);
        } else {
          final reopened = await opening;
          try {
            expect(reopened.fingerprint, fingerprint);
            expect(reopened.pages.map((p) => p.id), pages.map((p) => p.id));
            expect(remote.opened.transferred, await remoteFile.length());
            expect(calls.where((call) => call.method == 'open'), hasLength(1));
            expect(await cacheDirectory.exists(), isTrue);
          } finally {
            await reopened.close();
          }
          // A persisted cache hit still verifies the whole file. It must not
          // inherit the transfer proof from the previous open.
          final hash = fingerprint.substring('pdf-sha256:'.length);
          final cached = File('${cacheDirectory.path}/$hash.pdf');
          final validBytes = await cached.readAsBytes();
          final changed = Uint8List.fromList(validBytes)..[0] = 0;
          await cached.writeAsBytes(changed);
          calls.clear();
          await expectLater(
            opener.execute(id, includeSidecar: false),
            throwsA(isA<ComicDocumentException>()),
          );
          expect(calls.where((call) => call.method == 'open'), isEmpty);
          expect(remote.opened.transferred, 0);
          expect(remote.opened.closed, isTrue);
        }
        expect(remote.opens, catalogDocument ? 1 : 2);
        expect(remote.opened.closed, isTrue);
        expect(replicas.documentById(id)!.fingerprint, fingerprint);
        expect(
          pageMaps.pagesForDocument(id).map((p) => p.id),
          pages.map((p) => p.id),
        );
      },
    );
  }

  test('OPDS sampled PDFs retain bounded remote opens and page IDs', () async {
    await input.writeAsBytes(Uint8List(2 * 1024 * 1024));
    const factory = LocalDocumentFactory();
    const id = DocumentId('opds-sampled-pdf');
    final source = _VersionedFile(
      await LocalFileDataSource.open(input.path),
      'v1',
    );
    final opened = await factory.inspect(
      id: id,
      format: DocumentFormat.pdf,
      source: source,
    );
    final fingerprint = opened.fingerprint;
    final pages = opened.documentPages;
    await opened.close();
    expect(fingerprint, startsWith('pdf-range-v1:'));
    expect(source.transferred, 128 * 1024);
    final again = _VersionedFile(
      await LocalFileDataSource.open(input.path),
      'v1',
    );
    final reopened = await factory.inspect(
      id: id,
      format: DocumentFormat.pdf,
      source: again,
      expectedFingerprint: fingerprint,
      pageMap: pages,
    );
    try {
      expect(reopened.fingerprint, fingerprint);
      expect(reopened.pages.map((p) => p.id), pages.map((p) => p.id));
      expect(again.transferred, 128 * 1024);
    } finally {
      await reopened.close();
    }
    expect(source.closed, isTrue);
    expect(again.closed, isTrue);
  });

  test('remote PDF starts its tail range before the head completes', () async {
    const revision = 'remote-v1';
    const tailOffset = _remoteFileSize - _fingerprintRange;
    final bytes = Uint8List(_remoteFileSize)
      ..fillRange(0, _fingerprintRange, 12)
      ..fillRange(tailOffset, _remoteFileSize, 57);
    await input.writeAsBytes(bytes);
    final headStarted = Completer<void>();
    final releaseHead = Completer<void>();
    final ranges = <(int, int)>[];
    final source = _VersionedFile(
      await LocalFileDataSource.open(input.path),
      revision,
      beforeRead: (offset, count) async {
        ranges.add((offset, count));
        if (offset == 0) {
          headStarted.complete();
          await releaseHead.future;
        }
      },
    );

    final opening = PdfComicDocument.openRemote(
      source,
      id: const DocumentId('remote-parallel'),
    );
    opening.ignore();
    late List<(int, int)> rangesWhileHeadBlocked;
    late PdfComicDocument opened;
    try {
      await headStarted.future.timeout(const Duration(seconds: 2));
      await Future<void>.delayed(Duration.zero);
      rangesWhileHeadBlocked = List.of(ranges);
    } finally {
      releaseHead.complete();
      opened = await opening;
      addTearDown(opened.close);
    }

    try {
      expect(rangesWhileHeadBlocked, [
        (0, _fingerprintRange),
        (tailOffset, _fingerprintRange),
      ]);
      expect(ranges, rangesWhileHeadBlocked);
      final contentHash = sha256.convert([
        ...utf8.encode('${bytes.length}:'),
        ...bytes.take(_fingerprintRange),
        ...bytes.skip(tailOffset),
      ]);
      final revisionHash = sha256.convert(utf8.encode(revision));
      expect(opened.fingerprint, 'pdf-range-v1:$contentHash:$revisionHash');
      expect(source.transferred, 2 * _fingerprintRange);
      expect(source.closed, isFalse);
      expect(calls.map((call) => call.method), ['openRemote']);
    } finally {
      await opened.close();
    }
    expect(source.closed, isTrue);
    expect(calls.map((call) => call.method), ['openRemote', 'close']);
  });

  test(
    'remote PDF waits for a pending range before closing on failure',
    () async {
      await input.writeAsBytes(Uint8List(_remoteFileSize));
      final headStarted = Completer<void>();
      final releaseHead = Completer<void>();
      final failure = StateError('synthetic tail failure');
      final reads = <String>[];
      final source = _VersionedFile(
        await LocalFileDataSource.open(input.path),
        'remote-v1',
        beforeRead: (offset, _) async {
          if (offset != 0) {
            reads.add('tail failed');
            throw failure;
          }
          reads.add('head started');
          headStarted.complete();
          await releaseHead.future;
          reads.add('head released');
        },
      );

      final opening = expectLater(
        PdfComicDocument.openRemote(
          source,
          id: const DocumentId('remote-failure'),
        ),
        throwsA(same(failure)),
      );
      opening.ignore();
      late bool closedWhileHeadBlocked;
      try {
        await headStarted.future.timeout(const Duration(seconds: 2));
        await Future<void>.delayed(Duration.zero);
        closedWhileHeadBlocked = source.closed;
      } finally {
        releaseHead.complete();
        await opening;
      }
      expect(closedWhileHeadBlocked, isFalse);
      expect(reads, ['head started', 'tail failed', 'head released']);
      expect(source.closed, isTrue);
      expect(calls, isEmpty);
    },
  );

  test(
    'PDF reads lazily, coalesces renders and evicts old cached pages',
    () async {
      final document = await PdfComicDocument.open(
        await LocalFileDataSource.open(input.path),
        id: const DocumentId('pdf'),
      );
      expect(calls.map((c) => c.method), ['open']);
      await Future.wait([document.readPage(0), document.readPage(0)]);
      expect(calls.where((c) => c.method == 'render').length, 1);
      for (var page = 1; page < 6; page++) {
        await document.readPage(page);
      }
      await document.readPage(0);
      expect(calls.where((c) => c.method == 'render').length, 7);
      await document.close();
      await document.close();
      expect(calls.where((c) => c.method == 'close').length, 1);
      expect(() => document.readPage(0), throwsStateError);
    },
  );

  test(
    'concurrent PDF close callers wait for rendering and native source release',
    () async {
      final render = Completer<Uint8List>();
      final nativeClose = Completer<void>();
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return switch (call.method) {
          'openRemote' => {'handle': 'pdf-test', 'pageCount': 6},
          'render' => await render.future,
          'cancelPending' => true,
          'close' => await nativeClose.future,
          _ => throw StateError(call.method),
        };
      });
      final source = _VersionedFile(
        await LocalFileDataSource.open(input.path),
        'version-1',
      );
      final document = await PdfComicDocument.openRemote(
        source,
        id: const DocumentId('closing-pdf'),
      );
      final page = document.readPage(0);
      final first = document.close();
      final second = document.close();
      var secondFinished = false;
      unawaited(second.then((_) => secondFinished = true));
      try {
        await Future<void>.delayed(Duration.zero);
        expect(secondFinished, isFalse);
        expect(source.closed, isFalse);
        expect(
          calls.where((call) => call.method == 'cancelPending'),
          hasLength(1),
        );
        expect(calls.where((call) => call.method == 'close'), isEmpty);
        expect(() => document.readPage(1), throwsStateError);
        render.complete(Uint8List.fromList([1, 2, 3]));
        expect(await page, [1, 2, 3]);
        await Future<void>.delayed(Duration.zero);
        expect(secondFinished, isFalse);
        expect(source.closed, isFalse);
        expect(calls.where((call) => call.method == 'close'), hasLength(1));
      } finally {
        if (!render.isCompleted) render.complete(Uint8List(0));
        nativeClose.complete();
        await Future.wait([first, second]);
      }
      expect(source.closed, isTrue);
      expect(secondFinished, isTrue);
      expect(document.close(), same(first));
    },
  );

  test('wrapped PDF close cancels queued rendering before draining', () async {
    final activeRender = Completer<Uint8List>();
    final queuedRender = Completer<Uint8List>();
    final nativeClose = Completer<void>();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          switch (call.method) {
            case 'openRemote':
              return {'handle': 'pdf-test', 'pageCount': 6};
            case 'render':
              return await (call.arguments['index'] == 0
                      ? activeRender
                      : queuedRender)
                  .future;
            case 'cancelPending':
              queuedRender.completeError(PlatformException(code: 'cancelled'));
              return true;
            case 'close':
              await nativeClose.future;
              return null;
            default:
              throw StateError(call.method);
          }
        });
    final source = _VersionedFile(
      await LocalFileDataSource.open(input.path),
      'version-1',
    );
    final document = await PdfComicDocument.openRemote(
      source,
      id: const DocumentId('wrapped-pdf'),
    );
    var leasesReleased = 0;
    final prepared = PreparedVolumeDocument.warming(
      LeasedDocument(
        SessionDocument(document, SourceSession()),
        () => leasesReleased++,
      ),
      page: 0,
      preferences: const ReaderPreferences(doublePage: true, coverAlone: false),
    );
    final active = expectLater(prepared.readPage(0), throwsStateError);
    final queued = expectLater(
      prepared.readPage(1),
      throwsA(isA<ComicDocumentException>()),
    );
    final closing = prepared.close();
    final again = prepared.close();
    try {
      await Future<void>.delayed(Duration.zero);
      expect(again, same(closing));
      expect(calls.map((call) => call.method), [
        'openRemote',
        'render',
        'render',
        'cancelPending',
      ]);
      await queued;
      expect(source.closed, isFalse);
      expect(leasesReleased, 0);
      expect(() => document.readPage(2), throwsStateError);
      activeRender.complete(Uint8List.fromList([1, 2, 3]));
      await active;
      await Future<void>.delayed(Duration.zero);
      expect(calls.where((c) => c.method == 'close'), hasLength(1));
      expect(source.closed, isFalse);
      expect(leasesReleased, 0);
    } finally {
      if (!activeRender.isCompleted) activeRender.complete(Uint8List(0));
      if (!queuedRender.isCompleted) {
        queuedRender.completeError(PlatformException(code: 'cancelled'));
      }
      nativeClose.complete();
      await Future.wait([active, queued, closing, again]);
    }
    expect(source.closed, isTrue);
    expect(leasesReleased, 1);
  });

  test(
    'concurrent PDF close callers share failure after source cleanup',
    () async {
      final nativeClose = Completer<void>();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            return switch (call.method) {
              'openRemote' => {'handle': 'pdf-test', 'pageCount': 6},
              'close' => await nativeClose.future,
              _ => throw StateError(call.method),
            };
          });
      final source = _VersionedFile(
        await LocalFileDataSource.open(input.path),
        'version-1',
      );
      final document = await PdfComicDocument.openRemote(
        source,
        id: const DocumentId('failed-closing-pdf'),
      );
      final first = document.close();
      final second = document.close();
      final assertions = Future.wait([
        expectLater(first, throwsA(isA<PlatformException>())),
        expectLater(second, throwsA(isA<PlatformException>())),
      ]);
      nativeClose.completeError(PlatformException(code: 'close-failed'));
      await assertions;
      expect(source.closed, isTrue);
      expect(calls.where((call) => call.method == 'close'), hasLength(1));
    },
  );

  test(
    'reopen preserves page identity and refuses changed PDF content',
    () async {
      final document = await PdfComicDocument.open(
        await LocalFileDataSource.open(input.path),
        id: const DocumentId('pdf'),
      );
      final pages = document.documentPages;
      final fingerprint = document.fingerprint;
      await document.close();
      final reopened = await PdfComicDocument.open(
        await LocalFileDataSource.open(input.path),
        id: const DocumentId('pdf'),
        pageMap: pages,
        expectedFingerprint: fingerprint,
      );
      expect(reopened.pages.map((p) => p.id), pages.map((p) => p.id));
      await reopened.close();
      await input.writeAsString('changed');
      final changedSource = await LocalFileDataSource.open(input.path);
      await expectLater(
        PdfComicDocument.open(
          changedSource,
          id: const DocumentId('pdf'),
          pageMap: pages,
          expectedFingerprint: fingerprint,
        ),
        throwsA(isA<ComicDocumentException>()),
      );
      expect(() => changedSource.lengthSync, throwsStateError);
    },
  );

  test(
    'failed import removes only its own copy and retains original',
    () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (_) async {
            throw PlatformException(code: 'invalid_pdf', message: '损坏的 PDF');
          });
      final managed = Directory('${directory.path}/managed');
      await expectLater(
        LocalDocumentFactory.importCopy(
          input.path,
          managed.path,
          const DocumentId('bad'),
        ),
        throwsA(isA<ComicDocumentException>()),
      );
      expect(await input.readAsString(), '%PDF-test');
      expect(await managed.list().toList(), isEmpty);
    },
  );
}

class _VersionedFile implements VersionedRandomAccessDataSource {
  _VersionedFile(this.inner, this.revision, {this.beforeRead});
  final LocalFileDataSource inner;
  final String revision;
  final Future<void> Function(int offset, int count)? beforeRead;
  int transferred = 0;
  bool closed = false;
  @override
  String get identifier => 'remote-fixture';
  @override
  bool get supportsRandomAccess => true;
  @override
  Future<String?> contentRevision() async => revision;
  @override
  Future<int> length() => inner.length();
  @override
  Future<Uint8List> read(int offset, int count) async {
    if (beforeRead case final check?) await check(offset, count);
    final bytes = await inner.read(offset, count);
    transferred += bytes.length;
    return bytes;
  }

  @override
  Future<void> close() async {
    closed = true;
    await inner.close();
  }
}

class _PdfRemoteStorage implements StorageSource {
  _PdfRemoteStorage(this.file);
  final File file;
  var opens = 0;
  late _VersionedFile opened;

  @override
  SourceId get id => const SourceId('remote-pdf-fixture');
  @override
  String get displayName => 'Remote PDF fixture';
  @override
  SourceCapabilities get capabilities =>
      const SourceCapabilities(randomAccess: true);
  @override
  Future<RandomAccessDataSource> openRandomAccess(
    SourceLocator locator, {
    CancellationToken? cancellation,
  }) async {
    cancellation?.throwIfCancelled();
    opens++;
    return opened = _VersionedFile(
      await LocalFileDataSource.open(file.path),
      'remote-v1',
    );
  }

  @override
  Future<List<SourceEntry>> list(
    SourceLocator locator, {
    CancellationToken? cancellation,
  }) => throw UnsupportedError('No catalog traversal in PDF test');

  @override
  Future<SourceStat> stat(
    SourceLocator locator, {
    CancellationToken? cancellation,
  }) => throw UnsupportedError('No metadata refresh in PDF test');
}
