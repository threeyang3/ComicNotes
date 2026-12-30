import 'dart:convert';

import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:sqlite3/sqlite3.dart';

import 'moegirl_publication_client.dart';
import 'moegirl_publication_link.dart';
import 'publication_search_candidate.dart';
import 'publication_status_adoption.dart';
import 'serialization_status.dart';
import 'series_metadata.dart' show matchName;
import 'wikipedia_publication.dart';
import 'wikipedia_publication_client.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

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
    this.adoptedAt,
    this.range,
    this.userLabel,
    this.unsupportedReason,
    this.serialization,
  });

  final WikipediaPageIdentity page;
  final int revision;
  final DateTime fetchedAt;
  final DateTime? adoptedAt;
  final WikipediaPublicationRange? range;
  final String? userLabel;
  final String? unsupportedReason;
  final SerializationEvidence? serialization;

  Uri get sourceUri {
    final anchor = range?.anchor;
    return anchor == null ? page.uri : page.uri.replace(fragment: anchor);
  }
}

/// Stores a single confirmed publication reference per series.
class WikipediaPublicationService {
  WikipediaPublicationService(
    this._database, {
    WikipediaPublicationClient? client,
    WikipediaPublicationClient? japaneseClient,
    MoegirlPublicationClient? moegirlClient,
    DateTime Function()? now,
    this.onOrganizationChanged,
  }) : _client = client ?? WikipediaPublicationClient(),
       _japaneseClient =
           japaneseClient ??
           WikipediaPublicationClient(
             source: PublicationSource.japaneseWikipedia,
           ),
       _moegirlClient = moegirlClient ?? MoegirlPublicationClient(),
       _now = now ?? DateTime.now;

  final Database _database;
  final void Function()? onOrganizationChanged;
  final WikipediaPublicationClient _client;
  final WikipediaPublicationClient _japaneseClient;
  final MoegirlPublicationClient _moegirlClient;
  final DateTime Function() _now;
  final _refreshRequests = <String, Object>{};

  WikipediaPublicationReference? reference(String seriesId) =>
      _readReference(_storedData(seriesId));

  int? publicationVolumeCount(String seriesId) =>
      reference(seriesId)?.range?.japaneseVolumeCount;

  WikipediaPublicationReference? legacyReference(String seriesId) =>
      _readReference(_storedData(seriesId)['legacy'] as Map<String, dynamic>?);

  WikipediaPublicationReference? pendingCorrection(String seriesId) =>
      _readReference(_storedData(seriesId)['pending'] as Map<String, dynamic>?);

  Uri? moegirlLink(String seriesId) {
    final link = _storedData(seriesId)['moegirlLink'] as String?;
    return link == null ? null : Uri.tryParse(link);
  }

  void setMoegirlLink(String seriesId, Uri? link) {
    final data = _storedData(seriesId);
    if (link == null) {
      data.remove('moegirlLink');
    } else {
      data['moegirlLink'] = link.toString();
    }
    _persist(seriesId, data);
  }

  Map<String, dynamic> _storedData(String seriesId) {
    final rows = _database.select(
      'SELECT data FROM series_wikipedia_publication WHERE series_id = ?',
      [seriesId],
    );
    return rows.isEmpty
        ? <String, dynamic>{}
        : jsonDecode(rows.single['data'] as String) as Map<String, dynamic>;
  }

  WikipediaPublicationReference? _readReference(Map<String, dynamic>? data) {
    if (data == null || data['pageId'] == null) return null;
    final range = data['range'] as Map<String, dynamic>?;
    final url = data['url'] as String?;
    final source = data['source'] as String?;
    return WikipediaPublicationReference(
      page: WikipediaPageIdentity(
        pageId: data['pageId'] as int,
        title: data['title'] as String,
        uri: url == null ? null : Uri.parse(url),
        source: source == null
            ? PublicationSource.wikipedia
            : PublicationSource.values.byName(source),
      ),
      revision: data['revision'] as int,
      fetchedAt: DateTime.parse(data['fetchedAt'] as String),
      adoptedAt: DateTime.tryParse(data['adoptedAt'] as String? ?? ''),
      range: range == null ? null : WikipediaPublicationRange.fromJson(range),
      userLabel: data['userLabel'] as String?,
      unsupportedReason: data['unsupportedReason'] as String?,
      serialization: SerializationEvidence.fromJson(data['serialization']),
    );
  }

