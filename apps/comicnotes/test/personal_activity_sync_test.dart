import 'dart:convert';
import 'dart:io';

import 'package:comicnotes/features/reading_stats/reading_activity_scope.dart';
import 'package:comicnotes/features/reading_stats/reading_statistics_store.dart';
import 'package:comicnotes/features/reviews/personal_review.dart';
import 'package:comicnotes/features/reviews/personal_review_card.dart';
import 'package:comicnotes/features/reviews/personal_review_store.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

final _time = DateTime.utc(2026, 11, 19, 12);
final _series = ReviewTarget.series(const SeriesId('series-a'));
final _volume = ReviewTarget.publication(const PublicationId('volume-a'));
final _cleared = ReviewTarget.series(const SeriesId('cleared-series'));
final _source = ReviewSourceIdentity(
  provider: ReviewSourceProvider.bangumi,
  accountScope: 'private-account-scope',
  entityType: 'subject',
  entityId: '123',
);
const _target = ReadingActivityTarget(
  documentId: 'document-a',
  publicationId: 'volume-a',
  seriesId: 'series-a',
  documentTitle: '第一卷',
  seriesTitle: '系列甲',
);
const _minute = 60000;
const _remoteActor = '00000000-0000-4000-8000-000000000001';

ReadingTimeSession _session(
  String id,
  int minutes, {
  String localDay = '2026-11-19',
  ReadingActivityTarget target = _target,
  DateTime? startedAt,
}) => ReadingTimeSession(
  id: id,
  localDay: localDay,
  target: target,
  startedAt: startedAt ?? _time,
  updatedAt: (startedAt ?? _time).add(Duration(minutes: minutes)),
  elapsedMilliseconds: minutes * _minute,
);

PersonalDataVersion _changed(
  PersonalDataVersion previous,
  Map<String, Object?>? value, {
  String? id,
}) => PersonalDataVersion(
  kind: previous.kind,
  id: id ?? previous.id,
  clock: {...previous.clock, _remoteActor: 1},
  updatedAt: previous.updatedAt.add(const Duration(minutes: 1)),
  value: value,
);

class _Device {
  _Device({Database? database, void Function(Database)? legacy})
    : db = database ?? sqlite3.openInMemory() {
    migrateComicNotesDatabase(db);
    legacy?.call(db);
    data = SqlitePersonalDataStore(db, now: () => now);
    reviews = PersonalReviewStore(db, now: () => now, personalData: data);
    statistics = ReadingStatisticsStore(db, data);
  }

  final Database db;
  DateTime now = _time;
  late final SqlitePersonalDataStore data;
  late final PersonalReviewStore reviews;
  late final ReadingStatisticsStore statistics;
  bool _closed = false;

  List<PersonalDataVersion> snapshot() => data.allVersions();

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    reviews.dispose();
    statistics.dispose();
    await data.dispose();
    db.dispose();
  }
}

_Device _device({void Function(Database)? legacy}) {
  final device = _Device(legacy: legacy);
  addTearDown(device.close);
  return device;
}

void _legacyData(Database db) {
  final reviews = PersonalReviewStore(db, now: () => _time);
  final statistics = ReadingStatisticsStore(db);
  reviews.save(_volume, rating: 7.5, comment: '手写评价', expectedRevision: 0);
  reviews.linkSource(_series, _source);
  reviews.recordSourceSnapshot(
    _series,
    ReviewSourceSnapshot(
      source: _source,
      sourceRevision: 'source-only-revision',
      acquiredAt: _time,
      rating: 9,
      comment: '已采纳的短评',
    ),
  );
  reviews.adoptSource(
    _series,
    _source,
    expectedRevision: 0,
    expectedSourceRevision: 'source-only-revision',
  );
  reviews.save(_cleared, rating: 4, comment: '清除前', expectedRevision: 0);
  reviews.clear(_cleared, expectedRevision: 1);
  statistics.save(_session('legacy-session', 12));
  reviews.dispose();
  statistics.dispose();
}

