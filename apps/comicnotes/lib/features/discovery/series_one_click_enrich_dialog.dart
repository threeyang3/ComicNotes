import 'dart:async';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:flutter/material.dart';

import '../library/publication_status.dart';
import 'comic_discovery.dart';
import 'discovery_store.dart';
import 'publication_search_candidate.dart';
import 'series_metadata.dart';
import 'series_one_click_enrichment.dart';
import 'wikipedia_publication_client.dart';
import 'wikipedia_publication_service.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

class SeriesOneClickEnrichButton extends StatelessWidget {
  const SeriesOneClickEnrichButton({
    super.key,
    required this.model,
    required this.series,
  });

  final ComicDiscovery model;
  final Series series;

  @override
  Widget build(BuildContext context) => FilledButton.tonalIcon(
    key: const ValueKey('series-one-click-enrich'),
    onPressed: () =>
        showSeriesOneClickEnrichDialog(context, model: model, series: series),
    icon: const Icon(Icons.auto_awesome_outlined, size: 17),
    label: Text(tr('一键补全资料')),
  );
}

Future<bool?> showSeriesOneClickEnrichDialog(
  BuildContext context, {
  required ComicDiscovery model,
  required Series series,
}) => showDialog<bool>(
  context: context,
  builder: (_) => _SeriesOneClickEnrichDialog(
    enrichment: SeriesOneClickEnrichment(model, series),
  ),
);

class _SeriesOneClickEnrichDialog extends StatefulWidget {
  const _SeriesOneClickEnrichDialog({required this.enrichment});

  final SeriesOneClickEnrichment enrichment;

  @override
  State<_SeriesOneClickEnrichDialog> createState() =>
      _SeriesOneClickEnrichDialogState();
}

