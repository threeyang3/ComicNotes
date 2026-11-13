import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:test/test.dart';

const _sourceId = SourceId('range-cache-account');
const _replicaId = DocumentReplicaId('range-cache-remote');

void main() {
  late Directory directory;
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('comic-range-open-');
    addTearDown(() => directory.delete(recursive: true));
  });

  for (final format in [DocumentFormat.cbz, DocumentFormat.epub]) {
    test(
      '${format.name} reopens its index and read page from a new disk cache instance',
      () async {
        final fixture = _book(format);
        final cold = _ReaderRun(directory, fixture);
        final first = await cold.open();
        final fingerprint = first.fingerprint;
        final pages = first.documentPages;
        expect(await first.readPage(0), fixture.pages.first);
        expect(cold.raw.requests, isNotEmpty);
        expect(cold.raw.readBytes, lessThan(fixture.bytes.length));
        expect(cold.raw.revisionCalls, 1);
        expect(cold.cacheLeases, 1);
        expect(
          () => cold.usage.deleting(_replicaId),
          throwsA(isA<OfflineException>()),
        );
        await first.close();
        await first.close();
        cold.expectReleased();
        final coldRequests = cold.raw.requests.length;
        final coldBytes = cold.raw.readBytes;

        // Fresh provider handle, session, use case, RAM cache and disk manager:
        // only completed block files and the saved library identities survive.
        final warm = _ReaderRun(
          directory,
          fixture,
          fingerprint: fingerprint,
          pageMap: pages,
        );
        final reopened = await warm.open();
        expect((reopened as LeasedDocument).inner, isA<SessionDocument>());
        expect(await reopened.readPage(0), fixture.pages.first);
        expect(reopened.fingerprint, fingerprint);
        expect(
          reopened.documentPages.map((page) => page.id),
          pages.map((page) => page.id),
        );
        expect(
          reopened.documentPages.map((page) => page.locator.toJson()),
          pages.map((page) => page.locator.toJson()),
        );
        expect(warm.raw.revisionCalls, 1);
        expect(warm.raw.requests, isEmpty);
        expect(warm.raw.readBytes, 0);
        print(
          '${format.name} index + first page: '
          'cold $coldRequests ranges / $coldBytes bytes; '
          'reopen ${warm.raw.requests.length} ranges / '
          '${warm.raw.readBytes} bytes; archive ${fixture.bytes.length} bytes',
        );

        // An unread middle page still requires bytes from the source. Opening
        // the book never prefetched the entire archive to achieve the hit.
        expect(await reopened.readPage(4), fixture.pages[4]);
        expect(warm.raw.requests, isNotEmpty);
        final requestsBeforeRevoke = warm.raw.requests.length;
        warm.session.revoke();
        await expectLater(reopened.readPage(0), _cancelled);
        await expectLater(reopened.readPage(7), _cancelled);
        expect(warm.raw.requests.length, requestsBeforeRevoke);
        await reopened.close();
        warm.expectReleased();

        // Existing files also cannot authorize an open after account removal.
        warm.registry.unregister(_sourceId);
        await expectLater(
          warm.open(),
          throwsA(
            isA<SourceException>().having(
              (error) => error.kind,
              'kind',
              SourceErrorKind.unauthorized,
            ),
          ),
        );
        expect(warm.storage.handles, hasLength(1));
      },
    );

    for (final revision in ['content-v2', null]) {
      test(
        '${format.name} ${revision == null ? 'missing' : 'changed'} revision cannot hide a same-size replacement',
        () async {
          final original = _book(format);
          final cold = _ReaderRun(directory, original);
          final first = await cold.open();
          final fingerprint = first.fingerprint;
          final pages = first.documentPages;
          expect(await first.readPage(0), original.pages.first);
          await first.close();
          cold.expectReleased();
          final originalFiles = await directory.list().length;
          expect(originalFiles, greaterThan(0));

          final replacement = _book(format, seed: 17);
          expect(replacement.bytes.length, original.bytes.length);
          final changed = _ReaderRun(
            directory,
            replacement,
            revision: revision,
            fingerprint: fingerprint,
            pageMap: pages,
          );
          // The real CBZ/EPUB parser must see the new directory/CRCs and reject
          // the old fingerprint, rather than succeed using stale disk blocks.
          await expectLater(
            changed.open(),
            throwsA(isA<ComicDocumentException>()),
          );
          expect(changed.raw.requests, isNotEmpty);
          expect(changed.raw.readBytes, greaterThan(0));
          expect(changed.raw.revisionCalls, 1);
          expect(changed.catalog.pagesForDocument(changed.documentId), pages);
          changed.expectReleased();

          // With an explicit new-library identity, the same source must return
          // replacement pixels. This also exercises cleanup after failed open.
          final accepted = _ReaderRun(
            directory,
            replacement,
            revision: revision,
          );
          final updated = await accepted.open();
          expect(updated.fingerprint, isNot(fingerprint));
          expect(await updated.readPage(0), replacement.pages.first);
          expect(await updated.readPage(0), isNot(original.pages.first));
          await updated.close();
          accepted.expectReleased();
          if (revision == null) {
            // Generic contentRevision() below deliberately still returns a
            // value; only the strong InitialSourceRevision may enable reuse.
            expect(changed.cacheAcquisitions, 0);
            expect(accepted.cacheAcquisitions, 0);
            expect(await directory.list().length, originalFiles);
          }
        },
      );
    }
  }

  test('foreground import persists ranges for a later ordinary open', () async {
    final fixture = _book(DocumentFormat.cbz);
    final storage = _MeasuredStorage(fixture, 'content-v1');
    final session = SourceSession();
    addTearDown(session.revoke);
    final source = SessionStorageSource(storage, session);
    final registry = SourceRegistry([source]);
    final catalog = MemoryLibraryCatalog();
    final usage = ReplicaUsage();
    var leases = 0;
    final importer = AddRemotePublication(
      catalog: catalog,
      persistentCache: PersistentRangeCache(
        directory,
        acquire: () async {
          leases++;
          return () => leases--;
        },
      ),
      validateFirstPage: (bytes) async => expect(bytes, fixture.pages.first),
    );
    final prepared = await importer.prepareForReading(
      binding: SourceBinding(registry, source),
      entry: SourceEntry(
        locator: storage.locator,
        name: 'volume.cbz',
        kind: SourceEntryKind.file,
        size: fixture.bytes.length,
        revision: 'content-v1',
      ),
      title: 'Cached volume',
      newSeriesTitle: 'Cached series',
      usage: usage,
      cancellation: CancellationController().token,
    );
    addTearDown(prepared.document.close);
    final entry = prepared.result.entry;
    expect(await prepared.document.readPage(0), fixture.pages.first);
    expect(storage.handles, hasLength(1));
    expect(storage.handles.single.readBytes, lessThan(fixture.bytes.length));
    expect(leases, 1);
    await prepared.document.close();
    expect(leases, 0);
    expect(storage.handles.single.closeCount, 1);
    usage.deleting(entry.replica!.id)();

    final restoredStorage = _MeasuredStorage(fixture, 'content-v1');
    final restoredSession = SourceSession();
    addTearDown(restoredSession.revoke);
    final saved = MemoryDocumentStore(
      documents: [entry.document],
      replicas: [entry.replica!],
    );
    final opener = OpenDocumentUseCase(
      documents: saved,
      replicas: saved,
      pageMaps: catalog,
      sources: SourceRegistry([
        SessionStorageSource(restoredStorage, restoredSession),
      ]),
      persistentCache: PersistentRangeCache(directory),
      usage: usage,
    );
    final reopened = await opener.execute(
      entry.document.id,
      includeSidecar: false,
    );
    addTearDown(reopened.close);
    expect((reopened as LeasedDocument).inner, isA<SessionDocument>());
    expect(await reopened.readPage(0), fixture.pages.first);
    expect(reopened.fingerprint, entry.document.fingerprint);
    expect(
      reopened.documentPages.map((page) => page.id),
      catalog.pagesForDocument(entry.document.id).map((page) => page.id),
    );
    expect(restoredStorage.handles.single.revisionCalls, 1);
    expect(restoredStorage.handles.single.requests, isEmpty);
    expect(restoredStorage.handles.single.readBytes, 0);
    print(
      'cbz prepareForReading -> ordinary open: '
      'cold ${storage.handles.single.requests.length} ranges / '
      '${storage.handles.single.readBytes} bytes; reopen 0 ranges / 0 bytes',
    );
    restoredSession.revoke();
    await expectLater(reopened.readPage(0), _cancelled);
    await reopened.close();
    expect(restoredStorage.handles.single.closeCount, 1);
    usage.deleting(entry.replica!.id)();
  });
}

