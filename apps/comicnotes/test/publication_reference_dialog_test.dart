import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:comicnotes/features/discovery/comic_discovery.dart';
import 'package:comicnotes/features/discovery/discovery_store.dart';
import 'package:comicnotes/features/discovery/publication_search_candidate.dart';
import 'package:comicnotes/features/discovery/series_metadata.dart';
import 'package:comicnotes/features/discovery/wikipedia_publication.dart';
import 'package:comicnotes/features/discovery/wikipedia_publication_client.dart';
import 'package:comicnotes/features/discovery/wikipedia_publication_panel.dart';
import 'package:comicnotes/features/discovery/wikipedia_publication_service.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

const _captureDirectory = String.fromEnvironment(
  'PUBLICATION_PREVIEW_DIRECTORY',
);
const _captureFont = String.fromEnvironment('PUBLICATION_PREVIEW_FONT');
const _confirmedCount = ValueKey('publication-confirmed-count');
const _note = '仅采用正篇普通单行本，特装版与画集不计入。';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    if (_captureDirectory.isEmpty || _captureFont.isEmpty) return;
    await (FontLoader('.AppleSystemUIFont')..addFont(
          Future.value(
            ByteData.sublistView(File(_captureFont).readAsBytesSync()),
          ),
        ))
        .load();
    for (final asset in {
      'MaterialIcons': 'fonts/MaterialIcons-Regular.otf',
      'packages/cupertino_icons/CupertinoIcons':
          'packages/cupertino_icons/assets/CupertinoIcons.ttf',
    }.entries) {
      await (FontLoader(
        asset.key,
      )..addFont(rootBundle.load(asset.value))).load();
    }
  });

  testWidgets(
    'unassociated reference has a compact usable association action',
    (tester) async {
      final fixture = _Fixture();
      addTearDown(fixture.dispose);
      final key = await _open(tester, fixture, size: const Size(360, 640));

      expect(find.text('日版发行'), findsOneWidget);
      expect(find.text('正篇普通单行本 · 出版参考'), findsOneWidget);
      expect(find.text('尚未关联出版来源'), findsOneWidget);
      expect(find.byKey(_confirmedCount), findsNothing);
      expect(find.text('资料详情'), findsNothing);
      expect(find.text('0 卷'), findsNothing);
      await _capture(tester, key, 'publication-empty');
      await tester.tap(find.text('关联出版来源…'));
      await tester.pumpAndSettle();
      expect(find.text('关联出版来源'), findsOneWidget);
      expect(find.text('获取条目'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('a source without a verified range is pending rather than zero', (
    tester,
  ) async {
    final fixture = _Fixture()..saveReference(verified: false);
    addTearDown(fixture.dispose);
    final key = await _open(tester, fixture, size: const Size(880, 720));

    expect(find.text('待确认'), findsOneWidget);
    expect(find.text('当前来源：中文维基百科'), findsOneWidget);
    expect(find.text('跳跃和乐福鞋'), findsOneWidget);
    expect(find.byKey(_confirmedCount), findsNothing);
    expect(find.text('0 卷'), findsNothing);
    expect(find.text('核对结果'), findsNothing);
    await _capture(tester, key, 'publication-pending');
    await tester.tap(find.text('资料详情'));
    await tester.pumpAndSettle();
    expect(find.text('未找到普通单行本出版表。'), findsOneWidget);
    expect(find.text('查看维基原文'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('an original count is preselected and saved with its basis', (
    tester,
  ) async {
    final search = Completer<PublicationSearchResult>();
    final fixture = _Fixture(client: _ReportedCountClient());
    fixture.service.pendingSearch = search.future;
    addTearDown(fixture.dispose);
    await _open(tester, fixture, size: const Size(880, 800));
    await tester.tap(find.text('关联出版来源…'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('正在搜索中文维基百科与萌娘百科…'), findsOneWidget);
    await tester.enterText(
      find.byType(TextField),
      'https://zh.wikipedia.org/wiki/測試作品',
    );
    await tester.pump();
    await tester.tap(find.text('获取条目'));
    await tester.pumpAndSettle();
    expect(fixture.service.searchToken?.isCancelled, isTrue);
    search.complete(const PublicationSearchResult(candidates: []));
    await tester.pump();
    expect(find.text('预览：12 卷'), findsOneWidget);
    expect(find.text('卷数依据：冊數 · 日本：12卷'), findsOneWidget);
    await tester.tap(find.text('确认并保存'));
    await tester.pumpAndSettle();
    expect(fixture.service.publicationVolumeCount('work'), 12);
    expect(find.byKey(_confirmedCount), findsOneWidget);
    expect(find.text('逐卷发行记录'), findsNothing);
    await tester.tap(find.text('资料详情'));
    await tester.pumpAndSettle();
    expect(find.text('冊數 · 日本：12卷'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('search offers source-labelled candidates before extracting', (
    tester,
  ) async {
    final fixture = _Fixture(client: _ReportedCountClient());
    addTearDown(fixture.dispose);
    fixture.store.applyMetadata('work', {
      'id': 123,
      'name': 'スキップとローファー',
      'name_cn': '躍動青春',
      'aliases': ['青春の跳躍', '跳跃和乐福鞋', ' '],
    });
    final wikipedia = Uri.https('zh.wikipedia.org', '/wiki/測試作品');
    fixture.service.searchResult = PublicationSearchResult(
      candidates: [
        PublicationSearchCandidate(
          source: PublicationSource.wikipedia,
          title: '維基候選漫畫',
          uri: wikipedia,
          description: '日本漫畫',
        ),
        PublicationSearchCandidate(
          source: PublicationSource.moegirl,
          title: '萌娘候選漫畫',
          uri: Uri.https('zh.moegirl.org.cn', '/測試作品'),
        ),
      ],
    );

    await _open(tester, fixture, size: const Size(360, 640));
    await tester.tap(find.text('关联出版来源…'));
    await tester.pumpAndSettle();
    expect(fixture.service.searches.single, [
      '跳跃和乐福鞋',
      'スキップとローファー',
      '躍動青春',
      '青春の跳躍',
    ]);
    expect(find.text('中文维基百科 · 日本漫畫'), findsOneWidget);
    expect(find.text('萌娘百科'), findsOneWidget);
    expect(find.text('手动粘贴条目链接').hitTestable(), findsOneWidget);
    expect(fixture.service.previewLinks, isEmpty);

    await tester.tap(find.text('維基候選漫畫'));
    await tester.pumpAndSettle();
    expect(fixture.service.previewLinks, [wikipedia.toString()]);
    expect(find.text('预览：12 卷'), findsOneWidget);
    expect(fixture.service.reference('work'), isNull);

    await tester.tap(find.text('确认并保存'));
    await tester.pumpAndSettle();
    expect(fixture.service.publicationVolumeCount('work'), 12);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a candidate can be selected while another source searches', (
    tester,
  ) async {
    final search = Completer<PublicationSearchResult>();
    final fixture = _Fixture(client: _ReportedCountClient());
    fixture.service.pendingSearch = search.future;
    addTearDown(fixture.dispose);
    await _open(tester, fixture, size: const Size(360, 640));
    await tester.tap(find.text('关联出版来源…'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final wikipedia = Uri.https('zh.wikipedia.org', '/wiki/測試作品');
    fixture.service.searchProgress!(
      PublicationSearchResult(
        candidates: [
          PublicationSearchCandidate(
            source: PublicationSource.wikipedia,
            title: '已找到維基條目',
            uri: wikipedia,
          ),
        ],
      ),
    );
    await tester.pump();
    expect(find.text('仍在搜索其他出版条目…'), findsOneWidget);
    expect(
      find.byKey(ValueKey((PublicationSource.wikipedia, wikipedia))),
      findsOneWidget,
    );
    expect(fixture.service.previewLinks, isEmpty);

    await tester.tap(find.text('已找到維基條目'));
    await tester.pumpAndSettle();
    expect(fixture.service.searchToken?.isCancelled, isTrue);
    expect(fixture.service.previewLinks, [wikipedia.toString()]);
    expect(find.text('预览：12 卷'), findsOneWidget);
    search.complete(const PublicationSearchResult(candidates: []));
    await tester.pump();
    expect(find.text('预览：12 卷'), findsOneWidget);
    expect(fixture.service.reference('work'), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'search is offered when replacing a source and skipped for reconfirmation',
    (tester) async {
      final fixture = _Fixture()..saveReference();
      addTearDown(fixture.dispose);
      await _open(tester, fixture, size: const Size(880, 800));
      expect(fixture.service.searches, isEmpty);

      await tester.tap(find.byTooltip('来源管理'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('重新确认…'));
      await tester.pumpAndSettle();
      expect(find.text('重新确认出版来源'), findsOneWidget);
      expect(find.text('获取条目'), findsOneWidget);
      expect(fixture.service.searches, isEmpty);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('来源管理'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('改选来源…'));
      await tester.pumpAndSettle();
      expect(find.text('改选出版来源'), findsOneWidget);
      expect(fixture.service.searches.single, ['跳跃和乐福鞋', 'スキップとローファー']);
      expect(fixture.service.reference('work')?.page.pageId, 42);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  for (final compact in [false, true]) {
    testWidgets(
      '${compact ? 'narrow dark' : 'wide light'} reference prioritizes confirmed count and collapses unverified records',
      (tester) async {
        final fixture = _Fixture()
          ..saveReference()
          ..saveBangumi();
        addTearDown(fixture.dispose);
        final key = await _open(
          tester,
          fixture,
          size: compact ? const Size(360, 720) : const Size(880, 800),
          dark: compact,
        );

        final count = tester.widget<Text>(find.byKey(_confirmedCount));
        expect(count.textSpan!.toPlainText(), '13 卷');
        expect(find.text('已确认发行'), findsOneWidget);
        expect(find.text('日版普通单行本口径未核实。'), findsOneWidget);
        for (final hidden in [
          '第 1 卷',
          '条目卷数记录',
          '99',
          '记录时间',
          '上次成功获取',
          _note,
        ]) {
          expect(find.text(hidden), findsNothing);
        }
        expect(find.text('重新确认…'), findsNothing);
        expect(find.text('解除关联…'), findsNothing);
        expect(
          tester.getBottomRight(find.text('关闭')).dy,
          lessThan(tester.view.physicalSize.height),
        );
        await _capture(
          tester,
          key,
          compact ? 'publication-narrow-dark' : 'publication-wide-light',
        );

        await tester.ensureVisible(find.text('逐卷发行记录'));
        await tester.tap(find.text('逐卷发行记录'));
        await tester.pumpAndSettle();
        expect(find.text('第 1 卷'), findsOneWidget);
        expect(find.text('第 14 卷'), findsOneWidget);
        expect(find.text('预定，待核对'), findsOneWidget);
        await tester.ensureVisible(find.text('逐卷发行记录'));
        await tester.tap(find.text('逐卷发行记录'));
        await tester.pumpAndSettle();

        await tester.ensureVisible(find.text('资料详情'));
        await tester.tap(find.text('资料详情'));
        await tester.pumpAndSettle();
        expect(find.text(_note), findsOneWidget);
        expect(find.text('上次成功获取'), findsOneWidget);
        await tester.ensureVisible(find.text('资料详情'));
        await tester.tap(find.text('资料详情'));
        await tester.pumpAndSettle();

        await tester.ensureVisible(find.text('Bangumi · 已保存资料'));
        await tester.tap(find.text('Bangumi · 已保存资料'));
        await tester.pumpAndSettle();
        expect(find.text('条目卷数记录'), findsOneWidget);
        expect(find.text('99'), findsOneWidget);
        expect(find.text('条目最高卷号'), findsOneWidget);
        expect(find.text('23'), findsOneWidget);
        expect(
          tester
              .widget<Text>(find.byKey(_confirmedCount))
              .textSpan!
              .toPlainText(),
          '13 卷',
        );
        expect(tester.takeException(), isNull);
        await tester.tap(find.text('关闭'));
        await tester.pumpAndSettle();
        expect(find.text('日版发行'), findsNothing);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets('an open reference follows saved source changes', (tester) async {
    final fixture = _Fixture();
    addTearDown(fixture.dispose);
    await _open(tester, fixture, size: const Size(880, 800));
    expect(find.text('尚未关联出版来源'), findsOneWidget);
    fixture.saveReference();
    fixture.model.changed();
    await tester.pumpAndSettle();
    expect(find.byKey(_confirmedCount), findsOneWidget);
    expect(find.text('尚未关联出版来源'), findsNothing);
    fixture.service.remove('work');
    fixture.model.changed();
    await tester.pumpAndSettle();
    expect(find.byKey(_confirmedCount), findsNothing);
    expect(find.text('尚未关联出版来源'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'macOS retries an invalid publication link in the native form',
    (tester) async {
      final fixture = _Fixture();
      addTearDown(fixture.dispose);
      const forms = MethodChannel('comicnotes/forms');
      const invalidLink = 'https://example.org/wiki/漫画';
      const previous = 'https://zh.moegirl.org.cn/Old_title';
      final saved = Uri.https('zh.moegirl.org.cn', '/New_title');
      final attempts = [
        {'link': invalidLink},
        {'link': 'https://zh.moegirl.org.cn/zh-cn/New_title'},
        null,
      ];
      final calls = <Map<Object?, Object?>>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(forms, (call) async {
        expect(call.method, 'show');
        calls.add(call.arguments as Map<Object?, Object?>);
        return attempts.removeAt(0);
      });
      addTearDown(() => messenger.setMockMethodCallHandler(forms, null));

      fixture.service.setMoegirlLink('work', Uri.parse(previous));
      await _open(tester, fixture, size: const Size(880, 800));
      await tester.tap(find.text('补充链接'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('编辑萌娘百科链接…'));
      await tester.pumpAndSettle();

      expect(calls, hasLength(2));
      expect(calls.first['title'], '萌娘百科原文链接');
      expect((calls.first['fields'] as List).single['value'], previous);
      expect(calls.last['message'], '请输入萌娘百科的官方条目链接。');
      expect((calls.last['fields'] as List).single['value'], invalidLink);
      expect(fixture.service.moegirlLink('work'), saved);
      expect(find.byType(TextFormField), findsNothing);

      await tester.tap(find.text('编辑萌娘百科链接…'));
      await tester.pumpAndSettle();
      expect(calls, hasLength(3));
      expect((calls.last['fields'] as List).single['value'], saved.toString());
      expect(fixture.service.moegirlLink('work'), saved);
      expect(CNModalActivity.active.value, isFalse);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );
}

Future<GlobalKey> _open(
  WidgetTester tester,
  _Fixture fixture, {
  required Size size,
  bool dark = false,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final key = GlobalKey();
  await tester.pumpWidget(
    RepaintBoundary(
      key: key,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: (dark ? CNTheme.dark() : CNTheme.light()).copyWith(
          platform: TargetPlatform.macOS,
        ),
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: TextButton(
                onPressed: () => showSeriesPublicationReferenceDialog(
                  context,
                  model: fixture.model,
                  seriesId: 'work',
                ),
                child: const Text('打开出版参考'),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('打开出版参考'));
  await tester.pumpAndSettle();
  return key;
}

Future<void> _capture(WidgetTester tester, GlobalKey key, String name) async {
  if (_captureDirectory.isEmpty) return;
  final boundary =
      key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  await tester.runAsync(() async {
    final bitmap = await boundary.toImage(pixelRatio: 1);
    try {
      final data = await bitmap.toByteData(format: ui.ImageByteFormat.png);
      await File(
        '$_captureDirectory/$name.png',
      ).writeAsBytes(data!.buffer.asUint8List());
    } finally {
      bitmap.dispose();
    }
  });
}

class _Fixture {
  _Fixture({WikipediaPublicationClient? client}) {
    catalog = SqliteLibraryCatalog(db);
    catalog.add(
      LibraryEntry(
        series: Series(
          id: const SeriesId('work'),
          title: '跳跃和乐福鞋',
          originalTitle: 'スキップとローファー',
        ),
        publication: const Publication(
          id: PublicationId('volume'),
          seriesId: SeriesId('work'),
          title: '第 1 卷',
        ),
        document: Document(
          id: const DocumentId('file'),
          format: DocumentFormat.cbz,
          pageCount: 1,
        ),
      ),
    );
    service = _FixturePublicationService(
      db,
      client: client,
      now: () => DateTime.utc(2026, 11, 8),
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
      metadata: _UnusedMetadata(),
      wikipedia: service,
    );
  }

  final db = sqlite3.openInMemory();
  late final SqliteLibraryCatalog catalog;
  late final _FixturePublicationService service;
  late final DiscoveryStore store;
  late final ComicDiscovery model;

  void saveReference({bool verified = true}) {
    final range = WikipediaPublicationRange(
      section: ['出版書籍'],
      headers: ['日本 講談社', '發售日期'],
      anchor: '出版書籍',
      japanesePublisher: '講談社',
      records: [
        for (var volume = 1; volume <= 13; volume++)
          WikipediaVolumeRecord(
            volume: volume,
            date: '2025-06-23',
            status: WikipediaVolumeStatus.released,
          ),
        const WikipediaVolumeRecord(
          volume: 14,
          date: '2027-01-22',
          status: WikipediaVolumeStatus.scheduled,
        ),
      ],
    );
    service.save(
      'work',
      WikipediaPublicationPreview(
        page: const WikipediaPageIdentity(pageId: 42, title: '跳跃和乐福鞋'),
        revision: 42,
        fetchedAt: DateTime.utc(2026, 11, 8, 14, 30),
        result: WikipediaPublicationParse(
          ranges: verified ? [range] : [],
          reasons: verified ? [] : ['未找到普通单行本出版表。'],
        ),
      ),
      range: verified ? range : null,
      userLabel: verified ? _note : null,
    );
  }

  void saveBangumi() {
    store.applyMetadata('work', {
      'id': 123,
      'volumeCount': 99,
      'latestVerifiedVolume': 23,
      'releaseDate': '2018-08-25',
    });
  }

  void dispose() {
    model.dispose();
    db.dispose();
  }
}

class _FixturePublicationService extends WikipediaPublicationService {
  _FixturePublicationService(super.database, {super.client, super.now});

  final searches = <List<String>>[];
  final previewLinks = <String>[];
  PublicationSearchResult searchResult = const PublicationSearchResult(
    candidates: [],
  );
  Future<PublicationSearchResult>? pendingSearch;
  CancellationToken? searchToken;
  void Function(PublicationSearchResult)? searchProgress;

  @override
  Future<PublicationSearchResult> searchCandidates(
    Iterable<String> names, {
    CancellationToken? cancellation,
    void Function(PublicationSearchResult)? onProgress,
  }) async {
    searches.add(names.toList());
    searchToken = cancellation;
    searchProgress = onProgress;
    final pending = pendingSearch;
    return pending == null
        ? searchResult
        : cancellation?.wait(pending) ?? pending;
  }

  @override
  Future<WikipediaPublicationPreview> preview(
    String link, {
    CancellationToken? cancellation,
    WikipediaPublicationReference? previous,
  }) {
    previewLinks.add(link);
    return super.preview(link, cancellation: cancellation, previous: previous);
  }
}

class _ReportedCountClient implements WikipediaPublicationClient {
  @override
  Future<List<PublicationSearchCandidate>> search(
    String query, {
    CancellationToken? cancellation,
  }) async => [];

  @override
  Future<WikipediaPage> fetch({
    String? link,
    int? pageId,
    CancellationToken? cancellation,
  }) async => const WikipediaPage(
    identity: WikipediaPageIdentity(pageId: 42, title: '測試作品'),
    revision: 1,
    html: '''
<table class="infobox"><tr><th colspan="2">漫畫</th></tr>
<tr><th>冊數</th><td>日本：12卷</td></tr></table>''',
  );
}

class _UnusedMetadata implements SeriesMetadataProvider {
  @override
  Future<List<SeriesMetadata>> search(
    String query, {
    bool refresh = false,
  }) async => [];

  @override
  Future<SeriesMetadata> subject(String link, {bool refresh = false}) async =>
      throw StateError('Publication display should not request Bangumi data.');

  @override
  Future<SeriesMetadata> artwork(SeriesMetadata data) async => data;
}