void main() {
  test(
    'legacy opinions and sessions bootstrap once without source accounts',
    () {
      final first = _device(legacy: _legacyData);
      final identicalCopy = _device(legacy: _legacyData);
      final receiver = _device();
      final snapshot = first.snapshot();
      expect(snapshot, hasLength(4));
      expect(
        snapshot.map((version) => version.key),
        identicalCopy.snapshot().map((version) => version.key),
      );
      expect(identicalCopy.data.merge(snapshot), isFalse);
      expect(first.data.needsBootstrap(PersonalReviewStore.syncKind), isFalse);
      expect(
        first.data.needsBootstrap(ReadingStatisticsStore.syncKind),
        isFalse,
      );
      final wire = jsonEncode(
        snapshot.map((version) => version.toJson()).toList(),
      );
      expect(wire, isNot(contains('private-account-scope')));
      expect(wire, isNot(contains('source-only-revision')));
      expect(wire, isNot(contains('bangumi')));
      expect(wire, isNot(contains('adoptedFrom')));
      receiver.data.merge(snapshot.reversed);
      expect(receiver.reviews.get(_volume)!.comment, '手写评价');
      expect(receiver.reviews.get(_series)!.rating, 9);
      expect(receiver.reviews.get(_series)!.comment, '已采纳的短评');
      expect(receiver.reviews.get(_cleared)!.deleted, isTrue);
      expect(receiver.reviews.get(_series)!.adoptedFrom, isNull);
      expect(receiver.reviews.linkedSources(_series), isEmpty);
      expect(receiver.reviews.sourceSnapshot(_series, _source), isNull);
      expect(first.reviews.get(_series)!.adoptedFrom, _source);
      expect(receiver.statistics.totalMilliseconds(), 12 * _minute);
      expect(receiver.db.select('SELECT id FROM documents'), isEmpty);
      expect(receiver.data.merge(snapshot), isFalse);
      expect(receiver.statistics.totalMilliseconds(), 12 * _minute);
    },
  );

  test('imports refresh views without scheduling another local edit', () async {
    final first = _device();
    final receiver = _device();
    final events = <PersonalDataChange>[];
    final listener = receiver.data.changes.listen(events.add);
    addTearDown(listener.cancel);
    var reviewChanges = 0;
    var timeChanges = 0;
    receiver.reviews.addListener(() => reviewChanges++);
    receiver.statistics.addListener(() => timeChanges++);
    first.reviews.save(
      _series,
      rating: 8,
      comment: '我的评价',
      expectedRevision: 0,
    );
    first.statistics.save(_session('one', 4));
    expect(receiver.data.merge(first.snapshot()), isTrue);
    expect(events, isEmpty);
    await Future<void>.delayed(Duration.zero);
    expect(events, hasLength(1));
    expect(events.single.local, isFalse);
    expect(events.single.kinds, {
      PersonalReviewStore.syncKind,
      ReadingStatisticsStore.syncKind,
    });
    expect(reviewChanges, 1);
    expect(timeChanges, 1);
    final revision = receiver.reviews.get(_series)!.revision;
    expect(receiver.data.merge(first.snapshot().reversed), isFalse);
    await Future<void>.delayed(Duration.zero);
    expect(events, hasLength(1));
    expect(receiver.reviews.get(_series)!.revision, revision);
    receiver.reviews.linkSource(_series, _source);
    receiver.reviews.recordSourceSnapshot(
      _series,
      ReviewSourceSnapshot(
        source: _source,
        sourceRevision: 'private-source',
        acquiredAt: _time,
        rating: 10,
        comment: '未采纳',
      ),
    );
    await Future<void>.delayed(Duration.zero);
    expect(events, hasLength(1));
    expect(receiver.reviews.get(_series)!.comment, '我的评价');
    receiver.now = _time.add(const Duration(minutes: 1));
    receiver.reviews.save(
      _series,
      rating: 6,
      comment: '手动更新',
      expectedRevision: revision,
    );
    await Future<void>.delayed(Duration.zero);
    expect(events.last.local, isTrue);
    expect(events, hasLength(2));
  });

  test(
    'concurrent edits retain candidates and invalidate an already open editor',
    () {
      final first = _device();
      final second = _device();
      final third = _device();
      first.reviews.save(
        _series,
        rating: 7,
        comment: '共同起点',
        expectedRevision: 0,
      );
      final ancestor = first.snapshot();
      second.data.merge(ancestor);
      third.data.merge(ancestor);
      first.now = _time.add(const Duration(minutes: 1));
      first.reviews.save(
        _series,
        rating: 8,
        comment: '设备甲手写',
        expectedRevision: 1,
      );
      second.now = _time.add(const Duration(minutes: 2));
      second.reviews.save(
        _series,
        rating: 9,
        comment: '设备乙手写',
        expectedRevision: 1,
      );
      final openedRevision = first.reviews.get(_series)!.revision;
      first.data.merge(second.snapshot());
      expect(first.reviews.get(_series)!.comment, '设备甲手写');
      expect(first.reviews.get(_series)!.revision, greaterThan(openedRevision));
      var conflict = first.reviews.conflictFor(_series)!;
      expect(conflict.candidates.map((row) => row.comment).toSet(), {
        '设备甲手写',
        '设备乙手写',
      });
      expect(
        () => first.reviews.save(
          _series,
          rating: 10,
          comment: '过期草稿',
          expectedRevision: openedRevision,
        ),
        throwsA(isA<ReviewConflictException>()),
      );
      expect(
        () => first.reviews.clear(
          _series,
          expectedRevision: first.reviews.get(_series)!.revision,
        ),
        throwsA(isA<ReviewConflictException>()),
      );
      final oldToken = conflict.token;
      final keep = conflict.candidates
          .singleWhere((row) => row.comment == '设备甲手写')
          .key;
      third.now = _time.add(const Duration(minutes: 3));
      third.reviews.save(
        _series,
        rating: 6,
        comment: '设备丙手写',
        expectedRevision: 1,
      );
      first.data.merge(third.snapshot());
      expect(
        () => first.reviews.resolveConflict(
          _series,
          keep,
          expectedToken: oldToken,
        ),
        throwsA(isA<ReviewConflictException>()),
      );
      conflict = first.reviews.conflictFor(_series)!;
      expect(conflict.candidates, hasLength(3));
      final staleCandidates = first.snapshot();
      first.reviews.resolveConflict(
        _series,
        keep,
        expectedToken: conflict.token,
      );
      expect(first.reviews.conflictFor(_series), isNull);
      expect(first.reviews.get(_series)!.comment, '设备甲手写');
      second.data.merge(first.snapshot());
      third.data.merge(first.snapshot());
      expect(second.reviews.get(_series)!.comment, '设备甲手写');
      expect(third.reviews.get(_series)!.comment, '设备甲手写');
      expect(first.data.merge(staleCandidates), isFalse);
      expect(second.data.merge(ancestor), isFalse);
      expect(second.reviews.conflictFor(_series), isNull);
    },
  );

  test(
    'identical opinions with different dates retain clocks without prompting',
    () {
      final first = _device();
      final second = _device();
      first.reviews.save(
        _series,
        rating: 8.25,
        comment: '相同评价',
        expectedRevision: 0,
      );
      second.now = _time.add(const Duration(minutes: 1));
      second.reviews.save(
        _series,
        rating: 8.25,
        comment: '相同评价',
        expectedRevision: 0,
      );
      first.data.merge(second.snapshot());
      second.data.merge(first.snapshot());
      expect(first.reviews.conflictFor(_series), isNull);
      expect(second.reviews.conflictFor(_series), isNull);
      expect(first.data.conflicts(), isEmpty);
      expect(
        first.data.allVersions(kind: PersonalReviewStore.syncKind),
        hasLength(2),
      );
      first.now = _time.add(const Duration(minutes: 2));
      first.reviews.save(
        _series,
        rating: 9,
        comment: '后续修改',
        expectedRevision: first.reviews.get(_series)!.revision,
      );
      second.data.merge(first.snapshot());
      expect(second.reviews.get(_series)!.comment, '后续修改');
      expect(
        second.data.allVersions(kind: PersonalReviewStore.syncKind),
        hasLength(1),
      );
    },
  );

  test(
    'a concurrent clear remains a selectable tombstone and cannot resurrect',
    () {
      final first = _device();
      final second = _device();
      first.reviews.save(
        _series,
        rating: 8,
        comment: '原评价',
        expectedRevision: 0,
      );
      final original = first.snapshot();
      second.data.merge(original);
      first.now = _time.add(const Duration(minutes: 1));
      second.now = _time.add(const Duration(minutes: 2));
      first.reviews.clear(_series, expectedRevision: 1);
      second.reviews.save(
        _series,
        rating: 9,
        comment: '离线修改',
        expectedRevision: 1,
      );
      final offlineEdit = second.snapshot();
      first.data.merge(offlineEdit);
      expect(first.reviews.get(_series)!.deleted, isTrue);
      final conflict = first.reviews.conflictFor(_series)!;
      expect(conflict.candidates, hasLength(2));
      first.reviews.resolveConflict(
        _series,
        conflict.candidates.singleWhere((row) => row.deleted).key,
        expectedToken: conflict.token,
      );
      second.data.merge(first.snapshot());
      expect(second.reviews.get(_series)!.deleted, isTrue);
      expect(second.data.merge([...original, ...offlineEdit]), isFalse);
      expect(second.reviews.get(_series)!.hasContent, isFalse);
      expect(second.reviews.conflictFor(_series), isNull);
    },
  );

  test(
    'a shared session takes the maximum checkpoint and preserves its source day',
    () {
      final first = _device();
      final second = _device();
      first.statistics.save(_session('shared', 10, localDay: '2026-11-18'));
      final ancestor = first.snapshot();
      second.data.merge(ancestor);
      first.statistics.save(_session('shared', 20, localDay: '2026-11-18'));
      second.statistics.save(_session('shared', 30, localDay: '2026-11-18'));
      first.data.merge(second.snapshot());
      second.data.merge(first.snapshot());
      expect(first.statistics.totalMilliseconds(), 30 * _minute);
      expect(second.statistics.totalMilliseconds(), 30 * _minute);
      expect(
        first.data.conflicts(kind: ReadingStatisticsStore.syncKind),
        isEmpty,
      );
      expect(
        first.data.allVersions(kind: ReadingStatisticsStore.syncKind),
        hasLength(2),
      );
      first.statistics.save(_session('shared', 40, localDay: '2026-11-18'));
      first.statistics.save(_session('shared', 5));
      final latest = first.snapshot();
      second.data.merge(latest.reversed);
      expect(second.data.merge(ancestor), isFalse);
      expect(second.data.merge(latest), isFalse);
      expect(second.statistics.totalMilliseconds(), 45 * _minute);
      final buckets = second.statistics.dailyBuckets(2026);
      expect(
        buckets.singleWhere((row) => row.key == '2026-11-18').milliseconds,
        40 * _minute,
      );
      expect(
        buckets.singleWhere((row) => row.key == '2026-11-19').milliseconds,
        5 * _minute,
      );
      expect(
        second.statistics.seriesTotals().single.seriesId,
        _target.seriesId,
      );
      expect(second.db.select('SELECT id FROM documents'), isEmpty);
      expect(
        second.data.allVersions(kind: ReadingStatisticsStore.syncKind),
        hasLength(2),
      );
    },
  );

  test(
    'imported history never becomes the active reader cumulative counter',
    () {
      final remote = _device();
      final active = _device();
      remote.statistics.save(_session('remote-session', 5));
      var wall = _time;
      var elapsed = Duration.zero;
      final tracker = ReadingActivityTracker(
        store: active.statistics,
        target: _target,
        wallClock: () => wall,
        monotonicClock: () => elapsed,
      )..markFrameReady();
      addTearDown(tracker.dispose);
      void advance(int seconds) {
        final duration = Duration(seconds: seconds);
        elapsed += duration;
        wall = wall.add(duration);
        tracker.checkpoint();
      }

      advance(30);
      expect(active.statistics.totalMilliseconds(), 30000);
      active.data.merge(remote.snapshot());
      expect(active.statistics.totalMilliseconds(), 5 * _minute + 30000);
      advance(30);
      expect(active.statistics.totalMilliseconds(), 6 * _minute);
      remote.data.merge(active.snapshot());
      expect(active.data.merge(remote.snapshot()), isFalse);
      expect(remote.statistics.totalMilliseconds(), 6 * _minute);
      final durations = active.data
          .allVersions(kind: ReadingStatisticsStore.syncKind)
          .map((row) => row.value!['elapsedMilliseconds'])
          .toList();
      expect(durations, unorderedEquals([_minute, 5 * _minute]));
      tracker.dispose();
      final next = ReadingActivityTracker(
        store: active.statistics,
        target: _target,
        wallClock: () => wall,
        monotonicClock: () => elapsed,
      )..markFrameReady();
      addTearDown(next.dispose);
      expect(next.sessionId, isNot(tracker.sessionId));
      elapsed += const Duration(seconds: 20);
      wall = wall.add(const Duration(seconds: 20));
      next.checkpoint();
      expect(active.statistics.totalMilliseconds(), 6 * _minute + 20000);
    },
  );

  test(
    'changed session provenance and causal duration rollback are rejected atomically',
    () {
      final first = _device();
      first.statistics.save(_session('stable-session', 20));
      final original = first.snapshot().single;
      final token = first.data.token(original.kind, original.id);
      for (final change in <Map<String, Object?>>[
        {'documentId': 'different-document'},
        {'publicationId': 'different-volume'},
        {'seriesId': 'different-series'},
        {'startedAt': _time.add(const Duration(seconds: 1)).toIso8601String()},
        {'elapsedMilliseconds': 10 * _minute},
      ]) {
        expect(
          () => first.data.merge([
            _changed(original, {...original.value!, ...change}),
          ]),
          throwsFormatException,
        );
        expect(first.statistics.totalMilliseconds(), 20 * _minute);
        expect(first.data.token(original.kind, original.id), token);
      }
      expect(
        () => first.statistics.save(
          _session(
            'stable-session',
            21,
            startedAt: _time.add(const Duration(seconds: 1)),
          ),
        ),
        throwsFormatException,
      );
      expect(first.statistics.totalMilliseconds(), 20 * _minute);
    },
  );

  test(
    'invalid foreign payloads cannot smuggle source fields or half-apply a batch',
    () {
      final first = _device();
      final receiver = _device();
      first.reviews.save(
        _series,
        rating: 8,
        comment: '有效评价',
        expectedRevision: 0,
      );
      first.statistics.save(_session('valid', 3));
      final review = first.data
          .allVersions(kind: PersonalReviewStore.syncKind)
          .single;
      final time = first.data
          .allVersions(kind: ReadingStatisticsStore.syncKind)
          .single;
      final invalidReviews = [
        _changed(review, {
          ...review.value!,
          'accountScope': 'private-account-scope',
        }),
        _changed(review, {...review.value!, 'rating': 10.1}),
        _changed(review, {
          ...review.value!,
          'comment': List.filled(10001, '字').join(),
        }),
        _changed(review, {
          ...review.value!,
          'updatedAt': '2026-11-19T12:00:00+01:00',
        }),
        _changed(review, review.value, id: jsonEncode(['series', ''])),
        _changed(
          review,
          review.value,
          id: jsonEncode(['document', 'document-a']),
        ),
      ];
      for (final invalid in invalidReviews) {
        expect(
          () => receiver.data.merge([time, invalid]),
          throwsFormatException,
        );
        expect(receiver.reviews.get(_series), isNull);
        expect(receiver.statistics.totalMilliseconds(), 0);
        expect(receiver.snapshot(), isEmpty);
      }
      final invalidTimes = [
        _changed(time, null),
        _changed(time, {...time.value!, 'elapsedMilliseconds': 0}),
        _changed(time, {...time.value!, 'elapsedMilliseconds': 1.5}),
        _changed(time, {
          ...time.value!,
          'elapsedMilliseconds': const Duration(days: 3).inMilliseconds,
        }),
        _changed(time, {...time.value!, 'documentId': 'bad\nidentity'}),
        _changed(time, time.value, id: jsonEncode(['valid', '2026-02-30'])),
      ];
      for (final invalid in invalidTimes) {
        expect(
          () => receiver.data.merge([review, invalid]),
          throwsFormatException,
        );
        expect(receiver.reviews.get(_series), isNull);
        expect(receiver.statistics.totalMilliseconds(), 0);
        expect(receiver.snapshot(), isEmpty);
      }
    },
  );

  test(
    'local and imported database failures roll back both opinions and journal',
    () async {
      final first = _device();
      final remote = _device();
      first.reviews.save(
        _series,
        rating: 7,
        comment: '原评价',
        expectedRevision: 0,
      );
      first.statistics.save(_session('stable', 5));
      final initial = first.snapshot();
      final revision = first.data.revision;
      await Future<void>.delayed(Duration.zero);
      final events = <PersonalDataChange>[];
      final listener = first.data.changes.listen(events.add);
      addTearDown(listener.cancel);
      first.db.execute('''
      CREATE TEMP TRIGGER reject_journal BEFORE INSERT ON personal_data_versions
      BEGIN SELECT RAISE(FAIL, 'synthetic journal failure'); END;
    ''');
      first.now = _time.add(const Duration(minutes: 1));
      expect(
        () => first.reviews.save(
          _series,
          rating: 9,
          comment: '失败修改',
          expectedRevision: 1,
        ),
        throwsA(isA<SqliteException>()),
      );
      expect(
        () => first.statistics.save(_session('stable', 10)),
        throwsA(isA<SqliteException>()),
      );
      expect(first.reviews.get(_series)!.comment, '原评价');
      expect(first.reviews.get(_series)!.revision, 1);
      expect(first.statistics.totalMilliseconds(), 5 * _minute);
      expect(
        first.snapshot().map((row) => row.key),
        initial.map((row) => row.key),
      );
      first.db.execute('DROP TRIGGER reject_journal');
      remote.data.merge(initial);
      remote.now = _time.add(const Duration(minutes: 2));
      remote.reviews.save(
        _series,
        rating: 9,
        comment: '导入修改',
        expectedRevision: 1,
      );
      remote.statistics.save(_session('stable', 15));
      first.db.execute('''
      CREATE TEMP TRIGGER reject_projection BEFORE INSERT ON personal_reviews
      BEGIN SELECT RAISE(FAIL, 'synthetic projection failure'); END;
    ''');
      expect(
        () => first.data.merge([
          ...remote.data.allVersions(kind: ReadingStatisticsStore.syncKind),
          ...remote.data.allVersions(kind: PersonalReviewStore.syncKind),
        ]),
        throwsA(isA<SqliteException>()),
      );
      expect(first.reviews.get(_series)!.comment, '原评价');
      expect(first.statistics.totalMilliseconds(), 5 * _minute);
      expect(
        first.snapshot().map((row) => row.key),
        initial.map((row) => row.key),
      );
      expect(first.data.revision, revision);
      await Future<void>.delayed(Duration.zero);
      expect(events, isEmpty);
    },
  );

  test(
    'a failed legacy backfill leaves no partial journal or completed marker',
    () async {
      final db = sqlite3.openInMemory();
      addTearDown(db.dispose);
      migrateComicNotesDatabase(db);
      _legacyData(db);
      final data = SqlitePersonalDataStore(db, maximumStoredVersions: 1);
      addTearDown(data.dispose);
      expect(
        () => PersonalReviewStore(db, personalData: data),
        throwsFormatException,
      );
      expect(data.allVersions(), isEmpty);
      expect(data.needsBootstrap(PersonalReviewStore.syncKind), isTrue);
      final local = PersonalReviewStore(db);
      addTearDown(local.dispose);
      expect(local.get(_volume)!.comment, '手写评价');
      expect(local.get(_cleared)!.deleted, isTrue);
      expect(local.get(_series)!.adoptedFrom, _source);
    },
  );

  test(
    'restart and a restored writer keep old session identity without duplicate time',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'personal-activity-sync-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final path = '${directory.path}/history.sqlite';
      final restoredPath = '${directory.path}/restored.sqlite';
      final original = _Device(
        database: sqlite3.open(path),
        legacy: _legacyData,
      );
      addTearDown(original.close);
      final snapshot = original.snapshot();
      final originalWriter = original.data.writerId;
      await original.close();
      await File(path).copy(restoredPath);
      final restarted = _Device(database: sqlite3.open(path));
      addTearDown(restarted.close);
      expect(restarted.data.writerId, originalWriter);
      expect(restarted.data.revision, 0);
      expect(
        restarted.snapshot().map((row) => row.key),
        snapshot.map((row) => row.key),
      );
      final restoredDb = sqlite3.open(restoredPath);
      SqlitePersonalDataStore.rotateWriterForRestore(restoredDb);
      final restored = _Device(database: restoredDb);
      addTearDown(restored.close);
      expect(restored.data.writerId, isNot(originalWriter));
      expect(restored.statistics.totalMilliseconds(), 12 * _minute);
      restarted.now = _time.add(const Duration(minutes: 1));
      restored.now = _time.add(const Duration(minutes: 1));
      restarted.reviews.save(
        _volume,
        rating: 8,
        comment: '原设备的新修改',
        expectedRevision: 1,
      );
      restored.reviews.save(
        _volume,
        rating: 9,
        comment: '恢复后的新修改',
        expectedRevision: 1,
      );
      restarted.statistics.save(_session('after-original', 2));
      restored.statistics.save(_session('after-restored', 3));
      restarted.data.merge(restored.snapshot());
      restored.data.merge(restarted.snapshot());
      expect(restarted.reviews.conflictFor(_volume)!.candidates, hasLength(2));
      expect(restored.reviews.conflictFor(_volume)!.candidates, hasLength(2));
      expect(restarted.statistics.totalMilliseconds(), 17 * _minute);
      expect(restored.statistics.totalMilliseconds(), 17 * _minute);
      expect(restarted.data.merge(snapshot), isFalse);
    },
  );

  for (final compact in [false, true]) {
    testWidgets(
      'review conflicts show full content and defer or resolve ($compact)',
      (tester) async {
        tester.view.physicalSize = const Size(1000, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final first = _device();
        final second = _device();
        const comment = '设备甲的完整评价：这里保留了每一段文字。\n第二段用于核对候选，不省略结尾。完整结尾甲。';
        first.reviews.save(
          _series,
          rating: 8,
          comment: comment,
          expectedRevision: 0,
        );
        second.reviews.save(
          _series,
          rating: 9,
          comment: '设备乙的完整评价。完整结尾乙。',
          expectedRevision: 0,
        );
        first.data.merge(second.snapshot());
        final before = first.reviews.conflictFor(_series)!;
        final candidate = before.candidates.singleWhere(
          (row) => row.comment == comment,
        );
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: PersonalReviewCard(
                  store: first.reviews,
                  target: _series,
                  title: '系列甲',
                  compact: compact,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        Finder entry() =>
            compact ? find.byTooltip('核对评价冲突') : find.text('核对评价冲突（2）');
        await tester.tap(entry());
        await tester.pumpAndSettle();
        expect(find.text('评价同步冲突'), findsOneWidget);
        expect(
          find.byWidgetPredicate(
            (widget) =>
                widget is SelectableText &&
                (widget.data ?? '').contains(comment),
          ),
          findsOneWidget,
        );
        await tester.tap(find.text('稍后处理'));
        await tester.pumpAndSettle();
        expect(first.reviews.conflictFor(_series)!.token, before.token);
        await tester.tap(entry());
        await tester.pumpAndSettle();
        final choose = find.byKey(ValueKey('review-conflict-${candidate.key}'));
        await tester.ensureVisible(choose);
        await tester.pumpAndSettle();
        await tester.tap(choose);
        await tester.pumpAndSettle();
        expect(first.reviews.conflictFor(_series), isNull);
        expect(first.reviews.get(_series)!.comment, comment);
        expect(entry(), findsNothing);
        expect(tester.takeException(), isNull);
        second.data.merge(first.snapshot());
        expect(second.reviews.get(_series)!.comment, comment);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }
}
