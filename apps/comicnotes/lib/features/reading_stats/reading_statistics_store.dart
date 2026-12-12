import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:flutter/foundation.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

part 'reading_checkpoint_recovery.dart';

class ReadingActivityTarget {
  const ReadingActivityTarget({
    required this.documentId,
    required this.publicationId,
    required this.seriesId,
    required this.documentTitle,
    required this.seriesTitle,
  });

  final String documentId, publicationId, seriesId;
  final String documentTitle, seriesTitle;
}

/// One session's cumulative active time on a local calendar day. Session IDs
/// survive checkpoints, so retrying a write never adds the same duration twice.
class ReadingTimeSession {
  const ReadingTimeSession({
    required this.id,
    required this.localDay,
    required this.target,
    required this.startedAt,
    required this.updatedAt,
    required this.elapsedMilliseconds,
  });

  final String id, localDay;
  final ReadingActivityTarget target;
  final DateTime startedAt, updatedAt;
  final int elapsedMilliseconds;
}

class ReadingTimeSummary {
  const ReadingTimeSummary({
    required this.today,
    required this.week,
    required this.month,
    required this.year,
    required this.total,
  });

  final int today, week, month, year, total;
}

class ReadingStatisticsVisibility {
  const ReadingStatisticsVisibility({
    this.excludedSeries = const {},
    this.hideAll = false,
  });

  final Set<SeriesId> excludedSeries;
  final bool hideAll;

  bool includes(String seriesId) =>
      !hideAll && !excludedSeries.contains(SeriesId(seriesId));

  String? get _excludedIds => excludedSeries.isEmpty
      ? null
      : jsonEncode(excludedSeries.map((id) => id.value).toList());
}

enum ReadingStatisticsPeriod {
  day('日'),
  week('周'),
  month('月'),
  year('年'),
  all('累计');

  const ReadingStatisticsPeriod(this._label);
  final String _label;
  String get label => tr(_label);

  ({DateTime? start, DateTime? end}) range(DateTime anchor) => switch (this) {
    day => (
      start: DateTime(anchor.year, anchor.month, anchor.day),
      end: DateTime(anchor.year, anchor.month, anchor.day + 1),
    ),
    week => (
      start: DateTime(
        anchor.year,
        anchor.month,
        anchor.day - anchor.weekday + 1,
      ),
      end: DateTime(anchor.year, anchor.month, anchor.day - anchor.weekday + 8),
    ),
    month => (
      start: DateTime(anchor.year, anchor.month),
      end: DateTime(anchor.year, anchor.month + 1),
    ),
    year => (start: DateTime(anchor.year), end: DateTime(anchor.year + 1)),
    all => (start: null, end: null),
  };

  DateTime move(DateTime anchor, int step) => switch (this) {
    day => DateTime(anchor.year, anchor.month, anchor.day + step),
    week => DateTime(anchor.year, anchor.month, anchor.day + step * 7),
    month => DateTime(anchor.year, anchor.month + step),
    year => DateTime(anchor.year + step),
    all => anchor,
  };
}

class ReadingTimeBucket {
  const ReadingTimeBucket(this.key, this.milliseconds);
  final String key;
  final int milliseconds;
}

/// Compute highlights from the same visible, consecutive local days used by
/// the heatmap. No elapsed-hour arithmetic across daylight-saving boundaries.
typedef ReadingYearHighlights = ({
  int activeDays,
  int longestStreak,
  int averageMilliseconds,
  ReadingTimeBucket? peak,
});

ReadingYearHighlights readingYearHighlights(
  List<ReadingTimeBucket> days,
  DateTime today,
) {
  final end = readingLocalDay(today);
  var active = 0, streak = 0, longest = 0, total = 0;
  ReadingTimeBucket? peak;
  for (final day in days) {
    if (day.key.compareTo(end) > 0) break;
    if (day.milliseconds <= 0) {
      streak = 0;
      continue;
    }
    active++;
    total += day.milliseconds;
    streak++;
    if (streak > longest) longest = streak;
    if (peak == null || day.milliseconds > peak.milliseconds) peak = day;
  }
  return (
    activeDays: active,
    longestStreak: longest,
    averageMilliseconds: active == 0 ? 0 : total ~/ active,
    peak: peak,
  );
}

