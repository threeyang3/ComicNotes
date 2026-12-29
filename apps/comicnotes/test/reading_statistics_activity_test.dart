import 'dart:ui' show SemanticsAction;

import 'package:comicnotes/features/reading_stats/reading_statistics_page.dart';
import 'package:comicnotes/features/reading_stats/reading_statistics_store.dart';
import 'package:comicnotes_core/comicnotes_core.dart' show SeriesId;
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

const _minute = 60000;
const _volumeA = ReadingActivityTarget(
  documentId: 'file-a',
  publicationId: 'volume-a',
  seriesId: 'series-a',
  documentTitle: '第一卷',
  seriesTitle: '系列甲',
);
const _editionA = ReadingActivityTarget(
  documentId: 'scan-a',
  publicationId: 'volume-a',
  seriesId: 'series-a',
  documentTitle: '第一卷·修订',
  seriesTitle: '系列甲',
);
const _volumeB = ReadingActivityTarget(
  documentId: 'file-b',
  publicationId: 'volume-b',
  seriesId: 'series-a',
  documentTitle: '第二卷',
  seriesTitle: '系列甲',
);
const _other = ReadingActivityTarget(
  documentId: 'file-other',
  publicationId: 'volume-other',
  seriesId: 'series-other',
  documentTitle: '番外篇',
  seriesTitle: '系列乙',
);

ReadingTimeSession _session(
  String id,
  DateTime day,
  int minutes, {
  ReadingActivityTarget target = _volumeA,
}) => ReadingTimeSession(
  id: id,
  localDay: readingLocalDay(day),
  target: target,
  startedAt: day,
  updatedAt: day.add(Duration(minutes: minutes)),
  elapsedMilliseconds: minutes * _minute,
);

Finder _verticalScroll() => find.byWidgetPredicate(
  (widget) =>
      widget is Scrollable && widget.axisDirection == AxisDirection.down,
);

Future<void> _openActivity(WidgetTester tester) => tester.scrollUntilVisible(
  find.byKey(const ValueKey('reading-year-activity')),
  180,
  scrollable: _verticalScroll(),
);

