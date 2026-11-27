import 'package:crypto/crypto.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:archive/archive.dart';
import 'package:comicnotes/features/documents/local_document_factory.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'remote_fixture.dart';
import 'remote_format_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'remote MOBI copies two ranges at a time in order and reopens from cache',
    () async {
      const blockSize = 1024 * 1024;
      const tailSize = 137;
      const wait = Duration(seconds: 5);
      final directory = await Directory.systemTemp.createTemp(
        'mobi-cache-test-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final factory = LocalDocumentFactory(pdfCacheDirectory: directory.path);
      final bytes = _largeMobiFixture(blockSize * 2 + tailSize);
      final fingerprint = 'mobi-sha256:${sha256.convert(bytes)}';
      const id = DocumentId('cached-mobi');
      final locator = SourceLocator('mobi');
      final remote = RemoteFixture(bytes);
      final releaseFirst = Completer<void>();
      final releaseSecond = Completer<void>();
      final bothStarted = Completer<void>();
      var started = 0;
      remote.beforeRead = () async {
        switch (started++) {
          case 0:
            await releaseFirst.future;
          case 1:
            bothStarted.complete();
            await releaseSecond.future;
        }
      };
      final source = _MobiRangeProbe(
        await remote.openRandomAccess(locator),
        secondOffset: blockSize,
      );
      final opening = factory.inspect(
        id: id,
        format: DocumentFormat.mobi,
        source: source,
      );
      opening.ignore();
      late final List<DocumentPage> pages;
      ComicDocument? cold;
      try {
        await bothStarted.future.timeout(wait);
        expect(source.requests, [(0, blockSize), (blockSize, blockSize)]);
        // Send the second range first to expose out-of-order writes.
        releaseSecond.complete();
        await source.secondReturned.future.timeout(wait);
        expect(remote.transferred, blockSize);
        releaseFirst.complete();

        cold = await opening.timeout(wait);
        expect(source.requests, [
          (0, blockSize),
          (blockSize, blockSize),
          (blockSize * 2, tailSize),
        ]);
        expect(remote.transferred, bytes.length);
        expect(remote.closes, 1);
        expect(cold.fingerprint, fingerprint);
        expect(await cold.readPage(0), [255, 216, 255, 2]);
        expect(await cold.readPage(1), [255, 216, 255, 1]);
        pages = cold.documentPages;
        expect(pages.map((page) => page.id), const [
          PageId('cached-mobi/mobi/0'),
          PageId('cached-mobi/mobi/1'),
        ]);
      } finally {
        if (!releaseFirst.isCompleted) releaseFirst.complete();
        if (!releaseSecond.isCompleted) releaseSecond.complete();
        if (cold != null) {
          await cold.close();
        } else {
          await opening
              .then((document) => document.close(), onError: (_, _) {})
              .timeout(wait);
        }
      }

      remote.beforeRead = null;
      final warm = await factory.inspect(
        id: id,
        format: DocumentFormat.mobi,
        source: await remote.openRandomAccess(locator),
        pageMap: pages,
        expectedFingerprint: fingerprint,
      );
      addTearDown(warm.close);
      expect(warm.fingerprint, fingerprint);
      expect(
        warm.documentPages.map((page) => page.id),
        pages.map((page) => page.id),
      );
      expect(await warm.readPage(0), [255, 216, 255, 2]);
      expect(remote.reads, 3);
      expect(remote.transferred, bytes.length);
      expect(remote.closes, 2);
    },
  );
  test(
    'PDF pending renders survive cache pressure and close waits for them',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'pdf-pending-test-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final file = File('${directory.path}/test.pdf')
        ..writeAsStringSync('synthetic');
      final gate = Completer<Uint8List>();
      var slowCalls = 0, closes = 0;
      const channel = MethodChannel('comicnotes/pdf');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'open') return {'handle': 'test', 'pageCount': 8};
        if (call.method == 'close') {
          closes++;
          return null;
        }
        final index = call.arguments['index'] as int;
        if (index == 0) {
          slowCalls++;
          return gate.future;
        }
        return Uint8List.fromList([index]);
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final doc = await PdfComicDocument.open(
        await LocalFileDataSource.open(file.path),
        id: const DocumentId('pdf'),
      );
      final first = doc.readPage(0);
      for (var i = 1; i < 7; i++) {
        await doc.readPage(i);
      }
      final duplicate = doc.readPage(0);
      final closing = doc.close();
      await Future<void>.delayed(Duration.zero);
      expect(closes, 0);
      expect(slowCalls, 1);
      gate.complete(Uint8List.fromList([0]));
      expect(await first, [0]);
      expect(await duplicate, [0]);
      await closing;
      expect(closes, 1);
    },
  );
  for (final format in [DocumentFormat.epub, DocumentFormat.mobi]) {
    test(
      'remote ${format.name} registers without reads, prepares and reopens with stable pages',
      () async {
        final db = sqlite3.openInMemory();
        addTearDown(db.dispose);
        final catalog = SqliteLibraryCatalog(db);
        final remote = RemoteFixture(
          Uint8List.fromList(
            format == DocumentFormat.epub ? epubFixture() : mobiFixture(),
          ),
        );
        final registry = SourceRegistry([remote, const LocalStorageSource()]);
        final importer = AddRemotePublication(
          catalog: catalog,
          validateFirstPage: (_) async {},
          inspector: const LocalDocumentFactory(),
        );
        final entry = SourceEntry(
          locator: SourceLocator('book'),
          name: 'Book.${format.name.toUpperCase()}',
          kind: SourceEntryKind.file,
        );
        final binding = SourceBinding(registry, remote);
        final registered = await importer.register(
          binding: binding,
          entry: entry,
          title: 'Book',
          newSeriesTitle: 'Series',
          cancellation: CancellationController().token,
        );
        expect(remote.reads, 0);
        expect(registered.entry.document.format, format);
        final prepared = await importer.execute(
          binding: binding,
          entry: entry,
          title: 'Book',
          seriesId: registered.entry.series.id,
          cancellation: CancellationController().token,
        );
        expect(prepared.entry.document.pageCount, 2);
        expect(prepared.entry.document.id, registered.entry.document.id);
        final store = SqliteDocumentStore(db);
        final opener = OpenDocumentUseCase(
          documents: store,
          replicas: store,
          pageMaps: catalog,
          sources: registry,
          factory: const LocalDocumentFactory(),
        );
        final book = await opener.execute(registered.entry.document.id);
        expect(await book.readPage(0), isNot(await book.readPage(1)));
        expect(
          book.documentPages.map((p) => p.id),
          prepared.entry.documentPages.map((p) => p.id),
        );
        await book.close();
        expect(remote.opens, remote.closes);
        if (format == DocumentFormat.epub) {
          expect(remote.transferred, lessThan(remote.bytes.length));
        }
        final directory = await Directory.systemTemp.createTemp(
          'remote-offline-',
        );
        addTearDown(() => directory.delete(recursive: true));
        final offline = OfflineCoordinator(
          store: SqliteOfflineStore(db),
          documents: store,
          replicas: store,
          registry: registry,
          files: OfflineFiles(await directory.resolveSymbolicLinks()),
          usage: ReplicaUsage(),
          validateImage: (_) async {},
          inspector: const LocalDocumentFactory(),
        );
        final downloaded = await offline.download(registered.entry.document.id);
        expect(
          downloaded.phase,
          OfflinePhase.completed,
          reason: downloaded.error,
        );
        final reads = remote.reads;
        remote.readError = StateError('network unavailable');
        final local = await opener.execute(registered.entry.document.id);
        expect(await local.readPage(0), isNot(await local.readPage(1)));
        expect(remote.reads, reads);
        await local.close();
      },
    );
  }

  test(
    'remote text EPUB stays lazy online and reopens its downloaded resources offline',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'text-epub-offline-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final db = sqlite3.openInMemory();
      addTearDown(db.dispose);
      final catalog = SqliteLibraryCatalog(db);
      final remote = RemoteFixture(_textEpubRemoteFixture());
      final registry = SourceRegistry([remote, const LocalStorageSource()]);
      final binding = SourceBinding(registry, remote);
      final usage = ReplicaUsage();
      var firstImageValidations = 0, offlineImageValidations = 0;
      final importer = AddRemotePublication(
        catalog: catalog,
        inspector: const LocalDocumentFactory(),
        validateFirstPage: (_) async {
          firstImageValidations++;
          fail('A text EPUB must not send XHTML to the first-image validator');
        },
      );
      final entry = SourceEntry(
        locator: SourceLocator('text-book'),
        name: '文字与插图.epub',
        kind: SourceEntryKind.file,
        size: remote.bytes.length,
        revision: remote.revision,
      );
      final registered = await importer.register(
        binding: binding,
        entry: entry,
        title: '文字与插图',
        newSeriesTitle: 'Books',
        cancellation: CancellationController().token,
      );
      expect(remote.reads, 0);
      final prepared = await importer.prepareForReading(
        binding: binding,
        entry: entry,
        title: '文字与插图',
        seriesId: registered.entry.series.id,
        usage: usage,
        cancellation: CancellationController().token,
      );
      addTearDown(prepared.document.close);
      final documentId = registered.entry.document.id;
      final publication = prepared.document.epubPublication!;
      expect(prepared.result.entry.document.id, documentId);
      expect(prepared.document.fingerprint, startsWith('epub-text-v1:'));
      expect(publication.title, '文字与插图');
      expect(publication.spine.length, 2);
      expect(publication.navigation.map((item) => item.spineIndex), [0, 1]);
      final first = await prepared.document.readEpubResource(
        publication.firstReadingPath,
      );
      final second = await prepared.document.readEpubResource(
        publication.spine[1].path,
      );
      final illustration = await prepared.document.readEpubResource(
        'OPS/images/pixel.png',
      );
      expect(first.mediaType, 'application/xhtml+xml');
      expect(utf8.decode(first.bytes), contains('在线第一章'));
      expect(utf8.decode(second.bytes), contains('离线第二章'));
      expect(illustration.mediaType, 'image/png');
      expect(firstImageValidations, 0);
      expect(remote.transferred, lessThan(remote.bytes.length ~/ 2));
      final stablePages = prepared.document.documentPages
          .map((page) => page.id)
          .toList();
      final fingerprint = prepared.document.fingerprint;
      await prepared.document.close();
      expect(remote.opens, remote.closes);

      final store = SqliteDocumentStore(db);
      final offline = OfflineCoordinator(
        store: SqliteOfflineStore(db),
        documents: store,
        replicas: store,
        registry: registry,
        files: OfflineFiles(await directory.resolveSymbolicLinks()),
        usage: usage,
        inspector: const LocalDocumentFactory(),
        validateImage: (_) async {
          offlineImageValidations++;
          fail('Offline text validation must not decode XHTML as an image');
        },
      );
      final downloaded = await offline.download(documentId);
      expect(
        downloaded.phase,
        OfflinePhase.completed,
        reason: downloaded.error,
      );
      expect(firstImageValidations, 0);
      expect(offlineImageValidations, 0);
      expect(remote.opens, remote.closes);
      final reads = remote.reads, opens = remote.opens, stats = remote.stats;
      remote.readError = StateError('network disabled');
      remote.beforeOpen = () async => throw StateError('network disabled');
      remote.beforeStat = () async => throw StateError('network disabled');

      final local = await OpenDocumentUseCase(
        documents: store,
        replicas: store,
        pageMaps: catalog,
        sources: registry,
        factory: const LocalDocumentFactory(),
      ).execute(documentId);
      addTearDown(local.close);
      expect(local.epubPublication?.title, publication.title);
      expect(local.fingerprint, fingerprint);
      expect(local.documentPages.map((page) => page.id), stablePages);
      expect(
        (await local.readEpubResource(publication.spine[1].path)).bytes,
        second.bytes,
      );
      expect(
        (await local.readEpubResource('OPS/images/pixel.png')).bytes,
        illustration.bytes,
      );
      final css = await local.readEpubResource('OPS/styles/book.css');
      expect(css.mediaType, 'text/css');
      expect(utf8.decode(css.bytes), contains('line-height: 1.6'));
      expect(remote.reads, reads);
      expect(remote.opens, opens);
      expect(remote.stats, stats);
      await local.close();
    },
  );

  test(
    'remote PDF caches atomically, reopens without body transfer and removes failed staging',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'remote-pdf-test-',
      );
      addTearDown(() => directory.delete(recursive: true));
      const channel = MethodChannel('comicnotes/pdf');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        channel,
        (call) async => switch (call.method) {
          'open' || 'openRemote' => {'handle': 'test', 'pageCount': 2},
          'render' => Uint8List.fromList([call.arguments['index'] as int]),
          'close' => null,
          _ => throw StateError(call.method),
        },
      );
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final remote = RemoteFixture(
        Uint8List.fromList(List.generate(1200000, (i) => i % 256)),
      );
      final factory = LocalDocumentFactory(pdfCacheDirectory: directory.path);
      Future<ComicDocument> open([String? fingerprint]) async =>
          factory.inspect(
            id: const DocumentId('pdf'),
            format: DocumentFormat.pdf,
            source: await remote.openRandomAccess(SourceLocator('pdf')),
            expectedFingerprint:
                fingerprint ?? 'pdf-sha256:${sha256.convert(remote.bytes)}',
          );
      final first = await open();
      expect(await first.readPage(0), [0]);
      expect(await first.readPage(1), [1]);
      final fingerprint = first.fingerprint;
      await first.close();
      expect(remote.transferred, remote.bytes.length);
      final transferred = remote.transferred;
      final second = await open(fingerprint);
      expect(remote.transferred, transferred);
      await second.close();
      expect(await directory.list().length, 1);
      remote.readError = StateError('interrupted');
      await expectLater(open('pdf-sha256:${'0' * 64}'), throwsStateError);
      expect(await directory.list().length, 1);
      expect(remote.opens, remote.closes);
      remote.readError = null;
      final db = sqlite3.openInMemory();
      addTearDown(db.dispose);
      final catalog = SqliteLibraryCatalog(db);
      final registry = SourceRegistry([remote, const LocalStorageSource()]);
      final importer = AddRemotePublication(
        catalog: catalog,
        validateFirstPage: (_) async {},
        inspector: factory,
      );
      final added = await importer.execute(
        binding: SourceBinding(registry, remote),
        entry: SourceEntry(
          locator: SourceLocator('pdf'),
          name: 'Book.pdf',
          kind: SourceEntryKind.file,
        ),
        title: 'PDF',
        newSeriesTitle: 'Series',
        cancellation: CancellationController().token,
      );
      final store = SqliteDocumentStore(db);
      final offline = OfflineCoordinator(
        store: SqliteOfflineStore(db),
        documents: store,
        replicas: store,
        registry: registry,
        files: OfflineFiles(
          '${await directory.resolveSymbolicLinks()}/offline',
        ),
        usage: ReplicaUsage(),
        validateImage: (_) async {},
        inspector: factory,
      );
      final downloaded = await offline.download(added.entry.document.id);
      expect(
        downloaded.phase,
        OfflinePhase.completed,
        reason: downloaded.error,
      );
      remote.readError = StateError('offline');
      final reads = remote.reads;
      final book = await OpenDocumentUseCase(
        documents: store,
        replicas: store,
        pageMaps: catalog,
        sources: registry,
        factory: factory,
      ).execute(added.entry.document.id);
      expect(await book.readPage(1), [1]);
      expect(remote.reads, reads);
      await book.close();
    },
  );
}

