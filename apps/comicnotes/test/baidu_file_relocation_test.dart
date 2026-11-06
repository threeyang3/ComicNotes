import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' show Size;

import 'package:comicnotes/app/comicnotes_app.dart';
import 'package:comicnotes/features/sources/sources_controller.dart';
import 'package:comicnotes/features/upload/baidu_import_upload.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:comicnotes_source_baidu/comicnotes_source_baidu.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

import 'remote_fixture.dart';

void main() {
  testWidgets(
    'a missing Baidu file can be relocated without changing its book',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1200, 860));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final database = sqlite3.openInMemory();
      final catalog = SqliteLibraryCatalog(database);
      addTearDown(catalog.close);
      final annotations = SqliteAnnotationStore(database);
      final store = SqliteDocumentStore(database);
      final originalBytes = remoteArchive(count: 2);
      final transport = _BaiduTransport({
        '22': remoteArchive(count: 1),
        '33': originalBytes,
      });
      final provider = BaiduNetdiskStorageSource(
        credentials: StaticBaiduCredentialProvider('synthetic'),
        transport: transport,
      );
      addTearDown(provider.dispose);
      final source = SessionStorageSource(provider, SourceSession());
      final registry = SourceRegistry([source]);
      final importer = AddRemotePublication(
        catalog: catalog,
        validateFirstPage: checkImage,
      );
      final sources = SourcesController(
        registry: registry,
        catalog: catalog,
        importer: importer,
        describeSources: () => [
          BrowseSourceInfo(
            source.id,
            '测试百度账号',
            BaiduLocator.directory('/'),
            '',
          ),
        ],
      );
      addTearDown(sources.dispose);
      const document = DocumentId('original-document');
      final input = await RemoteFixture(
        originalBytes,
      ).openRandomAccess(candidate.locator);
      final original = await const DefaultDocumentFactory().inspect(
        id: document,
        format: DocumentFormat.cbz,
        source: input,
      );
      final originalFingerprint = original.fingerprint;
      final pages = original.documentPages;
      await original.close();
      final series = Series(id: const SeriesId('series'), title: '已移动的漫画');
      const publicationId = PublicationId('volume');
      final oldLocator = BaiduLocator.file('11');
      final timestamp = DateTime.utc(2026, 11, 4);
      catalog.add(
        LibraryEntry(
          series: series,
          publication: Publication(
            id: publicationId,
            seriesId: series.id,
            title: '第一卷',
          ),
          document: Document(
            id: document,
            format: DocumentFormat.cbz,
            pageCount: pages.length,
            fingerprint: originalFingerprint,
          ),
          documentPages: pages,
        ),
      );
      const accountId = 'test-baidu-account';
      final accountKey = BaiduImportUploadController.accountKey(accountId);
      SqliteSourceAccountStore(database).save(
        SourceAccount(
          id: source.id,
          provider: 'baidu',
          accountId: accountId,
          authProfileId: 'fixture',
          displayName: '测试百度账号',
          credentialRef: 'fixture',
          createdAt: timestamp,
          updatedAt: timestamp,
          lifecycle: SourceLifecycle.configured,
          enabled: true,
        ),
      );
      expect(
        catalog.recordBaiduUpload(
          document,
          BaiduUploadedReplica(accountKey: accountKey, fsid: '11'),
        ),
        isTrue,
      );
      catalog.reconcileBaiduUploads({accountKey: source.id});
      catalog.updateProgress(
        DocumentProgress(
          documentId: document,
          pageId: pages[1].id,
          pageIndex: 1,
          updatedAt: timestamp,
        ),
      );
      annotations.save(
        Annotation(
          id: 'existing-note',
          documentId: document,
          publicationId: publicationId,
          pageId: pages[1].id,
          pageIndex: 1,
          kind: AnnotationKind.bookmark,
          body: '既有笔记',
          createdAt: timestamp,
          updatedAt: timestamp,
        ),
      );
      final opener = OpenDocumentUseCase(
        documents: store,
        replicas: store,
        pageMaps: catalog,
        sources: registry,
      );
      await tester.pumpWidget(
        ComicNotesApp(
          catalog: catalog,
          annotationStore: annotations,
          sources: sources,
          openDocument: opener.execute,
        ),
      );
      Future<void> tap(String label) async {
        await tester.tap(find.text(label).first);
        await tester.pumpAndSettle();
      }

      await tap('全部');
      await tap('已移动的漫画');
      await tap('继续阅读');
      expect(find.text('找不到百度网盘原文件'), findsOneWidget);
      expect(transport.metadataIds, containsAllInOrder(['11', '11']));
      await tap('选择新文件夹…');
      await tap('测试百度账号');
      await tap('已移动');
      await tap('使用此文件夹');
      await tap('其他版本.cbz');
      expect(find.textContaining('无法确认所选文件与原作一致'), findsOneWidget);
      expect(catalog.entries.single.replica?.locator, oldLocator);
      expect(catalog.entries.single.baiduUpload?.fsid, '11');
      await tap('原文件的新名字.cbz');
      expect(find.byType(ComicReaderScreen), findsOneWidget);
      final saved = catalog.entries.single;
      expect(saved.replica?.locator, BaiduLocator.file('33'));
      expect(saved.baiduUpload?.fsid, '33');
      expect(saved.series.id, series.id);
      expect(saved.document.id, document);
      expect(saved.progress?.pageIndex, 1);
      expect(annotations.forDocument(document.value).single.body, '既有笔记');
      final relocation = catalog.exportRemoteRelocations().single;
      expect(relocation.previousFileId, '11');
      expect(relocation.fileId, '33');
      expect(relocation.size, originalBytes.length);
      expect(relocation.revision, 'fixture-33');
      catalog.reconcileBaiduUploads({accountKey: source.id});
      expect(catalog.entries.single.replica?.locator, BaiduLocator.file('33'));
    },
  );
}

