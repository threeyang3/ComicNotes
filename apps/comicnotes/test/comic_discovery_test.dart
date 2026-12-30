import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:comicnotes/features/discovery/comic_discovery.dart';
import 'package:comicnotes/features/discovery/discovery_screen.dart';
import 'package:comicnotes/features/discovery/discovery_store.dart';
import 'package:comicnotes/features/discovery/scan_report.dart';
import 'package:comicnotes/features/discovery/series_metadata.dart';
import 'package:comicnotes/features/discovery/series_metadata_panel.dart';
import 'package:comicnotes/features/discovery/wikipedia_publication.dart';
import 'package:comicnotes/features/discovery/wikipedia_publication_client.dart';
import 'package:comicnotes/features/discovery/wikipedia_publication_panel.dart';
import 'package:comicnotes/features/discovery/wikipedia_publication_service.dart';
import 'package:comicnotes/features/library/import_title.dart';
import 'package:comicnotes/features/library/series_resource_overview.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

import 'database_schema_fixture.dart';
import 'remote_fixture.dart';

SourceEntry file(String id, String name) => SourceEntry(
  locator: SourceLocator(id),
  name: name,
  kind: SourceEntryKind.file,
  size: 100,
  revision: 'v1',
);

class MetadataFixture implements SeriesMetadataProvider {
  bool fail = false;
  int searches = 0;
  List<SeriesMetadata> extraCandidates = [];
  Future<void> Function()? beforeSearch;
  @override
  Future<List<SeriesMetadata>> search(
    String query, {
    bool refresh = false,
  }) async {
    searches++;
    await beforeSearch?.call();
    if (fail) throw StateError('offline');
    return [
      SeriesMetadata({
        'id': 2,
        'name': 'Series 外传',
        'name_cn': 'Series 外传',
        'aliases': <String>[],
      }),
      SeriesMetadata({
        'id': 1,
        'name': 'Series',
        'name_cn': 'Series',
        'author': 'Author',
        'aliases': ['台版名'],
        'summary': 'Summary',
        'score': 8,
        'votes': 3,
      }),
      ...extraCandidates,
    ];
  }

  @override
  Future<SeriesMetadata> subject(String link, {bool refresh = false}) async {
    final result = (await search(link)).last;
    final id = int.tryParse(link);
    return id == null ? result : SeriesMetadata({...result.data, 'id': id});
  }

  @override
  Future<SeriesMetadata> artwork(SeriesMetadata data) async => data;
}

class _ScanCatalog extends SqliteLibraryCatalog {
  _ScanCatalog(super.database);

  int wholeLibraryReads = 0;
  final remoteSummaries = <String>[];
  final targets = <SeriesId>[];

  @override
  List<LibraryEntry> get entries {
    wholeLibraryReads++;
    return super.entries;
  }

  @override
  List<LibraryEntry> get summaryEntries {
    wholeLibraryReads++;
    return super.summaryEntries;
  }

  @override
  LibraryEntry? findRemoteSummary(SourceId sourceId, SourceLocator locator) {
    remoteSummaries.add(locator.value);
    return super.findRemoteSummary(sourceId, locator);
  }

  @override
  List<LibraryEntry> summariesForSeries(SeriesId id) {
    targets.add(id);
    return super.summariesForSeries(id);
  }
}

class _ScanStore extends DiscoveryStore {
  _ScanStore(super.db);

  int itemReads = 0;

  @override
  List<Map<String, dynamic>> items(String root) {
    itemReads++;
    return super.items(root);
  }
}