  /// Publishes results as each source completes its search.
  Future<PublicationSearchResult> searchCandidates(
    Iterable<String> names, {
    CancellationToken? cancellation,
    void Function(PublicationSearchResult)? onProgress,
  }) async {
    cancellation?.throwIfCancelled();
    final queries = <String, String>{};
    for (final name in names) {
      final trimmed = name.trim();
      if (trimmed.isEmpty) continue;
      queries.putIfAbsent(trimmed.toLowerCase(), () => trimmed);
    }
    if (queries.isEmpty) return const PublicationSearchResult(candidates: []);
    final activeSources = PublicationSource.searchOrderFor();
    final titleKeys = queries.values.map(matchName).toSet();
    final unavailable = <PublicationSource>{};
    final completed = <PublicationSource, List<PublicationSearchCandidate>>{};

    Future<List<PublicationSearchCandidate>> search(
      PublicationSource source,
    ) async {
      final find = switch (source) {
        PublicationSource.wikipedia => _client.search,
        PublicationSource.japaneseWikipedia => _japaneseClient.search,
        PublicationSource.moegirl => _moegirlClient.search,
      };
      final articles = <Uri, PublicationSearchCandidate>{};
      for (final query in queries.values) {
        cancellation?.throwIfCancelled();
        try {
          final pending = find(query, cancellation: cancellation);
          final matches = await (cancellation?.wait(pending) ?? pending);
          for (final match in matches) {
            articles.putIfAbsent(match.uri.removeFragment(), () => match);
          }
        } on WikipediaPublicationException {
          cancellation?.throwIfCancelled();
          unavailable.add(source);
          break;
        }
      }
      return articles.values.toList();
    }

    bool exact(PublicationSearchCandidate match) =>
        titleKeys.contains(matchName(match.title));

    PublicationSearchResult snapshot() {
      final results = [
        for (final source in activeSources) ...?completed[source],
      ];
      return PublicationSearchResult(
        candidates: List.unmodifiable([
          ...results.where(exact),
          ...results.where((match) => !exact(match)),
        ]),
        unavailableSources: Set.unmodifiable(unavailable),
      );
    }

    await Future.wait(
      activeSources.map((source) async {
        final matches = await search(source);
        cancellation?.throwIfCancelled();
        completed[source] = matches;
        onProgress?.call(snapshot());
      }),
    );
    cancellation?.throwIfCancelled();
    return snapshot();
  }

  Future<WikipediaPublicationPreview> preview(
    String link, {
    CancellationToken? cancellation,
    WikipediaPublicationReference? previous,
  }) async {
    final moegirl = parseMoegirlPublicationLink(link);
    final WikipediaPage page;
    if (moegirl != null) {
      page = await _moegirlClient.fetch(
        link: moegirl.toString(),
        cancellation: cancellation,
      );
    } else if (WikipediaPublicationClient.sourceForLink(link) ==
        PublicationSource.japaneseWikipedia) {
      page = await _japaneseClient.fetch(
        link: link,
        cancellation: cancellation,
      );
    } else {
      page = await _client.fetch(link: link, cancellation: cancellation);
    }
    return _parse(page, cancellation, previous);
  }

  Future<WikipediaPublicationPreview> reconfirm(
    WikipediaPublicationReference reference, {
    CancellationToken? cancellation,
  }) async {
    final page = switch (reference.page.source) {
      PublicationSource.wikipedia => await _client.fetch(
        pageId: reference.page.pageId,
        cancellation: cancellation,
      ),
      PublicationSource.japaneseWikipedia => await _japaneseClient.fetch(
        pageId: reference.page.pageId,
        cancellation: cancellation,
      ),
      PublicationSource.moegirl => await _moegirlClient.fetch(
        previous: reference.page,
        cancellation: cancellation,
      ),
    };
    return _parse(page, cancellation, reference);
  }