class _BaiduTransport implements BaiduHttpTransport {
  _BaiduTransport(this.files);

  final Map<String, Uint8List> files;
  final metadataIds = <String>[];

  Map<String, Object> _entry(String id) => {
    'fs_id': int.parse(id),
    'server_filename': id == '22' ? '其他版本.cbz' : '原文件的新名字.cbz',
    'path': '/已移动/$id.cbz',
    'isdir': 0,
    'size': files[id]!.length,
    'md5': 'fixture-$id',
    'dlink': 'https://d.pcs.baidu.com/$id',
  };

  @override
  Future<BaiduHttpResponse> getJson(
    Uri uri, {
    Map<String, String> headers = const {},
    CancellationToken? cancellation,
  }) async {
    final List<Object> list;
    if (uri.queryParameters['method'] == 'list') {
      list = uri.queryParameters['dir'] == '/'
          ? [
              {
                'fs_id': 100,
                'server_filename': '已移动',
                'path': '/已移动',
                'isdir': 1,
              },
            ]
          : [for (final id in files.keys) _entry(id)];
    } else {
      final id = (jsonDecode(uri.queryParameters['fsids']!) as List).single
          .toString();
      metadataIds.add(id);
      list = files.containsKey(id) ? [_entry(id)] : const [];
    }
    return BaiduHttpResponse(
      statusCode: 200,
      headers: const {},
      body: Uint8List.fromList(
        utf8.encode(jsonEncode({'errno': 0, 'list': list})),
      ),
    );
  }

  @override
  Future<BaiduHttpResponse> getRange(
    Uri uri, {
    required Map<String, String> headers,
    required int maxBytes,
    CancellationToken? cancellation,
  }) async {
    final data = files[uri.pathSegments.single]!;
    final range = RegExp(r'^bytes=(\d+)-(\d+)$').firstMatch(headers['Range']!)!;
    final start = int.parse(range.group(1)!);
    final end = int.parse(range.group(2)!);
    return BaiduHttpResponse(
      statusCode: 206,
      headers: {'content-range': 'bytes $start-$end/${data.length}'},
      body: Uint8List.sublistView(data, start, end + 1),
    );
  }
}
