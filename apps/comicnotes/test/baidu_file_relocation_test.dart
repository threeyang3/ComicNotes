import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' show Size;

import 'package:archive/archive.dart';
import 'package:comicnotes/app/comicnotes_app.dart';
import 'package:comicnotes/features/discovery/comic_discovery.dart';
import 'package:comicnotes/features/discovery/discovery_store.dart';
import 'package:comicnotes/features/discovery/series_metadata.dart';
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
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

import 'remote_fixture.dart';

void main() {
  testWidgets(
    'a missing Baidu file can be relocated without changing its book',
    (tester) async {
      final originalBytes = remoteArchive(count: 2);
      final transport = _BaiduTransport({
        '22': remoteArchive(count: 1),
        '33': originalBytes,
      });
      final fixture = await _RelocationFixture.create(originalBytes, transport);
      await fixture.mount(tester);
      final catalog = fixture.catalog;
      final annotations = fixture.annotations;
      final source = fixture.source;
      final series = fixture.series;
      final document = fixture.document;
      final oldLocator = fixture.oldLocator;
      final accountKey = fixture.accountKey;
      Future<void> tap(String label) => _tap(tester, label);

      await tap('漫画');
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
  late Uint8List originalBytes;
  late Uint8List otherBytes;
  setUpAll(() {
    originalBytes = remoteArchive(count: 3);
    final pages = ZipDecoder().decodeBytes(originalBytes).files;
    final reordered = Archive();
    for (var index = 0; index < pages.length; index++) {
      reordered.addFile(
        ArchiveFile.bytes(
          pages[index].name,
          pages[(index + 1) % pages.length].content,
        ),
      );
    }
    otherBytes = Uint8List.fromList(ZipEncoder().encode(reordered));
  });

  for (final scenario in [
    (
      title: 'moves to the sole indexed CBZ whose fingerprint matches',
      files: {'22': false, '33': true},
      failedRange: <String>{},
      rebound: true,
    ),
    (
      title: 'rejects an indexed file with the original name and other content',
      files: {'22': false},
      failedRange: <String>{},
      rebound: false,
    ),
    (
      title: 'keeps the old source when two indexed CBZ files match',
      files: {'22': true, '33': true},
      failedRange: <String>{},
      rebound: false,
    ),
    (
      title: 'keeps the old source if another candidate cannot be verified',
      files: {'22': true, '33': true},
      failedRange: {'33'},
      rebound: false,
    ),
  ]) {
    testWidgets(scenario.title, (tester) async {
      final transport = _BaiduTransport(
        {
          for (final entry in scenario.files.entries)
            entry.key: entry.value ? originalBytes : otherBytes,
        },
        names: const {'22': '第一卷.cbz', '33': '改名的漫画.cbz'},
        failedRange: scenario.failedRange,
      );
      final fixture = await _RelocationFixture.create(
        originalBytes,
        transport,
        index: true,
      );
      final savedIdentity = fixture.identity();
      final savedProgress = fixture.progressRows();
      final savedReplicas = fixture.replicaRows();
      final bindingAtFolderRead = <SourceLocator?>[];
      transport.onList = () {
        bindingAtFolderRead.add(
          fixture.catalog.entries.single.replica?.locator,
        );
      };
      await fixture.mount(tester);

      await _tap(tester, '漫画');
      await _tap(tester, '已移动的漫画');
      await _tap(tester, '继续阅读');

      expect(transport.rangeIds.toSet(), containsAll(scenario.files.keys));
      expect(fixture.identity(), savedIdentity);
      if (scenario.rebound) {
        // Opening the rebound file can list its folder to find the sidecar.
        expect(bindingAtFolderRead, everyElement(BaiduLocator.file('33')));
        final reader = find.byType(ComicReaderScreen);
        expect(reader, findsOneWidget);
        expect(tester.widget<ComicReaderScreen>(reader).initialPage, 1);
        expect(find.text('找不到百度网盘原文件'), findsNothing);
        final entry = fixture.catalog.entries.single;
        expect(entry.replica?.locator, BaiduLocator.file('33'));
        expect(entry.baiduUpload?.fsid, '33');
        expect(entry.progress?.pageIndex, 1);
        expect(entry.progress?.pageId, fixture.pages[1].id);
        expect(fixture.catalog.exportRemoteRelocations().single.fileId, '33');
        expect(
          fixture.catalog.exportRemoteRelocations().single.previousFileId,
          '11',
        );
      } else {
        expect(bindingAtFolderRead, isEmpty);
        expect(find.text('找不到百度网盘原文件'), findsOneWidget);
        expect(find.byType(ComicReaderScreen), findsNothing);
        await _tap(tester, '取消');
        fixture.expectOriginalBinding();
        expect(fixture.progressRows(), savedProgress);
        expect(fixture.replicaRows(), savedReplicas);
      }
    });
  }

  testWidgets('allows choosing a new source while the old CBZ still opens', (
    tester,
  ) async {
    final transport = _BaiduTransport(
      {'11': originalBytes, '22': otherBytes, '33': originalBytes},
      names: const {'11': '第一卷.cbz', '22': '其他版本.cbz'},
    );
    final fixture = await _RelocationFixture.create(originalBytes, transport);
    final opened = await fixture.opener.execute(fixture.document);
    expect(
      opened.fingerprint,
      fixture.catalog.entries.single.document.fingerprint,
    );
    await opened.close();
    final savedIdentity = fixture.identity();
    final savedProgress = fixture.progressRows();
    await fixture.mount(tester);

    await _tap(tester, '漫画');
    await _tap(tester, '已移动的漫画');
    final volume = find.text('第 1 卷').hitTestable().first;
    final gesture = await tester.startGesture(
      tester.getCenter(volume),
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
    await gesture.up();
    await tester.pumpAndSettle();
    await _tap(tester, '管理副本…');
    await _tap(tester, '更换百度网盘来源…');
    await _tap(tester, '测试百度账号');
    await _tap(tester, '已移动');
    await _tap(tester, '使用此文件夹');
    fixture.expectOriginalBinding();
    await _tap(tester, '其他版本.cbz');
    fixture.expectOriginalBinding();
    expect(fixture.identity(), savedIdentity);
    expect(fixture.progressRows(), savedProgress);
    await _tap(tester, '原文件的新名字.cbz');

    final entry = fixture.catalog.entries.single;
    expect(entry.replica?.locator, BaiduLocator.file('33'));
    expect(entry.baiduUpload?.fsid, '33');
    final relocation = fixture.catalog.exportRemoteRelocations().single;
    expect(relocation.previousFileId, '11');
    expect(relocation.fileId, '33');
    expect(fixture.identity(), savedIdentity);
    expect(fixture.progressRows(), savedProgress);
    expect(find.byType(ComicReaderScreen), findsNothing);
  });
}

Future<void> _tap(WidgetTester tester, String label) async {
  await tester.tap(find.text(label).first);
  await tester.pumpAndSettle();
}

class _NoMetadata extends Fake implements SeriesMetadataProvider {}

class _RelocationFixture {
  _RelocationFixture(this.database, this.catalog, this.annotations);

  final Database database;
  final SqliteLibraryCatalog catalog;
  final SqliteAnnotationStore annotations;
  final document = const DocumentId('original-document');
  final series = Series(id: const SeriesId('series'), title: '已移动的漫画');
  final publicationId = const PublicationId('volume');
  final oldLocator = BaiduLocator.file('11');
  static const _accountId = 'test-baidu-account';
  final accountKey = BaiduImportUploadController.accountKey(_accountId);
  late final StorageSource source;
  late final SourcesController sources;
  late final OpenDocumentUseCase opener;
  late final List<DocumentPage> pages;

  static Future<_RelocationFixture> create(
    Uint8List originalBytes,
    _BaiduTransport transport, {
    bool index = false,
  }) async {
    final database = sqlite3.openInMemory();
    final catalog = SqliteLibraryCatalog(database);
    addTearDown(catalog.close);
    final fixture = _RelocationFixture(
      database,
      catalog,
      SqliteAnnotationStore(database),
    );
    final provider = BaiduNetdiskStorageSource(
      credentials: StaticBaiduCredentialProvider('synthetic'),
      transport: transport,
    );
    addTearDown(provider.dispose);
    final source = fixture.source = SessionStorageSource(
      provider,
      SourceSession(),
    );
    final registry = SourceRegistry([source]);
    final importer = AddRemotePublication(
      catalog: catalog,
      validateFirstPage: checkImage,
    );
    ComicDiscovery? discovery;
    if (index) {
      final store = DiscoveryStore(database);
      final root = store.add(
        source.id.value,
        BaiduLocator.directory('/已移动').value,
        '已扫描漫画',
      );
      store.saveItem(root.id, {
        'locator': fixture.oldLocator.value,
        'name': '第一卷.cbz',
        'size': originalBytes.length,
        'state': 'missing',
      });
      for (final id in transport.files.keys) {
        store.saveItem(root.id, {
          'locator': BaiduLocator.file(id).value,
          'name': transport.name(id),
          'size': transport.files[id]!.length,
          'state': 'pending',
        });
      }
      discovery = ComicDiscovery(
        store: store,
        registry: registry,
        catalog: catalog,
        importer: importer,
        metadata: _NoMetadata(),
      );
    }
    fixture.sources = SourcesController(
      registry: registry,
      catalog: catalog,
      importer: importer,
      discovery: discovery,
      describeSources: () => [
        BrowseSourceInfo(source.id, '测试百度账号', BaiduLocator.directory('/'), ''),
      ],
    );
    addTearDown(fixture.sources.dispose);
    final input = await RemoteFixture(
      originalBytes,
    ).openRandomAccess(candidate.locator);
    final original = await const DefaultDocumentFactory().inspect(
      id: fixture.document,
      format: DocumentFormat.cbz,
      source: input,
    );
    final fingerprint = original.fingerprint;
    final pages = fixture.pages = original.documentPages;
    await original.close();
    final timestamp = DateTime.utc(2026, 11, 4);
    catalog.add(
      LibraryEntry(
        series: fixture.series,
        publication: Publication(
          id: fixture.publicationId,
          seriesId: fixture.series.id,
          title: '第一卷',
        ),
        document: Document(
          id: fixture.document,
          format: DocumentFormat.cbz,
          pageCount: pages.length,
          fingerprint: fingerprint,
        ),
        documentPages: pages,
      ),
    );
    SqliteSourceAccountStore(database).save(
      SourceAccount(
        id: source.id,
        provider: 'baidu',
        accountId: _accountId,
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
        fixture.document,
        BaiduUploadedReplica(accountKey: fixture.accountKey, fsid: '11'),
      ),
      isTrue,
    );
    catalog.reconcileBaiduUploads({fixture.accountKey: source.id});
    catalog.updateProgress(
      DocumentProgress(
        documentId: fixture.document,
        pageId: pages[1].id,
        pageIndex: 1,
        updatedAt: timestamp,
      ),
    );
    fixture.annotations.save(
      Annotation(
        id: 'existing-note',
        documentId: fixture.document,
        publicationId: fixture.publicationId,
        pageId: pages[1].id,
        pageIndex: 1,
        kind: AnnotationKind.bookmark,
        body: '既有笔记',
        createdAt: timestamp,
        updatedAt: timestamp,
      ),
    );
    final documentStore = SqliteDocumentStore(database);
    fixture.opener = OpenDocumentUseCase(
      documents: documentStore,
      replicas: documentStore,
      pageMaps: catalog,
      sources: registry,
    );
    return fixture;
  }

  Future<void> mount(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(1200, 860));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ComicNotesApp(
        catalog: catalog,
        annotationStore: annotations,
        sources: sources,
        openDocument: opener.execute,
      ),
    );
  }

  List<Map<String, Object?>> _rows(String table) => [
    for (final row in database.select('SELECT * FROM $table ORDER BY rowid'))
      Map<String, Object?>.from(row),
  ];

  List<Object> identity() => [
    _rows('series'),
    _rows('publications'),
    _rows('document_pages'),
    _rows('annotations'),
  ];

  List<Map<String, Object?>> progressRows() => _rows('reading_progress');

  List<Map<String, Object?>> replicaRows() => _rows('document_replicas');

  void expectOriginalBinding() {
    final saved = catalog.entries.single;
    expect(saved.replica?.locator, oldLocator);
    expect(saved.baiduUpload?.fsid, '11');
    expect(catalog.exportRemoteRelocations(), isEmpty);
  }
}

class _BaiduTransport implements BaiduHttpTransport {
  _BaiduTransport(
    this.files, {
    this.names = const {},
    this.failedRange = const {},
  });

  final Map<String, Uint8List> files;
  final Map<String, String> names;
  final Set<String> failedRange;
  final metadataIds = <String>[];
  final rangeIds = <String>[];
  void Function()? onList;

  String name(String id) =>
      names[id] ?? (id == '22' ? '其他版本.cbz' : '原文件的新名字.cbz');

  Map<String, Object> _entry(String id) => {
    'fs_id': int.parse(id),
    'server_filename': name(id),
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
      final directory = uri.queryParameters['dir']!;
      onList?.call();
      list = directory == '/'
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
    final id = uri.pathSegments.single;
    rangeIds.add(id);
    if (failedRange.contains(id)) {
      return BaiduHttpResponse(
        statusCode: 504,
        headers: const {},
        body: Uint8List(0),
      );
    }
    final data = files[id]!;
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