  WikipediaPublicationPreview _parse(
    WikipediaPage page,
    CancellationToken? cancellation,
    WikipediaPublicationReference? previous,
  ) {
    cancellation?.throwIfCancelled();
    final now = _now();
    final parsed = WikipediaPublicationParser.parse(
      page.html,
      today: now,
      japaneseWikipedia:
          page.identity.source == PublicationSource.japaneseWikipedia,
    );
    final ranges = [
      for (final range in parsed.ranges)
        if (range.isJapaneseOriginal)
          _preserveSchedule(previous, page.identity, range),
    ];
    final result = WikipediaPublicationParse(
      reasons: [
        if (ranges.isEmpty &&
            (page.identity.source != PublicationSource.japaneseWikipedia ||
                parsed.reasons.isEmpty))
          tr('没有找到可确认的日版普通单行本卷数。'),
        ...parsed.reasons,
      ],
      ranges: ranges,
      serialization: parsed.serialization,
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
    bool notify = true,
  }) {
    if (range == null
        ? preview.result.ranges.isNotEmpty
        : !range.isJapaneseOriginal || !preview.result.ranges.contains(range)) {
      throw WikipediaPublicationException(tr('请确认一个日本原版普通单行本出版范围。'));
    }
    final previous = reference(seriesId);
    _rejectOlder(previous, preview);
    if (range == null && previous?.range != null) {
      throw WikipediaPublicationException(tr('目前无法识别出版范围，已保留上次结果。'));
    }
    final confirmed = range == null
        ? null
        : _preserveSchedule(previous, preview.page, range);
    if (previous?.range?.japaneseVolumeCount != null &&
        confirmed?.japaneseVolumeCount == null) {
      throw WikipediaPublicationException(tr('目前无法确认已发行卷数，已保留上次结果。'));
    }
    _write(
      seriesId,
      _fromPreview(preview, confirmed, userLabel?.trim()),
      adoptedAt: _now().toUtc(),
      notify: notify,
    );
    _refreshRequests.remove(seriesId);
  }

  Future<void> refresh(
    String seriesId, {
    CancellationToken? cancellation,
  }) async {
    final previous = reference(seriesId);
    if (previous == null || _refreshRequests.containsKey(seriesId)) return;
    final oldRange = previous.range;
    if (oldRange != null && !oldRange.isJapaneseOriginal) {
      throw WikipediaPublicationException(tr('历史出版范围需重新确认日版，已保留上次记录。'));
    }
    final request = _refreshRequests[seriesId] = Object();
    try {
      final preview = await reconfirm(previous, cancellation: cancellation);
      cancellation?.throwIfCancelled();
      if (!identical(request, _refreshRequests[seriesId])) return;
      _rejectOlder(previous, preview);
      final matches = preview.result.ranges.where(
        (range) => range.key == oldRange?.key,
      );
      final infobox = preview.result.ranges
          .where((range) => range.reportedCount != null)
          .singleOrNull;
      final oldCount = oldRange?.japaneseVolumeCount;
      final addedInfobox = oldCount == null && infobox != null;
      final range = addedInfobox
          ? infobox
          : matches.singleOrNull ??
                (oldRange?.reportedCount != null
                    ? preview.result.ranges
                          .where((range) => range.japaneseVolumeCount != null)
                          .singleOrNull
                    : null);
      if (!preview.page.sameArticle(previous.page) ||
          (range == null &&
              (oldRange != null || preview.result.ranges.isNotEmpty))) {
        throw WikipediaPublicationException(tr('出版范围已变化，请重新确认。已保留上次结果。'));
      }
      final nextCount = range?.japaneseVolumeCount;
      if (oldCount != null && nextCount == null) {
        throw WikipediaPublicationException(tr('目前无法确认已发行卷数，已保留上次结果。'));
      }
      final candidate = _fromPreview(preview, range, previous.userLabel);
      if ((oldCount != null && nextCount != null && nextCount < oldCount) ||
          (!addedInfobox &&
              preview.revision == previous.revision &&
              !_sameRecords(oldRange, range))) {
        _persist(seriesId, {
          ..._storedData(seriesId),
          'pending': _referenceData(candidate),
        });
      } else {
        _write(seriesId, candidate);
      }
    } finally {
      if (identical(request, _refreshRequests[seriesId])) {
        _refreshRequests.remove(seriesId);
      }
    }
  }

  void remove(String seriesId) {
    _persist(seriesId, _extraData(_storedData(seriesId)));
    _refreshRequests.remove(seriesId);
  }

  void acceptCorrection(
    String seriesId,
    WikipediaPublicationReference candidate,
  ) {
    _checkPending(seriesId, candidate);
    _write(seriesId, candidate, adoptedAt: _now().toUtc());
    _refreshRequests.remove(seriesId);
  }

  void discardCorrection(
    String seriesId,
    WikipediaPublicationReference candidate,
  ) {
    _checkPending(seriesId, candidate);
    _persist(seriesId, _storedData(seriesId)..remove('pending'));
  }

  void _checkPending(String seriesId, WikipediaPublicationReference candidate) {
    final pending = pendingCorrection(seriesId);
    if (pending == null ||
        jsonEncode(_referenceData(pending)) !=
            jsonEncode(_referenceData(candidate))) {
      throw WikipediaPublicationException(tr('待确认记录已变化，请重新核对。'));
    }
  }

