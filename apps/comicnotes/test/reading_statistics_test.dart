import 'dart:io';

import 'package:comicnotes/features/reading_stats/reading_activity_scope.dart';
import 'package:comicnotes/features/reading_stats/reading_statistics_page.dart';
import 'package:comicnotes/features/reading_stats/reading_statistics_store.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

const _minute = 60000;
const _target = ReadingActivityTarget(
  documentId: 'volume-a',
  publicationId: 'publication-a',
  seriesId: 'series-a',
  documentTitle: '第一卷',
  seriesTitle: '系列甲',
);
const _other = ReadingActivityTarget(
  documentId: 'volume-b',
  publicationId: 'publication-b',
  seriesId: 'series-b',
  documentTitle: '第二卷',
  seriesTitle: '系列乙',
);

ReadingTimeSession _session(
  String id,
  DateTime day,
  int minutes, {
  ReadingActivityTarget target = _target,
}) => ReadingTimeSession(
  id: id,
  localDay: readingLocalDay(day),
  target: target,
  startedAt: day,
  updatedAt: day.add(Duration(minutes: minutes)),
  elapsedMilliseconds: minutes * _minute,
);

void main() {
  for (final persistent in [false, true]) {
    test(
      'calendar summaries and cumulative checkpoints (${persistent ? 'SQLite' : 'memory'})',
      () {
        final db = persistent ? sqlite3.openInMemory() : null;
        if (db != null) {
          migrateComicNotesDatabase(db);
          addTearDown(db.dispose);
        }
        final store = ReadingStatisticsStore(db);
        addTearDown(store.dispose);
        final now = DateTime(2026, 11, 9, 12);
        store.save(_session('current', now, 1));
        store.save(_session('current', now, 2));
        store.save(_session('current', now, 2));
        store.save(_session('current', now, 1));
        store.save(_session('second-session', now, 3));
        store.save(_session('sunday', DateTime(2026, 11, 8), 7));
        store.save(
          _session('october', DateTime(2026, 10, 31), 11, target: _other),
        );
        store.save(_session('previous-year', DateTime(2025, 12, 31), 13));
        final summary = store.summary(now: now);
        expect([
          summary.today,
          summary.week,
          summary.month,
          summary.year,
          summary.total,
        ], [5, 5, 12, 23, 36].map((value) => value * _minute));
        final series = store.summary(now: now, seriesId: 'series-a');
        expect([
          series.today,
          series.week,
          series.month,
          series.year,
          series.total,
        ], [5, 5, 12, 12, 25].map((value) => value * _minute));
        expect(store.summary(now: now, seriesId: 'missing').total, 0);
        final day = store.buckets(ReadingStatisticsPeriod.day, now);
        expect(day, hasLength(1));
        expect(day.single.key, '2026-11-09');
        expect(day.single.milliseconds, 5 * _minute);
        expect(
          store
              .buckets(ReadingStatisticsPeriod.day, now, seriesId: 'series-b')
              .single
              .milliseconds,
          0,
        );
        final week = store.buckets(ReadingStatisticsPeriod.week, now);
        expect(week, hasLength(7));
        expect(week.first.key, '2026-11-09');
        expect(week.first.milliseconds, 5 * _minute);
        expect(week.last.milliseconds, 0);
        final month = store.buckets(ReadingStatisticsPeriod.month, now);
        expect(month, hasLength(30));
        expect(month[7].milliseconds, 7 * _minute);
        final year = store.buckets(ReadingStatisticsPeriod.year, now);
        expect(year, hasLength(12));
        expect(year[9].milliseconds, 11 * _minute);
        expect(year[10].milliseconds, 12 * _minute);
        final all = store.buckets(ReadingStatisticsPeriod.all, now);
        expect(all.map((item) => item.key), ['2025', '2026']);
        expect(all.map((item) => item.milliseconds), [
          13 * _minute,
          23 * _minute,
        ]);
        expect(store.seriesTotals().map((item) => item.seriesId), [
          'series-a',
          'series-b',
        ]);
        expect(
          store
              .seriesTotals(
                from: DateTime(2026, 11),
                before: DateTime(2026, 12),
              )
              .single
              .milliseconds,
          12 * _minute,
        );
        expect(store.totalMilliseconds(seriesId: 'series-a'), 25 * _minute);
      },
    );
  }

  test('time history survives restart without a remaining library file', () {
    final temporary = Directory.systemTemp.createTempSync(
      'reading-statistics-',
    );
    addTearDown(() => temporary.deleteSync(recursive: true));
    final file = '${temporary.path}/history.sqlite';
    final db = sqlite3.open(file);
    migrateComicNotesDatabase(db);
    final store = ReadingStatisticsStore(db);
    store.save(_session('stable-session', DateTime(2026, 11, 9), 4));
    expect(
      db.select('SELECT COUNT(*) AS count FROM documents').single['count'],
      0,
    );
    store.dispose();
    db.dispose();
    final reopened = sqlite3.open(file);
    addTearDown(reopened.dispose);
    migrateComicNotesDatabase(reopened);
    final restored = ReadingStatisticsStore(reopened);
    addTearDown(restored.dispose);
    expect(restored.totalMilliseconds(), 4 * _minute);
    expect(restored.seriesTotals().single.title, '系列甲');
    expect(reopened.select('PRAGMA foreign_key_check'), isEmpty);
  });

  test('only an actual frame and an enabled reading surface start timing', () {
    final clock = _Clock(DateTime(2026, 11, 9, 12));
    final store = ReadingStatisticsStore();
    addTearDown(store.dispose);
    final tracker = _tracker(store, clock)..setReadingEnabled(false);
    addTearDown(tracker.dispose);
    clock.advance(const Duration(seconds: 20));
    tracker.checkpoint();
    tracker.markFrameReady();
    clock.advance(const Duration(seconds: 20));
    tracker.checkpoint();
    expect(store.totalMilliseconds(), 0);
    tracker.setReadingEnabled(true);
    clock.advance(const Duration(seconds: 20));
    tracker.checkpoint();
    expect(store.totalMilliseconds(), 20000);
    for (final pause in <void Function(bool)>[
      (value) => tracker.setForeground(!value),
      (value) => tracker.setRouteVisible(!value),
      tracker.setReaderPaused,
      tracker.setLoading,
    ]) {
      pause(true);
      clock.advance(const Duration(seconds: 30));
      tracker.interaction();
      tracker.checkpoint();
      expect(store.totalMilliseconds(), 20000);
      pause(false);
    }
    clock.advance(const Duration(seconds: 10));
    tracker.dispose();
    expect(store.totalMilliseconds(), 30000);
    tracker.dispose();
    expect(store.totalMilliseconds(), 30000);
  });

  testWidgets(
    'comic pauses defer writes until checkpoint, background or disposal',
    (tester) async {
      final db = sqlite3.openInMemory();
      addTearDown(db.dispose);
      final journal = SqlitePersonalDataStore(db);
      addTearDown(journal.dispose);
      final store = ReadingStatisticsStore(db, journal);
      addTearDown(store.dispose);
      final clock = _Clock(DateTime(2026, 11, 9, 12));
      final updates = db.updatesSync.where(
        (update) => update.tableName == 'reading_time_sessions',
      );
      var checkpoints = 0;
      final subscription = updates.listen((_) => checkpoints++);
      addTearDown(subscription.cancel);
      late ReadingActivityTracker tracker;
      await tester.pumpWidget(
        MaterialApp(
          home: ReadingActivityScope(
            store: store,
            target: _target,
            trackerFactory: (changed) =>
                tracker = _tracker(store, clock, changed: changed),
            builder: (_, _) => const SizedBox.shrink(),
          ),
        ),
      );
      Future<void> step(int seconds) async {
        final duration = Duration(seconds: seconds);
        clock.advance(duration);
        await tester.pump(duration);
      }

      tracker.markFrameReady();
      for (var i = 0; i < 9; i++) {
        await step(2);
        tracker.setComicReaderPaused(true);
        expect(tracker.isCounting, isFalse);
        expect(checkpoints, 0);
        await step(1);
        tracker.setComicReaderPaused(false);
        expect(tracker.isCounting, isTrue);
      }
      expect(store.totalMilliseconds(), 0);
      await step(1);
      tracker.setComicReaderPaused(true);
      await step(2);
      // The original deadline still lands while the reader is paused.
      expect(checkpoints, 1);
      expect(store.totalMilliseconds(), 19000);

      tracker.setComicReaderPaused(false);
      await step(4);
      tracker.setComicReaderPaused(true);
      expect(checkpoints, 1);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      expect(checkpoints, 2);
      expect(store.totalMilliseconds(), 23000);
      await step(30);
      expect(checkpoints, 2);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await step(2);
      tracker.setComicReaderPaused(false);
      await step(3);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(checkpoints, 3);
      expect(store.totalMilliseconds(), 26000);
      final version = journal
          .allVersions(kind: ReadingStatisticsStore.syncKind)
          .single;
      expect(version.value!['elapsedMilliseconds'], 26000);
    },
  );

  test(
    'idle time stops at five minutes and deliberate activity resumes it',
    () {
      final clock = _Clock(DateTime(2026, 11, 9, 12));
      final store = ReadingStatisticsStore();
      addTearDown(store.dispose);
      final tracker = _tracker(store, clock)..markFrameReady();
      addTearDown(tracker.dispose);
      for (var i = 0; i < 12; i++) {
        clock.advance(const Duration(seconds: 30));
        tracker.checkpoint();
      }
      expect(store.totalMilliseconds(), 5 * _minute);
      expect(tracker.isCounting, isFalse);
      tracker.interaction();
      clock.advance(const Duration(seconds: 15));
      tracker.checkpoint();
      expect(store.totalMilliseconds(), 5 * _minute + 15000);
    },
  );

  test(
    'midnight splits the session into local days and Monday starts a new week',
    () {
      final clock = _Clock(DateTime(2026, 11, 8, 23, 59, 45));
      final store = ReadingStatisticsStore();
      addTearDown(store.dispose);
      final tracker = _tracker(store, clock)..markFrameReady();
      addTearDown(tracker.dispose);
      clock.advance(const Duration(seconds: 30));
      tracker.checkpoint();
      final today = store.summary(now: clock.wall);
      expect(today.today, 15000);
      expect(today.week, 15000);
      expect(today.month, 30000);
      final previous = store.summary(now: DateTime(2026, 11, 8));
      expect(previous.today, 15000);
      expect(previous.week, 15000);
      expect(
        store
            .buckets(ReadingStatisticsPeriod.day, clock.wall)
            .single
            .milliseconds,
        15000,
      );
      expect(
        store
            .buckets(ReadingStatisticsPeriod.day, DateTime(2026, 11, 8))
            .single
            .milliseconds,
        15000,
      );
    },
  );

  test(
    'clock changes and an unobserved sleep never become extra reading time',
    () {
      final clock = _Clock(DateTime(2026, 11, 9, 12));
      final store = ReadingStatisticsStore();
      addTearDown(store.dispose);
      final tracker = _tracker(store, clock)..markFrameReady();
      addTearDown(tracker.dispose);
      clock.advance(const Duration(seconds: 30));
      tracker.checkpoint();
      clock.wall = clock.wall.subtract(const Duration(hours: 1));
      clock.advance(const Duration(seconds: 30));
      tracker.checkpoint();
      expect(store.totalMilliseconds(), _minute);
      clock.wall = clock.wall.add(const Duration(days: 1));
      tracker.checkpoint();
      expect(store.totalMilliseconds(), _minute);
      tracker.interaction();
      clock.advance(const Duration(hours: 2));
      tracker.checkpoint();
      expect(store.totalMilliseconds(), _minute);
      expect(tracker.isCounting, isFalse);
      tracker.interaction();
      clock.advance(const Duration(seconds: 20));
      tracker.dispose();
      expect(store.totalMilliseconds(), _minute + 20000);
    },
  );

  test(
    'a failed checkpoint retries the cumulative value without double counting',
    () {
      final clock = _Clock(DateTime(2026, 11, 9, 12));
      final store = _FailOnceStore();
      addTearDown(store.dispose);
      final tracker = _tracker(store, clock)..markFrameReady();
      addTearDown(tracker.dispose);
      clock.advance(const Duration(seconds: 30));
      tracker.checkpoint();
      expect(tracker.lastWriteError, isNotNull);
      expect(store.totalMilliseconds(), 0);
      clock.advance(const Duration(seconds: 30));
      tracker.checkpoint();
      tracker.checkpoint();
      expect(tracker.lastWriteError, isNull);
      expect(store.totalMilliseconds(), _minute);
    },
  );

  for (final canStage in [true, false]) {
    testWidgets(
      'reader reports a failed save and statistics retries (staged=$canStage)',
      (tester) async {
        final directory = Directory.systemTemp.createTempSync('reading-retry-');
        addTearDown(() => directory.deleteSync(recursive: true));
        final recovery = File('${directory.path}/staging/checkpoints.json');
        if (!canStage) File(recovery.parent.path).createSync();
        final db = sqlite3.openInMemory();
        addTearDown(db.dispose);
        migrateComicNotesDatabase(db);
        db.execute('''
        CREATE TEMP TRIGGER unavailable_checkpoint
        BEFORE INSERT ON reading_time_sessions
        BEGIN SELECT RAISE(ABORT, 'checkpoint write denied'); END
      ''');
        final store = ReadingStatisticsStore(db)
          ..openCheckpointRecovery(file: recovery, writerId: 'reader-test');
        addTearDown(store.dispose);
        final clock = _Clock(DateTime(2026, 11, 9, 12));
        late ReadingActivityTracker tracker;
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ReadingActivityScope(
                store: store,
                target: _target,
                trackerFactory: (changed) =>
                    tracker = _tracker(store, clock, changed: changed),
                builder: (_, _) => const Text('测试阅读器'),
              ),
            ),
          ),
        );
        tracker.markFrameReady();
        clock.advance(const Duration(seconds: 15));
        tracker.checkpoint();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
        final status = canStage
            ? ReadingCheckpointStatus.waitingForDatabase
            : ReadingCheckpointStatus.unsaved;
        expect(store.checkpointStatus, status);
        expect(find.widgetWithText(SnackBar, status.message!), findsOneWidget);
        expect(recovery.existsSync(), canStage);
        expect(store.totalMilliseconds(), 0);

        await tester.pumpWidget(
          MaterialApp(
            home: ReadingStatisticsPage(store: store, now: clock.wall),
          ),
        );
        await tester.pumpAndSettle();
        final recoveryCard = find.byKey(
          const ValueKey('reading-checkpoint-recovery'),
        );
        expect(
          find.descendant(
            of: recoveryCard,
            matching: find.text(status.message!),
          ),
          findsOneWidget,
        );
        db.execute('DROP TRIGGER unavailable_checkpoint');
        await tester.tap(find.text('重试保存'));
        await tester.pumpAndSettle();
        expect(store.checkpointStatus, ReadingCheckpointStatus.saved);
        expect(store.totalMilliseconds(), 15000);
        expect(recoveryCard, findsNothing);
        expect(recovery.existsSync(), isFalse);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets(
    'scope pauses for popup routes and app focus without per-tick rebuilds',
    (tester) async {
      final clock = _Clock(DateTime(2026, 11, 9, 12));
      final store = ReadingStatisticsStore();
      addTearDown(store.dispose);
      late ReadingActivityTracker tracker;
      var builds = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: ReadingActivityScope(
            store: store,
            target: _target,
            trackerFactory: (changed) =>
                tracker = _tracker(store, clock, changed: changed),
            builder: (context, _) {
              builds++;
              return Scaffold(
                body: TextButton(
                  onPressed: () => showDialog<void>(
                    context: context,
                    builder: (context) => AlertDialog(
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(context),
                          child: const Text('关闭'),
                        ),
                      ],
                    ),
                  ),
                  child: const Text('菜单'),
                ),
              );
            },
          ),
        ),
      );
      tracker.markFrameReady();
      final initialBuilds = builds;
      for (var i = 0; i < 3; i++) {
        clock.advance(const Duration(seconds: 30));
        await tester.pump(const Duration(seconds: 30));
      }
      expect(builds, initialBuilds);
      expect(store.totalMilliseconds(), 90000);
      await tester.tap(find.text('菜单'));
      await tester.pumpAndSettle();
      clock.advance(const Duration(minutes: 1));
      await tester.pump(const Duration(minutes: 1));
      expect(store.totalMilliseconds(), 90000);
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
      clock.advance(const Duration(seconds: 30));
      await tester.pump(const Duration(seconds: 30));
      expect(store.totalMilliseconds(), 120000);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      clock.advance(const Duration(minutes: 1));
      await tester.pump(const Duration(minutes: 1));
      expect(store.totalMilliseconds(), 120000);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      clock.advance(const Duration(seconds: 10));
      await tester.pumpWidget(const SizedBox());
      expect(store.totalMilliseconds(), 130000);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('statistics metrics keep long reading durations on screen', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(576, 750);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final now = DateTime(2026, 11, 9);
    final store = ReadingStatisticsStore()
      ..save(_session('long-session', now, 226));
    addTearDown(store.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: ReadingStatisticsPage(store: store, now: now),
      ),
    );
    await tester.pumpAndSettle();
    final durations = find.descendant(
      of: find.byKey(const ValueKey('reading-metrics-summary')),
      matching: find.text('3 小时 46 分钟'),
    );
    expect(durations, findsNWidgets(5));
    for (final paragraph in tester.renderObjectList<RenderParagraph>(
      durations,
    )) {
      expect(paragraph.didExceedMaxLines, isFalse);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'statistics page provides calendar navigation and series drill-down in a narrow view',
    (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final now = DateTime(2026, 11, 9);
      final store = ReadingStatisticsStore()
        ..save(_session('current', now, 20))
        ..save(
          _session('previous', DateTime(2026, 10, 31), 35, target: _other),
        );
      addTearDown(store.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: ReadingStatisticsPage(store: store, now: now),
        ),
      );
      await tester.pumpAndSettle();
      for (final label in ['今日', '本周', '本月', '本年', '累计']) {
        expect(find.text(label), findsWidgets);
      }
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('月'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('上一月'));
      await tester.pumpAndSettle();
      expect(find.text('2026 年 10 月'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('系列乙'),
        180,
        scrollable: find.byWidgetPredicate(
          (widget) =>
              widget is Scrollable &&
              widget.axisDirection == AxisDirection.down,
        ),
      );
      await tester.ensureVisible(find.text('系列乙'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('系列乙'));
      await tester.pumpAndSettle();
      expect(find.text('系列乙 · 阅读统计'), findsOneWidget);
      expect(find.text('35 分钟'), findsWidgets);
      expect(find.text('系列甲'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'day tab keeps actual totals and date scope through series and volume details',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final now = DateTime(2026, 11, 9, 12);
      final previous = DateTime(2026, 11, 8, 12);
      final store = ReadingStatisticsStore()
        ..save(_session('today-a', now, 10))
        ..save(_session('today-b', now, 3, target: _other))
        ..save(_session('previous-a', previous, 4))
        ..save(_session('previous-b', previous, 20, target: _other));
      addTearDown(store.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: ReadingStatisticsPage(store: store, now: now),
        ),
      );
      await tester.pumpAndSettle();
      final tabs = find.byKey(const ValueKey('reading-period-tabs'));
      for (final label in ['日', '周', '月', '年', '累计']) {
        expect(
          find.descendant(of: tabs, matching: find.text(label)),
          findsOneWidget,
        );
      }
      await tester.tap(find.text('日'));
      await tester.pumpAndSettle();
      final total = find.byKey(const ValueKey('reading-period-total'));
      expect(tester.widget<Text>(total).data, '13 分钟');
      expect(find.text('2026 年 11 月 9 日'), findsOneWidget);
      expect(
        tester
            .widget<IconButton>(
              find.byWidgetPredicate(
                (widget) => widget is IconButton && widget.tooltip == '下一天',
              ),
            )
            .onPressed,
        isNull,
      );
      expect(find.byKey(const ValueKey('reading-day-bars')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('statistics-bar-2026-11-09')),
        findsNothing,
      );
      await tester.tap(find.byTooltip('上一天'));
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(total).data, '24 分钟');
      expect(find.text('2026 年 11 月 8 日'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('系列乙'));
      await tester.pumpAndSettle();
      expect(find.text('系列乙 · 阅读统计'), findsOneWidget);
      expect(find.text('2026 年 11 月 8 日'), findsOneWidget);
      expect(tester.widget<Text>(total).data, '20 分钟');
      expect(find.text('系列甲'), findsNothing);
      expect(find.text('第二卷'), findsOneWidget);
      await tester.ensureVisible(
        find.byKey(const ValueKey('reading-day-details')),
      );
      await tester.tap(find.byKey(const ValueKey('reading-day-details')));
      await tester.pumpAndSettle();
      expect(find.text('2026-11-08 · 阅读明细'), findsOneWidget);
      expect(find.text('当天阅读 20 分钟 · 1 卷'), findsOneWidget);
      expect(find.text('第一卷'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
}

ReadingActivityTracker _tracker(
  ReadingStatisticsStore store,
  _Clock clock, {
  VoidCallback? changed,
}) => ReadingActivityTracker(
  store: store,
  target: _target,
  wallClock: () => clock.wall,
  monotonicClock: () => clock.elapsed,
  onStateChanged: changed,
);

class _Clock {
  _Clock(this.wall);
  DateTime wall;
  Duration elapsed = Duration.zero;
  void advance(Duration duration) {
    wall = wall.add(duration);
    elapsed += duration;
  }
}

class _FailOnceStore extends ReadingStatisticsStore {
  var fail = true;
  @override
  void save(ReadingTimeSession session) {
    if (fail) {
      fail = false;
      throw const FileSystemException('Synthetic write failure');
    }
    super.save(session);
  }
}