final _cancelled = throwsA(
  isA<SourceException>().having(
    (error) => error.kind,
    'kind',
    SourceErrorKind.cancelled,
  ),
);

final class _ReaderRun {
  _ReaderRun(
    Directory directory,
    _Book fixture, {
    String? revision = 'content-v1',
    String? fingerprint,
    List<DocumentPage> pageMap = const [],
  }) : documentId = DocumentId('cached-${fixture.format.name}'),
       storage = _MeasuredStorage(fixture, revision) {
    final store = MemoryDocumentStore(
      documents: [
        Document(
          id: documentId,
          format: fixture.format,
          pageCount: fixture.pages.length,
          fingerprint: fingerprint,
        ),
      ],
      replicas: [
        DocumentReplica(
          id: _replicaId,
          documentId: documentId,
          sourceId: _sourceId,
          locator: storage.locator,
          kind: DocumentReplicaKind.remote,
        ),
      ],
    );
    catalog.saveDocumentPages(documentId, pageMap);
    registry = SourceRegistry([SessionStorageSource(storage, session)]);
    useCase = OpenDocumentUseCase(
      documents: store,
      replicas: store,
      pageMaps: catalog,
      sources: registry,
      usage: usage,
      // Exercise the production 256 KiB block / 32 MiB RAM defaults.
      persistentCache: PersistentRangeCache(
        directory,
        acquire: () async {
          cacheAcquisitions++;
          cacheLeases++;
          return () => cacheLeases--;
        },
      ),
    );
    addTearDown(() async {
      for (final document in _opened) {
        await document.close();
      }
      session.revoke();
    });
  }