class ReadingSeriesTime {
  const ReadingSeriesTime(this.seriesId, this.title, this.milliseconds);
  final String seriesId, title;
  final int milliseconds;
}

class ReadingVolumeTime {
  const ReadingVolumeTime({
    required this.seriesId,
    required this.seriesTitle,
    required this.publicationId,
    required this.title,
    required this.milliseconds,
  });

  final String seriesId, seriesTitle, publicationId, title;
  final int milliseconds;
}

String readingLocalDay(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-'
    '${date.month.toString().padLeft(2, '0')}-'
    '${date.day.toString().padLeft(2, '0')}';

String formatReadingTime(int milliseconds) {
  final seconds = milliseconds ~/ 1000;
  if (seconds == 0) return tr('0 分钟');
  if (seconds < 60) return trf('{seconds} 秒', {'seconds': seconds});
  final minutes = seconds ~/ 60;
  if (minutes < 60) return trf('{minutes} 分钟', {'minutes': minutes});
  final remaining = minutes % 60;
  return trf('{minutes} 小时{remaining}', {
    'minutes': minutes ~/ 60,
    'remaining': remaining == 0
        ? ''
        : trf(' {remaining} 分钟', {'remaining': remaining}),
  });
}

enum ReadingCheckpointStatus {
  saved(null),
  waitingForSync('阅读时长已保存在本机。个人资料同步容量不足，恢复容量后可补记同步记录。'),
  waitingForDatabase('阅读时长已暂存在本机。资料库目前无法写入，可稍后重试保存。'),
  unsaved('部分阅读时长尚未保存。请检查本机存储后重试。');

  const ReadingCheckpointStatus(this._message);
  final String? _message;
  String? get message => _message == null ? null : tr(_message);
}

/// Local personal history, independent of the library's file lifetime. The
/// database migration creates its table; previews can use the in-memory form.
class ReadingStatisticsStore extends ChangeNotifier {
  ReadingStatisticsStore([this.database, this.personalData]) {
    _registerPersonalData();
    _waitingForSync = personalData?.hasPendingReadingTime ?? false;
  }
  final Database? database;
  final SqlitePersonalDataStore? personalData;
  final _memory = <(String, String), ReadingTimeSession>{};
  StreamSubscription<PersonalDataChange>? _personalDataChanges;
  bool _notificationPending = false, _disposed = false;
  bool _waitingForSync = false;
  final _recovery = _ReadingCheckpointRecovery();
  static const syncKind = 'reading-time';

  ReadingCheckpointStatus get checkpointStatus => _recovery.hasUnsaved
      ? ReadingCheckpointStatus.unsaved
      : _recovery.pending.isNotEmpty
      ? ReadingCheckpointStatus.waitingForDatabase
      : _waitingForSync
      ? ReadingCheckpointStatus.waitingForSync
      : ReadingCheckpointStatus.saved;

  /// The optional staging file covers database failures. Normal checkpoints and
  /// capacity-delayed sync records are kept in the library database.
  void openCheckpointRecovery({required File file, required String writerId}) {
    _recovery.open(file, writerId);
  }

  void retainFailedCheckpoint(
    ReadingTimeSession session, {
    required bool previouslySaved,
  }) {
    final before = checkpointStatus;
    _recovery.retain(session, previouslySaved: previouslySaved);
    _notifyRecovery(before);
  }

  void _notifyRecovery(ReadingCheckpointStatus before) {
    final after = checkpointStatus;
    if (_disposed || before == after) return;
    personalData?.readingTimeRecoveryChanged(
      retrySync: after == ReadingCheckpointStatus.saved,
    );
    _notify();
  }

  void _registerPersonalData() {
    final data = personalData;
    if (data == null) return;
    if (database == null || !identical(database, data.database)) {
      throw ArgumentError('Reading time sync requires the same database');
    }
    data.registerKind(
      syncKind,
      validate: _validateTimeSyncValue,
      project: _projectSyncValue,
      isConflict: (_) => false,
    );
    if (data.needsBootstrap(syncKind)) {
      data.transaction(() {
        for (final row in database!.select(
          'SELECT * FROM reading_time_sessions',
        )) {
          final session = _readSession(row);
          if (session.elapsedMilliseconds > 0) {
            data.bootstrap(
              syncKind,
              _timeSyncId(session),
              _timeSyncValue(session),
            );
          }
        }
        data.markBootstrapped(syncKind);
      });
    }
    _personalDataChanges = data.changes.listen((change) {
      if (!_disposed && change.kinds.contains(syncKind)) _notify();
    });
  }

  ReadingTimeSession? _session(String id, String localDay) {
    final db = database;
    if (db == null) return _memory[(id, localDay)];
    final rows = db.select(
      'SELECT * FROM reading_time_sessions WHERE session_id=? AND local_day=?',
      [id, localDay],
    );
    return rows.isEmpty ? null : _readSession(rows.single);
  }

  void _projectSyncValue(String id, List<PersonalDataVersion> versions) {
    if (versions.isEmpty) return;
    final sessions = [
      for (final version in versions) _timeFromSync(id, version.value),
    ];
    final reference = sessions.first;
    if (sessions.any((session) => !_sameSessionAnchor(reference, session))) {
      throw const FormatException('Reading session identities disagree');
    }
    sessions.sort((a, b) {
      final duration = b.elapsedMilliseconds.compareTo(a.elapsedMilliseconds);
      if (duration != 0) return duration;
      final time = b.updatedAt.compareTo(a.updatedAt);
      return time != 0
          ? time
          : personalDataCanonical(
              _timeSyncValue(a),
            ).compareTo(personalDataCanonical(_timeSyncValue(b)));
    });
    final selected = sessions.first;
    final previous = _session(selected.id, selected.localDay);
    if (previous != null && !_sameSessionAnchor(previous, selected)) {
      throw const FormatException('Reading session source cannot change');
    }
    if (previous != null &&
        selected.elapsedMilliseconds < previous.elapsedMilliseconds) {
      throw const FormatException('Reading session duration cannot decrease');
    }
    // Each row is cumulative. A repeated device snapshot can only advance a
    // session's checkpoint; it must never add that checkpoint to the old total.
    _persistSession(selected);
  }

  void save(ReadingTimeSession session) {
    if (session.elapsedMilliseconds <= 0) return;
    final previous = _session(session.id, session.localDay);
    if (previous != null && !_sameSessionAnchor(previous, session)) {
      throw const FormatException('Reading session source cannot change');
    }
    if (previous != null &&
        previous.elapsedMilliseconds >= session.elapsedMilliseconds) {
      _forgetRecoveredCheckpoint(session);
      return;
    }
    final db = database;
    if (db == null) {
      final key = (session.id, session.localDay);
      _memory[key] = previous == null
          ? session
          : ReadingTimeSession(
              id: session.id,
              localDay: session.localDay,
              target: previous.target,
              startedAt: previous.startedAt,
              updatedAt: session.updatedAt,
              elapsedMilliseconds: session.elapsedMilliseconds,
            );
    } else {
      void persist() {
        _persistSession(session);
        if (personalData case final data?) {
          final saved = _session(session.id, session.localDay)!;
          _writeSyncCheckpoint(data, saved);
        }
      }

      if (personalData case final data?) {
        final before = checkpointStatus;
        try {
          data.transaction(persist);
          if (_waitingForSync) _waitingForSync = data.hasPendingReadingTime;
        } on PersonalDataCapacityException {
          // The failed transaction rolled back both writes. Save the local
          // projection and outbox key in a new atomic transaction, leaving the
          // existing journal and its tombstones untouched.
          data.transaction(() {
            _persistSession(session);
            db.execute(
              'INSERT OR IGNORE INTO reading_time_pending_sync VALUES (?,?)',
              [session.id, session.localDay],
            );
          });
          _waitingForSync = true;
          _notify();
        }
        _notifyRecovery(before);
      } else {
        persist();
      }
    }
    if (personalData == null) _notify();
    _forgetRecoveredCheckpoint(session);
  }

  void _writeSyncCheckpoint(
    SqlitePersonalDataStore data,
    ReadingTimeSession session,
  ) {
    data.write(
      syncKind,
      _timeSyncId(session),
      _timeSyncValue(session),
      updatedAt: session.updatedAt,
    );
    if (_waitingForSync) {
      data.database.execute(
        'DELETE FROM reading_time_pending_sync WHERE session_id=? AND local_day=?',
        [session.id, session.localDay],
      );
    }
  }

  void _forgetRecoveredCheckpoint(ReadingTimeSession session) {
    final before = checkpointStatus;
    _recovery.clearThrough(session);
    _notifyRecovery(before);
  }

  void retryCheckpoints() {
    final before = checkpointStatus;
    _recovery.reloadIfFailed();
    for (final pending in _recovery.pending.values.toList()) {
      final session = pending.session;
      try {
        if (_session(session.id, session.localDay) == null &&
            (pending.previouslySaved ||
                personalData
                        ?.versions(syncKind, _timeSyncId(session))
                        .isNotEmpty ==
                    true)) {
          // An already saved checkpoint was removed. The recovery file must
          // never recreate it, even if its cleanup was interrupted.
          _recovery.clearThrough(session);
        } else {
          save(session);
        }
      } catch (_) {
        // Keep the application-owned checkpoint for a later retry.
      }
    }

    if (personalData case final data? when _waitingForSync) {
      try {
        while (true) {
          final rows = data.database.select('''
            SELECT pending.session_id AS pending_session_id,
                   pending.local_day AS pending_local_day, saved.*
            FROM reading_time_pending_sync pending
            LEFT JOIN reading_time_sessions saved USING (session_id, local_day)
            ORDER BY pending.session_id, pending.local_day LIMIT 1
          ''');
          if (rows.isEmpty) break;
          final row = rows.single;
          data.transaction(() {
            if (row['session_id'] == null) {
              // Also handle records deleted on connections with foreign keys
              // disabled. There is no local session left to publish.
              data.database.execute(
                'DELETE FROM reading_time_pending_sync WHERE session_id=? AND local_day=?',
                [row['pending_session_id'], row['pending_local_day']],
              );
            } else {
              _writeSyncCheckpoint(data, _readSession(row));
            }
          });
        }
        _waitingForSync = false;
      } catch (_) {
        // The outbox and (for capacity failures) its transport pause stand
        // until the write can complete. Already committed rows need no retry.
      }
    }
    _notifyRecovery(before);
  }

  void _persistSession(ReadingTimeSession session) {
    final db = database!;
    db.execute(
      '''
        INSERT INTO reading_time_sessions (
          session_id, local_day, document_id, publication_id, series_id,
          document_title, series_title, started_at, updated_at,
          elapsed_milliseconds
        ) VALUES (?,?,?,?,?,?,?,?,?,?)
        ON CONFLICT(session_id,local_day) DO UPDATE SET
          elapsed_milliseconds=excluded.elapsed_milliseconds,
          updated_at=excluded.updated_at
        WHERE excluded.elapsed_milliseconds > reading_time_sessions.elapsed_milliseconds
      ''',
      [
        session.id,
        session.localDay,
        session.target.documentId,
        session.target.publicationId,
        session.target.seriesId,
        session.target.documentTitle,
        session.target.seriesTitle,
        session.startedAt.toUtc().toIso8601String(),
        session.updatedAt.toUtc().toIso8601String(),
        session.elapsedMilliseconds,
      ],
    );
  }

  void _notify() {
    // Pausing a reader can occur while an inherited route is rebuilding.
    // Notify statistics views after that synchronous build has finished.
    if (_notificationPending || _disposed) return;
    _notificationPending = true;
    scheduleMicrotask(() {
      _notificationPending = false;
      if (!_disposed) notifyListeners();
    });
  }

  int totalMilliseconds({String? seriesId}) =>
      summary(seriesId: seriesId).total;

  ReadingTimeSummary summary({
    DateTime? now,
    String? seriesId,
    ReadingStatisticsVisibility visibility =
        const ReadingStatisticsVisibility(),
  }) {
    final date = now ?? DateTime.now();
    final today = readingLocalDay(date);
    final week = readingLocalDay(
      ReadingStatisticsPeriod.week.range(date).start!,
    );
    final month = readingLocalDay(DateTime(date.year, date.month));
    final year = readingLocalDay(DateTime(date.year));
    final tomorrow = readingLocalDay(
      DateTime(date.year, date.month, date.day + 1),
    );
    final db = database;
    if (db != null) {
      final excluded = visibility._excludedIds;
      final conditions = [
        if (seriesId != null) 'series_id=?',
        if (excluded != null)
          'series_id NOT IN (SELECT value FROM json_each(?))',
        if (visibility.hideAll) '0',
      ];
      final row = db
          .select(
            '''
        SELECT COALESCE(SUM(elapsed_milliseconds),0) AS total,
          COALESCE(SUM(CASE WHEN local_day=? THEN elapsed_milliseconds ELSE 0 END),0) AS today,
          COALESCE(SUM(CASE WHEN local_day>=? AND local_day<? THEN elapsed_milliseconds ELSE 0 END),0) AS week,
          COALESCE(SUM(CASE WHEN local_day>=? AND local_day<? THEN elapsed_milliseconds ELSE 0 END),0) AS month,
          COALESCE(SUM(CASE WHEN local_day>=? AND local_day<? THEN elapsed_milliseconds ELSE 0 END),0) AS year
        FROM reading_time_sessions ${conditions.isEmpty ? '' : 'WHERE ${conditions.join(' AND ')}'}
      ''',
            [
              today,
              week,
              tomorrow,
              month,
              tomorrow,
              year,
              tomorrow,
              ?seriesId,
              ?excluded,
            ],
          )
          .single;
      return ReadingTimeSummary(
        today: row['today'] as int,
        week: row['week'] as int,
        month: row['month'] as int,
        year: row['year'] as int,
        total: row['total'] as int,
      );
    }
    var d = 0, w = 0, m = 0, y = 0, total = 0;
    for (final session in _memory.values) {
      if (!visibility.includes(session.target.seriesId) ||
          (seriesId != null && session.target.seriesId != seriesId)) {
        continue;
      }
      final value = session.elapsedMilliseconds;
      total += value;
      if (session.localDay == today) d += value;
      if (session.localDay.compareTo(tomorrow) >= 0) continue;
      if (session.localDay.compareTo(week) >= 0) w += value;
      if (session.localDay.compareTo(month) >= 0) m += value;
      if (session.localDay.compareTo(year) >= 0) y += value;
    }
    return ReadingTimeSummary(
      today: d,
      week: w,
      month: m,
      year: y,
      total: total,
    );
  }

  List<ReadingTimeBucket> buckets(
    ReadingStatisticsPeriod period,
    DateTime anchor, {
    String? seriesId,
    ReadingStatisticsVisibility visibility =
        const ReadingStatisticsVisibility(),
  }) {
    final range = period.range(anchor);
    final start = range.start == null ? null : readingLocalDay(range.start!);
    final end = range.end == null ? null : readingLocalDay(range.end!);
    final prefix = switch (period) {
      ReadingStatisticsPeriod.year => 7,
      ReadingStatisticsPeriod.all => 4,
      _ => 10,
    };
    final totals = _bucketTotals(
      prefix: prefix,
      start: start,
      end: end,
      seriesId: seriesId,
      visibility: visibility,
    );
    final keys = switch (period) {
      ReadingStatisticsPeriod.all => totals.keys.toList()..sort(),
      ReadingStatisticsPeriod.year => [
        for (var month = 1; month <= 12; month++)
          readingLocalDay(DateTime(anchor.year, month)).substring(0, 7),
      ],
      _ => [
        for (
          var day = range.start!;
          day.isBefore(range.end!);
          day = DateTime(day.year, day.month, day.day + 1)
        )
          readingLocalDay(day),
      ],
    };
    return [for (final key in keys) ReadingTimeBucket(key, totals[key] ?? 0)];
  }

  /// One aggregate query for an entire local calendar year, including empty
  /// days. Month charts and the heatmap use the same stored day boundaries.
  List<ReadingTimeBucket> dailyBuckets(
    int year, {
    String? seriesId,
    ReadingStatisticsVisibility visibility =
        const ReadingStatisticsVisibility(),
  }) {
    final start = DateTime(year);
    final end = DateTime(year + 1);
    final totals = _bucketTotals(
      prefix: 10,
      start: readingLocalDay(start),
      end: readingLocalDay(end),
      seriesId: seriesId,
      visibility: visibility,
    );
    return [
      for (
        var day = start;
        day.isBefore(end);
        day = DateTime(day.year, day.month, day.day + 1)
      )
        ReadingTimeBucket(
          readingLocalDay(day),
          totals[readingLocalDay(day)] ?? 0,
        ),
    ];
  }

  Map<String, int> _bucketTotals({
    required int prefix,
    String? start,
    String? end,
    String? seriesId,
    required ReadingStatisticsVisibility visibility,
  }) {
    final totals = <String, int>{};
    final db = database;
    if (db != null) {
      final excluded = visibility._excludedIds;
      final where = [
        if (seriesId != null) 'series_id=?',
        if (start != null) 'local_day>=? AND local_day<?',
        if (excluded != null)
          'series_id NOT IN (SELECT value FROM json_each(?))',
        if (visibility.hideAll) '0',
      ];
      for (final row in db.select(
        '''
        SELECT substr(local_day,1,$prefix) AS bucket,
          SUM(elapsed_milliseconds) AS elapsed
        FROM reading_time_sessions
        ${where.isEmpty ? '' : 'WHERE ${where.join(' AND ')}'}
        GROUP BY bucket ORDER BY bucket
      ''',
        [
          ?seriesId,
          if (start != null) ...[start, end],
          ?excluded,
        ],
      )) {
        totals[row['bucket'] as String] = row['elapsed'] as int;
      }
    } else {
      for (final session in _memory.values) {
        if (!visibility.includes(session.target.seriesId) ||
            (seriesId != null && session.target.seriesId != seriesId)) {
          continue;
        }
        if (start != null &&
            (session.localDay.compareTo(start) < 0 ||
                session.localDay.compareTo(end!) >= 0)) {
          continue;
        }
        final key = session.localDay.substring(0, prefix);
        totals.update(
          key,
          (value) => value + session.elapsedMilliseconds,
          ifAbsent: () => session.elapsedMilliseconds,
        );
      }
    }
    return totals;
  }

  /// Daily detail is grouped by the volume's publication identity. Reading two
  /// file editions of the same volume contributes to the same volume total.
  List<ReadingVolumeTime> volumesForDay(
    DateTime day, {
    String? seriesId,
    ReadingStatisticsVisibility visibility =
        const ReadingStatisticsVisibility(),
  }) {
    final key = readingLocalDay(day);
    final db = database;
    if (db != null) {
      final excluded = visibility._excludedIds;
      final where = [
        'local_day=?',
        if (seriesId != null) 'series_id=?',
        if (excluded != null)
          'series_id NOT IN (SELECT value FROM json_each(?))',
        if (visibility.hideAll) '0',
      ];
      return [
        for (final row in db.select(
          '''
          SELECT series_id,series_title,publication_id,document_title,elapsed
          FROM (
            SELECT series_id,series_title,publication_id,document_title,
              SUM(elapsed_milliseconds) OVER (
                PARTITION BY series_id,publication_id
              ) AS elapsed,
              ROW_NUMBER() OVER (
                PARTITION BY series_id,publication_id
                ORDER BY updated_at DESC,session_id DESC
              ) AS position
            FROM reading_time_sessions
            WHERE ${where.join(' AND ')}
          ) WHERE position=1
          ORDER BY elapsed DESC,series_id,publication_id
          ''',
          [key, ?seriesId, ?excluded],
        ))
          ReadingVolumeTime(
            seriesId: row['series_id'] as String,
            seriesTitle: row['series_title'] as String,
            publicationId: row['publication_id'] as String,
            title: row['document_title'] as String,
            milliseconds: row['elapsed'] as int,
          ),
      ];
    }
    final totals = <(String, String), int>{};
    final latest = <(String, String), ReadingTimeSession>{};
    for (final session in _memory.values) {
      if (session.localDay != key ||
          !visibility.includes(session.target.seriesId) ||
          (seriesId != null && session.target.seriesId != seriesId)) {
        continue;
      }
      final volume = (session.target.seriesId, session.target.publicationId);
      totals.update(
        volume,
        (value) => value + session.elapsedMilliseconds,
        ifAbsent: () => session.elapsedMilliseconds,
      );
      final previous = latest[volume];
      if (previous == null ||
          session.updatedAt.isAfter(previous.updatedAt) ||
          (session.updatedAt == previous.updatedAt &&
              session.id.compareTo(previous.id) > 0)) {
        latest[volume] = session;
      }
    }
    return [
      for (final entry in totals.entries)
        ReadingVolumeTime(
          seriesId: entry.key.$1,
          seriesTitle: latest[entry.key]!.target.seriesTitle,
          publicationId: entry.key.$2,
          title: latest[entry.key]!.target.documentTitle,
          milliseconds: entry.value,
        ),
    ]..sort((a, b) {
      var order = b.milliseconds.compareTo(a.milliseconds);
      if (order == 0) order = a.seriesId.compareTo(b.seriesId);
      return order == 0 ? a.publicationId.compareTo(b.publicationId) : order;
    });
  }

  List<ReadingSeriesTime> seriesTotals({
    DateTime? from,
    DateTime? before,
    int limit = 50,
    ReadingStatisticsVisibility visibility =
        const ReadingStatisticsVisibility(),
  }) {
    final start = from == null ? null : readingLocalDay(from);
    final end = before == null ? null : readingLocalDay(before);
    final db = database;
    if (db != null) {
      final excluded = visibility._excludedIds;
      final where = [
        if (start != null) 'local_day>=?',
        if (end != null) 'local_day<?',
        if (excluded != null)
          'series_id NOT IN (SELECT value FROM json_each(?))',
        if (visibility.hideAll) '0',
      ];
      return [
        for (final row in db.select(
          '''
          SELECT times.series_id, SUM(times.elapsed_milliseconds) AS elapsed,
            (SELECT latest.series_title FROM reading_time_sessions latest
              WHERE latest.series_id=times.series_id
              ORDER BY latest.updated_at DESC LIMIT 1) AS title
          FROM reading_time_sessions times
          ${where.isEmpty ? '' : 'WHERE ${where.join(' AND ')}'}
          GROUP BY times.series_id ORDER BY elapsed DESC,times.series_id LIMIT ?
        ''',
          [?start, ?end, ?excluded, limit],
        ))
          ReadingSeriesTime(
            row['series_id'] as String,
            row['title'] as String,
            row['elapsed'] as int,
          ),
      ];
    }
    final values = <String, int>{};
    final latest = <String, ReadingTimeSession>{};
    for (final row in _memory.values) {
      if (!visibility.includes(row.target.seriesId) ||
          (start != null && row.localDay.compareTo(start) < 0) ||
          (end != null && row.localDay.compareTo(end) >= 0)) {
        continue;
      }
      final id = row.target.seriesId;
      values.update(
        id,
        (value) => value + row.elapsedMilliseconds,
        ifAbsent: () => row.elapsedMilliseconds,
      );
      if (latest[id] == null || row.updatedAt.isAfter(latest[id]!.updatedAt)) {
        latest[id] = row;
      }
    }
    final result =
        [
          for (final entry in values.entries)
            ReadingSeriesTime(
              entry.key,
              latest[entry.key]!.target.seriesTitle,
              entry.value,
            ),
        ]..sort((a, b) {
          final time = b.milliseconds.compareTo(a.milliseconds);
          return time == 0 ? a.seriesId.compareTo(b.seriesId) : time;
        });
    return result.take(limit).toList();
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_personalDataChanges?.cancel());
    super.dispose();
  }
}

