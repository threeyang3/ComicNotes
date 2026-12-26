import 'dart:async';
import 'dart:convert';

import 'package:comicnotes/features/reader/reader_preferences_store.dart';
import 'package:comicnotes/features/settings/app_preferences.dart';
import 'package:comicnotes/features/web_comics/web_comic_screen.dart';
import 'package:comicnotes/features/web_comics/web_comic_store.dart';
import 'package:comicnotes/features/web_comics/web_comic_ui.dart';
import 'package:comicnotes/features/web_comics/web_source_browser.dart';
import 'package:comicnotes/features/web_comics/web_source_session.dart';
import 'package:comicnotes/features/web_comics/web_work_directory.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _title = '月轮与大海的奇妙冒险故事';
const _phone = Size(320, 568);
const _desktop = Size(1440, 856);
const _keyboard = FakeViewPadding(bottom: 315);

class _Store extends WebComicStore {
  _Store() : super(null);
  // Exercise the actual hub route without starting a JavaScript worker.
  @override
  String script(String key) => throw const FormatException('测试脚本');
}

class _Source extends Fake implements WebSourceSession {
  final pending = Completer<Object?>();
  final searches = <String>[];
  @override
  Map get metadata => {'key': 'sample', 'name': '测试书源', 'settings': []};
  @override
  Future<Object?> call(String method, [List args = const []]) async {
    expect(method, 'search');
    searches.add(args.first as String);
    if (searches.length == 2) return pending.future;
    return {
      'more': false,
      'comics': [
        if (searches.length == 1) {'id': 'book', 'title': _title},
      ],
    };
  }
}