  final DocumentId documentId;
  final _MeasuredStorage storage;
  final SourceSession session = SourceSession();
  final ReplicaUsage usage = ReplicaUsage();
  final MemoryLibraryCatalog catalog = MemoryLibraryCatalog();
  final List<ComicDocument> _opened = [];
  late final SourceRegistry registry;
  late final OpenDocumentUseCase useCase;
  int cacheAcquisitions = 0;
  int cacheLeases = 0;

  _MeasuredData get raw => storage.handles.single;

  Future<ComicDocument> open() async {
    // Sidecar discovery has its own integration coverage. This test measures
    // the archive-index and page path through the real application factory.
    final document = await useCase.execute(documentId, includeSidecar: false);
    _opened.add(document);
    return document;
  }

  void expectReleased() {
    expect(raw.closeCount, 1);
    expect(raw.readsAfterClose, 0);
    expect(cacheLeases, 0);
    usage.deleting(_replicaId)();
  }
}

final class _MeasuredStorage implements StorageSource {
  _MeasuredStorage(this.book, this.revision);

  final _Book book;
  final String? revision;
  final List<_MeasuredData> handles = [];
  SourceLocator get locator =>
      SourceLocator('/books/volume.${book.format.name}');
  @override
  SourceId get id => _sourceId;
  @override
  String get displayName => 'Measured remote archive';
  @override
  SourceCapabilities get capabilities =>
      const SourceCapabilities(stat: true, randomAccess: true);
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
    cancellation?.throwIfCancelled();
    expect(locator, this.locator);
    return SourceStat(
      locator: locator,
      kind: SourceEntryKind.file,
      size: book.bytes.length,
      revision: revision,
    );
  }

  @override
  Future<RandomAccessDataSource> openRandomAccess(
    SourceLocator locator, {
    CancellationToken? cancellation,
  }) async {
    cancellation?.throwIfCancelled();
    expect(locator, this.locator);
    final handle = _MeasuredData(book.bytes, revision);
    handles.add(handle);
    return handle;
  }
}

final class _MeasuredData
    implements InitialSourceRevision, VersionedRandomAccessDataSource {
  _MeasuredData(this.bytes, this.revision);

  final Uint8List bytes;
  final String? revision;
  final List<(int, int)> requests = [];
  int revisionCalls = 0;
  int readBytes = 0;
  int closeCount = 0;
  int readsAfterClose = 0;

  @override
  String get identifier => 'remote-original-file';
  @override
  bool get supportsRandomAccess => true;
  @override
  Future<String?> initialContentRevision() async {
    _checkOpen();
    revisionCalls++;
    return revision;
  }

  @override
  Future<String?> contentRevision() async => revision ?? 'mtime:unchanged';
  @override
  Future<int> length() async {
    _checkOpen();
    return bytes.length;
  }

  @override
  Future<Uint8List> read(int offset, int maxLength) async {
    if (closeCount != 0) readsAfterClose++;
    _checkOpen();
    expect(offset, inInclusiveRange(0, bytes.length));
    final end = math.min(offset + maxLength, bytes.length);
    requests.add((offset, maxLength));
    readBytes += end - offset;
    return Uint8List.sublistView(bytes, offset, end);
  }

  void _checkOpen() {
    if (closeCount != 0) throw StateError('Source closed');
  }

  @override
  Future<void> close() async => closeCount++;
}