ReadingTimeSession _readSession(Row row) => ReadingTimeSession(
  id: row['session_id'] as String,
  localDay: row['local_day'] as String,
  target: ReadingActivityTarget(
    documentId: row['document_id'] as String,
    publicationId: row['publication_id'] as String,
    seriesId: row['series_id'] as String,
    documentTitle: row['document_title'] as String,
    seriesTitle: row['series_title'] as String,
  ),
  startedAt: DateTime.parse(row['started_at'] as String).toUtc(),
  updatedAt: DateTime.parse(row['updated_at'] as String).toUtc(),
  elapsedMilliseconds: row['elapsed_milliseconds'] as int,
);

String _timeSyncId(ReadingTimeSession session) =>
    jsonEncode([session.id, session.localDay]);

Map<String, Object?> _timeSyncValue(ReadingTimeSession session) => {
  'documentId': session.target.documentId,
  'publicationId': session.target.publicationId,
  'seriesId': session.target.seriesId,
  'documentTitle': session.target.documentTitle,
  'seriesTitle': session.target.seriesTitle,
  'startedAt': session.startedAt.toUtc().toIso8601String(),
  'updatedAt': session.updatedAt.toUtc().toIso8601String(),
  'elapsedMilliseconds': session.elapsedMilliseconds,
};