Future<void> _tapDay(WidgetTester tester, String day) async {
  final target = find.byKey(ValueKey('reading-activity-day-$day'));
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  for (final persistent in [false, true]) {
    test(
      'year activity and daily volume identity (${persistent ? 'SQLite' : 'memory'})',
      () {
        final db = persistent ? sqlite3.openInMemory() : null;
        if (db != null) {
          migrateComicNotesDatabase(db);
          addTearDown(db.dispose);
        }
        final store = ReadingStatisticsStore(db);
        addTearDown(store.dispose);
        final day = DateTime(2024, 2, 29, 12);
        store.save(_session('checkpoint', day, 10));
        store.save(_session('checkpoint', day, 15));
        store.save(_session('checkpoint', day, 10));
        store.save(
          _session('edition', DateTime(2024, 2, 29, 13), 20, target: _editionA),
        );
        store.save(_session('second-volume', day, 12, target: _volumeB));
        store.save(_session('other-series', day, 40, target: _other));
        store.save(_session('previous-year', DateTime(2023, 12, 31), 9));
        store.save(_session('last-day', DateTime(2024, 12, 31), 5));
        store.save(_session('next-year', DateTime(2025, 1, 1), 7));

        final year = store.dailyBuckets(2024);
        expect(year, hasLength(366));
        expect(year.first.key, '2024-01-01');
        expect(year.first.milliseconds, 0);
        expect(year[59].key, '2024-02-29');
        expect(year[59].milliseconds, 87 * _minute);
        expect(year[60].key, '2024-03-01');
        expect(year.last.key, '2024-12-31');
        expect(year.last.milliseconds, 5 * _minute);
        expect(
          year.fold(0, (sum, item) => sum + item.milliseconds),
          92 * _minute,
        );
        expect(store.dailyBuckets(2023), hasLength(365));
        expect(store.dailyBuckets(2023).last.milliseconds, 9 * _minute);
        expect(store.dailyBuckets(2025).first.milliseconds, 7 * _minute);
        expect(
          store.dailyBuckets(2024, seriesId: 'series-a')[59].milliseconds,
          47 * _minute,
        );
        expect(
          store
              .dailyBuckets(2024, seriesId: 'missing')
              .every((item) => item.milliseconds == 0),
          isTrue,
        );

        final volumes = store.volumesForDay(day);
        expect(volumes.map((item) => item.publicationId), [
          'volume-other',
          'volume-a',
          'volume-b',
        ]);
        expect(
          volumes.map((item) => item.milliseconds),
          [40, 35, 12].map((value) => value * _minute),
        );
        expect(volumes[1].title, '第一卷·修订');
        final series = store.volumesForDay(day, seriesId: 'series-a');
        expect(series, hasLength(2));
        expect(series.every((item) => item.seriesId == 'series-a'), isTrue);
        expect(store.volumesForDay(DateTime(2024, 3, 1)), isEmpty);
        expect(store.volumesForDay(day, seriesId: 'missing'), isEmpty);
      },
    );
  }

  test(
    'year highlights use visible days through today, including leap day',
    () {
      final db = sqlite3.openInMemory();
      migrateComicNotesDatabase(db);
      addTearDown(db.dispose);
      final store = ReadingStatisticsStore(db)
        ..save(_session('before', DateTime(2023, 12, 31), 180))
        ..save(_session('start', DateTime(2024, 2, 28), 10))
        ..save(_session('leap', DateTime(2024, 2, 29), 20))
        ..save(
          _session('same-day', DateTime(2024, 2, 29), 10, target: _volumeB),
        )
        ..save(_session('march', DateTime(2024, 3, 1), 30))
        ..save(_session('excluded', DateTime(2024, 3, 2), 120, target: _other))
        ..save(_session('today', DateTime(2024, 3, 3), 10))
        ..save(_session('future', DateTime(2024, 3, 4), 190));
      addTearDown(store.dispose);
      final today = DateTime(2024, 3, 3);
      final days = store.dailyBuckets(
        2024,
        visibility: ReadingStatisticsVisibility(
          excludedSeries: {const SeriesId('series-other')},
        ),
      );
      final highlights = readingYearHighlights(days, today);
      expect(highlights.activeDays, 4);
      expect(highlights.longestStreak, 3);
      expect(highlights.averageMilliseconds, 20 * _minute);
      expect(highlights.peak?.key, '2024-02-29');
      final hidden = readingYearHighlights(
        store.dailyBuckets(
          2024,
          visibility: const ReadingStatisticsVisibility(hideAll: true),
        ),
        today,
      );
      expect(hidden, (
        activeDays: 0,
        longestStreak: 0,
        averageMilliseconds: 0,
        peak: null,
      ));
    },
  );

  testWidgets('statistics bars allow screen readers to open past days only', (
    tester,
  ) async {
    final now = DateTime(2026, 11, 9);
    final store = _ObservedStore()..save(_session('today', now, 7));
    addTearDown(store.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: ReadingStatisticsPage(store: store, now: now),
      ),
    );
    await tester.pumpAndSettle();
    final today = find.byKey(const ValueKey('statistics-bar-2026-11-09'));
    final tomorrow = find.byKey(const ValueKey('statistics-bar-2026-11-10'));
    await tester.ensureVisible(today);
    await tester.pumpAndSettle();
    expect(
      tester
          .getSemantics(tomorrow)
          .getSemanticsData()
          .hasAction(SemanticsAction.tap),
      isFalse,
    );
    final bar = tester.getSemantics(today);
    final data = bar.getSemanticsData();
    expect(data.label, '2026-11-09，阅读7 分钟');
    expect(data.hasAction(SemanticsAction.tap), isTrue);
    tester.semantics.tap(
      find.semantics.byPredicate((node) => node.id == bar.id),
    );
    await tester.pumpAndSettle();
    expect(find.text('2026-11-09 · 阅读明细'), findsOneWidget);
    expect(store.dayQueries, 1);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'year, month and day bars drill down and the summary returns to today',
    (tester) async {
      tester.view.physicalSize = const Size(390, 740);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final store = _ObservedStore()
        ..save(_session('first', DateTime(2024, 2, 29), 10))
        ..save(_session('other', DateTime(2024, 2, 29), 25, target: _other))
        ..save(_session('today', DateTime(2026, 9, 3), 5));
      addTearDown(store.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: ReadingStatisticsPage(
            store: store,
            initialPeriod: ReadingStatisticsPeriod.all,
            now: DateTime(2026, 9, 3),
            seriesId: 'series-a',
            seriesTitle: '系列甲',
          ),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> tap(String key) async {
        final target = find.byKey(ValueKey(key));
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      await tap('statistics-bar-2024');
      expect(find.text('2024 年'), findsWidgets);
      await tap('statistics-bar-2024-02');
      expect(find.text('2024 年 2 月'), findsOneWidget);
      expect(store.dayQueries, 0);
      await tap('statistics-bar-2024-02-29');
      expect(find.text('当天阅读 10 分钟 · 1 卷'), findsOneWidget);
      expect(find.text('系列乙'), findsNothing);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tap('reading-metric-day');
      expect(find.text('2026 年 9 月 3 日'), findsOneWidget);
      expect(find.text('第一卷'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('annual highlights and peak detail stay in the selected year', (
    tester,
  ) async {
    final store = _ObservedStore()
      ..save(_session('first', DateTime(2024, 2, 28), 10))
      ..save(_session('leap', DateTime(2024, 2, 29), 20))
      ..save(_session('other', DateTime(2024, 3, 1), 25, target: _other));
    addTearDown(store.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: ReadingStatisticsPage(
          store: store,
          now: DateTime(2025, 1, 2),
          seriesId: 'series-a',
          seriesTitle: '系列甲',
        ),
      ),
    );
    await tester.pumpAndSettle();
    await _openActivity(tester);
    expect(find.text('这一年暂无阅读记录。'), findsOneWidget);
    final previous = find.byTooltip('上一活动年');
    await tester.ensureVisible(previous);
    await tester.tap(previous);
    await tester.pumpAndSettle();
    expect(find.text('共阅读 2 天'), findsOneWidget);
    expect(find.text('最长连续阅读 2 天'), findsOneWidget);
    expect(find.text('阅读日平均 15 分钟'), findsOneWidget);
    expect(store.dayQueries, 0);
    final peak = find.byKey(const ValueKey('reading-year-peak'));
    await tester.ensureVisible(peak);
    await tester.pumpAndSettle();
    await tester.tap(peak);
    await tester.pumpAndSettle();
    expect(find.text('2024-02-29 · 阅读明细'), findsOneWidget);
    expect(find.text('当天阅读 20 分钟 · 1 卷'), findsOneWidget);
    expect(store.dayQueries, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('moving to the current week cannot select a future day', (
    tester,
  ) async {
    final store = ReadingStatisticsStore();
    addTearDown(store.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: ReadingStatisticsPage(
          store: store,
          initialAnchor: DateTime(2026, 11, 8),
          now: DateTime(2026, 11, 9),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('下一周'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('日').first);
    await tester.pumpAndSettle();
    expect(find.text('2026 年 11 月 9 日'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'heatmap dates open lazy daily detail, combine editions, and handle empty days',
    (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final store = _ObservedStore()
        ..save(_session('first', DateTime(2024, 2, 29, 12), 10))
        ..save(
          _session('scan', DateTime(2024, 2, 29, 13), 20, target: _editionA),
        )
        ..save(_session('other', DateTime(2024, 2, 29), 5, target: _other));
      addTearDown(store.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: ReadingStatisticsPage(store: store, now: DateTime(2024, 3, 1)),
        ),
      );
      await tester.pumpAndSettle();
      expect(store.dayQueries, 0);
      await _openActivity(tester);
      expect(store.dayQueries, 0);
      expect(
        find.byKey(const ValueKey('reading-activity-day-2024-02-29')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);

      await _tapDay(tester, '2024-02-29');
      expect(find.text('2024-02-29 · 阅读明细'), findsOneWidget);
      expect(find.text('当天阅读 35 分钟 · 2 卷'), findsOneWidget);
      expect(find.text('系列甲'), findsOneWidget);
      expect(find.text('系列乙'), findsOneWidget);
      expect(find.text('第一卷·修订'), findsOneWidget);
      expect(find.text('第一卷'), findsNothing);
      expect(store.dayQueries, 1);
      expect(tester.takeException(), isNull);

      await tester.pageBack();
      await tester.pumpAndSettle();
      await _tapDay(tester, '2024-02-28');
      expect(find.text('这一天没有阅读记录。'), findsOneWidget);
      expect(store.dayQueries, 2);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await _tapDay(tester, '2024-03-02');
      expect(find.text('2024-03-02 · 阅读明细'), findsNothing);
      expect(store.dayQueries, 2);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('annual navigation fits a narrow window with large text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final store = ReadingStatisticsStore()
      ..save(_session('long', DateTime(2026, 11, 9), 226))
      ..save(_session('older', DateTime(2025, 11, 9), 20));
    addTearDown(store.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: ReadingStatisticsPage(store: store, now: DateTime(2026, 11, 9)),
      ),
    );
    await tester.pumpAndSettle();
    await _openActivity(tester);
    final previous = find.byTooltip('上一活动年');
    await tester.ensureVisible(previous);
    await tester.pumpAndSettle();
    expect(previous.hitTestable(), findsOneWidget);
    await tester.tap(previous);
    await tester.pumpAndSettle();
    expect(find.text('2025 年'), findsOneWidget);
    expect(find.text('阅读最久的一天 · 2025-11-09 · 20 分钟'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'series activity keeps its scope across year navigation and dates',
    (tester) async {
      final store = ReadingStatisticsStore()
        ..save(_session('first', DateTime(2024, 2, 29), 12))
        ..save(_session('other', DateTime(2024, 2, 29), 40, target: _other));
      addTearDown(store.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: ReadingStatisticsPage(
            store: store,
            seriesId: 'series-a',
            seriesTitle: '系列甲',
            now: DateTime(2025, 1, 1),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await _openActivity(tester);
      expect(
        find.byKey(const ValueKey('reading-activity-day-2025-02-29')),
        findsNothing,
      );
      await tester.ensureVisible(find.byTooltip('上一活动年'));
      await tester.tap(find.byTooltip('上一活动年'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('reading-activity-day-2024-02-29')),
        findsOneWidget,
      );
      await _tapDay(tester, '2024-02-29');
      expect(find.text('当天阅读 12 分钟 · 1 卷'), findsOneWidget);
      expect(find.text('系列甲'), findsOneWidget);
      expect(find.text('第一卷'), findsOneWidget);
      expect(find.text('系列乙'), findsNothing);
      expect(find.text('番外篇'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'statistics help and macOS day navigation preserve the reading session',
    (tester) async {
      final previousToolbar = CNCompactWindowToolbar.available;
      CNCompactWindowToolbar.available = true;
      addTearDown(() => CNCompactWindowToolbar.available = previousToolbar);
      final now = DateTime(2026, 11, 9);
      final store = _ObservedStore()..save(_session('today', now, 7));
      addTearDown(store.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(platform: TargetPlatform.macOS),
          home: ReadingStatisticsPage(store: store, now: now),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('连续 5 分钟无操作'), findsNothing);
      await tester.tap(find.byTooltip('统计说明'));
      await tester.pumpAndSettle();
      expect(find.textContaining('连续 5 分钟无操作'), findsOneWidget);
      await tester.tap(find.text('知道了'));
      await tester.pumpAndSettle();
      final bar = find.byKey(const ValueKey('statistics-bar-2026-11-09'));
      await tester.ensureVisible(bar);
      await tester.tap(bar);
      await tester.pumpAndSettle();
      expect(find.text('2026-11-09 · 阅读明细'), findsOneWidget);
      expect(find.text('当天阅读 7 分钟 · 1 卷'), findsOneWidget);
      final back = find.byTooltip('Back');
      expect(tester.getRect(back).left, greaterThanOrEqualTo(80));
      await tester.pump(const Duration(minutes: 1));
      expect(store.totalMilliseconds(), 7 * _minute);
      expect(store.dayQueries, 1);
      expect(tester.takeException(), isNull);
      await tester.tap(back);
      await tester.pumpAndSettle();
      expect(find.text('阅读统计'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );
}

class _ObservedStore extends ReadingStatisticsStore {
  int dayQueries = 0;

  @override
  List<ReadingVolumeTime> volumesForDay(
    DateTime day, {
    String? seriesId,
    ReadingStatisticsVisibility visibility =
        const ReadingStatisticsVisibility(),
  }) {
    dayQueries++;
    return super.volumesForDay(day, seriesId: seriesId, visibility: visibility);
  }
}