void main() {
  late Database db;
  late _ScanCatalog catalog;
  late RemoteFixture remote;
  late SourceRegistry registry;
  late _ScanStore store;
  late ComicDiscovery model;
  late MetadataFixture metadata;
  late ComicRoot root;
  Directory? temporaryDirectory;
  ScanItem item(String locator) =>
      model.items(root.id).singleWhere((item) => item.locator == locator);
  ScanReport report() => store.scanReport(root.id)!;
  void openDatabase(Database database) {
    db = database;
    catalog = _ScanCatalog(db);
    store = _ScanStore(db);
    model = ComicDiscovery(
      store: store,
      registry: registry,
      catalog: catalog,
      importer: AddRemotePublication(
        catalog: catalog,
        validateFirstPage: (_) async {},
      ),
      metadata: metadata,
      wikipedia: WikipediaPublicationService(db),
    );
  }

  setUp(() {
    temporaryDirectory = null;
    remote = RemoteFixture(Uint8List(0));
    registry = SourceRegistry([remote]);
    metadata = MetadataFixture();
    remote.directories[SourceLocator('root')] = [
      SourceEntry(
        locator: SourceLocator('folder'),
        name: 'Series',
        kind: SourceEntryKind.directory,
      ),
    ];
    remote.directories[SourceLocator('folder')] = [
      file('one', 'Series_01.cbz'),
      file('two', 'Series_02.pdf'),
      file('text', 'readme.txt'),
    ];
    openDatabase(sqlite3.openInMemory());
    root = model.add(remote.id.value, 'root', '漫画');
  });
  tearDown(() async {
    model.dispose();
    db.dispose();
    await temporaryDirectory?.delete(recursive: true);
  });

  test(
    'scan uses provider root metadata and retains nested opaque ancestry',
    () async {
      final scanFolder = SourceLocator('opaque-scan-folder');
      final work = SourceLocator('opaque-book-folder');
      final format = SourceLocator('opaque-format-folder');
      remote.directories[scanFolder] = [
        SourceEntry(locator: work, name: '作品', kind: SourceEntryKind.directory),
      ];
      remote.directories[work] = [
        SourceEntry(
          locator: format,
          name: 'CBZ',
          kind: SourceEntryKind.directory,
        ),
      ];
      remote.directories[format] = [
        file('opaque-book-1', '01.cbz'),
        file('opaque-book-2', '02.cbz'),
      ];
      remote.statOverrides[scanFolder] = SourceStat(
        locator: scanFolder,
        kind: SourceEntryKind.directory,
        name: '東立',
        path: '/漫画/台版/東立',
      );
      root = model.add(remote.id.value, scanFolder.value, '港版');
      await model.scan(root);
      expect(remote.stats, 1);
      expect(model.items(root.id).map((entry) => entry.series).toSet(), {'作品'});
      expect(
        item('opaque-book-1').edition,
        allOf(contains('台版'), contains('东立')),
      );
      expect(
        item('opaque-book-2').edition,
        allOf(contains('台版'), contains('东立')),
      );

      final edited = item('opaque-book-2');
      edited.data['edition'] = null;
      edited.data['editionManual'] = true;
      model.save(root.id, edited);
      await model.scan(root);
      expect(item('opaque-book-2').edition, isNull);
      expect(item('opaque-book-1').edition, contains('东立'));
      await model.confirm(root, '作品');

      final first = catalog.findRemote(
        remote.id,
        SourceLocator('opaque-book-1'),
      )!;
      final second = catalog.findRemote(
        remote.id,
        SourceLocator('opaque-book-2'),
      )!;
      expect(first.edition, allOf(contains('台版'), contains('东立')));
      expect(first.editionIsManual, isFalse);
      expect(second.edition, isNull);
      expect(second.editionIsManual, isTrue);
      expect(remote.opens, 0, reason: 'Directory registration stays local');
    },
  );

  test(
    'an unverified scan label can name a work without supplying edition',
    () async {
      final locator = SourceLocator('label-only-folder');
      remote.directories[locator] = [file('label-only-file', '01.cbz')];
      root = model.add(remote.id.value, locator.value, '作品[港版]');
      await model.scan(root);
      final result = item('label-only-file');
      expect(result.series, '作品');
      expect(result.number, 1);
      expect(result.edition, isNull);
    },
  );

  test(
    'first remote registration matches once and adopts a unique title',
    () async {
      late Future<void> lookup;
      catalog.onNewSeriesImported = (series) {
        lookup = model.matchOnFirstImport(series);
      };
      final binding = SourceBinding(registry, remote);
      final token = CancellationController().token;
      final first = await model.importer.register(
        binding: binding,
        entry: file('one', 'Series_01.cbz'),
        title: 'Volume 1',
        newSeriesTitle: 'Series',
        cancellation: token,
      );
      await model.importer.register(
        binding: binding,
        entry: file('two', 'Series_02.pdf'),
        title: 'Volume 2',
        seriesId: first.entry.series.id,
        cancellation: token,
      );
      await lookup;
      final id = first.entry.series.id;
      expect(metadata.searches, 1);
      expect(store.metadata(id.value)?['id'], 1);
      expect(catalog.findSeries(id)?.description, 'Summary');
      expect(catalog.entries, hasLength(2));
    },
  );

  test(
    'first local import keeps same-name results for manual selection',
    () async {
      metadata.extraCandidates = [
        SeriesMetadata({
          'id': 3,
          'name': 'Another original',
          'name_cn': 'Series',
        }),
      ];
      late Future<void> lookup;
      catalog.onNewSeriesImported = (series) {
        lookup = model.matchOnFirstImport(series);
      };
      const id = SeriesId('ambiguous-first-import');
      catalog.add(
        LibraryEntry(
          series: Series(id: id, title: 'Series'),
          publication: const Publication(
            id: PublicationId('ambiguous-volume'),
            seriesId: id,
            title: 'Volume 1',
          ),
          document: Document(
            id: const DocumentId('ambiguous-file'),
            format: DocumentFormat.cbz,
            pageCount: 1,
          ),
        ),
      );
      await lookup;
      expect(metadata.searches, 1);
      expect(store.metadata(id.value), isNull);
      expect(
        model
            .initialMatchCandidates(id.value, 'Series')
            ?.map((value) => value.id),
        [2, 1, 3],
      );
    },
  );

  testWidgets('unqualified Bangumi data stays in publication details', (
    tester,
  ) async {
    const seriesId = SeriesId('publication-reference');
    catalog.add(
      LibraryEntry(
        series: Series(id: seriesId, title: 'Series'),
        publication: const Publication(
          id: PublicationId('publication'),
          seriesId: seriesId,
          title: 'Volume 1',
        ),
        document: Document(
          id: const DocumentId('file'),
          format: DocumentFormat.cbz,
          pageCount: 1,
        ),
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              SeriesPublicationStatus(
                model: model,
                seriesId: seriesId.value,
                onPressed: () {},
              ),
              Builder(
                builder: (context) => TextButton(
                  onPressed: () => showSeriesPublicationReferenceDialog(
                    context,
                    model: model,
                    seriesId: seriesId.value,
                  ),
                  child: const Text('打开资料'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    expect(find.text('暂无出版参考'), findsNothing);
    expect(find.text('Bangumi · 已保存资料'), findsNothing);

    store.applyMetadata(seriesId.value, {'id': 1});
    model.changed();
    await tester.pump();
    expect(find.text('暂无出版参考'), findsNothing);

    store.applyMetadata(seriesId.value, {
      'id': 1,
      'publicationStatus': 'ongoing',
      'latestVerifiedVolume': 12,
    });
    db.execute('UPDATE series_metadata SET updated_at=? WHERE series_id=?', [
      DateTime(2026, 11, 3, 14, 5).toUtc().toIso8601String(),
      seriesId.value,
    ]);
    model.changed();
    await tester.pump();
    expect(find.text('12 卷'), findsNothing);
    expect(find.text('0 卷'), findsNothing);
    expect(find.text('Bangumi · 已保存资料'), findsNothing);
    await tester.tap(find.text('打开资料'));
    await tester.pumpAndSettle();
    expect(find.text('Bangumi · 已保存资料'), findsOneWidget);
    expect(find.text('日版普通单行本口径未核实。'), findsOneWidget);
    expect(find.text('记录时间'), findsNothing);
    expect(find.text('条目最高卷号'), findsNothing);
    await tester.tap(find.text('Bangumi · 已保存资料'));
    await tester.pumpAndSettle();
    expect(find.text('2026-11-03 14:05'), findsOneWidget);
    expect(find.text('条目最高卷号'), findsOneWidget);
    expect(find.text('12'), findsOneWidget);
    expect(metadata.searches, 0);
    expect(remote.opens, 0);
    expect(remote.reads, 0);
  });
  testWidgets('iPad opens recorded publication evidence without a count', (
    tester,
  ) async {
    const seriesId = SeriesId('sparse-publication-reference');
    catalog.add(
      LibraryEntry(
        series: Series(id: seriesId, title: 'Series'),
        publication: const Publication(
          id: PublicationId('publication-sparse'),
          seriesId: seriesId,
          title: 'Volume 2',
        ),
        document: Document(
          id: const DocumentId('file-sparse'),
          format: DocumentFormat.cbz,
          pageCount: 1,
        ),
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(
          platform: TargetPlatform.iOS,
          visualDensity: VisualDensity.compact,
        ),
        home: Scaffold(
          body: Builder(
            builder: (context) => SeriesPublicationStatus(
              model: model,
              seriesId: seriesId.value,
              onPressed: () => showSeriesPublicationReferenceDialog(
                context,
                model: model,
                seriesId: seriesId.value,
              ),
            ),
          ),
        ),
      ),
    );
    final reference = find.widgetWithText(TextButton, '出版参考');
    expect(reference, findsNothing);
    final sparse = WikipediaPublicationRange(
      section: const ['出版書籍'],
      headers: const ['日本', '發售日期'],
      records: const [
        WikipediaVolumeRecord(
          volume: 2,
          status: WikipediaVolumeStatus.released,
          date: '2026-03-20',
        ),
      ],
    );
    final service = model.wikipedia!;
    service.save(
      seriesId.value,
      WikipediaPublicationPreview(
        page: const WikipediaPageIdentity(pageId: 1, title: 'Saved article'),
        revision: 1,
        fetchedAt: DateTime.utc(2026, 11, 15),
        result: WikipediaPublicationParse(ranges: [sparse], reasons: []),
      ),
      range: sparse,
    );
    expect(service.publicationVolumeCount(seriesId.value), isNull);
    model.changed();
    await tester.pump();
    expect(tester.getSize(reference).height, greaterThanOrEqualTo(44));
    await tester.tap(reference);
    await tester.pumpAndSettle();
    expect(find.text('Saved article'), findsOneWidget);
    await tester.tap(find.text('逐卷发行记录'));
    await tester.pumpAndSettle();
    expect(find.text('2026-03-20'), findsOneWidget);
  });
  test(
    'distinct editions of a volume coexist while duplicate editions need review',
    () async {
      remote.directories[SourceLocator('folder')] = [
        file('tw', 'Series 台版第1卷.cbz'),
      ];
      await model.scan(root);
      await model.confirm(root, 'Series');
      expect(catalog.entries.single.edition, '台版');
      remote.directories[SourceLocator('folder')]!.add(
        file('jp', 'Series 日版第1卷.cbz'),
      );
      await model.scan(root);
      expect(catalog.entries.length, 2);
      expect(catalog.entries.map((e) => e.edition).toSet(), {'台版', '日版'});
      remote.directories[SourceLocator('folder')]!.add(
        file('dup', 'Series 日版第1卷.pdf'),
      );
      await model.scan(root);
      expect(catalog.entries.length, 2);
      expect(
        model.items(root.id).firstWhere((i) => i.locator == 'dup').state,
        'conflict',
      );
      final tw = catalog.entries.firstWhere((e) => e.edition == '台版');
      catalog.saveDocumentEdition(tw.document.id, '台版 · 彩版');
      await model.scan(root);
      expect(
        model.items(root.id).firstWhere((i) => i.locator == 'tw').edition,
        '台版 · 彩版',
      );
      expect(
        catalog.entries
            .firstWhere((e) => e.document.id == tw.document.id)
            .editionIsManual,
        isTrue,
      );
    },
  );
  test('pending conflicts are limited to the same series and volume', () async {
    remote.directories[SourceLocator('folder')] = [
      file('tw', 'Series 台版第1卷.cbz'),
      file('jp', 'Series 日版第1卷.cbz'),
      file('unknown', 'Series 第1卷.pdf'),
      file('next', 'Series 台版第2卷.cbz'),
      file('other', 'Other 台版第1卷.cbz'),
    ];
    await model.scan(root);
    expect(item('tw').state, 'conflict');
    expect(item('jp').state, 'conflict');
    expect(item('unknown').state, 'conflict');
    expect(item('next').state, 'pending');
    expect(item('other').state, 'pending');
  });
  test('scan conflicts follow publisher and fan edition identity', () async {
    await model.scan(root);
    await model.confirm(root, 'Series');
    final existing = {
      for (final entry in catalog.entries) entry.publication.number: entry,
    };
    catalog.saveDocumentEdition(
      existing[1]!.document.id,
      '台版 · 东立 · 译者甲 · 扫描版',
    );
    catalog.saveDocumentEdition(existing[2]!.document.id, '民间 · 甲组');

    final files = remote.directories[SourceLocator('folder')]!;
    files.addAll([
      file('same-publisher', 'Series_01.epub'),
      file('different-publisher', 'Series_01.mobi'),
      file('special-edition', 'Series_01.pdf'),
      file('different-fan-group', 'Series_02.cbz'),
    ]);
    await model.scan(root);
    const choices = {
      'same-publisher': '台版 · 東立出版社 · 译者乙 · 电子版',
      'different-publisher': '台版 · 尖端',
      'special-edition': '台版 · 东立 · 完全版',
      'different-fan-group': '民间 · 乙组',
    };
    for (final choice in choices.entries) {
      final candidate = item(choice.key);
      candidate.data['edition'] = choice.value;
      candidate.data['editionManual'] = true;
      model.save(root.id, candidate);
    }
    await model.scan(root);
    expect(item('same-publisher').state, 'conflict');
    expect(report().autoAdded, {
      'different-publisher',
      'special-edition',
      'different-fan-group',
    });
    expect(catalog.entries, hasLength(5));

    files.add(file('edition-unknown', 'Series-01.cbz'));
    await model.scan(root);
    expect(item('edition-unknown').state, 'conflict');
    expect(catalog.entries, hasLength(5));
  });
  testWidgets('directory preview fits Mac window and confirms a group', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.runAsync(() => model.scan(root));
    await tester.pumpWidget(
      MaterialApp(
        home: DiscoveryScreen(controller: model, initialRoot: root.id),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('漫画目录'), findsOneWidget);
    expect(find.text('Series_01.cbz'), findsOneWidget);
    expect(tester.takeException(), isNull);
    final confirm = find.text('确认本组并加入书库');
    await tester.ensureVisible(confirm);
    await tester.pumpAndSettle();
    await tester.tap(confirm);
    await tester.pumpAndSettle();
    expect(catalog.entries.length, 2);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('latest results separate old pending files from new files', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final files = remote.directories[SourceLocator('folder')]!;
    final newFile = files.removeAt(1);
    await tester.runAsync(() => model.scan(root));
    await tester.pumpWidget(
      MaterialApp(
        home: DiscoveryScreen(controller: model, initialRoot: root.id),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('首次扫描 · 建立目录记录'), findsOneWidget);
    expect(find.text('Series_01.cbz'), findsOneWidget);

    await tester.tap(find.text('暂不处理'));
    await tester.pumpAndSettle();
    expect(find.text('Series_01.cbz'), findsNothing);
    expect(item('one').pending, isTrue);

    await tester.runAsync(() => model.scan(root));
    await tester.pumpAndSettle();
    expect(find.text('本次无新增，仍有 1 项待处理。'), findsOneWidget);
    await tester.tap(find.text('本次变化'));
    await tester.pumpAndSettle();
    expect(find.text('暂无本次变化。'), findsOneWidget);

    files.add(newFile);
    await tester.runAsync(() => model.scan(root));
    await tester.pumpAndSettle();
    expect(find.text('Series_01.cbz'), findsNothing);
    expect(find.text('Series_02.pdf'), findsOneWidget);
    final confirm = find.text('确认本组并加入书库');
    await tester.ensureVisible(confirm);
    await tester.tap(confirm);
    await tester.pumpAndSettle();
    expect(catalog.entries, hasLength(1));
    expect(item('two').state, 'imported');
    expect(item('one').pending, isTrue);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('latest outcomes show source facts and open the added work', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.runAsync(() async {
      await model.scan(root);
      await model.confirm(root, 'Series');
      remote.directories[SourceLocator('folder')] = [
        SourceEntry(
          locator: SourceLocator('one'),
          name: 'Series_01.cbz',
          kind: SourceEntryKind.file,
          size: 110,
          revision: 'v2',
        ),
        file('three', 'Series_03.cbz'),
      ];
      await model.scan(root);
    });
    final reads = remote.reads;
    final opens = remote.opens;
    final searches = metadata.searches;
    String? openedSeries;
    await tester.pumpWidget(
      MaterialApp(
        home: DiscoveryScreen(
          controller: model,
          initialRoot: root.id,
          onOpenSeries: (value) => openedSeries = value,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('大小：100 字节 → 110 字节'), findsOneWidget);
    expect(find.text('修订：v1 → v2'), findsOneWidget);
    expect(find.text('完整扫描未找到'), findsOneWidget);
    expect(find.textContaining('判定未找到：'), findsOneWidget);
    expect(find.text('本次已自动加入'), findsOneWidget);
    await tester.tap(find.text('查看作品'));
    expect(openedSeries, catalog.seriesSummaries.single.series.id.value);

    await tester.tap(find.text('忽略当前变化'));
    await tester.pumpAndSettle();
    expect(find.text('修订：v1 → v2'), findsNothing);
    await tester.tap(find.text('本次变化'));
    await tester.pumpAndSettle();
    expect(find.text('已忽略本次变化提醒'), findsOneWidget);
    expect(remote.reads, reads);
    expect(remote.opens, opens);
    expect(metadata.searches, searches);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  test('v7 migration preserves document and progress identities', () async {
    await model.scan(root);
    await model.confirm(root, 'Series');
    final id = catalog.entries.first.document.id;
    catalog.updateProgress(
      DocumentProgress(
        documentId: id,
        pageIndex: 0,
        updatedAt: DateTime.utc(2026),
      ),
    );
    for (final table in [
      'want_to_read_series',
      'shelf_exclusions',
      'shelf_documents',
      'document_editions',
      'download_queue_items',
      'comic_scan_reports',
      'comic_scan_items',
      'comic_scan_rules',
      'comic_roots',
      'series_metadata',
      'series_field_locks',
      'metadata_cache',
    ]) {
      db.execute('DROP TABLE $table');
    }
    dropCompanionSchema(db);
    db.execute('PRAGMA user_version=7');
    final migrated = SqliteLibraryCatalog(db);
    expect(
      db.select('PRAGMA user_version').single['user_version'],
      comicNotesSchemaVersion,
    );
    final retained = migrated.entries.firstWhere((e) => e.document.id == id);
    expect(retained.document.id, id);
    expect(retained.progress?.updatedAt, DateTime.utc(2026));
  });
  test('account replacement while listing prevents stale discovery', () async {
    final gate = Completer<List<SourceEntry>>();
    remote.listOverride = (_) => gate.future;
    final scanning = model.scan(root);
    await Future<void>.delayed(Duration.zero);
    registry.unregister(remote.id);
    registry.register(RemoteFixture(Uint8List(0), id: remote.id));
    gate.complete([file('stale', 'Series_09.cbz')]);
    await scanning;
    expect(model.items(root.id), isEmpty);
    expect(catalog.entries, isEmpty);
  });
  test(
    'recursive discovery reads no bodies, confirmation and later scans are idempotent',
    () async {
      await model.scan(root);
      expect(model.items(root.id).length, 2);
      expect(report().outcome, ScanOutcome.complete);
      expect(report().baseline, isTrue);
      expect(report().discovered, {'one', 'two'});
      expect(report().lastCompleteAt, isNotNull);
      await model.scan(root);
      expect(report().baseline, isFalse);
      expect(report().discovered, isEmpty);
      expect(model.items(root.id).where((item) => item.pending).length, 2);
      expect(remote.opens, 0);
      expect(remote.reads, 0);
      expect(catalog.entries, isEmpty);
      expect(model.selectedMetadata[model.groupKey(root.id, 'Series')]?.id, 1);
      await model.confirm(root, 'Series');
      expect(catalog.entries.length, 2);
      final first = catalog.entries.first;
      final originalId = first.document.id;
      catalog.updateProgress(
        DocumentProgress(
          documentId: originalId,
          pageIndex: 0,
          updatedAt: DateTime.now(),
        ),
      );
      remote.directories[SourceLocator('folder')]!.add(
        file('three', 'Series_03.epub'),
      );
      await model.scan(root);
      expect(report().discovered, {'three'});
      expect(report().autoAdded, {'three'});
      expect(catalog.entries.length, 3);
      expect(catalog.entries.any((e) => e.document.id == originalId), isTrue);
      await model.scan(root);
      expect(report().discovered, isEmpty);
      expect(report().autoAdded, isEmpty);
      expect(catalog.entries.length, 3);
      expect(remote.opens, 0);
      final overlap = model.add(remote.id.value, 'folder', 'Series');
      await model.scan(overlap);
      expect(catalog.entries.length, 3);
      model.remove(root.id);
      expect(catalog.entries.length, 3);
    },
  );
  test('scan rules read only remote summaries and the target series', () async {
    await model.scan(root);
    await model.confirm(root, 'Series');
    final target = catalog.entries.first.series.id;
    catalog.wholeLibraryReads = 0;
    catalog.remoteSummaries.clear();
    remote.directories[SourceLocator('folder')]!.addAll([
      file('duplicate', 'Series_02.mobi'),
      file('new', 'Series_03.cbz'),
    ]);
    await model.scan(root);
    expect(report().autoAdded, {'new'});
    expect(item('duplicate').state, 'conflict');
    expect(
      catalog.remoteSummaries,
      unorderedEquals(['one', 'two', 'duplicate', 'new']),
    );
    expect(catalog.targets, [target, target]);
    expect(catalog.wholeLibraryReads, 0);
  });

  test('invalid scan history releases the operation and preserves the last '
      'complete scan for a retry', () async {
    await model.scan(root);
    final lastComplete = report().lastCompleteAt;
    final original = item('one').data;
    final lists = remote.lists;
    db.execute(
      'UPDATE comic_scan_items SET data=? WHERE root_id=? AND locator=?',
      ['{broken', root.id, 'one'],
    );
    await model.scan(root);
    expect(model.busy, isFalse);
    expect(model.progress, isEmpty);
    expect(model.error, isNotNull);
    expect(report().outcome, ScanOutcome.failed);
    expect(report().finishedAt, isNotNull);
    expect(report().lastCompleteAt, lastComplete);
    expect(report().missing, isEmpty);
    expect(remote.lists, lists);
    expect(
      db.select(
        'SELECT data FROM comic_scan_items WHERE root_id=? AND locator=?',
        [root.id, 'one'],
      ).single['data'],
      '{broken',
    );

    store.saveItem(root.id, original);
    await model.scan(root);
    expect(report().outcome, ScanOutcome.complete);
    expect(report().baseline, isFalse);
    expect(model.error, isNull);
    expect(model.busy, isFalse);
  });

  test('a failed scan start preserves the completed report and permits a '
      'retry', () async {
    await model.scan(root);
    final completed = report().toJson();
    final previous = store.roots.single.status;
    db.execute(
      '''CREATE TRIGGER fail_scan_start BEFORE UPDATE OF status ON comic_roots
      BEGIN SELECT RAISE(ABORT, 'test scan start failure'); END''',
    );
    await model.scan(root);
    expect(model.busy, isFalse);
    expect(model.error, isNotNull);
    expect(report().toJson(), completed);
    expect(store.roots.single.status, previous);
    db.execute('DROP TRIGGER fail_scan_start');
    await model.scan(root);
    expect(model.error, isNull);
    expect(report().outcome, ScanOutcome.complete);
  });

  testWidgets('a directory with unreadable history offers a local retry '
      'without displaying partial results or contacting the source', (
    tester,
  ) async {
    await tester.runAsync(() => model.scan(root));
    final original = item('one').data;
    final lists = remote.lists;
    db.execute(
      'UPDATE comic_scan_items SET data=? WHERE root_id=? AND locator=?',
      ['{broken', root.id, 'one'],
    );
    await tester.pumpWidget(
      MaterialApp(
        home: DiscoveryScreen(controller: model, initialRoot: root.id),
      ),
    );
    expect(tester.takeException(), isNull);
    expect(find.text('Series_02.pdf'), findsNothing);
    expect(find.text('暂无待处理内容。'), findsNothing);
    store.saveItem(root.id, original);
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('最近扫描结果'), findsOneWidget);
    expect(find.text('重试'), findsNothing);
    expect(remote.lists, lists);
    expect(catalog.wholeLibraryReads, 0);
    await tester.pumpWidget(const SizedBox());
  });

  test('automatic registration reads scan history a constant number of '
      'times across many candidates and saved items', () async {
    await model.scan(root);
    await model.confirm(root, 'Series');
    final template = item('one').data;
    for (var i = 0; i < 1000; i++) {
      store.saveItem(root.id, {
        ...template,
        'locator': 'old-$i',
        'state': 'excluded',
        'missingAt': '2026-01-01T00:00:00Z',
      });
    }
    final additions = [
      for (var n = 3; n <= 50; n++)
        file('new-$n', 'Series_${n.toString().padLeft(2, '0')}.cbz'),
    ];
    remote.directories[SourceLocator('folder')]!.addAll(additions);
    store.itemReads = 0;
    await model.scan(root);
    expect(report().autoAdded, {for (final e in additions) e.locator.value});
    expect(store.itemReads, lessThanOrEqualTo(2));
    expect(catalog.wholeLibraryReads, 0);
  });

  test('confirming several source folders refreshes their rules from one '
      'post-import snapshot', () async {
    final folders = [for (var i = 1; i <= 24; i++) SourceLocator('folder-$i')];
    remote.directories[SourceLocator('root')] = [
      for (final folder in folders)
        SourceEntry(
          locator: folder,
          name: 'Series',
          kind: SourceEntryKind.directory,
        ),
    ];
    for (final (index, folder) in folders.indexed) {
      remote.directories[folder] = [
        file('file-$index', 'Series_${index + 1}.cbz'),
      ];
    }
    await model.scan(root);
    final rules = model.items(root.id).map((i) => i.ruleKey).toSet();
    expect(rules, hasLength(folders.length));
    store.itemReads = 0;
    await model.confirm(root, 'Series');
    expect(store.itemReads, lessThanOrEqualTo(2));
    final target = catalog.seriesSummaries.single;
    expect(target.documentCount, folders.length);
    for (final rule in rules) {
      expect(store.rule(root.id, rule), target.series.id.value);
    }
  });

  test('a pending same-volume candidate in a failed folder still blocks '
      'automatic registration until absence is confirmed', () async {
    final folder = SourceLocator('unavailable');
    remote.directories[SourceLocator('root')]!.add(
      SourceEntry(
        locator: folder,
        name: 'Other',
        kind: SourceEntryKind.directory,
      ),
    );
    remote.directories[folder] = [file('other', 'Other_03.cbz')];
    await model.scan(root);
    await model.confirm(root, 'Series');
    final target = catalog.entries.first.series.id;
    final other = item('other');
    store.saveRule(root.id, other.ruleKey, target.value);
    remote.directories[SourceLocator('folder')]!.add(
      file('new', 'Series_03.cbz'),
    );
    remote.listOverride = (location) async {
      if (location == folder) throw StateError('unavailable');
      return remote.directories[location] ?? [];
    };
    await model.scan(root);
    expect(report().outcome, ScanOutcome.partial);
    expect(report().autoAdded, isEmpty);
    expect(item('new').state, 'conflict');
    expect(item('other').pending, isTrue);

    remote.listOverride = null;
    remote.directories[folder] = [];
    await model.scan(root);
    expect(report().outcome, ScanOutcome.complete);
    expect(report().missing, {'other'});
    expect(report().autoAdded, {'new'});
  });
  test('conflicting volume and new series require confirmation', () async {
    await model.scan(root);
    await model.confirm(root, 'Series');
    remote.directories[SourceLocator('folder')]!.addAll([
      file('duplicate', 'Series_02.mobi'),
      file('spin', 'Series 外传_01.cbz'),
    ]);
    await model.scan(root);
    expect(catalog.entries.length, 2);
    expect(
      model.items(root.id).firstWhere((i) => i.locator == 'duplicate').state,
      'conflict',
    );
    expect(
      model.items(root.id).firstWhere((i) => i.locator == 'spin').pending,
      isTrue,
    );
  });
  test(
    'partial or cancelled enumeration never advances confirmed absences',
    () async {
      await model.scan(root);
      await model.confirm(root, 'Series');
      final files = remote.directories[SourceLocator('folder')]!;
      files.removeWhere((entry) => entry.locator.value == 'one');
      await model.scan(root);
      final completeAt = report().lastCompleteAt;
      final firstMissingAt = item('one').missingAt;
      final secondSeenAt = item('two').lastSeenAt;
      expect(report().missing, {'one'});
      expect(item('one').isMissing, isTrue);
      expect(firstMissingAt, isNotNull);
      expect(secondSeenAt, isNotNull);

      final unavailable = SourceLocator('unavailable');
      remote.directories[SourceLocator('root')]!.add(
        SourceEntry(
          locator: unavailable,
          name: '无法访问的目录',
          kind: SourceEntryKind.directory,
        ),
      );
      files.removeWhere((entry) => entry.locator.value == 'two');
      files.add(file('new', 'Another Series_01.cbz'));
      remote.listOverride = (location) async {
        if (location == unavailable) throw StateError('unavailable');
        return remote.directories[location] ?? [];
      };
      await model.scan(root);
      expect(report().outcome, ScanOutcome.partial);
      expect(report().lastCompleteAt, completeAt);
      expect(report().issues, isNotEmpty);
      expect(report().discovered, {'new'});
      expect(report().missing, isEmpty);
      expect(item('one').missingAt, firstMissingAt);
      expect(item('two').isMissing, isFalse);
      expect(item('two').lastSeenAt, secondSeenAt);
      expect(item('new').pending, isTrue);

      final entered = Completer<void>();
      final gate = Completer<List<SourceEntry>>();
      files.add(file('before-cancel', 'Third Series_01.cbz'));
      remote.listOverride = (location) async {
        if (location == unavailable) {
          entered.complete();
          return gate.future;
        }
        return remote.directories[location] ?? [];
      };
      final scanning = model.scan(root);
      await entered.future;
      model.cancel();
      gate.complete([]);
      await scanning;
      expect(report().outcome, ScanOutcome.cancelled);
      expect(report().lastCompleteAt, completeAt);
      expect(report().discovered, {'before-cancel'});
      expect(report().missing, isEmpty);
      expect(item('one').missingAt, firstMissingAt);
      expect(item('two').isMissing, isFalse);
      expect(item('before-cancel').pending, isTrue);

      remote.listOverride = null;
      await model.scan(root);
      expect(report().outcome, ScanOutcome.complete);
      expect(report().discovered, isEmpty);
      expect(report().missing, {'two'});
      expect(item('one').missingAt, firstMissingAt);
      expect(item('two').isMissing, isTrue);
      expect(catalog.entries.length, 2);
    },
  );
  test(
    'source changes preserve identity and acknowledgement only mutes the observed version',
    () async {
      await model.scan(root);
      await model.confirm(root, 'Series');
      final locator = SourceLocator('one');
      final original = catalog.findRemote(remote.id, locator)!;
      final id = original.document.id;
      const page = DocumentPage(
        id: PageId('saved-page'),
        pageIndex: 0,
        sourceName: 'page.png',
        locator: SourcePageLocator(
          entryName: 'page.png',
          entryOccurrence: 0,
          archiveOrder: 0,
          uncompressedSize: 100,
          crc32: 123,
        ),
      );
      catalog.completePreparation(
        Document(
          id: id,
          format: original.document.format,
          pageCount: 1,
          fingerprint: 'original-fingerprint',
        ),
        [page],
      );
      final timestamp = DateTime.utc(2026);
      catalog.updateProgress(
        DocumentProgress(
          documentId: id,
          pageIndex: 0,
          pageId: page.id,
          updatedAt: timestamp,
        ),
      );
      final annotations = SqliteAnnotationStore(db);
      annotations.save(
        Annotation(
          id: 'saved-note',
          documentId: id,
          pageId: page.id,
          kind: AnnotationKind.bookmark,
          body: '保留原作笔记',
          createdAt: timestamp,
          updatedAt: timestamp,
        ),
      );
      final files = remote.directories[SourceLocator('folder')]!;
      SourceEntry changedFile(int size, String revision) => SourceEntry(
        locator: locator,
        name: 'Series_01.cbz',
        kind: SourceEntryKind.file,
        size: size,
        revision: revision,
      );
      files[0] = changedFile(101, 'v2');
      await model.scan(root);
      expect(report().changed, {'one'});
      expect(item('one').hasUnacknowledgedChange, isTrue);
      expect(item('one').sourceChange, containsPair('oldSize', 100));
      expect(item('one').sourceChange, containsPair('newSize', 101));
      expect(item('one').sourceChange, containsPair('oldRevision', 'v1'));
      expect(item('one').sourceChange, containsPair('newRevision', 'v2'));
      await model.scan(root);
      expect(report().changed, isEmpty);
      expect(item('one').hasUnacknowledgedChange, isTrue);
      model.acknowledgeChange(root.id, item('one'));
      expect(item('one').hasUnacknowledgedChange, isFalse);

      model.dispose();
      openDatabase(db);
      root = store.roots.single;
      await model.scan(root);
      expect(report().changed, isEmpty);
      expect(item('one').hasUnacknowledgedChange, isFalse);
      files[0] = changedFile(101, 'v3');
      await model.scan(root);
      expect(report().changed, {'one'});
      expect(item('one').hasUnacknowledgedChange, isTrue);
      expect(item('one').sourceChange, containsPair('newRevision', 'v3'));

      final retained = catalog.findRemote(remote.id, locator)!;
      expect(retained.document.id, id);
      expect(retained.document.fingerprint, 'original-fingerprint');
      expect(retained.replica?.fingerprint, 'original-fingerprint');
      expect(retained.documentPages.single.id, page.id);
      expect(retained.progress?.pageId, page.id);
      expect(retained.progress?.updatedAt, timestamp);
      expect(annotations.forDocument(id).single.body, '保留原作笔记');
      expect(catalog.entries.length, 2);
      expect(remote.opens, 0);
      expect(remote.reads, 0);
    },
  );
  test(
    'metadata outages do not block imports; manual fields and cleared values survive refresh',
    () async {
      metadata.fail = true;
      await model.scan(root);
      expect(model.matchingErrors, isNotEmpty);
      expect(report().outcome, ScanOutcome.complete);
      expect(report().lastCompleteAt, isNotNull);
      expect(report().issues, isEmpty);
      expect(report().matchingFailures, 1);
      await model.confirm(root, 'Series');
      final original = catalog.seriesSummaries.single.series;
      store.applyMetadata(original.id.value, {
        'id': 1,
        'author': 'Online',
        'summary': 'Online summary',
        'name': 'Original',
        'aliases': <String>[],
      });
      catalog.saveSeries(
        Series(
          id: original.id,
          title: 'My name',
          author: '',
          description: 'My summary',
          coverUri: Uri.parse('comicnotes-document/one'),
        ),
      );
      store.applyMetadata(original.id.value, {
        'id': 1,
        'author': 'Changed',
        'summary': 'Changed',
        'name': 'Original',
        'aliases': <String>[],
        'coverLocal': 'file:///tmp/cover.jpg',
      });
      final updated = catalog.seriesSummaries.single.series;
      expect(updated.title, 'My name');
      expect(updated.author, '');
      expect(updated.description, 'My summary');
      expect(updated.coverUri.toString(), 'comicnotes-document/one');
    },
  );
  test('split groups do not create ambiguous auto rules', () async {
    await model.scan(root);
    final items = model.items(root.id);
    items.last.data['series'] = 'Split';
    model.save(root.id, items.last);
    await model.confirm(root, 'Series');
    await model.confirm(root, 'Split');
    expect(store.rule(root.id, items.first.ruleKey), isNull);
    remote.directories[SourceLocator('folder')]!.add(
      file('three', 'Series_03.cbz'),
    );
    await model.scan(root);
    expect(catalog.entries.length, 2);
    expect(item('three').pending, isTrue);
  });
  test(
    'a missing excluded file remains excluded after database reopen and return',
    () async {
      final directory = temporaryDirectory = await Directory.systemTemp
          .createTemp('b2-scan-');
      final databasePath = '${directory.path}/library.sqlite';
      model.dispose();
      db.dispose();
      openDatabase(sqlite3.open(databasePath));
      root = model.add(remote.id.value, 'root', '漫画');

      final files = remote.directories[SourceLocator('folder')]!;
      final excluded = file('exclude', 'Series_03.cbz');
      files.add(excluded);
      await model.scan(root);
      model.setExcluded(root.id, item('exclude'), true);
      await model.confirm(root, 'Series');
      expect(store.rule(root.id, item('exclude').ruleKey), isNotNull);

      files.remove(excluded);
      await model.scan(root);
      expect(item('exclude').isMissing, isTrue);
      expect(item('exclude').state, 'excluded');
      model.dispose();
      db.dispose();
      openDatabase(sqlite3.open(databasePath));
      root = store.roots.single;
      expect(item('exclude').isMissing, isTrue);
      expect(item('exclude').state, 'excluded');

      files.add(excluded);
      await model.scan(root);
      expect(item('exclude').isMissing, isFalse);
      expect(item('exclude').state, 'excluded');
      expect(report().discovered, isEmpty);
      expect(report().autoAdded, isEmpty);
      expect(catalog.entries.length, 2);
    },
  );
  test(
    'a candidate only fills a resource gap after registration succeeds',
    () async {
      final files = remote.directories[SourceLocator('folder')] = [
        file('one', 'Series 台版第1卷.cbz'),
        file('three', 'Series 台版第3卷.cbz'),
      ];
      await model.scan(root);
      await model.confirm(root, 'Series');
      SeriesResourceEdition edition() => SeriesResourceOverview(
        catalog.seriesSummaries.single.documents,
        availableLocalDocuments: {},
      ).editions.single;

      expect(edition().gaps, [(first: 2, last: 2)]);
      db.execute('''
        CREATE TRIGGER block_new_document BEFORE INSERT ON documents
        BEGIN SELECT RAISE(ABORT, 'test registration failure'); END
      ''');
      files.add(file('two', 'Series 台版第2卷.cbz'));
      await model.scan(root);
      expect(report().outcome, ScanOutcome.complete);
      expect(report().discovered, {'two'});
      expect(report().autoAdded, isEmpty);
      expect(item('two').pending, isTrue);
      expect(edition().gaps, [(first: 2, last: 2)]);

      db.execute('DROP TRIGGER block_new_document');
      await model.confirm(root, 'Series');
      expect(edition().gaps, isEmpty);
      expect(edition().registeredVolumes, [1, 2, 3]);
      expect(remote.opens, 0);
      expect(remote.reads, 0);
    },
  );
  test(
    'cancelling matching does not cancel the completed directory scan',
    () async {
      final entered = Completer<void>();
      final gate = Completer<void>();
      metadata.beforeSearch = () {
        entered.complete();
        return gate.future;
      };
      final scanning = model.scan(root);
      await entered.future;
      model.cancel();
      gate.complete();
      await scanning;
      expect(report().outcome, ScanOutcome.complete);
      expect(report().lastCompleteAt, isNotNull);
      expect(report().followUpInterrupted, isTrue);
      expect(report().matchingFailures, 0);
      expect(model.items(root.id).where((item) => item.pending).length, 2);
    },
  );
  test(
    'cancel during listing and account replacement prevent commits',
    () async {
      final gate = Completer<List<SourceEntry>>();
      remote.listOverride = (_) => gate.future;
      final scanning = model.scan(root);
      await Future<void>.delayed(Duration.zero);
      model.cancel();
      gate.complete([file('one', 'Series_01.cbz')]);
      await scanning;
      expect(catalog.entries, isEmpty);
      expect(model.items(root.id), isEmpty);
      expect(store.roots.single.status, contains('取消'));
      expect(report().outcome, ScanOutcome.cancelled);
      expect(report().lastCompleteAt, isNull);
      expect(report().missing, isEmpty);
    },
  );
  test(
    'interrupted scans persist and cache expires without changing library',
    () {
      store.status(root.id, '正在扫描');
      final reopened = DiscoveryStore(db);
      expect(reopened.roots.single.status, contains('中断'));
      store.cache('query', []);
      expect(store.cached('query'), isNotNull);
      db.execute("UPDATE metadata_cache SET updated_at='2000-01-01T00:00:00Z'");
      expect(store.cached('query'), isNull);
    },
  );
  test(
    'filename parsing preserves title digits and uses parent for bare volumes',
    () {
      expect(
        ImportTitle.forScan('01.cbz', '我内心的糟糕念头[台版][-11卷]').series,
        '我内心的糟糕念头',
      );
      expect(ImportTitle.forScan('01.cbz', '作品（台版）').publication, '台版 · 第 1 卷');
      expect(ImportTitle.forScan('20世纪少年_02.pdf', '漫画').series, '20世纪少年');
      expect(ImportTitle.forScan('作品_02.mobi', '漫画').number, 2);
    },
  );
  test(
    'Bangumi parser accepts manga volumes and rejects other media, retaining aliases',
    () {
      final data = {
        'id': 240256,
        'type': 1,
        'series': true,
        'platform': '漫画',
        'name': '僕の心のヤバイやつ',
        'name_cn': '我心里危险的东西',
        'infobox': [
          {'key': '作者', 'value': '桜井のりお'},
          {
            'key': '版本:东立版',
            'value': [
              {'k': '版本名', 'v': '我內心的糟糕念頭'},
            ],
          },
        ],
      };
      final parsed = SeriesMetadata.parse(data);
      expect(parsed.author, '桜井のりお');
      expect(parsed.matches('我內心的糟糕念頭'), isTrue);
      final volume = SeriesMetadata.parse({...data, 'series': false});
      expect(volume.category, '漫画单行本');
      expect(volume.matches('我內心的糟糕念頭'), isTrue);
      for (final changes in [
        {'type': 2},
        {'platform': '小说'},
      ]) {
        expect(
          () => SeriesMetadata.parse({...data, ...changes}),
          throwsFormatException,
        );
      }
    },
  );
}