  void _rejectOlder(
    WikipediaPublicationReference? previous,
    WikipediaPublicationPreview preview,
  ) {
    if (previous != null &&
        previous.page.sameArticle(preview.page) &&
        preview.revision < previous.revision) {
      throw WikipediaPublicationException(tr('收到的正文修订较旧，已保留上次结果。'));
    }
  }

  WikipediaPublicationReference _fromPreview(
    WikipediaPublicationPreview preview,
    WikipediaPublicationRange? range,
    String? userLabel,
  ) => WikipediaPublicationReference(
    page: preview.page,
    revision: preview.revision,
    fetchedAt: preview.fetchedAt,
    range: range,
    userLabel: userLabel == null || userLabel.isEmpty ? null : userLabel,
    serialization: preview.result.serialization,
    unsupportedReason: range == null
        ? preview.result.reasons.firstOrNull ?? tr('未找到可确认的发行卷数。')
        : null,
  );

  void _write(
    String seriesId,
    WikipediaPublicationReference reference, {
    DateTime? adoptedAt,
    bool notify = true,
  }) {
    final stored = _storedData(seriesId);
    final extra = _extraData(stored);
    final previous = _readReference(stored);
    if (previous != null && previous.range?.isJapaneseOriginal == false) {
      extra['legacy'] ??= _referenceData(previous);
    }
    _persist(seriesId, {
      ...extra,
      ..._referenceData(reference),
      if (adoptedAt != null && adoptedAt != reference.fetchedAt)
        'adoptedAt': adoptedAt.toIso8601String(),
    }, notify: notify);
  }

  Map<String, dynamic> _referenceData(
    WikipediaPublicationReference reference,
  ) => {
    'source': reference.page.source.name,
    'pageId': reference.page.pageId,
    'title': reference.page.title,
    'url': reference.page.uri.toString(),
    'revision': reference.revision,
    'fetchedAt': reference.fetchedAt.toIso8601String(),
    if (reference.adoptedAt case final time?)
      'adoptedAt': time.toIso8601String(),
    'range': reference.range?.toJson(),
    'userLabel': ?reference.userLabel,
    'unsupportedReason': ?reference.unsupportedReason,
    if (reference.serialization case final evidence?)
      'serialization': evidence.toJson(),
  };

  Map<String, dynamic> _extraData(Map<String, dynamic> data) => {
    if (data['legacy'] case final Object legacy) 'legacy': legacy,
    if (data['moegirlLink'] case final Object link) 'moegirlLink': link,
  };

  void _persist(
    String seriesId,
    Map<String, dynamic> data, {
    bool notify = true,
  }) {
    _database.execute('SAVEPOINT adopt_publication_reference');
    var changed = false;
    try {
      if (data.isEmpty) {
        _database.execute(
          'DELETE FROM series_wikipedia_publication WHERE series_id = ?',
          [seriesId],
        );
      } else {
        _database.execute(
          '''INSERT INTO series_wikipedia_publication (series_id, data) VALUES (?, ?)
             ON CONFLICT(series_id) DO UPDATE SET data = excluded.data
             WHERE data != excluded.data''',
          [seriesId, jsonEncode(data)],
        );
      }
      changed = _database.updatedRows > 0;
      changed = adoptPublicationStatus(_database, seriesId) || changed;
      _database.execute('RELEASE adopt_publication_reference');
    } catch (_) {
      _database.execute('ROLLBACK TO adopt_publication_reference');
      _database.execute('RELEASE adopt_publication_reference');
      rethrow;
    }
    if (changed && notify) onOrganizationChanged?.call();
  }
}

bool _sameRecords(
  WikipediaPublicationRange? left,
  WikipediaPublicationRange? right,
) {
  if (left == null || right == null) return left == right;
  final a = left.reportedCount;
  final b = right.reportedCount;
  if (a?.count != b?.count || a?.field != b?.field || a?.value != b?.value) {
    return false;
  }
  if (left.records.length != right.records.length) return false;
  final records = {
    for (final row in left.records) row.volume: (row.date, row.status),
  };
  return right.records.every(
    (row) => records[row.volume] == (row.date, row.status),
  );
}

WikipediaPublicationRange _preserveSchedule(
  WikipediaPublicationReference? previous,
  WikipediaPageIdentity page,
  WikipediaPublicationRange current,
) {
  final oldRange = previous?.range;
  if (current.reportedCount != null ||
      oldRange == null ||
      oldRange.key != current.key ||
      !previous!.page.sameArticle(page)) {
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
    japanesePublisher: current.japanesePublisher,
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