class _SeriesOneClickEnrichDialogState
    extends State<_SeriesOneClickEnrichDialog> {
  SeriesOneClickEnrichment get _service => widget.enrichment;
  DiscoveryStore get _store => _service.model.store;
  final _fields = <SeriesMetadataField>{};
  Map<SeriesMetadataField, SeriesMetadataFieldPreview> _preview = const {};
  CancellationController? _request;
  SeriesEnrichmentResults? _results;
  SeriesMetadata? _bangumi;
  WikipediaPublicationPreview? _article;
  PublicationSearchCandidate? _articleChoice;
  String? _snapshot, _error;
  bool _bind = false, _adoptArticle = false, _saving = false;

  @override
  void initState() {
    super.initState();
    unawaited(_search());
  }

  @override
  void dispose() {
    _request?.cancel();
    super.dispose();
  }

  void _chooseBangumi(SeriesMetadata? selection, {bool explicit = false}) {
    _bangumi = selection;
    final existing = _store.metadata(_service.seriesId);
    _bind =
        selection != null &&
        (explicit || existing == null || selection.id == existing['id']);
    _preview = selection == null
        ? const {}
        : _store.seriesMetadataPreview(_service.seriesId, selection.data);
    _fields
      ..clear()
      ..addAll(
        _preview.entries
            .where((entry) => entry.value.selectedByDefault)
            .map((entry) => entry.key),
      );
  }

  Future<void> _search() async {
    _request?.cancel();
    final request = _request = CancellationController();
    setState(() {
      _results = null;
      _error = null;
    });
    try {
      final results = await _service.search(request.token);
      if (!mounted || !identical(_request, request)) return;
      setState(() {
        _results = results;
        _snapshot = _service.snapshot();
        _chooseBangumi(results.bangumiDefault);
        _article = results.article;
        _articleChoice = null;
        _adoptArticle =
            _article != null &&
            _service.wikipedia?.reference(_service.seriesId) == null;
      });
    } catch (_) {
      if (mounted && identical(_request, request)) {
        setState(() => _error = tr('在线检索未完成，可重试。'));
      }
    } finally {
      if (mounted && identical(_request, request)) {
        setState(() => _request = null);
      }
    }
  }

  Future<void> _chooseArticle(PublicationSearchCandidate choice) async {
    _request?.cancel();
    final request = _request = CancellationController();
    setState(() {
      _articleChoice = choice;
      _article = null;
      _adoptArticle = false;
      _error = null;
    });
    try {
      final article = await _service.preview(choice, request.token);
      if (!mounted || !identical(_request, request)) return;
      setState(() {
        _article = article;
        _adoptArticle =
            canAdoptSeriesPublication(article) &&
            _service.wikipedia?.reference(_service.seriesId) == null;
      });
    } catch (_) {
      if (mounted && identical(_request, request)) {
        setState(() => _error = tr('未能读取这篇出版参考。'));
      }
    } finally {
      if (mounted && identical(_request, request)) {
        setState(() => _request = null);
      }
    }
  }

  Future<void> _save() async {
    if (_saving || _request != null || _snapshot == null) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await _service.save(
        expected: _snapshot!,
        bangumi: _bind ? _bangumi : null,
        fields: _fields,
        overwrite: _fields
            .where((field) => _preview[field]?.selectedByDefault == false)
            .toSet(),
        publication: _adoptArticle ? _article : null,
      );
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = switch (error) {
          SeriesEnrichmentException(:final message) => message,
          WikipediaPublicationException(:final message) => message,
          _ => tr('保存未完成，可核对选择后重试。'),
        };
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final results = _results;
    final article = _article;
    final eligible = article != null && canAdoptSeriesPublication(article);
    final busy = _saving || _request != null;
    final currentArticle = _service.wikipedia?.reference(_service.seriesId);
    final status = _service.model.catalog
        .findSeries(_service.series.id)
        ?.publicationStatus;
    final statusLabel = status == PublicationStatus.unknown
        ? null
        : status?.label;
    final currentBangumi = _store.metadata(_service.seriesId);
    final selected = _bangumi;
    return PopScope(
      canPop: !_saving,
      child: CNDialog(
        title: Text(tr('一键补全资料')),
        maxWidth: 660,
        content: SizedBox(
          width: 580,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              spacing: 8,
              children: [
                Text(_service.series.title, style: CNTypography.headline),
                if (busy) const LinearProgressIndicator(),
                if (results == null && _request != null)
                  Text(
                    AppLocale.isJapanese
                        ? tr('正在检索日文维基百科与出版资料…')
                        : tr('正在检索 Bangumi、维基百科和萌娘百科…'),
                  ),
                if (results != null)
                  Card(
                    margin: EdgeInsets.zero,
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (results.bangumi.isEmpty)
                            Text(
                              trf('{source} · 未找到漫画条目', {
                                'source': AppLocale.isJapanese
                                    ? tr('日文维基百科')
                                    : 'Bangumi',
                              }),
                            )
                          else ...[
                            DropdownButton<SeriesMetadata>(
                              isExpanded: true,
                              value: selected,
                              hint: Text(
                                AppLocale.isJapanese
                                    ? tr('选择在线作品条目')
                                    : tr('选择 Bangumi 条目'),
                              ),
                              items: [
                                for (final match in results.bangumi)
                                  DropdownMenuItem(
                                    value: match,
                                    child: Text(
                                      '${match.title} · #${match.id}',
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                              ],
                              onChanged: busy
                                  ? null
                                  : (match) => setState(() {
                                      _chooseBangumi(match, explicit: true);
                                    }),
                            ),
                            if (selected != null)
                              CheckboxListTile(
                                key: const ValueKey('enrich-bangumi'),
                                title: Text(
                                  trf('关联 {source}', {
                                    'source': selected.providerLabel,
                                  }),
                                ),
                                subtitle: currentBangumi == null
                                    ? null
                                    : Text(
                                        trf('当前 · {title}', {
                                          'title': SeriesMetadata(
                                            currentBangumi,
                                          ).title,
                                        }),
                                      ),
                                value: _bind,
                                onChanged: busy
                                    ? null
                                    : (value) => setState(() => _bind = value!),
                              ),
                            for (final MapEntry(:key, :value)
                                in _preview.entries)
                              if (_hasValue(value.proposed))
                                CheckboxListTile(
                                  key: ValueKey('enrich-field-${key.name}'),
                                  dense: true,
                                  title: Text('${key.label} · Bangumi'),
                                  subtitle: Text(
                                    trf('当前 · {locked}\n建议 · {proposed}', {
                                      'locked': _fieldValue(
                                        key,
                                        value.current,
                                        locked: value.locked,
                                      ),
                                      'proposed': _fieldValue(
                                        key,
                                        value.proposed,
                                      ),
                                    }),
                                    maxLines: 4,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  value: _bind && _fields.contains(key),
                                  onChanged: busy || !_bind
                                      ? null
                                      : (checked) => setState(() {
                                          if (checked == true) {
                                            _fields.add(key);
                                          } else {
                                            _fields.remove(key);
                                          }
                                        }),
                                ),
                          ],
                          if (_service.wikipedia != null) ...[
                            const Divider(),
                            if (results.articles.isNotEmpty)
                              DropdownButton<PublicationSearchCandidate>(
                                isExpanded: true,
                                value: _articleChoice,
                                hint: Text(
                                  article?.page.title ?? tr('选择出版参考来源'),
                                  overflow: TextOverflow.ellipsis,
                                ),
                                items: [
                                  for (final candidate in results.articles)
                                    DropdownMenuItem(
                                      value: candidate,
                                      child: Text(
                                        '${candidate.title} · ${candidate.source.label}',
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                ],
                                onChanged: busy
                                    ? null
                                    : (choice) {
                                        if (choice != null) {
                                          unawaited(_chooseArticle(choice));
                                        }
                                      },
                              ),
                            if (article != null)
                              CheckboxListTile(
                                key: const ValueKey('enrich-publication'),
                                title: Text(
                                  trf('日版出版参考 · {sourceLabel}', {
                                    'sourceLabel': article.page.source.label,
                                  }),
                                ),
                                subtitle: Text(
                                  trf(
                                    '当前 · {statusLabel}\n建议 · {serializationLabel}',
                                    {
                                      'statusLabel': _publicationValue(
                                        currentArticle
                                            ?.range
                                            ?.japaneseVolumeCount,
                                        statusLabel,
                                      ),
                                      'serializationLabel': _publicationValue(
                                        enrichmentRange(
                                          article,
                                        )?.japaneseVolumeCount,
                                        article.result.serialization?.label,
                                      ),
                                    },
                                  ),
                                ),
                                value: _adoptArticle,
                                onChanged: !eligible || busy
                                    ? null
                                    : (value) => setState(
                                        () => _adoptArticle = value!,
                                      ),
                              )
                            else if (results.articles.isEmpty)
                              Text(tr('日版出版参考 · 未找到匹配文章')),
                          ],
                        ],
                      ),
                    ),
                  ),
                if (results?.unavailable.isNotEmpty == true)
                  Text(
                    trf('暂时无法访问 {join}', {
                      'join': results!.unavailable.join('、'),
                    }),
                  ),
                if (_error case final error?)
                  Text(
                    error,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: _saving ? null : () => Navigator.pop(context),
            child: Text(tr('取消')),
          ),
          TextButton(onPressed: busy ? null : _search, child: Text(tr('重新检索'))),
          FilledButton(
            key: const ValueKey('enrich-save'),
            onPressed: busy || (!_bind && !_adoptArticle) ? null : _save,
            child: Text(tr('采用并保存资料')),
          ),
        ],
      ),
    );
  }
}

String _fieldValue(
  SeriesMetadataField field,
  Object? value, {
  bool locked = false,
}) {
  final text = switch (value) {
    final String value when value.trim().isNotEmpty =>
      field == SeriesMetadataField.cover ? tr('有封面') : value,
    final List values when values.isNotEmpty => values.join('、'),
    _ => tr('空白'),
  };
  return locked ? trf('{text}（手工设置）', {'text': text}) : text;
}

bool _hasValue(Object? value) => switch (value) {
  final String text => text.trim().isNotEmpty,
  final List values => values.isNotEmpty,
  _ => false,
};

String _publicationValue(int? count, String? status) => [
  if (count != null) trf('已出版 {count} 卷', {'count': count}),
  ?status,
  if (count == null && status == null) tr('暂无已确认资料'),
].join(' · ');
