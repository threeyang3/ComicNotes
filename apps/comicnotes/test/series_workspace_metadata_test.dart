import 'dart:io';

import 'package:comicnotes/features/covers/comic_cover.dart';
import 'package:comicnotes/features/covers/cover_cache.dart';
import 'package:comicnotes/features/discovery/bangumi_account.dart';
import 'package:comicnotes/features/discovery/comic_discovery.dart';
import 'package:comicnotes/features/discovery/discovery_store.dart';
import 'package:comicnotes/features/discovery/series_metadata.dart';
import 'package:comicnotes/features/library/series_cover.dart';
import 'package:comicnotes/features/library/series_workspace_metadata.dart';
import 'package:comicnotes/features/settings/app_preferences.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  testWidgets('an empty work keeps all local fields and the editor available', (
    tester,
  ) async {
    _viewport(tester, const Size(1100, 800));
    var edits = 0;
    await tester.pumpWidget(
      _host(
        child: SeriesWorkspaceMetadata(
          summary: _summary(Series(id: const SeriesId('empty'), title: '待补资料')),
          onEdit: () => edits++,
        ),
      ),
    );
    expect(find.text('作品资料'), findsOneWidget);
    expect(find.text('本机资料'), findsOneWidget);
    expect(find.text('待补资料'), findsOneWidget);
    expect(find.text('未填写'), findsNWidgets(4));
    expect(find.byType(ComicCover), findsNothing);
    expect(find.byType(Scaffold), findsOneWidget);
    expect(find.byType(RawScrollbar), findsOneWidget);
    expect(
      find.byKey(const PageStorageKey('series-workspace-metadata-empty')),
      findsOneWidget,
    );
    await tester.tap(find.text('编辑资料'));
    expect(edits, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('keeps the complete local text and delegates existing actions', (
    tester,
  ) async {
    _viewport(tester, const Size(1180, 900));
    var covers = 0, backgrounds = 0, sourceActions = 0;
    final authors = <String>[];
    final description = List.filled(16, '完整的简介会保留段落，不在资料页截断。').join('\n');
    await tester.pumpWidget(
      _host(
        child: SeriesWorkspaceMetadata(
          summary: _summary(
            Series(
              id: const SeriesId('local'),
              title: '山海来信',
              originalTitle: '山海からの手紙',
              author: '甲作者 / 乙作者',
              description: description,
              publicationStatus: PublicationStatus.ongoing,
            ),
          ),
          onEdit: () {},
          onBrowseAuthor: authors.add,
          onManageCover: () => covers++,
          onManageBackground: () => backgrounds++,
          relatedLinks: const Text('相关作品链接'),
          sourceActions: TextButton(
            onPressed: () => sourceActions++,
            child: const Text('原有来源操作'),
          ),
        ),
      ),
    );
    expect(find.text('连载中'), findsOneWidget);
    expect(find.text('山海からの手紙'), findsOneWidget);
    final fullText = tester.widget<SelectableText>(
      find.byKey(const ValueKey('series-metadata-field-简介')),
    );
    expect(fullText.data, description);
    expect(fullText.maxLines, isNull);
    expect(
      find.byKey(const ValueKey('series-metadata-two-columns')),
      findsOneWidget,
    );
    await _tap(tester, 'series-metadata-browse-author');
    await _tap(tester, 'series-metadata-manage-cover');
    await _tap(tester, 'series-metadata-manage-background');
    await tester.ensureVisible(find.text('原有来源操作'));
    await tester.tap(find.text('原有来源操作'));
    expect(authors, ['甲作者 / 乙作者']);
    expect(covers, 1);
    expect(backgrounds, 1);
    expect(sourceActions, 1);
    expect(find.text('相关作品链接'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final dark in [false, true]) {
    for (final (size, scale) in [
      (const Size(360, 640), 2.0),
      (const Size(720, 640), 1.5),
      (const Size(1100, 700), 2.0),
    ]) {
      testWidgets('local information fits $size / $scale / dark=$dark', (
        tester,
      ) async {
        _viewport(tester, size);
        var backgrounds = 0;
        final title = List.filled(8, '很长的漫画名称').join('');
        await tester.pumpWidget(
          _host(
            dark: dark,
            scale: scale,
            child: SeriesWorkspaceMetadata(
              summary: _summary(
                Series(
                  id: const SeriesId('large-type'),
                  title: title,
                  originalTitle:
                      'A very long original title that can wrap freely',
                  author: '一位名字很长的作者，以及另一位共同作者',
                  description: List.filled(12, '完整简介与段落。').join('\n'),
                ),
              ),
              onEdit: () {},
              onManageCover: () {},
              onManageBackground: () => backgrounds++,
            ),
          ),
        );
        expect(
          find.byKey(const ValueKey('series-metadata-two-columns')),
          findsNothing,
        );
        final titleField = tester.widget<SelectableText>(
          find.byKey(const ValueKey('series-metadata-field-名称')),
        );
        expect(titleField.data, title);
        expect(titleField.maxLines, isNull);
        expect(tester.takeException(), isNull);
        await _tap(tester, 'series-metadata-manage-background');
        expect(backgrounds, 1);
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets(
    'saved sources stay separate and open the existing reference dialog',
    (tester) async {
      _viewport(tester, const Size(1200, 1000));
      final fixture = _DiscoveryFixture();
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        fixture.close();
      });
      fixture.store.applyMetadata('work', {
        'id': 101,
        'name_cn': '来源名称',
        'name': 'Source title',
        'author': '来源作者',
        'publisher': '来源出版社',
        'score': 8.7,
        'tags': ['奇幻', '冒险'],
        'volumeCount': 23,
      });
      await tester.pumpWidget(
        _host(
          child: SeriesWorkspaceMetadata(
            summary: _summary(
              Series(
                id: const SeriesId('work'),
                title: '本机名称',
                author: '本机作者',
                description: '保留本机简介',
              ),
            ),
            onEdit: () {},
            discovery: fixture.model,
            appPreferences: fixture.preferences,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('本机名称'), findsOneWidget);
      expect(find.text('本机作者'), findsOneWidget);
      expect(find.text('来源名称'), findsNothing);
      expect(find.text('来源作者'), findsNothing);
      expect(find.text('来源出版社'), findsOneWidget);
      expect(find.text('8.7'), findsOneWidget);
      expect(find.text('奇幻'), findsOneWidget);
      expect(find.text('Bangumi · 已保存资料'), findsOneWidget);
      expect(fixture.metadata.calls, 0);
      await _tap(tester, 'series-metadata-publication');
      await tester.pumpAndSettle();
      expect(find.byType(CNDialog), findsOneWidget);
      expect(find.text('日版发行'), findsOneWidget);
      expect(fixture.metadata.calls, 0);
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('Japanese Wikipedia has no Bangumi account or link actions', (
    tester,
  ) async {
    _viewport(tester, const Size(1100, 1000));
    final account = _CountingAccount();
    final fixture = _DiscoveryFixture(account: account);
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      fixture.close();
    });
    fixture.store.applyMetadata('work', {
      'provider': 'ja_wikipedia',
      'url': 'https://ja.wikipedia.org/wiki/作品',
      'id': 101,
      'tags': ['冒険'],
    });
    await tester.pumpWidget(
      _host(
        child: SeriesWorkspaceMetadata(
          summary: _summary(Series(id: const SeriesId('work'), title: '作品')),
          onEdit: () {},
          discovery: fixture.model,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(account.requests, 0);
    expect(find.text('冒険'), findsOneWidget);
    expect(find.text('日文维基百科 · 已保存资料'), findsOneWidget);
    expect(find.byTooltip('打开 Bangumi 条目'), findsNothing);
    expect(
      find.byKey(const ValueKey('series-metadata-load-personal-tags')),
      findsNothing,
    );
  });

  testWidgets('uncached personal tags wait for an explicit request', (
    tester,
  ) async {
    _viewport(tester, const Size(1100, 1000));
    final account = _CountingAccount();
    final fixture = _DiscoveryFixture(account: account);
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      fixture.close();
    });
    fixture.store.applyMetadata('work', {
      'id': 101,
      'tags': ['已保存社区标签'],
    });
    Widget screen() => _host(
      child: SeriesWorkspaceMetadata(
        summary: _summary(Series(id: const SeriesId('work'), title: '作品')),
        onEdit: () {},
        discovery: fixture.model,
      ),
    );
    await tester.pumpWidget(screen());
    await tester.pumpAndSettle();
    expect(account.requests, 0);
    expect(fixture.metadata.calls, 0);
    expect(find.text('已保存社区标签'), findsOneWidget);
    await _tap(tester, 'series-metadata-load-personal-tags');
    await tester.pumpAndSettle();
    expect(account.requests, 1);
    await tester.pumpWidget(screen());
    await tester.pumpAndSettle();
    expect(account.requests, 1);
    expect(fixture.metadata.calls, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'cover preview uses the selected cached document without opening it',
    (tester) async {
      _viewport(tester, const Size(1100, 800));
      final directory = Directory.systemTemp.createTempSync(
        'series-metadata-cover-',
      );
      CoverCache? covers;
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() async {
          await covers?.dispose();
          await directory.delete(recursive: true);
        });
      });
      var opens = 0, preparations = 0;
      covers = CoverCache(
        directory: directory.path,
        openDocument: (_) async {
          opens++;
          throw StateError('A metadata page must not open a document.');
        },
        prepareDocument: (_) async {
          preparations++;
          return null;
        },
      );
      final series = Series(
        id: const SeriesId('work'),
        title: '作品',
        coverUri: seriesCoverUri('selected'),
      );
      final first = _entry(series, 'first', 1);
      final selected = _entry(series, 'selected', 2);
      // Start the disk probe in the real async zone. A probe created by a
      // fake-async widget build cannot finish while runAsync awaits disposal.
      await tester.runAsync(() async {
        await tester.pumpWidget(
          _host(
            child: SeriesWorkspaceMetadata(
              summary: SeriesSummary(
                series: series,
                publications: [first],
                documents: [first, selected],
              ),
              onEdit: () {},
              covers: covers,
            ),
          ),
        );
        await covers!.load(selected.document, cachedOnly: true);
      });
      await tester.pumpAndSettle();
      final cover = tester.widget<ComicCover>(find.byType(ComicCover));
      expect(cover.document.id, selected.document.id);
      expect(cover.cachedOnly, isTrue);
      expect(opens, 0);
      expect(preparations, 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('the metadata page restores its independent scroll position', (
    tester,
  ) async {
    _viewport(tester, const Size(640, 600));
    final bucket = PageStorageBucket();
    final summary = _summary(
      Series(
        id: const SeriesId('scroll'),
        title: '可滚动资料',
        description: List.filled(100, '完整简介').join('\n'),
      ),
    );
    Widget screen(bool visible) => _host(
      child: PageStorage(
        bucket: bucket,
        child: visible
            ? SeriesWorkspaceMetadata(summary: summary, onEdit: () {})
            : const SizedBox.shrink(),
      ),
    );
    await tester.pumpWidget(screen(true));
    await tester.drag(
      find.byType(SingleChildScrollView),
      const Offset(0, -540),
    );
    await tester.pumpAndSettle();
    double offset() => tester
        .widget<SingleChildScrollView>(find.byType(SingleChildScrollView))
        .controller!
        .position
        .pixels;
    final previous = offset();
    expect(previous, greaterThan(400));
    await tester.pumpWidget(screen(false));
    await tester.pumpWidget(screen(true));
    await tester.pumpAndSettle();
    expect(offset(), previous);
    expect(tester.takeException(), isNull);
  });
}

Future<void> _tap(WidgetTester tester, String key) async {
  final target = find.byKey(ValueKey(key));
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pump();
}

void _viewport(WidgetTester tester, Size size) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
}

Widget _host({required Widget child, bool dark = false, double scale = 1}) =>
    MaterialApp(
      theme: (dark ? CNTheme.dark() : CNTheme.light()).copyWith(
        platform: TargetPlatform.macOS,
      ),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: Scaffold(body: child),
    );

SeriesSummary _summary(Series series) =>
    SeriesSummary(series: series, publications: const [], documents: const []);

LibraryEntry _entry(Series series, String id, int number) => LibraryEntry(
  series: series,
  publication: Publication(
    id: PublicationId('publication-$id'),
    seriesId: series.id,
    title: '第 $number 卷',
    number: number,
  ),
  document: Document(
    id: DocumentId(id),
    format: DocumentFormat.cbz,
    pageCount: 1,
  ),
);

class _DiscoveryFixture {
  _DiscoveryFixture({BangumiAccount? account}) {
    final catalog = SqliteLibraryCatalog(db);
    catalog.add(
      _entry(Series(id: const SeriesId('work'), title: '作品'), 'file', 1),
    );
    store = DiscoveryStore(db);
    model = ComicDiscovery(
      store: store,
      registry: SourceRegistry([]),
      catalog: catalog,
      importer: AddRemotePublication(
        catalog: catalog,
        validateFirstPage: (_) async {},
      ),
      metadata: metadata,
      bangumiAccount: account,
    );
  }

  final db = sqlite3.openInMemory();
  final metadata = _CountingMetadata();
  final preferences = AppPreferencesStore();
  late final DiscoveryStore store;
  late final ComicDiscovery model;

  void close() {
    model.dispose();
    preferences.dispose();
    db.dispose();
  }
}

class _CountingMetadata implements SeriesMetadataProvider {
  int calls = 0;

  @override
  Future<List<SeriesMetadata>> search(
    String query, {
    bool refresh = false,
  }) async {
    calls++;
    return [];
  }

  @override
  Future<SeriesMetadata> subject(String link, {bool refresh = false}) async {
    calls++;
    throw StateError('The metadata page must not fetch a subject.');
  }

  @override
  Future<SeriesMetadata> artwork(SeriesMetadata value) async {
    calls++;
    return value;
  }
}

class _CountingAccount extends BangumiAccount {
  _CountingAccount() : super(credentials: _Credentials());

  int requests = 0;

  @override
  BangumiProfile get profile =>
      const BangumiProfile(id: 7, username: 'reader', nickname: '读者');

  @override
  Future<BangumiCollection?> collection(
    int subjectId, {
    bool refresh = false,
  }) async {
    requests++;
    return null;
  }
}

class _Credentials implements CredentialStore {
  @override
  Future<void> delete(String reference) async {}

  @override
  Future<CredentialBundle?> read(String reference) async => null;

  @override
  Future<void> write(String reference, CredentialBundle bundle) async {}
}
