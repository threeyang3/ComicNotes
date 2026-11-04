import 'dart:convert';

import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:sqlite3/sqlite3.dart';

import 'wikipedia_publication.dart';
import 'wikipedia_publication_client.dart';

class WikipediaPublicationPreview {
  const WikipediaPublicationPreview({
    required this.page,
    required this.revision,
    required this.fetchedAt,
    required this.result,
  });

  final WikipediaPageIdentity page;
  final int revision;
  final DateTime fetchedAt;
  final WikipediaPublicationParse result;
}

class WikipediaPublicationReference {
  const WikipediaPublicationReference({
    required this.page,
    required this.revision,
    required this.fetchedAt,
    this.range,
    this.userLabel,
    this.unsupportedReason,
  });

  final WikipediaPageIdentity page;
  final int revision;
  final DateTime fetchedAt;
  final WikipediaPublicationRange? range;
  final String? userLabel;
  final String? unsupportedReason;

  Uri get sourceUri {
    final anchor = range?.anchor;
    return anchor == null ? page.uri : page.uri.replace(fragment: anchor);
  }
}

/// Owns a single source-specific snapshot per series. Reads are entirely local.
class WikipediaPublicationService {
  WikipediaPublicationService(
    this._database, {
    WikipediaPublicationClient? client,
    DateTime Function()? now,
  }) : _client = client ?? WikipediaPublicationClient(),
       _now = now ?? DateTime.now;

  final Database _database;
  final WikipediaPublicationClient _client;
  final DateTime Function() _now;
  final _refreshRequests = <String, Object>{};

  WikipediaPublicationReference? reference(String seriesId) {
    final rows = _database.select(
      'SELECT data FROM series_wikipedia_publication WHERE series_id = ?',
      [seriesId],
    );
    if (rows.isEmpty) return null;
    final data =
        jsonDecode(rows.single['data'] as String) as Map<String, dynamic>;
    final range = data['range'] as Map<String, dynamic>?;
    final url = data['url'] as String?;
    return WikipediaPublicationReference(
      page: WikipediaPageIdentity(
        pageId: data['pageId'] as int,
        title: data['title'] as String,
        uri: url == null ? null : Uri.parse(url),
      ),
      revision: data['revision'] as int,
      fetchedAt: DateTime.parse(data['fetchedAt'] as String),
      range: range == null ? null : WikipediaPublicationRange.fromJson(range),
      userLabel: data['userLabel'] as String?,
      unsupportedReason: data['unsupportedReason'] as String?,
    );
  }

  Future<WikipediaPublicationPreview> preview(
    String link, {
    CancellationToken? cancellation,
    WikipediaPublicationReference? previous,
  }) async {
    final page = await _client.fetch(link: link, cancellation: cancellation);
    return _parse(page, cancellation, previous);
  }

  Future<WikipediaPublicationPreview> reconfirm(
    WikipediaPublicationReference reference, {
    CancellationToken? cancellation,
  }) async {
    final page = await _client.fetch(
      pageId: reference.page.pageId,
      cancellation: cancellation,
    );
    return _parse(page, cancellation, reference);
  }

  WikipediaPublicationPreview _parse(
    WikipediaPage page,
    CancellationToken? cancellation,
    WikipediaPublicationReference? previous,
  ) {
    cancellation?.throwIfCancelled();
    final now = _now();
    final parsed = WikipediaPublicationParser.parse(page.html, today: now);
    final result = WikipediaPublicationParse(
      reasons: parsed.reasons,
      ranges: [
        for (final range in parsed.ranges)
          _preserveSchedule(previous, page.identity, range),
      ],
    );
    return WikipediaPublicationPreview(
      page: page.identity,
      revision: page.revision,
      fetchedAt: now.toUtc(),
      result: result,
    );
  }

  void save(
    String seriesId,
    WikipediaPublicationPreview preview, {
    WikipediaPublicationRange? range,
    String? userLabel,
  }) {
    if (range == null
        ? preview.result.ranges.isNotEmpty
        : !preview.result.ranges.contains(range)) {
      throw const WikipediaPublicationException('请确认一个可用的出版范围。');
    }
    final previous = reference(seriesId);
    if (range == null && previous?.range != null) {
      throw const WikipediaPublicationException('目前无法识别出版范围，已保留上次结果。');
    }
    _write(
      seriesId,
      preview,
      range == null ? null : _preserveSchedule(previous, preview.page, range),
      userLabel?.trim(),
    );
    _refreshRequests.remove(seriesId);
  }

  Future<void> refresh(
    String seriesId, {
    CancellationToken? cancellation,
  }) async {
    final previous = reference(seriesId);
    if (previous == null || _refreshRequests.containsKey(seriesId)) return;
    final request = _refreshRequests[seriesId] = Object();
    try {
      final preview = await reconfirm(previous, cancellation: cancellation);
      cancellation?.throwIfCancelled();
      if (!identical(request, _refreshRequests[seriesId])) return;
      final oldRange = previous.range;
      final matches = preview.result.ranges.where(
        (range) => range.key == oldRange?.key,
      );
      if (preview.page.pageId != previous.page.pageId ||
          (oldRange == null
              ? preview.result.ranges.isNotEmpty
              : matches.length != 1)) {
        throw const WikipediaPublicationException('出版范围已变化，请重新确认。已保留上次结果。');
      }
      _write(seriesId, preview, matches.singleOrNull, previous.userLabel);
    } finally {
      if (identical(request, _refreshRequests[seriesId])) {
        _refreshRequests.remove(seriesId);
      }
    }
  }

  void remove(String seriesId) {
    _database.execute(
      'DELETE FROM series_wikipedia_publication WHERE series_id = ?',
      [seriesId],
    );
    _refreshRequests.remove(seriesId);
  }

  void _write(
    String seriesId,
    WikipediaPublicationPreview preview,
    WikipediaPublicationRange? range,
    String? userLabel,
  ) {
    final data = jsonEncode({
      'pageId': preview.page.pageId,
      'title': preview.page.title,
      'url': preview.page.uri.toString(),
      'revision': preview.revision,
      'fetchedAt': preview.fetchedAt.toIso8601String(),
      'range': range?.toJson(),
      if (userLabel != null && userLabel.isNotEmpty) 'userLabel': userLabel,
      if (range == null)
        'unsupportedReason':
            preview.result.reasons.firstOrNull ?? '未找到标准漫画出版表。',
    });
    _database.execute(
      '''INSERT INTO series_wikipedia_publication (series_id, data) VALUES (?, ?)
         ON CONFLICT(series_id) DO UPDATE SET data = excluded.data''',
      [seriesId, data],
    );
  }
}

WikipediaPublicationRange _preserveSchedule(
  WikipediaPublicationReference? previous,
  WikipediaPageIdentity page,
  WikipediaPublicationRange current,
) {
  final oldRange = previous?.range;
  if (oldRange == null ||
      oldRange.key != current.key ||
      previous?.page.pageId != page.pageId) {
    return current;
  }
  final scheduled = {
    for (final record in oldRange.records)
      if (record.status == WikipediaVolumeStatus.scheduled)
        record.volume: record.date,
  };
  if (scheduled.isEmpty) return current;
  return WikipediaPublicationRange(
    section: current.section,
    headers: current.headers,
    anchor: current.anchor,
    records: [
      for (final record in current.records)
        if (record.status != WikipediaVolumeStatus.scheduled &&
            record.date != null &&
            scheduled[record.volume] == record.date)
          WikipediaVolumeRecord(
            volume: record.volume,
            date: record.date,
            status: WikipediaVolumeStatus.scheduled,
          )
        else
          record,
    ],
  );
}
