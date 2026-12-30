import 'dart:convert';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';

import 'comic_discovery.dart';
import 'discovery_store.dart';
import 'publication_search_candidate.dart';
import 'series_metadata.dart';
import 'metadata_identity.dart';
import 'wikipedia_publication.dart';
import 'wikipedia_publication_service.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

class SeriesEnrichmentResults {
  const SeriesEnrichmentResults({
    required this.bangumi,
    required this.bangumiDefault,
    required this.articles,
    required this.article,
    required this.unavailable,
  });

  final List<SeriesMetadata> bangumi;
  final SeriesMetadata? bangumiDefault;
  final List<PublicationSearchCandidate> articles;
  final WikipediaPublicationPreview? article;
  final List<String> unavailable;
}

class SeriesOneClickEnrichment {
  SeriesOneClickEnrichment(this.model, this.series);

  final ComicDiscovery model;
  final Series series;

  String get seriesId => series.id.value;
  WikipediaPublicationService? get wikipedia => model.wikipedia;

  String snapshot() {
    final db = model.store.db;
    return jsonEncode([
      db
          .select(
            'SELECT title, original_title, author, description, cover_uri, publication_status '
            'FROM series WHERE id = ?',
            [seriesId],
          )
          .map(Map<String, Object?>.from)
          .toList(),
      db
          .select(
            'SELECT field FROM series_field_locks WHERE series_id = ? ORDER BY field',
            [seriesId],
          )
          .map((row) => row['field'])
          .toList(),
      model.store.metadataRecord(seriesId)?.recordedAt,
      db.select(
        'SELECT data FROM series_wikipedia_publication WHERE series_id = ?',
        [seriesId],
      ).firstOrNull?['data'],
    ]);
  }

  Future<SeriesEnrichmentResults> search(CancellationToken cancellation) async {
    final stored = model.store.metadata(seriesId);
    final current = model.catalog.findSeries(series.id) ?? series;
    final names = <String>{
      current.title,
      ?current.originalTitle,
      if (stored != null) ...SeriesMetadata(stored).names,
    }.where((name) => name.trim().isNotEmpty).toList();
    final unavailable = <String>[];
    final pending = await (
      _findBangumi(names, unavailable, cancellation),
      _findArticles(names, unavailable, cancellation),
    ).wait;
    cancellation.throwIfCancelled();
    final (matches, articles) = pending;
    final retained = matches
        .where((item) => item.matchesStored(stored))
        .firstOrNull;
    final exact = matches is PartialMetadataResults
        ? null
        : matches.where((item) => names.any(item.matches)).singleOrNull;
    final article = await _previewBest(
      articles,
      {...names, ...?(retained ?? exact)?.names}.toList(),
      unavailable,
      cancellation,
    );
    return SeriesEnrichmentResults(
      bangumi: matches,
      bangumiDefault: retained ?? exact,
      articles: articles,
      article: article,
      unavailable: List.unmodifiable(unavailable),
    );
  }

  Future<List<SeriesMetadata>> _findBangumi(
    List<String> names,
    List<String> unavailable,
    CancellationToken cancellation,
  ) async {
    final matches = <MetadataIdentity, SeriesMetadata>{};
    var partial = false;
    try {
      for (final name in names.take(2)) {
        final found = await cancellation.wait(model.searchMetadata(name));
        if (found is PartialMetadataResults) partial = true;
        for (final item in found) {
          matches.putIfAbsent(item.identity, () => item);
        }
        if (matches.values.any((item) => names.any(item.matches))) break;
      }
    } catch (_) {
      cancellation.throwIfCancelled();
      partial = true;
    }
    if (partial) {
      unavailable.add(AppLocale.isJapanese ? tr('日文维基百科') : 'Bangumi');
      return PartialMetadataResults(matches.values);
    }
    return matches.values.toList(growable: false);
  }