Uint8List _largeMobiFixture(int length) {
  final fixture = mobiFixture();
  final original = ByteData.sublistView(fixture);
  const tableStart = 78, tableEntrySize = 8;
  final count = original.getUint16(76);
  final tableEnd = tableStart + count * tableEntrySize;
  final tailOffset = fixture.length + tableEntrySize;
  final result = Uint8List(length)
    ..setRange(0, tableEnd, fixture)
    ..setRange(tableEnd + tableEntrySize, tailOffset, fixture, tableEnd);
  final table = ByteData.sublistView(result)..setUint16(76, count + 1);
  for (var index = 0; index < count; index++) {
    final offset = tableStart + index * tableEntrySize;
    table.setUint32(offset, original.getUint32(offset) + tableEntrySize);
  }
  // An unreferenced record extends across the copy ranges without growing a page.
  table.setUint32(tableEnd, tailOffset);
  result[length - 1] = 0x5a;
  return result;
}

class _MobiRangeProbe implements RandomAccessDataSource {
  _MobiRangeProbe(this.inner, {required this.secondOffset});

  final RandomAccessDataSource inner;
  final int secondOffset;
  final secondReturned = Completer<void>();
  final requests = <(int, int)>[];

  @override
  String get identifier => inner.identifier;

  @override
  bool get supportsRandomAccess => true;