bool _sameSessionAnchor(ReadingTimeSession a, ReadingTimeSession b) =>
    a.id == b.id &&
    a.localDay == b.localDay &&
    a.target.documentId == b.target.documentId &&
    a.target.publicationId == b.target.publicationId &&
    a.target.seriesId == b.target.seriesId &&
    a.startedAt.toUtc() == b.startedAt.toUtc();

void _validateTimeSyncValue(String id, Map<String, Object?>? value) {
  _timeFromSync(id, value);
}

ReadingTimeSession _timeFromSync(String id, Map<String, Object?>? value) {
  final identity = jsonDecode(id);
  if (identity is! List ||
      identity.length != 2 ||
      identity.any((item) => item is! String) ||
      jsonEncode(identity) != id) {
    throw const FormatException('Invalid reading time identity');
  }
  final sessionId = identity[0] as String;
  final day = identity[1] as String;
  _timeIdentifier(sessionId);
  final dayTime = DateTime.tryParse('${day}T00:00:00.000Z');
  if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(day) ||
      dayTime == null ||
      readingLocalDay(dayTime) != day) {
    throw const FormatException('Invalid reading time local day');
  }
  const fields = {
    'documentId',
    'publicationId',
    'seriesId',
    'documentTitle',
    'seriesTitle',
    'startedAt',
    'updatedAt',
    'elapsedMilliseconds',
  };
  if (value == null ||
      value.length != fields.length ||
      !value.keys.toSet().containsAll(fields)) {
    throw const FormatException('Invalid reading time content');
  }
  for (final name in ['documentId', 'publicationId', 'seriesId']) {
    _timeIdentifier(value[name]);
  }
  for (final name in ['documentTitle', 'seriesTitle']) {
    final title = value[name];
    if (title is! String || title.length > 10000 || title.contains('\u0000')) {
      throw const FormatException('Invalid reading time title');
    }
  }
  final elapsed = value['elapsedMilliseconds'];
  // Two calendar days allows daylight-saving and clock corrections while
  // bounding incoming arithmetic. The local day is retained, never rebucketed
  // to the receiving device's timezone.
  if (elapsed is! int ||
      elapsed <= 0 ||
      elapsed > const Duration(days: 2).inMilliseconds) {
    throw const FormatException('Invalid reading time duration');
  }
  return ReadingTimeSession(
    id: sessionId,
    localDay: day,
    target: ReadingActivityTarget(
      documentId: value['documentId'] as String,
      publicationId: value['publicationId'] as String,
      seriesId: value['seriesId'] as String,
      documentTitle: value['documentTitle'] as String,
      seriesTitle: value['seriesTitle'] as String,
    ),
    startedAt: _timeDate(value['startedAt']),
    updatedAt: _timeDate(value['updatedAt']),
    elapsedMilliseconds: elapsed,
  );
}

void _timeIdentifier(Object? value) {
  if (value is! String ||
      value.trim().isEmpty ||
      value.length > 512 ||
      RegExp(r'[\x00-\x1f\x7f]').hasMatch(value)) {
    throw const FormatException('Invalid reading time source');
  }
}

DateTime _timeDate(Object? value) {
  if (value is! String) {
    throw const FormatException('Invalid reading time date');
  }
  final date = DateTime.tryParse(value);
  if (date == null || !date.isUtc || date.toUtc().toIso8601String() != value) {
    throw const FormatException('Invalid reading time date');
  }
  return date;
}
