import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:sqlite3/sqlite3.dart';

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

enum ReadingStatisticsPeriod {
  day('日'),
  week('周'),
  month('月'),
  year('年'),
  all('累计');

  const ReadingStatisticsPeriod(this.label);
  final String label;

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
  if (seconds == 0) return '0 分钟';
  if (seconds < 60) return '$seconds 秒';
  final minutes = seconds ~/ 60;
  if (minutes < 60) return '$minutes 分钟';
  final remaining = minutes % 60;
  return '${minutes ~/ 60} 小时${remaining == 0 ? '' : ' $remaining 分钟'}';
}

/// Local personal history, independent of the library's file lifetime. The
/// database migration creates its table; previews can use the in-memory form.
class ReadingStatisticsStore extends ChangeNotifier {
  ReadingStatisticsStore([this.database]);
  final Database? database;
  final _memory = <(String, String), ReadingTimeSession>{};
  bool _notificationPending = false, _disposed = false;

  void save(ReadingTimeSession session) {
    if (session.elapsedMilliseconds <= 0) return;
    final db = database;
    if (db == null) {
      final key = (session.id, session.localDay);
      final previous = _memory[key];
      if (previous != null &&
          previous.elapsedMilliseconds >= session.elapsedMilliseconds) {
        return;
      }
      _memory[key] = session;
    } else {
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

  ReadingTimeSummary summary({DateTime? now, String? seriesId}) {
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
      final row = db
          .select(
            '''
        SELECT COALESCE(SUM(elapsed_milliseconds),0) AS total,
          COALESCE(SUM(CASE WHEN local_day=? THEN elapsed_milliseconds ELSE 0 END),0) AS today,
          COALESCE(SUM(CASE WHEN local_day>=? AND local_day<? THEN elapsed_milliseconds ELSE 0 END),0) AS week,
          COALESCE(SUM(CASE WHEN local_day>=? AND local_day<? THEN elapsed_milliseconds ELSE 0 END),0) AS month,
          COALESCE(SUM(CASE WHEN local_day>=? AND local_day<? THEN elapsed_milliseconds ELSE 0 END),0) AS year
        FROM reading_time_sessions ${seriesId == null ? '' : 'WHERE series_id=?'}
      ''',
            [today, week, tomorrow, month, tomorrow, year, tomorrow, ?seriesId],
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
      if (seriesId != null && session.target.seriesId != seriesId) continue;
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
  List<ReadingTimeBucket> dailyBuckets(int year, {String? seriesId}) {
    final start = DateTime(year);
    final end = DateTime(year + 1);
    final totals = _bucketTotals(
      prefix: 10,
      start: readingLocalDay(start),
      end: readingLocalDay(end),
      seriesId: seriesId,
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
  }) {
    final totals = <String, int>{};
    final db = database;
    if (db != null) {
      final where = [
        if (seriesId != null) 'series_id=?',
        if (start != null) 'local_day>=? AND local_day<?',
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
        ],
      )) {
        totals[row['bucket'] as String] = row['elapsed'] as int;
      }
    } else {
      for (final session in _memory.values) {
        if (seriesId != null && session.target.seriesId != seriesId) continue;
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
  List<ReadingVolumeTime> volumesForDay(DateTime day, {String? seriesId}) {
    final key = readingLocalDay(day);
    final db = database;
    if (db != null) {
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
            WHERE local_day=? ${seriesId == null ? '' : 'AND series_id=?'}
          ) WHERE position=1
          ORDER BY elapsed DESC,series_id,publication_id
          ''',
          [key, ?seriesId],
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
  }) {
    final start = from == null ? null : readingLocalDay(from);
    final end = before == null ? null : readingLocalDay(before);
    final db = database;
    if (db != null) {
      final where = [
        if (start != null) 'local_day>=?',
        if (end != null) 'local_day<?',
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
          [?start, ?end, limit],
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
      if ((start != null && row.localDay.compareTo(start) < 0) ||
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
    super.dispose();
  }
}