  @override
  Future<int> length() => inner.length();

  @override
  Future<Uint8List> read(int offset, int maxLength) async {
    requests.add((offset, maxLength));
    final data = await inner.read(offset, maxLength);
    if (offset == secondOffset) secondReturned.complete();
    return data;
  }

  @override
  Future<void> close() => inner.close();
}

Uint8List _textEpubRemoteFixture() {
  final text = {
    'mimetype': 'application/epub+zip',
    'META-INF/container.xml':
        '<container><rootfiles><rootfile full-path="OPS/book.opf"/></rootfiles></container>',
    'OPS/book.opf':
        '''<package xmlns="http://www.idpf.org/2007/opf" xmlns:dc="http://purl.org/dc/elements/1.1/" version="3.0">
      <metadata><dc:title>文字与插图</dc:title><dc:language>zh-CN</dc:language></metadata>
      <manifest>
      <item id="first" href="text/first.xhtml" media-type="application/xhtml+xml"/>
      <item id="second" href="text/second.xhtml" media-type="application/xhtml+xml"/>
      <item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>
      <item id="style" href="styles/book.css" media-type="text/css"/>
      <item id="image" href="images/pixel.png" media-type="image/png"/>
      </manifest><spine><itemref idref="first"/><itemref idref="second"/></spine></package>''',
    'OPS/nav.xhtml':
        '''<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops"><body>
      <nav epub:type="toc"><ol><li><a href="text/first.xhtml">第一章</a></li>
      <li><a href="text/second.xhtml#part-two">第二章</a></li></ol></nav></body></html>''',
    'OPS/text/first.xhtml':
        '''<html xmlns="http://www.w3.org/1999/xhtml"><head><link rel="stylesheet" href="../styles/book.css"/></head>
      <body><p>在线第一章</p><img src="../images/pixel.png"/></body></html>''',
    'OPS/text/second.xhtml':
        '<html xmlns="http://www.w3.org/1999/xhtml"><body><p id="part-two">离线第二章</p></body></html>',
    'OPS/styles/book.css': 'body { line-height: 1.6; }',
  };
  final archive = Archive();
  for (final entry in text.entries) {
    archive.addFile(ArchiveFile.bytes(entry.key, utf8.encode(entry.value)));
  }
  archive.addFile(
    ArchiveFile.bytes(
      'OPS/images/pixel.png',
      base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aBWQAAAAASUVORK5CYII=',
      ),
    ),
  );
  // A stored member stays large despite its repeated bytes. Opening and reading
  // the online book must not transfer this unreferenced body.
  archive.addFile(
    ArchiveFile.bytes('OPS/unused.bin', Uint8List(4 * 1024 * 1024))
      ..compression = CompressionType.none,
  );
  return Uint8List.fromList(ZipEncoder().encode(archive));
}