  Future<List<PublicationSearchCandidate>> _findArticles(
    List<String> names,
    List<String> unavailable,
    CancellationToken cancellation,
  ) async {
    final service = wikipedia;
    if (service == null) return const [];
    try {
      final result = await service.searchCandidates(
        names.take(3),
        cancellation: cancellation,
      );
      unavailable.addAll(
        result.unavailableSources.map((source) => source.label),
      );
      return result.candidates;
    } catch (_) {
      cancellation.throwIfCancelled();
      unavailable.addAll(
        PublicationSource.searchOrderFor().map((source) => source.label),
      );
      return const [];
    }
  }

  Future<WikipediaPublicationPreview?> _previewBest(
    List<PublicationSearchCandidate> articles,
    List<String> names,
    List<String> unavailable,
    CancellationToken cancellation,
  ) async {
    final keys = names.map(matchName).toSet();
    final exact = articles.where(
      (item) => keys.contains(matchName(item.title)),
    );
    final previews = await Future.wait([
      for (final source in PublicationSource.searchOrderFor())
        if (exact.where((item) => item.source == source).singleOrNull
            case final candidate?)
          () async {
            try {
              final result = await preview(candidate, cancellation);
              return keys.contains(matchName(result.page.title))
                  ? result
                  : null;
            } catch (_) {
              cancellation.throwIfCancelled();
              unavailable.add(source.label);
              return null;
            }
          }(),
    ]);
    final eligible = previews.nonNulls.where(canAdoptSeriesPublication);
    return eligible
            .where((item) => enrichmentRange(item) != null)
            .firstOrNull ??
        eligible.firstOrNull;
  }

  Future<WikipediaPublicationPreview> preview(
    PublicationSearchCandidate candidate,
    CancellationToken cancellation,
  ) => wikipedia!.preview(
    candidate.uri.toString(),
    previous: wikipedia!.reference(seriesId),
    cancellation: cancellation,
  );

  Future<void> save({
    required String expected,
    SeriesMetadata? bangumi,
    Set<SeriesMetadataField> fields = const {},
    Set<SeriesMetadataField> overwrite = const {},
    WikipediaPublicationPreview? publication,
  }) async {
    if (model.busy || expected != snapshot()) {
      throw SeriesEnrichmentException(tr('作品资料已变化，请重新检索并核对。'));
    }
    if (bangumi != null && fields.contains(SeriesMetadataField.cover)) {
      final selected = bangumi.identity;
      bangumi = await model.metadata.artwork(bangumi);
      if (bangumi.identity != selected ||
          bangumi.data['coverLocal'] is! String) {
        throw SeriesEnrichmentException(tr('封面下载未完成。可取消勾选封面后保存其余资料。'));
      }
    }
    if (model.busy || expected != snapshot()) {
      throw SeriesEnrichmentException(tr('作品资料已变化，请重新检索并核对。'));
    }
    final store = model.store;
    final service = wikipedia;
    final previous = service?.reference(seriesId);
    store.db.execute('SAVEPOINT series_one_click_enrichment');
    try {
      if (bangumi != null &&
          !store.applyMetadata(
            seriesId,
            bangumi.data,
            fields: fields,
            overwriteFields: overwrite,
            notify: false,
          )) {
        throw SeriesEnrichmentException(tr('作品已移除，请返回书库。'));
      }
      if (publication != null && service != null) {
        service.save(
          seriesId,
          publication,
          range: enrichmentRange(publication),
          userLabel: previous?.page.sameArticle(publication.page) == true
              ? previous?.userLabel
              : null,
          notify: false,
        );
      }
      store.db.execute('RELEASE series_one_click_enrichment');
    } catch (_) {
      store.db.execute('ROLLBACK TO series_one_click_enrichment');
      store.db.execute('RELEASE series_one_click_enrichment');
      rethrow;
    }
    (store.onOrganizationChanged ?? service?.onOrganizationChanged)?.call();
    model.changed();
  }
}

WikipediaPublicationRange? enrichmentRange(WikipediaPublicationPreview value) =>
    value.result.ranges
        .where((range) => range.japaneseVolumeCount != null)
        .singleOrNull;

bool canAdoptSeriesPublication(WikipediaPublicationPreview value) =>
    enrichmentRange(value) != null ||
    (value.result.ranges.isEmpty && value.result.serialization != null);

class SeriesEnrichmentException implements Exception {
  const SeriesEnrichmentException(this.message);
  final String message;
}
