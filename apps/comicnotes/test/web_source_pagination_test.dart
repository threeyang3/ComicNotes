import 'dart:async';

import 'package:comicnotes/features/reader/reader_preferences_store.dart';
import 'package:comicnotes/features/settings/app_preferences.dart';
import 'package:comicnotes/features/web_comics/web_comic_store.dart';
import 'package:comicnotes/features/web_comics/web_source_browser.dart';
import 'package:comicnotes/features/web_comics/web_source_session.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _Session extends Fake implements WebSourceSession {
  final searches = <List>[];
  final replies = <Object?>[];
  final updates = <Map>[];
  Completer<void>? settings;
  bool initialized = false;
  int closes = 0;
  @override
  Map get metadata => {
    'key': 'test',
    'name': '作品',
    'settings': [
      {
        'key': 'lang',
        'title': '语言',
        'defaultValue': 'zh',
        'options': [
          {'value': 'zh', 'label': '中文'},
          {'value': 'ja', 'label': '日语'},
        ],
      },
    ],
  };

  @override
  Future<Object?> call(String method, [List args = const []]) async {
    switch (method) {
      case 'settings':
        updates.add(args.single as Map);
        await settings?.future;
        return null;
      case 'init':
        initialized = true;
        return null;
      default:
        expect(method, 'search');
        searches.add(args);
        return replies.removeAt(0);
    }
  }

  @override
  void close() => closes++;
}

Map _book(String id) => {'id': id, 'title': '作品$id', 'subtitle': ''};

void main() {
  late WebComicStore store;
  late ReaderPreferencesStore prefs;
  late _Session session;
  setUp(() {
    store = WebComicStore(null);
    addTearDown(store.close);
    prefs = ReaderPreferencesStore();
    addTearDown(prefs.dispose);
    session = _Session();
    session.replies.add({
      'more': true,
      'next': 0,
      'comics': [_book('A')],
    });
  });
  Future<void> open(WidgetTester tester) => tester.pumpWidget(
    MaterialApp(
      theme: CNTheme.light(),
      home: WebSourceEntry(
        title: '作品',
        openSession: () async => session,
        browseCatalog: true,
        store: store,
        preferences: prefs,
        appPreferences: const AppPreferences(),
      ),
    ),
  );

  testWidgets(
    'a broken page is retried intact and a repeated cursor stops pagination',
    (tester) async {
      session.replies.addAll([
        {
          'more': true,
          'next': 1,
          'comics': [
            _book('B'),
            {'id': 123},
          ],
        },
        {
          'more': true,
          'next': 0,
          'comics': [_book('A'), _book('B'), _book('B')],
        },
      ]);
      await open(tester);
      await tester.pumpAndSettle();
      await tester.tap(find.text('更多结果'));
      await tester.pumpAndSettle();
      expect(find.text('作品B'), findsNothing);
      expect(find.text('书源返回的数据格式无效。'), findsOneWidget);
      await tester.tap(find.text('更多结果'));
      await tester.pumpAndSettle();
      expect(session.searches, [
        ['', 1, null],
        ['', 2, 0],
        ['', 2, 0],
      ]);
      expect(find.text('作品A'), findsOneWidget);
      expect(find.text('作品B'), findsOneWidget);
      expect(find.text('更多结果'), findsNothing);
    },
  );

  testWidgets('filtered pages can advance, but identical JSON cursors stop', (
    tester,
  ) async {
    session.replies.addAll([
      {
        'comics': [],
        'next': {'after': 'a'},
      },
      {
        'comics': [_book('B')],
        'next': {'after': 'a'},
      },
    ]);
    await open(tester);
    await tester.pumpAndSettle();
    for (var i = 0; i < 2; i++) {
      await tester.tap(find.text('更多结果'));
      await tester.pumpAndSettle();
    }
    expect(session.searches.last, [
      '',
      3,
      {'after': 'a'},
    ]);
    expect(find.text('作品B'), findsOneWidget);
    expect(find.text('更多结果'), findsNothing);
  });

  testWidgets('failed searches cannot page through the previous catalog', (
    tester,
  ) async {
    session.replies.add(null);
    await open(tester);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'new');
    await tester.tap(find.byTooltip('搜索'));
    await tester.pumpAndSettle();
    expect(find.text('作品A'), findsNothing);
    expect(find.text('更多结果'), findsNothing);
    expect(find.text('没有找到作品'), findsNothing);
  });

  testWidgets(
    'settings refresh the submitted query and replace obsolete choices',
    (tester) async {
      store.saveSettings('test', {'lang': 'removed'});
      session.replies.add({
        'comics': [_book('B')],
      });
      await open(tester);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '尚未搜索');
      await tester.tap(find.byTooltip('书源设置'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(session.updates.last['lang'], 'zh');
      expect(store.settings('test')['lang'], 'zh');
      expect(session.searches.last, ['', 1, null]);
      expect(find.text('尚未搜索'), findsOneWidget);
    },
  );

  testWidgets(
    'leaving during settings prevents initialization on a closed session',
    (tester) async {
      final gate = session.settings = Completer<void>();
      await open(tester);
      await tester.pump();
      expect(session.updates, hasLength(1));
      await tester.pumpWidget(const SizedBox.shrink());
      gate.complete();
      await tester.pump();
      expect(session.initialized, isFalse);
      expect(session.closes, 1);
    },
  );
}
