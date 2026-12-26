import 'dart:async';

import 'package:comicnotes/features/reader/reader_preferences_store.dart';
import 'package:comicnotes/features/settings/app_preferences.dart';
import 'package:comicnotes/features/web_comics/web_comic_store.dart';
import 'package:comicnotes/features/web_comics/web_source_browser.dart';
import 'package:comicnotes/features/web_comics/web_source_session.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart'
    show CancellationToken;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _Session extends Fake implements WebSourceSession {
  final searches = <List>[];
  final replies = <Object?>[];
  final details = <Object?>[];
  int directoryCalls = 0;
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
      case 'details':
        directoryCalls++;
        return details.removeAt(0);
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

class _Script extends _Session implements SerialWebSourceSession {}

class _Native extends _Session implements CancellableWebCatalogSession {
  final searchTokens = <CancellationToken>[];
  final listingTokens = <CancellationToken>[];
  final resumeRequests = <bool>[];
  final refreshes = <bool>[];

  @override
  Object? get catalogSettings => updates.last['lang'];

  @override
  Future<Map> searchWorks(
    String query,
    int page, {
    Object? cursor,
    CancellationToken? cancellation,
    bool refresh = false,
  }) async {
    searchTokens.add(cancellation!);
    refreshes.add(refresh);
    return await cancellation.wait(call('search', [query, page, cursor]))
        as Map;
  }

  @override
  Future<Map> workDetails(
    String comic, {
    CancellationToken? cancellation,
    bool resuming = false,
  }) async {
    resumeRequests.add(resuming);
    listingTokens.add(cancellation!);
    return await cancellation.wait(call('details', [comic])) as Map;
  }
}

class _Resumable extends _Native implements CancellableWebChapterSession {
  final manifests = <Completer<List<String>>>[];
  final chapterTokens = <CancellationToken>[];
  @override
  Future<List<String>> chapterPages(
    String comic,
    String? episode, {
    CancellationToken? cancellation,
  }) {
    expect((comic, episode), ('A', 'c2'));
    final pending = Completer<List<String>>();
    manifests.add(pending);
    chapterTokens.add(cancellation!);
    return cancellation.wait(pending.future);
  }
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

  for (final stage in ['directory', 'chapter', 'retry']) {
    testWidgets(
      'cold history reuses the directory connection and keeps progress ($stage)',
      (tester) async {
        final native = _Resumable();
        final directory = Completer<Map>();
        native.details.add(directory.future);
        store.remember('test', 'A', 'c2', '作品A', '第二章', 'version', 3);
        await tester.pumpWidget(
          MaterialApp(
            theme: CNTheme.light(),
            home: WebSourceEntry(
              title: '作品',
              openSession: () async => native,
              browseCatalog: true,
              store: store,
              preferences: prefs,
              appPreferences: const AppPreferences(),
              resume: store.history().single,
            ),
          ),
        );
        await tester.pump();
        await tester.pump();
        expect(native.directoryCalls, 1);
        expect(native.resumeRequests, [true]);
        final listing = {
          'chapters': [
            {'id': 'c1', 'title': '第一章'},
            {'id': 'c2', 'title': '第二章'},
          ],
        };
        expect(native.manifests, isEmpty);
        if (stage != 'directory') {
          directory.complete(listing);
          await tester.pump();
          expect(native.manifests, hasLength(1));
        }
        if (stage == 'retry') {
          native.manifests.single.completeError(StateError('offline'));
          await tester.pump();
          expect(tester.takeException(), isNull);
          await tester.pumpAndSettle();
          expect(native.manifests, hasLength(1));
          await tester.tap(find.text('重试'));
          await tester.pump();
          expect(native.manifests, hasLength(2));
          expect(native.directoryCalls, 1);
        }
        await tester.pumpWidget(const SizedBox.shrink());
        expect(native.listingTokens.single.isCancelled, isTrue);
        if (stage == 'directory') {
          directory.complete(listing);
        } else {
          expect(native.chapterTokens.last.isCancelled, isTrue);
          native.manifests.last.complete([]);
        }
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(store.history().single.page, 3);
        expect(native.closes, 1);
      },
    );
  }

  testWidgets('native searches stop obsolete work and popped directories', (
    tester,
  ) async {
    final home = Completer<Object?>(), listing = Completer<Object?>();
    final native = _Native();
    session = native;
    session.replies.addAll([
      home.future,
      {
        'comics': [_book('B')],
      },
    ]);
    session.details.add(listing.future);
    await open(tester);
    await tester.pump();
    await tester.pump();
    expect(native.searchTokens.single.isCancelled, isFalse);
    await tester.enterText(find.byType(TextField), 'B');
    await tester.tap(find.byTooltip('搜索'));
    await tester.pumpAndSettle();
    expect(native.searchTokens.first.isCancelled, isTrue);
    expect(find.text('作品B'), findsOneWidget);
    await tester.tap(find.text('作品B'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(native.listingTokens.single.isCancelled, isFalse);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(native.listingTokens.single.isCancelled, isTrue);
    home.completeError(const FormatException('old search'));
    listing.completeError(const FormatException('old directory'));
    await tester.pumpAndSettle();
    expect(find.text('作品B'), findsOneWidget);
  });

  testWidgets(
    'home reuse restores cursor while refresh and settings fetch again',
    (tester) async {
      final native = _Native();
      session = native;
      session.replies.addAll([
        {
          'comics': [_book('A')],
          'more': true,
          'next': 4,
        },
        {
          'comics': [_book('B')],
        },
        {
          'comics': [_book('C')],
        },
        {
          'comics': [_book('D')],
        },
      ]);
      await open(tester);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'B');
      await tester.tap(find.byTooltip('搜索'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('清除筛选'));
      await tester.pumpAndSettle();
      expect(find.text('作品A'), findsOneWidget);
      expect(session.searches, hasLength(2));
      await tester.tap(find.text('更多结果'));
      await tester.pumpAndSettle();
      expect(session.searches.last, ['', 2, 4]);
      expect(find.text('作品C'), findsOneWidget);
      await tester.tap(find.byTooltip('刷新'));
      await tester.pumpAndSettle();
      expect(find.text('作品D'), findsOneWidget);
      expect(native.refreshes, [false, false, false, true]);
    },
  );

  testWidgets(
    'saving native language during a slow homepage starts a fresh page',
    (tester) async {
      final home = Completer<Object?>();
      final native = _Native();
      session = native;
      session.replies.addAll([
        home.future,
        {
          'comics': [_book('B')],
        },
      ]);
      await open(tester);
      await tester.pump();
      await tester.pump();
      await tester.tap(find.byTooltip('书源设置'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(native.searchTokens.first.isCancelled, isTrue);
      expect(session.updates.last['lang'], 'zh');
      expect(session.searches, [
        ['', 1, null],
        ['', 1, null],
      ]);
      home.complete({
        'comics': [_book('A')],
      });
      await tester.tap(find.byTooltip('书源设置'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(session.searches, hasLength(2));
      expect(find.text('作品B'), findsOneWidget);
    },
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

  testWidgets('a new search wins over a late page and duplicates are ignored', (
    tester,
  ) async {
    final old = Completer<Object?>(), latest = Completer<Object?>();
    session.replies.addAll([old.future, latest.future]);
    await open(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.text('更多结果'));
    await tester.pump();
    await tester.enterText(find.byType(TextField), '星');
    await tester.tap(find.byTooltip('搜索'));
    await tester.pump();
    await tester.tap(find.byTooltip('搜索'));
    await tester.pump();
    expect(session.searches, [
      ['', 1, null],
      ['', 2, 0],
      ['星', 1, null],
    ]);
    latest.complete({
      'comics': [_book('C')],
    });
    await tester.pumpAndSettle();
    old.completeError(const FormatException('过时的错误'));
    await tester.pumpAndSettle();
    expect(find.text('作品C'), findsOneWidget);
    expect(find.text('作品A'), findsNothing);
    expect(find.text('过时的错误'), findsNothing);
    expect(find.text('更多结果'), findsNothing);
  });

  testWidgets(
    'retry retains the submitted search and refresh keeps previous results',
    (tester) async {
      session.replies.addAll([
        null,
        {
          'comics': [_book('B')],
        },
      ]);
      await open(tester);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('刷新'));
      await tester.pumpAndSettle();
      expect(find.text('作品A'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '未提交');
      await tester.tap(find.text('重试'));
      await tester.pumpAndSettle();
      expect(find.text('作品B'), findsOneWidget);
      expect(find.text('作品A'), findsNothing);
      expect(session.searches.last, ['', 1, null]);
      await tester.tap(find.byTooltip('清除筛选'));
      await tester.pump();
      expect(find.text('未提交'), findsNothing);
    },
  );

  testWidgets(
    'directories reopen locally, refresh in place and expire on settings change',
    (tester) async {
      Map chapter(String label) => {
        'chapters': [
          {'title': label, 'id': 'id'},
        ],
      };
      session.details.addAll([
        chapter('第一话'),
        null,
        chapter('第二话'),
        chapter('第三话'),
      ]);
      await open(tester);
      await tester.pumpAndSettle();
      Future<void> visit() async {
        await tester.tap(find.text('作品A'));
        await tester.pumpAndSettle();
      }

      Future<void> back() async {
        await tester.pageBack();
        await tester.pumpAndSettle();
      }

      await visit();
      await back();
      await visit();
      expect(session.directoryCalls, 1);
      await tester.tap(find.byTooltip('刷新'));
      await tester.pumpAndSettle();
      expect(find.text('第一话'), findsOneWidget);
      await tester.tap(find.text('重试'));
      await tester.pumpAndSettle();
      expect(find.text('第二话'), findsOneWidget);
      await back();
      session.replies.add({
        'comics': [_book('A')],
      });
      await tester.tap(find.byTooltip('书源设置'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      await visit();
      expect(session.directoryCalls, 4);
      expect(find.text('第三话'), findsOneWidget);
    },
  );

  testWidgets('typing a title supersedes a slow native homepage', (
    tester,
  ) async {
    final home = Completer<Object?>();
    session.replies
      ..clear()
      ..add(home.future)
      ..add({
        'comics': [_book('B')],
      });
    await open(tester);
    await tester.pump();
    await tester.pump();
    await tester.enterText(find.byType(TextField), 'B');
    await tester.tap(find.byTooltip('搜索'));
    await tester.pumpAndSettle();
    expect(session.searches, [
      ['', 1, null],
      ['B', 1, null],
    ]);
    expect(find.text('作品B'), findsOneWidget);
    home.complete({
      'comics': [_book('A')],
    });
    await tester.pumpAndSettle();
    expect(find.text('作品B'), findsOneWidget);
    expect(find.text('作品A'), findsNothing);
  });

  testWidgets('serial script dispatches only the latest queued query', (
    tester,
  ) async {
    final slow = Completer<Object?>();
    session = _Script();
    session.replies.addAll([
      slow.future,
      {
        'comics': [_book('B')],
      },
    ]);
    await open(tester);
    await tester.pump();
    await tester.pump();
    for (final query in ['猫', '星', '星海']) {
      await tester.enterText(find.byType(TextField), query);
      await tester.tap(find.byTooltip('搜索'));
      await tester.pump();
    }
    expect(session.searches, [
      ['', 1, null],
    ]);
    slow.complete({
      'comics': [_book('A')],
    });
    await tester.pumpAndSettle();
    expect(session.searches, [
      ['', 1, null],
      ['星海', 1, null],
    ]);
    expect(find.text('作品B'), findsOneWidget);
    expect(find.text('作品A'), findsNothing);
  });
}
