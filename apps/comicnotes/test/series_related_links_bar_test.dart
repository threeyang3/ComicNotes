import 'dart:async';
import 'dart:io';

import 'package:comicnotes/app/comicnotes_app.dart';
import 'package:comicnotes/features/discovery/series_metadata_panel.dart';
import 'package:comicnotes/features/library/series_detail_header.dart';
import 'package:comicnotes/features/library/series_link_icons.dart';
import 'package:comicnotes/features/library/series_related_links_bar.dart';
import 'package:comicnotes/features/library/series_related_links_store.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

import 'fixtures/library_navigation.dart';

const _series = SeriesId('c3-series');
const _firstUrl = 'https://example.invalid/work/%2f?edition=TW%2fHK#part-2';
const _secondUrl = 'https://example.invalid/work/2?edition=deluxe#volume';

void main() {
  late SqliteLibraryCatalog catalog;
  late SeriesRelatedLinksStore store;
  late _TestIcons icons;

  setUp(() {
    final database = sqlite3.openInMemory();
    addTearDown(database.dispose);
    catalog = SqliteLibraryCatalog(database)..add(_entry);
    store = SeriesRelatedLinksStore(database);
    icons = _TestIcons();
  });

  SeriesRelatedLinksBar bar(
    SeriesId id, {
    int? bangumiId,
    bool inTable = false,
  }) => SeriesRelatedLinksBar(
    seriesId: id,
    store: store,
    icons: icons,
    bangumiId: bangumiId,
    inTable: inTable,
  );

  testWidgets(
    'iPad shows saved link labels and opens original metadata links',
    (tester) async {
      store.add(_series, url: _firstUrl, label: '台版发行信息');
      const channel = MethodChannel('comicnotes/platform');
      final messenger = tester.binding.defaultBinaryMessenger;
      final opened = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'openSeriesWebLink');
        opened.add(call.arguments['url'] as String);
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await tester.pumpWidget(
        MaterialApp(
          theme: CNTheme.light(),
          home: Scaffold(body: bar(_series, bangumiId: 123)),
        ),
      );

      final link = find.widgetWithText(TextButton, '台版发行信息');
      expect(tester.getSize(link).height, greaterThanOrEqualTo(44));
      expect(find.byTooltip('添加网页书签'), findsNothing);
      await tester.tap(link);
      await tester.tap(find.widgetWithText(TextButton, 'Bangumi'));
      final publication = Uri.https('zh.wikipedia.org', '/wiki/漫畫');
      expect(await openSeriesMetadataLink(publication), isTrue);
      expect(opened, [
        _firstUrl,
        'https://bgm.tv/subject/123',
        publication.toString(),
      ]);
      expect(store.linksFor(_series).single.url, _firstUrl);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets('list links open directly in both modes and can be hidden', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1300, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    store.add(_series, url: _firstUrl, label: '站点一');
    store.add(_series, url: _secondUrl, label: '站点二');
    store.add(_series, url: 'https://example.invalid/3', label: '站点三');
    store.add(_series, url: 'https://example.invalid/4', label: '站点四');
    const channel = MethodChannel('comicnotes/platform');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final opened = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method != 'openSeriesWebLink') return null;
      opened.add(call.arguments['url'] as String);
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await tester.pumpWidget(
      ComicNotesApp(catalog: catalog, buildSeriesRelatedLinks: bar),
    );
    await tapLibraryManagement(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('切换到列表视图'));
    await tester.pumpAndSettle();
    const header = ValueKey('library-column-header-relatedLinks');
    final cell = find.byWidgetPredicate(
      (widget) => widget is SeriesRelatedLinksBar && widget.inTable,
    );
    final firstLink = find.descendant(
      of: cell,
      matching: find.byTooltip('站点一 · example.invalid'),
    );
    expect(find.byKey(header), findsOneWidget);
    expect(
      find.descendant(of: cell, matching: find.byType(Text)),
      findsNothing,
    );
    expect(
      find.descendant(of: cell, matching: find.byTooltip('添加网页书签')),
      findsNothing,
    );
    await tester.tap(firstLink);
    await tester.pumpAndSettle();
    expect(opened, [_firstUrl]);

    await tester.tap(find.byTooltip('更多相关链接'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('站点四 · example.invalid'));
    await tester.pumpAndSettle();
    expect(opened.last, 'https://example.invalid/4');

    await tester.tap(find.byTooltip('切换到单本'));
    await tester.pumpAndSettle();
    expect(find.byKey(header), findsOneWidget);
    await tester.tap(firstLink);
    await tester.pumpAndSettle();
    expect(opened.last, _firstUrl);

    await tester.tap(find.byKey(const ValueKey('library-table-columns')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('library-column-visible-relatedLinks')),
    );
    await tester.tap(find.text('应用'));
    await tester.pumpAndSettle();
    expect(find.byKey(header), findsNothing);
    expect(cell, findsNothing);
    expect(icons.attempts, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('series details manage manual links and hand off the exact URL', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(960, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const channel = MethodChannel('comicnotes/platform');
    final opened = <String>[];
    String? copied;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method != 'openSeriesWebLink') return null;
      opened.add(call.arguments['url'] as String);
      return true;
    });
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied = call.arguments['text'] as String;
      }
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(channel, null);
      messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    });
    var documentOpens = 0;
    await tester.pumpWidget(
      ComicNotesApp(
        catalog: catalog,
        buildSeriesRelatedLinks: bar,
        openDocument: (_) async {
          documentOpens++;
          throw StateError('Document should stay closed');
        },
      ),
    );
    await tapLibrarySidebar(tester, '漫画');
    await tester.pumpAndSettle();
    await tester.tap(find.text('书签测试系列').first);
    await tester.pumpAndSettle();
    final add = find.byTooltip('添加网页书签');
    final inBar = find.byType(SeriesRelatedLinksBar);
    expect(add, findsOneWidget);
    expect(
      find.ancestor(of: inBar, matching: find.byType(SeriesDetailCoverRail)),
      findsOneWidget,
    );
    expect(tester.getSize(add), const Size.square(30));
    expect(
      find.descendant(of: inBar, matching: find.byType(IconButton)),
      findsOneWidget,
    );
    expect(icons.attempts, isEmpty);

    Future<void> addLink(String url, String label) async {
      await tester.tap(add);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).at(0), url);
      await tester.enterText(find.byType(TextField).at(1), label);
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
    }

    Future<void> showActions(Finder target) async {
      await tester.tap(
        target,
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await tester.pumpAndSettle();
    }

    await addLink(_firstUrl, '台版');
    final first = find.byTooltip('台版\nexample.invalid');
    expect(first, findsOneWidget);
    expect(find.text(_firstUrl), findsNothing);
    expect(find.text('台版'), findsNothing);
    expect(icons.pending.isCompleted, isFalse);
    expect(store.linksFor(_series).single.url, _firstUrl);
    icons.pending.complete(false);
    await tester.pumpAndSettle();
    await addLink(_secondUrl, '典藏版');
    expect(find.byTooltip('典藏版\nexample.invalid'), findsOneWidget);
    expect(
      find.descendant(of: inBar, matching: find.byIcon(CupertinoIcons.globe)),
      findsNWidgets(2),
    );
    expect(icons.attempts, [Uri.parse(_firstUrl), Uri.parse(_secondUrl)]);

    await tester.tap(first);
    await tester.pumpAndSettle();
    expect(opened, [_firstUrl]);
    await showActions(first);
    await tester.tap(find.text('复制网址'));
    await tester.pumpAndSettle();
    expect(copied, _firstUrl);
    await showActions(first);
    await tester.tap(find.text('编辑书签…'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).at(1), '普通版');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    final edited = find.byTooltip('普通版\nexample.invalid');
    expect(edited, findsOneWidget);
    expect(icons.attempts, hasLength(2));

    await showActions(edited);
    await tester.tap(find.text('管理书签…'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('上移').last);
    await tester.pumpAndSettle();
    expect(store.linksFor(_series).map((link) => link.url), [
      _secondUrl,
      _firstUrl,
    ]);
    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();
    await showActions(edited);
    await tester.tap(find.text('删除书签…'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();
    expect(store.linksFor(_series).single.url, _secondUrl);
    expect(documentOpens, 0);
    expect(icons.attempts, hasLength(2));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'macOS bookmark sheet retries invalid URLs and can manage saved links',
    (tester) async {
      const channel = MethodChannel('comicnotes/forms');
      final messenger = tester.binding.defaultBinaryMessenger;
      final requests = <Map<dynamic, dynamic>>[];
      final responses = <Map<String, Object?>?>[
        {'url': 'https://name@example.invalid', 'label': '台版'},
        {'url': _firstUrl, 'label': '台版'},
        null,
        {'_secondary': true},
      ];
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'show');
        requests.add(call.arguments as Map);
        return responses.removeAt(0);
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: bar(_series))));

      final add = find.byTooltip('添加网页书签');
      await tester.tap(add);
      await tester.pumpAndSettle();
      expect(requests, hasLength(2));
      expect(requests.first['title'], '添加网页书签');
      expect(requests.last['message'], '请输入完整的 HTTP 或 HTTPS 网页地址。');
      expect((requests.last['fields'] as List).last['value'], '台版');
      expect(store.linksFor(_series).single.url, _firstUrl);
      expect(find.byType(TextFormField), findsNothing);

      await tester.tap(
        find.byTooltip('台版\nexample.invalid'),
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('编辑书签…'));
      await tester.pumpAndSettle();
      expect(requests.last['title'], '编辑网页书签');
      expect((requests.last['fields'] as List).first['value'], _firstUrl);
      expect(store.linksFor(_series).single.url, _firstUrl);

      await tester.tap(add);
      await tester.pumpAndSettle();
      expect(requests.last['secondaryAction'], '管理书签…');
      expect(find.text('管理网页书签'), findsOneWidget);
      expect(store.linksFor(_series), hasLength(1));
      expect(responses, isEmpty);
      icons.pending.complete(false);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets('site icons wrap without replacing the reading action', (
    tester,
  ) async {
    for (var i = 0; i < 9; i++) {
      store.add(_series, url: 'https://example.invalid/$i', label: '第 $i 条');
    }
    Future<void> details(double width) => tester.pumpWidget(
      MaterialApp(
        theme: CNTheme.light(),
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: width,
              child: Column(
                children: [
                  SeriesDetailHeader(
                    summary: catalog.seriesSummaries.single,
                    onStart: () {},
                  ),
                  SeriesDetailCoverRail(
                    summary: catalog.seriesSummaries.single,
                    compact: true,
                    relatedLinks: bar(_series),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );

    final first = find.byTooltip('第 0 条\nexample.invalid');
    final last = find.byTooltip('第 8 条\nexample.invalid');
    await details(700);
    expect(tester.getTopLeft(first).dy, tester.getTopLeft(last).dy);
    await details(252);
    expect(
      tester.getTopLeft(last).dy,
      greaterThan(tester.getTopLeft(first).dy),
    );
    expect(find.text('开始阅读').hitTestable(), findsOneWidget);
    expect(find.byTooltip('添加网页书签').hitTestable(), findsOneWidget);
    expect(icons.attempts, isEmpty);
    expect(tester.takeException(), isNull);
  });
}

final _entry = LibraryEntry(
  series: Series(id: _series, title: '书签测试系列'),
  publication: const Publication(
    id: PublicationId('c3-volume'),
    seriesId: _series,
    title: '第 1 卷',
  ),
  document: Document(
    id: const DocumentId('c3-book'),
    format: DocumentFormat.cbz,
    pageCount: 2,
  ),
);

class _TestIcons extends SeriesLinkIcons {
  _TestIcons() : super(Directory.systemTemp);

  final pending = Completer<bool>();
  final attempts = <Uri>[];

  @override
  File? cached(Uri uri) => null;

  @override
  Future<bool> fetch(Uri uri) {
    attempts.add(uri);
    return attempts.length == 1 ? pending.future : Future.value(false);
  }
}
