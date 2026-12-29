import 'dart:async';
import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:comicnotes/features/documents/local_document_factory.dart';
import 'package:comicnotes/features/documents/quark_reader_preview.dart';
import 'package:comicnotes/features/sources/remote_preparation_controller.dart';
import 'package:comicnotes/features/sources/source_errors.dart';
import 'package:comicnotes/features/sources/sources_controller.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_source_quark/comicnotes_source_quark.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

import 'remote_fixture.dart';
import 'remote_format_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'Quark size errors keep their specific guidance across language changes',
    () {
      final previous = AppLocale.current;
      addTearDown(() => AppLocale.current = previous);
      AppLocale.current = AppLanguage.zh;
      final zh = QuarkStorageSource.originalDownloadTooLarge;
      AppLocale.current = AppLanguage.ja;
      final ja = QuarkStorageSource.originalDownloadTooLarge;
      expect(ja.message, contains('ファイルサイズ'));
      expect(sourceMessage(zh), ja.message);
      AppLocale.current = AppLanguage.zh;
      expect(sourceMessage(ja), zh.message);
      expect(zh.message, contains('文件过大'));
      // Never surface arbitrary provider-supplied text for protocol failures.
      const other = SourceException(
        kind: SourceErrorKind.protocol,
        message: 'server details',
        retryable: false,
      );
      expect(sourceMessage(other), '来源暂不可用或未能完整加载，请检查账号状态后重试。');
    },
  );

  test(
    'Quark CBZ registration and reader retain one document after disconnect',
    () async {
      final db = sqlite3.openInMemory();
      addTearDown(db.dispose);
      final catalog = SqliteLibraryCatalog(db);
      final store = SqliteDocumentStore(db);
      final notes = SqliteAnnotationStore(db);
      final transport = _FixtureTransport(remoteArchive(count: 10));
      final session = SourceSession();
      addTearDown(session.revoke);
      final source = QuarkStorageSource(
        id: const SourceId('quark-import-fixture'),
        displayName: 'Quark fixture',
        api: QuarkApi(
          session: QuarkSession.fromCookieHeader('session=fixture'),
          transport: transport,
        ),
        session: session,
      );
      final registry = SourceRegistry([source]);
      const factory = LocalDocumentFactory();
      final importer = AddRemotePublication(
        catalog: catalog,
        validateFirstPage: checkImage,
        inspector: factory,
        cacheBlockSize: 32 * 1024,
        cacheMaxBytes: 256 * 1024,
      );
      final sources = SourcesController(
        registry: registry,
        catalog: catalog,
        importer: importer,
        deferredImport: true,
        describeSources: () => [
          BrowseSourceInfo(
            source.id,
            source.displayName,
            QuarkLocator.root,
            '',
          ),
        ],
      );
      addTearDown(sources.dispose);
      final opener = OpenDocumentUseCase(
        documents: store,
        replicas: store,
        pageMaps: catalog,
        sources: registry,
        factory: factory,
        remoteCacheBlockSize: 32 * 1024,
        remoteCacheMaxBytes: 256 * 1024,
      );
      final preparation = RemotePreparationController(
        catalog: catalog,
        registry: registry,
        importer: importer,
        openRaw: opener.execute,
      )..setWindowHidden(true);
      addTearDown(preparation.dispose);

      await sources.select(sources.sources.single);
      expect(sources.error, isNull);
      final file = sources.entries.single;
      expect(file.locator, QuarkLocator.file(_fid));
      final first = (await sources.add(
        file,
        title: '卷 1',
        newSeriesTitle: '测试系列',
      ))!;
      final id = first.entry.document.id;
      expect(first.created, isTrue);
      expect(first.entry.document.needsPreparation, isTrue);
      final repeated = (await sources.add(file, title: '重复登记'))!;
      expect(repeated.created, isFalse);
      expect(repeated.entry.document.id, id);
      expect(catalog.entries, hasLength(1));
      expect(transport.contentBytes, 0);

      final expectedPages = ZipDecoder().decodeBytes(transport.bytes).files;
      final opened = await preparation.open(id);
      try {
        expect(opened.pageCount, 10);
        expect(opened.id, id);
        for (final index in [0, 5, 9, 4]) {
          expect(await opened.readPage(index), expectedPages[index].content);
        }
        expect(transport.contentBytes, lessThan(transport.bytes.length));
        expect(transport.ranges.any((range) => range.$1 == 0), isTrue);
        expect(
          transport.ranges.any(
            (range) => range.$2 == transport.bytes.length - 1,
          ),
          isTrue,
        );
      } finally {
        await opened.close();
      }

      final prepared = catalog.browseDocument(id)!;
      expect(prepared.replica!.id, first.entry.replica!.id);
      expect(prepared.document.needsPreparation, isFalse);
      final savedPage = catalog.pagesForDocument(id)[5];
      final now = DateTime.utc(2026, 11, 7);
      catalog.updateProgress(
        DocumentProgress(
          documentId: id,
          pageId: savedPage.id,
          pageIndex: 5,
          updatedAt: now,
        ),
      );
      notes.save(
        Annotation(
          createdAt: now,
          updatedAt: now,
          id: 'quark-note-fixture',
          documentId: id,
          pageId: savedPage.id,
          kind: AnnotationKind.region,
          body: '记在第六页',
          region: NormalizedRect(.1, .1, .3, .3),
        ),
      );

      final reopened = await preparation.open(id);
      try {
        expect(reopened.documentPages[5].id, savedPage.id);
        expect(await reopened.readPage(5), expectedPages[5].content);
        session.revoke();
        registry.unregister(source.id);
        await expectLater(
          reopened.readPage(5),
          throwsA(isA<SourceException>()),
        );
      } finally {
        await reopened.close();
      }
      final retained = catalog.browseDocument(id)!;
      expect(catalog.entries, hasLength(1));
      expect(retained.progress!.pageId, savedPage.id);
      expect(retained.replica!.locator, file.locator);
      expect(notes.forDocument(id).single.body, '记在第六页');
      await expectLater(
        preparation.open(id),
        throwsA(
          isA<SourceException>().having(
            (error) => error.kind,
            'kind',
            SourceErrorKind.unauthorized,
          ),
        ),
      );
    },
  );

  test(
    'a pending Quark PDF opens its preview without preparing the original',
    () async {
      final db = sqlite3.openInMemory();
      addTearDown(db.dispose);
      final catalog = SqliteLibraryCatalog(db);
      final store = SqliteDocumentStore(db);
      final previewBytes = Uint8List(256 * 1024);
      previewBytes.setAll(0, ascii.encode('%PDF-1.4\n'));
      final transport = _FixtureTransport(previewBytes, pdfPreview: true);
      final session = SourceSession();
      addTearDown(session.revoke);
      final source = QuarkStorageSource(
        id: const SourceId('quark-pdf-fixture'),
        displayName: 'Quark PDF fixture',
        api: QuarkApi(
          session: QuarkSession.fromCookieHeader('session=fixture'),
          transport: transport,
        ),
        session: session,
      );
      final registry = SourceRegistry([source]);
      final usage = ReplicaUsage();
      final cancellation = CancellationController().token;
      const factory = LocalDocumentFactory();
      final importer = AddRemotePublication(
        catalog: catalog,
        validateFirstPage: checkImage,
        inspector: factory,
      );
      final opener = OpenDocumentUseCase(
        documents: store,
        replicas: store,
        pageMaps: catalog,
        sources: registry,
        factory: factory,
        usage: usage,
      );
      final preparation = RemotePreparationController(
        catalog: catalog,
        registry: registry,
        importer: importer,
        openRaw: opener.execute,
        openPreview: (id, {cancellation, required readMobiByPage}) =>
            openLibraryQuarkPreview(
              opener,
              id,
              cancellation: cancellation,
              readMobiByPage: readMobiByPage,
            ),
      )..setWindowHidden(true);
      addTearDown(preparation.dispose);
      final file = (await source.list(QuarkLocator.root)).single;
      final registered = await importer.register(
        binding: SourceBinding(registry, source),
        entry: file,
        title: 'Pending PDF',
        newSeriesTitle: 'Quark PDF fixture',
        cancellation: cancellation,
      );
      final original = registered.entry.document;
      final replica = registered.entry.replica!;
      expect(original.needsPreparation, isTrue);
      await expectLater(
        preparation.prepareForDownload(original.id, replica, cancellation),
        throwsA(
          isA<SourceException>().having(
            (error) => error.kind,
            'kind',
            SourceErrorKind.protocol,
          ),
        ),
      );
      final originalFailure = catalog
          .browseDocument(original.id)!
          .document
          .preparationError;
      expect(originalFailure, isNotNull);
      expect(transport.originalLinks, 1);

      const pdfChannel = MethodChannel('comicnotes/pdf');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final nativeCalls = <String>[];
      messenger.setMockMethodCallHandler(pdfChannel, (call) async {
        nativeCalls.add(call.method);
        if (call.method == 'openRemote') {
          expect(call.arguments['size'], previewBytes.length);
          return {'handle': 'quark-preview-fixture', 'pageCount': 3};
        }
        return switch (call.method) {
          'render' => Uint8List.fromList([call.arguments['index'] as int]),
          'close' => true,
          _ => throw StateError('Unexpected PDF method: ${call.method}'),
        };
      });
      addTearDown(() => messenger.setMockMethodCallHandler(pdfChannel, null));

      final opened = await preparation.open(
        original.id,
        cancellation: cancellation,
      );
      try {
        expect(opened.id, original.id);
        expect(opened.pageCount, 3);
        final digest = sha256.convert([
          ...ascii.encode('${previewBytes.length}:'),
          ...previewBytes.take(65536),
          ...previewBytes.skip(previewBytes.length - 65536),
        ]);
        expect(opened.fingerprint, startsWith('pdf-range-v1:$digest:'));
        expect(await opened.readPage(1), [1]);
        expect(preparation.isReading, isTrue);
        expect(
          () => usage.deleting(replica.id),
          throwsA(isA<OfflineException>()),
        );
      } finally {
        await opened.close();
      }
      expect(preparation.isReading, isFalse);
      usage.deleting(replica.id)();
      expect(nativeCalls, ['openRemote', 'render', 'close']);
      expect(transport.originalLinks, 1);
      expect(transport.previewLinks, 1);
      expect(transport.ranges, [(0, 65535), (196608, 262143)]);
      expect(transport.contentBytes, 131072);
      expect(
        transport.contentBytes,
        inInclusiveRange(1, previewBytes.length - 1),
      );
      final retained = catalog.browseDocument(original.id)!;
      expect(retained.replica!.id, replica.id);
      expect(retained.document.needsPreparation, isTrue);
      expect(retained.document.preparationError, originalFailure);
      expect(retained.document.expectedRemoteSize, original.expectedRemoteSize);
      expect(retained.document.fingerprint, original.fingerprint);
      expect(catalog.pagesForDocument(original.id), isEmpty);

      // A signature beyond the original sniff window cannot authorize parsing.
      previewBytes.fillRange(0, 1024, 0);
      previewBytes.setAll(1024, ascii.encode('%PDF-1.4\n'));
      await expectLater(
        openLibraryQuarkPreview(opener, original.id),
        throwsA(
          isA<ComicDocumentException>().having(
            (error) => error.message,
            'message',
            '夸克未返回可阅读的 PDF 预览。',
          ),
        ),
      );
      expect(nativeCalls, ['openRemote', 'render', 'close']);
      expect(transport.ranges.skip(2), [(0, 65535)]);

      final rangeStarted = Completer<void>();
      final releaseRange = Completer<void>();
      transport.beforeRange = (token) async {
        rangeStarted.complete();
        await token.wait(releaseRange.future);
      };
      final stop = CancellationController();
      final cancelled = expectLater(
        openLibraryQuarkPreview(opener, original.id, cancellation: stop.token),
        throwsA(
          isA<SourceException>().having(
            (error) => error.kind,
            'kind',
            SourceErrorKind.cancelled,
          ),
        ),
      );
      try {
        await rangeStarted.future;
        stop.cancel();
        await cancelled.timeout(const Duration(seconds: 2));
      } finally {
        releaseRange.complete();
        transport.beforeRange = null;
      }
      expect(nativeCalls, ['openRemote', 'render', 'close']);
      usage.deleting(replica.id)();

      catalog.completePreparation(
        Document(
          id: original.id,
          format: DocumentFormat.pdf,
          pageCount: 1,
          fingerprint: 'pdf-range-v1:fixture-original',
        ),
        const [
          DocumentPage(
            id: PageId('original-page'),
            pageIndex: 0,
            sourceName: '第 1 页',
            locator: SourcePageLocator(
              entryName: 'pdf-page-0',
              entryOccurrence: 0,
              archiveOrder: 0,
              uncompressedSize: 0,
              crc32: 0,
            ),
          ),
        ],
      );
      expect(await openLibraryQuarkPreview(opener, original.id), isNull);
      expect(transport.previewLinks, 3);
    },
  );

  test(
    'a prepared Quark MOBI reads selected ranges without replacing its page map',
    () async {
      final db = sqlite3.openInMemory();
      addTearDown(db.dispose);
      final catalog = SqliteLibraryCatalog(db);
      final store = SqliteDocumentStore(db);
      final fixture = mobiFixture();
      final fixtureTable = ByteData.sublistView(fixture);
      const padding = 256 * 1024;
      // The first reading page is record 3. Place it outside the header block.
      final selectedOffset = fixtureTable.getUint32(78 + 3 * 8);
      final bytes = Uint8List(fixture.length + padding)
        ..setRange(0, selectedOffset, fixture)
        ..setRange(
          selectedOffset + padding,
          fixture.length + padding,
          fixture,
          selectedOffset,
        );
      final table = ByteData.sublistView(bytes);
      for (var index = 3; index < fixtureTable.getUint16(76); index++) {
        final field = 78 + index * 8;
        table.setUint32(field, fixtureTable.getUint32(field) + padding);
      }
      final transport = _FixtureTransport(bytes, fileName: 'Fixture.mobi');
      final session = SourceSession();
      addTearDown(session.revoke);
      final source = QuarkStorageSource(
        id: const SourceId('quark-mobi-fixture'),
        displayName: 'Quark MOBI fixture',
        api: QuarkApi(
          session: QuarkSession.fromCookieHeader('session=fixture'),
          transport: transport,
        ),
        session: session,
      );
      final registry = SourceRegistry([source]);
      final importer = AddRemotePublication(
        catalog: catalog,
        validateFirstPage: checkImage,
      );
      final opener = OpenDocumentUseCase(
        documents: store,
        replicas: store,
        pageMaps: catalog,
        sources: registry,
      );
      final preparation = RemotePreparationController(
        catalog: catalog,
        registry: registry,
        importer: importer,
        openRaw: (_) async => fail('Sparse MOBI used the normal opener'),
        openPreview: (id, {cancellation, required readMobiByPage}) =>
            openLibraryQuarkPreview(
              opener,
              id,
              cancellation: cancellation,
              readMobiByPage: readMobiByPage,
            ),
      )..setWindowHidden(true);
      addTearDown(preparation.dispose);
      final file = (await source.list(QuarkLocator.root)).single;
      final registered = await importer.register(
        binding: SourceBinding(registry, source),
        entry: file,
        title: 'Fixture MOBI',
        newSeriesTitle: 'Quark MOBI fixture',
        cancellation: CancellationController().token,
      );
      final id = registered.entry.document.id;
      final original = await MobiComicDocument.openSource(
        await RemoteFixture(bytes).openRandomAccess(file.locator),
        id: id,
      );
      final fingerprint = original.fingerprint;
      final pageMap = original.documentPages;
      await original.close();
      catalog.completePreparation(
        Document(
          id: id,
          format: DocumentFormat.mobi,
          pageCount: pageMap.length,
          fingerprint: fingerprint,
        ),
        pageMap,
      );
      expect(fingerprint, startsWith('mobi-sha256:'));
      expect(await openLibraryQuarkPreview(opener, id), isNull);
      expect(transport.contentBytes, 0);

      final opened = await preparation.open(id, readMobiByPage: true);
      try {
        expect(opened.id, id);
        expect(opened.fingerprint, isNot(fingerprint));
        expect(opened.pageCount, pageMap.length);
        final indexBytes = transport.contentBytes;
        expect(indexBytes, greaterThan(0));
        expect(await opened.readPage(0), [255, 216, 255, 2]);
        expect(
          transport.contentBytes,
          inInclusiveRange(indexBytes + 1, bytes.length - 1),
        );
      } finally {
        await opened.close();
      }
      expect(preparation.isReading, isFalse);
      expect(transport.originalLinks, 1);
      expect(transport.previewLinks, 0);
      final retained = catalog.browseDocument(id)!;
      expect(retained.document.fingerprint, fingerprint);
      expect(retained.replica?.id, registered.entry.replica?.id);
      final savedPages = catalog.pagesForDocument(id);
      expect(savedPages.map((page) => page.id), pageMap.map((page) => page.id));
      expect(
        savedPages.map((page) => page.locator.archiveOrder),
        pageMap.map((page) => page.locator.archiveOrder),
      );
      expect(
        savedPages.map((page) => page.fingerprint),
        everyElement(fingerprint),
      );
    },
  );
}

