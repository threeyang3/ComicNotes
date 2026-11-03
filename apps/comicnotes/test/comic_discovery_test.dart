import 'package:flutter/material.dart';
import 'package:comicnotes/features/discovery/discovery_screen.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'dart:async';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes/features/discovery/comic_discovery.dart';
import 'package:comicnotes/features/discovery/discovery_store.dart';
import 'package:comicnotes/features/discovery/series_metadata.dart';
import 'package:comicnotes/features/discovery/series_metadata_panel.dart';
import 'package:comicnotes/features/library/import_title.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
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
  @override
  Future<List<SeriesMetadata>> search(
    String query, {
    bool refresh = false,
  }) async {
    searches++;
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
    ];
  }

  @override
  Future<SeriesMetadata> subject(String link, {bool refresh = false}) async =>
      (await search(link)).last;
  @override
  Future<SeriesMetadata> artwork(SeriesMetadata data) async => data;
}

void main() {
  late Database db;
  late SqliteLibraryCatalog catalog;
  late RemoteFixture remote;
  late SourceRegistry registry;
  late DiscoveryStore store;
  late ComicDiscovery model;
  late MetadataFixture metadata;
  late ComicRoot root;
  setUp(() {
    db = sqlite3.openInMemory();
    catalog = SqliteLibraryCatalog(db);
    store = DiscoveryStore(db);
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
    model = ComicDiscovery(
      store: store,
      registry: registry,
      catalog: catalog,
      importer: AddRemotePublication(
        catalog: catalog,
        validateFirstPage: (_) async {},
      ),
      metadata: metadata,
    );
    root = model.add(remote.id.value, 'root', '漫画');
  });
  tearDown(() {
    model.dispose();

    db.dispose();
  });
  testWidgets('publication reference displays only the saved metadata', (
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
                showUnknown: true,
              ),
              SeriesPublicationReferenceDetails(
                model: model,
                seriesId: seriesId.value,
              ),
            ],
          ),
        ),
      ),
    );
    expect(find.text('暂无出版参考'), findsOneWidget);
    expect(find.text('出版资料来源 · Bangumi'), findsNothing);

    store.applyMetadata(seriesId.value, {'id': 1});
    model.changed();
    await tester.pump();
    expect(find.text('暂无出版参考'), findsOneWidget);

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
    expect(find.text('连载中 · 更新至 12 卷'), findsOneWidget);
    expect(find.text('出版资料来源 · Bangumi'), findsOneWidget);
    expect(find.text('记录时间 · 2026-11-03 14:05'), findsOneWidget);
    expect(find.text('出版资料未注明版别'), findsOneWidget);
    expect(metadata.searches, 0);
    expect(remote.opens, 0);
    expect(remote.reads, 0);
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
    await tester.tap(confirm);
    await tester.pumpAndSettle();
    expect(catalog.entries.length, 2);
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
      'comic_scan_items',
      'comic_scan_rules',
      'comic_roots',
      'series_metadata',
      'series_field_locks',
      'metadata_cache',
    ]) {
      db.execute('DROP TABLE $table');
    }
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
      expect(catalog.entries.length, 3);
      expect(catalog.entries.any((e) => e.document.id == originalId), isTrue);
      await model.scan(root);
      expect(catalog.entries.length, 3);
      expect(remote.opens, 0);
      final overlap = model.add(remote.id.value, 'folder', 'Series');
      await model.scan(overlap);
      expect(catalog.entries.length, 3);
      model.remove(root.id);
      expect(catalog.entries.length, 3);
    },
  );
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
    'partial errors never mark unvisited files missing and changed files stay flagged',
    () async {
      await model.scan(root);
      await model.confirm(root, 'Series');
      remote.listOverride = (location) async {
        throw StateError('unavailable');
      };
      await model.scan(root);
      expect(model.items(root.id).any((i) => i.state == 'missing'), isFalse);
      remote.listOverride = null;
      remote.directories[SourceLocator('folder')]![0] = SourceEntry(
        locator: SourceLocator('one'),
        name: 'Series_01.cbz',
        kind: SourceEntryKind.file,
        size: 101,
        revision: 'v2',
      );
      await model.scan(root);
      await model.scan(root);
      expect(
        model.items(root.id).firstWhere((i) => i.locator == 'one').state,
        'changed',
      );
      expect(catalog.entries.length, 2);
    },
  );
  test(
    'metadata outages do not block imports; manual fields and cleared values survive refresh',
    () async {
      metadata.fail = true;
      await model.scan(root);
      expect(model.matchingErrors, isNotEmpty);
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
  test(
    'split groups do not create ambiguous auto rules; exclusion persists',
    () async {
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
      final third = model
          .items(root.id)
          .firstWhere((i) => i.locator == 'three');
      third.data['state'] = 'excluded';
      model.save(root.id, third);
      await model.scan(root);
      expect(
        model.items(root.id).firstWhere((i) => i.locator == 'three').state,
        'excluded',
      );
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
    'Bangumi parser filters animation, volumes and novels, retaining version aliases',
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
      for (final changes in [
        {'type': 2},
        {'series': false},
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