final class _Book {
  const _Book(this.format, this.bytes, this.pages);
  final DocumentFormat format;
  final Uint8List bytes;
  final List<Uint8List> pages;
}

_Book _book(DocumentFormat format, {int seed = 0}) {
  final images = [for (var i = 0; i < 8; i++) _png(seed + i)];
  final archive = Archive();
  void add(String name, List<int> bytes) =>
      archive.addFile(ArchiveFile.noCompress(name, bytes.length, bytes));
  final order = format == DocumentFormat.epub
      ? [2, 0, 5, 1, 6, 3, 7, 4]
      : List.generate(images.length, (i) => i);
  if (format == DocumentFormat.epub) {
    add('mimetype', utf8.encode('application/epub+zip'));
    add(
      'META-INF/container.xml',
      utf8.encode(
        '<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">'
        '<rootfiles><rootfile full-path="OEBPS/book.opf" '
        'media-type="application/oebps-package+xml"/></rootfiles></container>',
      ),
    );
    add(
      'OEBPS/book.opf',
      utf8.encode(
        '<package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="id">'
        '<metadata xmlns:dc="http://purl.org/dc/elements/1.1/">'
        '<dc:identifier id="id">range-cache-fixture</dc:identifier>'
        '<dc:title>Range cache</dc:title><dc:language>en</dc:language></metadata>'
        '<manifest>'
        '${[for (var i = 0; i < images.length; i++) '<item id="p$i" href="pages/$i.xhtml" media-type="application/xhtml+xml"/><item id="i$i" href="images/$i.png" media-type="image/png"/>'].join()}'
        '</manifest><spine>'
        '${[for (final i in order) '<itemref idref="p$i"/>'].join()}'
        '</spine></package>',
      ),
    );
  }
  for (var i = 0; i < images.length; i++) {
    if (format == DocumentFormat.epub) {
      add(
        'OEBPS/pages/$i.xhtml',
        utf8.encode(
          '<html xmlns="http://www.w3.org/1999/xhtml"><head><title>Page $i</title>'
          '</head><body><img src="../images/$i.png" alt=""/></body></html>',
        ),
      );
    }
    add(
      format == DocumentFormat.epub ? 'OEBPS/images/$i.png' : '$i.png',
      images[i],
    );
  }
  return _Book(format, ZipEncoder().encodeBytes(archive), [
    for (final i in order) images[i],
  ]);
}

// Valid RGB PNGs with stored zlib data keep both replacement archives the same
// size. Their real image bytes and ZIP CRCs change without relying on length or
// a timing simulation to establish content identity.
Uint8List _png(int seed) {
  // Each page exceeds two production cache blocks, leaving a middle range
  // unread even when EPUB metadata fetches adjacent XHTML/image headers.
  const width = 512, height = 384;
  final rows = Uint8List((1 + 3 * width) * height);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final start = y * (1 + 3 * width) + 1 + x * 3;
      rows[start] = (x * 13 + y * 29 + seed * 53) & 255;
      rows[start + 1] = (x * 7 + y * 17 + seed * 19) & 255;
      rows[start + 2] = (x * 23 + y * 5 + seed * 31) & 255;
    }
  }
  final output = BytesBuilder()..add([137, 80, 78, 71, 13, 10, 26, 10]);
  void chunk(String type, List<int> bytes) {
    final name = ascii.encode(type);
    final length = ByteData(4)..setUint32(0, bytes.length);
    final crc = ByteData(4)..setUint32(0, getCrc32([...name, ...bytes]));
    output
      ..add(length.buffer.asUint8List())
      ..add(name)
      ..add(bytes)
      ..add(crc.buffer.asUint8List());
  }

  final header = ByteData(13)
    ..setUint32(0, width)
    ..setUint32(4, height)
    ..setUint8(8, 8)
    ..setUint8(9, 2);
  chunk('IHDR', header.buffer.asUint8List());
  chunk('IDAT', ZLibCodec(level: 0).encode(rows));
  chunk('IEND', const []);
  return output.takeBytes();
}