const _fid = 'quark/import+原始';
const _contentHost = 'dl-pc-zb-cf.pds.quark.cn';
const _previewHost = 'dl-c-zb-u.drive.quark.cn';

final class _FixtureTransport implements QuarkTransport {
  _FixtureTransport(
    this.bytes, {
    this.pdfPreview = false,
    this.fileName = '测试系列 Vol.01.cbz',
  });

  final Uint8List bytes;
  final bool pdfPreview;
  final String fileName;
  final ranges = <(int, int)>[];
  int contentBytes = 0;
  int originalLinks = 0;
  int previewLinks = 0;
  Future<void> Function(CancellationToken)? beforeRange;
  bool _closed = false;

  Map<String, Object> get _item => {
    'fid': _fid,
    'file': true,
    'dir': false,
    'file_name': pdfPreview ? '测试系列.pdf' : fileName,
    'pdir_fid': '0',
    'size': pdfPreview ? bytes.length + 1 : bytes.length,
    'updated_at': 1794009600000,
  };

  @override
  Future<QuarkResponse> send(
    String method,
    Uri uri, {
    required Map<String, String> headers,
    String? body,
    required CancellationToken cancellation,
  }) async {
    expect(_closed, isFalse);
    cancellation.throwIfCancelled();
    if (uri.host == (pdfPreview ? _previewHost : _contentHost)) {
      expect(method, 'GET');
      final range = RegExp(
        r'^bytes=(\d+)-(\d+)$',
      ).firstMatch(headers['Range'] ?? '');
      expect(
        range,
        isNotNull,
        reason: 'Opening never requests the entire file',
      );
      final start = int.parse(range![1]!);
      final end = int.parse(range[2]!);
      if (beforeRange case final check?) await check(cancellation);
      ranges.add((start, end));
      contentBytes += end - start + 1;
      return QuarkResponse(
        statusCode: 206,
        headers: {
          'content-range': ['bytes $start-$end/${bytes.length}'],
        },
        body: Stream.value(Uint8List.sublistView(bytes, start, end + 1)),
      );
    }
    expect(uri.host, 'drive-pc.quark.cn');
    expect(headers['Cookie'], 'session=fixture');
    final Object data;
    switch (uri.path) {
      case '/1/clouddrive/file/sort':
        expect(uri.queryParameters['pdir_fid'], '0');
        data = {
          'list': [_item],
        };
      case '/1/clouddrive/file/info':
        expect(uri.queryParameters['fid'], _fid);
        data = _item;
      case '/1/clouddrive/file/download':
        originalLinks++;
        if (pdfPreview) {
          return QuarkResponse(
            statusCode: 400,
            body: Stream.value(utf8.encode('{"code":23018}')),
          );
        }
        expect(method, 'POST');
        expect(jsonDecode(body!), {
          'fids': [_fid],
        });
        data = [
          {..._item, 'download_url': 'https://$_contentHost/signed-fixture'},
        ];
      case '/1/clouddrive/pdf/preview':
        expect(pdfPreview, isTrue);
        expect(method, 'POST');
        expect(jsonDecode(body!), {'fid': _fid});
        previewLinks++;
        data = {
          'fid': _fid,
          'size': bytes.length,
          'page_number': 3,
          'download_url': 'https://$_previewHost/signed-fixture',
        };
      default:
        throw StateError('Unexpected Quark fixture request');
    }
    return QuarkResponse(
      statusCode: 200,
      body: Stream.value(
        utf8.encode(jsonEncode({'code': 0, 'status': 200, 'data': data})),
      ),
    );
  }

  @override
  void close() => _closed = true;
}