Future<void> _show(
  WidgetTester tester,
  Widget page, {
  Size size = _phone,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  if (size == _phone) tester.view.padding = const FakeViewPadding(top: 24);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetPadding);
  addTearDown(tester.view.resetViewInsets);
  await tester.pumpWidget(
    MaterialApp(
      theme: size == _phone ? CNTheme.dark() : CNTheme.light(),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(size == _phone ? 2 : 1)),
        child: child!,
      ),
      home: page,
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  late _Store store;
  late ReaderPreferencesStore prefs;
  setUp(() {
    store = _Store();
    prefs = ReaderPreferencesStore();
    addTearDown(store.close);
    addTearDown(prefs.dispose);
  });

  Widget hub() => WebComicScreen(
    store: store,
    preferences: prefs,
    appPreferences: const AppPreferences(),
  );

  testWidgets('a five-digit page number wraps without obscuring its source', (
    tester,
  ) async {
    store.save({'key': 'local', 'name': '本地书源', 'version': '1'}, 'unused');
    store.remember('local', 'book', '1', _title, '第一话', 'v', 19999);
    await _show(tester, hub());
    expect(find.textContaining('本地书源 · 第一话').hitTestable(), findsOneWidget);
    expect(find.text('第 20000 页').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final size in [_phone, _desktop]) {
    testWidgets('recent works fit without losing progress at $size', (
      tester,
    ) async {
      for (final site in OfficialComicSite.values) {
        store.remember(
          site.sourceKey,
          'work',
          '1',
          _title,
          '第一话 周末的意外客人',
          'v',
          5,
        );
      }
      await _show(tester, hub(), size: size);
      final rows = find.byType(WebComicMediaRow);
      expect(rows.hitTestable(), findsNWidgets(3));
      expect(find.text('第 6 页').hitTestable(), findsNWidgets(3));
      if (size == _desktop) {
        expect(
          tester.getTopLeft(rows.first).dy,
          tester.getTopLeft(rows.last).dy,
        );
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'website search stays reachable over a long list with missing artwork at $size',
      (tester) async {
        const site = OfficialComicSite.copyManga;
        store.cacheHome(
          site.name,
          jsonEncode({
            'url': site.home.toString(),
            'search': '/search',
            'param': 'q',
            'nav': [],
            'sections': [
              {
                'title': '人气作品',
                'items': List.generate(
                  60,
                  (i) => {
                    'url': site.work('book$i').toString(),
                    'title': '$_title$i',
                    'author': '作者',
                    'update': '第 $i 话',
                  },
                ),
              },
            ],
          }),
        );
        await _show(
          tester,
          OfficialComicReader(
            site: site,
            start: site.home,
            store: store,
            preferences: prefs,
            appPreferences: const AppPreferences(),
            onWebViewCreated: (_) =>
                fail('Cached catalog must not start a web view'),
          ),
          size: size,
        );
        expect(
          find.byType(CNPosterCard).evaluate().length,
          inInclusiveRange(1, 59),
        );
        await tester.enterText(find.byType(TextField), '海边');
        await tester.drag(find.byType(ListView), const Offset(0, -1550));
        await tester.pumpAndSettle();
        expect(find.byTooltip('搜索').hitTestable(), findsOneWidget);
        await tester.tap(find.byTooltip('切换到紧凑目录'));
        await tester.pumpAndSettle();
        expect(find.byType(WebComicMediaRow), findsWidgets);
        expect(
          tester.widget<TextField>(find.byType(TextField)).controller!.text,
          '海边',
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'an installed script with a preset id does not inherit empty catalog searches',
    (tester) async {
      store.save({
        'key': 'manga_dex',
        'name': '同名脚本',
        'version': '1',
      }, 'unused');
      await _show(tester, hub(), size: _desktop);
      await tester.tap(find.text('同名脚本'));
      await tester.pumpAndSettle();
      final entry = tester.widget<WebSourceEntry>(find.byType(WebSourceEntry));
      expect(entry.browseCatalog, isFalse);
      expect(find.text('测试脚本'), findsOneWidget);
    },
  );

  testWidgets(
    'search, pending feedback, retry and empty results fit while the keyboard closes',
    (tester) async {
      final source = _Source();
      await _show(
        tester,
        WebSourceBrowser(
          session: source,
          browseCatalog: true,
          store: store,
          preferences: prefs,
          appPreferences: const AppPreferences(),
        ),
      );
      await tester.enterText(find.byType(TextField), '海边');
      tester.view.viewInsets = _keyboard;
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('搜索'));
      await tester.pump();
      expect(
        tester
            .widget<EditableText>(find.byType(EditableText))
            .focusNode
            .hasFocus,
        isFalse,
      );
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      source.pending.completeError(
        const FormatException('书源未能完成请求，请检查网络或更新书源后重试。'),
      );
      await tester.pumpAndSettle();
      expect(find.text('重试').hitTestable(), findsOneWidget);
      await tester.tap(find.text('重试'));
      await tester.pumpAndSettle();
      expect(find.text('没有找到作品'), findsOneWidget);
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      expect(find.text('浏览作品').hitTestable(), findsOneWidget);
      expect(source.searches, ['', '海边', '海边']);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'long directories narrow an existing match set and keep it visible when the keyboard opens late',
    (tester) async {
      int? opened;
      var reads = 0;
      String title(int i) => '第 $i 话 · $_title';
      await _show(
        tester,
        Scaffold(
          appBar: AppBar(title: const Text('作品目录')),
          body: WebWorkDirectory<int>(
            title: _title,
            metadata: '原作者 · 日本 · 完结',
            description: '作品简介' * 25,
            chapters: List.generate(2000, (i) => i),
            current: 1950,
            chapterTitle: (i) {
              reads++;
              return title(i);
            },
            chapterSubtitle: (i) => '分组 · 翻译组',
            progress: '第 1950 话 · 第 6 页',
            onRead: () {},
            onOpen: (value) => opened = value,
          ),
        ),
      );
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -1550));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('定位上次阅读'));
      await tester.pumpAndSettle();
      expect(find.text(title(1950)).hitTestable(), findsOneWidget);
      reads = 0;
      for (final text in ['1', '19', '195', '1950']) {
        await tester.enterText(find.byType(TextField), text);
        await tester.pumpAndSettle();
      }
      expect(reads, lessThan(4500));
      tester.view.viewInsets = _keyboard;
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<EditableText>(find.byType(EditableText))
            .focusNode
            .hasFocus,
        isTrue,
      );
      expect(find.text(title(1950)).hitTestable(), findsOneWidget);
      await tester.tap(find.text(title(1950)));
      expect(opened, 1950);
      await tester.enterText(find.byType(TextField), '195');
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      // The shorter query also matches 195 and 1195.
      expect(find.text('12 / 2000 章'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
