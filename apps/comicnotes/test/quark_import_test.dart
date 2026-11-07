import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:comicnotes/features/documents/local_document_factory.dart';
import 'package:comicnotes/features/sources/remote_preparation_controller.dart';
import 'package:comicnotes/features/sources/sources_controller.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';

import 'package:comicnotes_source_quark/comicnotes_source_quark.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

import 'remote_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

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
}

const _fid = 'quark/import+原始';
const _contentHost = 'dl-pc-zb-cf.pds.quark.cn';

final class _FixtureTransport implements QuarkTransport {
  _FixtureTransport(this.bytes);

  final Uint8List bytes;
  final ranges = <(int, int)>[];
  int contentBytes = 0;
  bool _closed = false;

  Map<String, Object> get _item => {
    'fid': _fid,
    'file': true,
    'dir': false,
    'file_name': '测试系列 Vol.01.cbz',
    'pdir_fid': '0',
    'size': bytes.length,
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
    if (uri.host == _contentHost) {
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
      case '/1/clouddrive/file':
        expect(uri.queryParameters['fids'], _fid);
        data = {
          'list': [_item],
        };
      case '/1/clouddrive/file/download':
        expect(method, 'POST');
        expect(jsonDecode(body!), {
          'fids': [_fid],
        });
        data = [
          {..._item, 'download_url': 'https://$_contentHost/signed-fixture'},
        ];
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
