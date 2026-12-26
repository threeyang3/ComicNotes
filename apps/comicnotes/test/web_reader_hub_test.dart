import 'package:comicnotes/features/reader/reader_preferences_store.dart';
import 'package:comicnotes/features/settings/app_preferences.dart';
import 'package:comicnotes/features/web_comics/web_comic_store.dart';
import 'package:comicnotes/features/web_comics/web_comic_screen.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late WebComicStore store;
  setUp(() {
    store = WebComicStore(null);
    addTearDown(store.close);
    final same = DateTime.utc(2026);
    for (final source in ['manga_dex', 'website:baozi', 'removed']) {
      for (int i = 0; i < 48; i++) {
        store.remember(
          source,
          'work',
          '$i',
          '星海 $source',
          '话 $i',
          'v',
          i,
          seenAt: same,
        );
      }
    }
  });
  test(
    'continue uses the latest episode per source and work even across history pages',
    () {
      final recent = store.continueReading(['manga_dex', 'website:baozi']);
      expect(recent.map((e) => e.source), ['website:baozi', 'manga_dex']);
      expect(recent.map((e) => e.episode), ['47', '47']);
      expect(store.continueReading([]), isEmpty);
      final page = store.history(query: '话 1', limit: 11);
      expect(page, hasLength(11));
      expect(
        store.history(query: '话 1', before: page.last).first.source,
        'website:baozi',
      );
      expect(store.history(query: '%', source: 'removed'), isEmpty);
      expect(store.history(query: 'DE X'), isEmpty);
      expect(
        store.history(query: 'DEX', source: 'manga_dex', limit: 100),
        hasLength(48),
      );
    },
  );
  testWidgets(
    'phone hub, full history and favorites can be searched without opening a website',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 740);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final prefs = ReaderPreferencesStore();
      addTearDown(prefs.dispose);
      for (var i = 0; i < 60; i++) {
        store.favorites.save(
          WebFavorite(
            source: 'manga_dex',
            sourceName: 'MangaDex',
            comic: 'work$i',
            title: '收藏 $i',
          ),
        );
      }
      await tester.pumpWidget(
        MaterialApp(
          theme: CNTheme.dark(),
          home: WebComicScreen(
            store: store,
            preferences: prefs,
            appPreferences: const AppPreferences(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('星海 manga_dex'), findsOneWidget);
      expect(find.text('星海 website:baozi'), findsOneWidget);
      expect(find.text('星海 removed'), findsNothing);
      expect(find.textContaining('第 48 页'), findsNWidgets(2));
      expect(find.byTooltip('导入书源'), findsOneWidget);
      Future<void> search(String keyword) async {
        await tester.enterText(find.byType(TextField), keyword);
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pumpAndSettle();
      }

      await tester.tap(find.byTooltip('阅读历史'));
      await tester.pumpAndSettle();
      await search('话 0');
      expect(find.textContaining('需重新导入书源'), findsOneWidget);
      expect(find.text('星海 manga_dex'), findsOneWidget);
      await search('不存在');
      expect(find.text('没有找到相关作品'), findsOneWidget);
      await tester.tap(find.byTooltip('清除筛选'));
      await tester.pumpAndSettle();
      expect(find.textContaining('话 47'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.text('在线收藏'));
      await tester.pumpAndSettle();
      await search('收藏 0');
      expect(find.widgetWithText(CNMediaRow, '收藏 0'), findsOneWidget);
      await search('mangadex');
      expect(find.text('收藏 59'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
