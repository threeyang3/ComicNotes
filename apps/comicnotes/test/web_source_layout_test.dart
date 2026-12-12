import 'package:comicnotes/features/reader/reader_preferences_store.dart';
import 'package:comicnotes/features/settings/app_preferences.dart';
import 'package:comicnotes/features/web_comics/web_source_session.dart';
import 'package:comicnotes/features/web_comics/web_comic_store.dart';
import 'package:comicnotes/features/web_comics/web_source_browser.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _Catalog extends Fake implements WebSourceSession {
  final searches = <String>[];
  @override
  Map get metadata => {'key': 'layout', 'name': '作品', 'settings': []};
  @override
  Future<Object?> call(String method, [List args = const []]) async {
    expect(method, 'search');
    final query = args[0] as String;
    searches.add(query);
    return {
      'more': false,
      'comics': List.generate(
        120,
        (i) => {
          'id': '$i',
          'title': '$query作品 $i',
          'subtitle': '第 $i 話',
          'catalogNote': '連載 · 2026.12.04',
          'cover': 'https://example.org/$i.png',
        },
      ),
    };
  }
}

void main() {
  testWidgets(
    'the catalog uses the window width, builds nearby covers and reuses results across views',
    (tester) async {
      final source = _Catalog();
      final store = WebComicStore(null);
      final prefs = ReaderPreferencesStore();
      addTearDown(store.close);
      addTearDown(prefs.dispose);
      await tester.binding.setSurfaceSize(const Size(1470, 856));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          theme: CNTheme.light(),
          home: WebSourceBrowser(
            session: source,
            browseCatalog: true,
            store: store,
            preferences: prefs,
            appPreferences: const AppPreferences(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      double top(int i) => tester.getTopLeft(find.text('作品 $i')).dy;
      expect(top(3), top(0));
      expect(top(4), greaterThan(top(0)));
      expect(find.text('第 0 話'), findsOneWidget);
      expect(find.text('連載 · 2026.12.04'), findsWidgets);
      expect(find.text('作品 119', skipOffstage: false), findsNothing);
      expect(
        find.byType(Image, skipOffstage: false).evaluate().length,
        lessThan(60),
      );
      await tester.tap(find.byTooltip('切换到封面画廊'));
      await tester.pumpAndSettle();
      expect(find.byType(CNPosterCard), findsWidgets);
      expect(find.text('作品 119', skipOffstage: false), findsNothing);
      expect(source.searches, ['']);
      await tester.enterText(find.byType(TextField), '猫');
      await tester.tap(find.byTooltip('搜索'));
      await tester.pumpAndSettle();
      expect(find.text('猫作品 0'), findsOneWidget);
      expect(find.text('搜索结果'), findsOneWidget);
      await tester.tap(find.text('浏览作品'));
      await tester.pumpAndSettle();
      await tester.binding.setSurfaceSize(const Size(390, 844));
      await tester.pumpAndSettle();
      expect(top(1), top(0));
      await tester.tap(find.byTooltip('切换到紧凑目录'));
      await tester.pumpAndSettle();
      expect(top(1), greaterThan(top(0)));
      expect(source.searches, ['', '猫', '']);
      expect(tester.takeException(), isNull);
    },
  );
}
