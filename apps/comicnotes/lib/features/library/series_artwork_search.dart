import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;

import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter/services.dart';

import 'series_artwork_catalog.dart';
import 'series_background_artwork.dart';
import 'series_background_selection.dart';

/// An optional, explicit lookup. Selecting a provider or editing the query
/// performs no network request. Choosing an image updates the parent's draft.
class SeriesArtworkSearch extends StatefulWidget {
  const SeriesArtworkSearch({
    super.key,
    required this.initialQuery,
    required this.onSelected,
    this.searchAliases = const [],
    this.catalogFactory,
    this.enabled = true,
    this.selectionRevision = 0,
  });

  final String initialQuery;
  final List<String> searchAliases;
  final void Function(SeriesArtworkCandidate candidate, Uint8List bytes)
  onSelected;
  final SeriesArtworkCatalog Function()? catalogFactory;
  final bool enabled;

  /// Changed by the editor when another image or display mode supersedes an
  /// in-flight online selection. Existing candidate thumbnails remain local.
  final int selectionRevision;

  @override
  State<SeriesArtworkSearch> createState() => _SeriesArtworkSearchState();
}

class _SeriesArtworkSearchState extends State<SeriesArtworkSearch> {
  static const _automaticSource = 'automatic';
  late final TextEditingController _query;
  late final SeriesArtworkCatalog _catalog;
  late _ThumbnailQueue _thumbnails;
  final _noThumbnail = Future<Uint8List?>.value();
  SeriesArtworkProvider? _provider;
  List<SeriesArtworkCandidate> _candidates = const [];
  int _generation = 0;
  bool _searching = false;
  String? _choosingId;
  String? _selectedId;
  String? _error;

  @override
  void initState() {
    super.initState();
    _query = TextEditingController(text: widget.initialQuery);
    _catalog = widget.catalogFactory?.call() ?? SeriesArtworkCatalog();
    _thumbnails = _ThumbnailQueue(_catalog);
  }

  @override
  void didUpdateWidget(SeriesArtworkSearch oldWidget) {
    super.didUpdateWidget(oldWidget);
    final superseded = oldWidget.selectionRevision != widget.selectionRevision;
    if ((oldWidget.enabled && !widget.enabled) || superseded) {
      _cancelPending(keepThumbnails: true);
      _searching = false;
      _choosingId = null;
      if (superseded) {
        _selectedId = null;
        _error = null;
      }
    }
  }

  void _cancelPending({bool keepThumbnails = false}) {
    _generation++;
    final completed = keepThumbnails ? _thumbnails.completed : null;
    _thumbnails.dispose();
    _catalog.cancel();
    _thumbnails = _ThumbnailQueue(_catalog, completed: completed);
  }

  @override
  void dispose() {
    _generation++;
    _thumbnails.dispose();
    _catalog.dispose();
    _query.dispose();
    super.dispose();
  }

  void _changeProvider(String value) {
    final provider = SeriesArtworkProvider.values.asNameMap()[value];
    if (!widget.enabled || provider == _provider) return;
    _cancelPending();
    setState(() {
      _provider = provider;
      _searching = false;
      _candidates = const [];
      _choosingId = null;
      _selectedId = null;
      _error = null;
    });
  }

  Future<void> _search() async {
    final query = _query.text.trim();
    if (!widget.enabled || query.isEmpty) return;
    _cancelPending();
    final generation = _generation;
    setState(() {
      _searching = true;
      _candidates = const [];
      _choosingId = null;
      _selectedId = null;
      _error = null;
    });
    try {
      final result = await _catalog.searchWithFallback(
        query,
        provider: _provider,
        aliases: query == widget.initialQuery.trim()
            ? widget.searchAliases
            : const [],
      );
      if (!_isCurrent(generation)) return;
      setState(() {
        _candidates = result.candidates;
        _searching = false;
        if (_candidates.isEmpty) _error = _emptySearchMessage(result);
      });
    } catch (error) {
      if (!_isCurrent(generation)) return;
      setState(() {
        _searching = false;
        _error = _message(error);
      });
    }
  }

  Future<void> _select(SeriesArtworkCandidate candidate) async {
    if (!widget.enabled || _choosingId != null) return;
    final generation = _generation;
    setState(() {
      _choosingId = candidate.id;
      _error = null;
    });
    Uint8List bytes;
    try {
      bytes =
          _thumbnails.completedImage(candidate) ??
          await _catalog.download(candidate);
    } catch (error) {
      if (!_isCurrent(generation)) return;
      setState(() {
        _choosingId = null;
        _error = trf('横幅加载失败。{message}', {'message': _message(error)});
      });
      return;
    }
    if (!_isCurrent(generation)) return;
    setState(() {
      _choosingId = null;
      _selectedId = candidate.id;
    });
    widget.onSelected(candidate, bytes);
  }

  bool _isCurrent(int generation) =>
      mounted && widget.enabled && generation == _generation;

  String _message(Object error) => error is SeriesArtworkException
      ? error.message
      : tr('暂时无法读取背景，请稍后重试或选取本地图片。');

  String _emptySearchMessage(SeriesArtworkSearchResult result) {
    final outcome = result.foundManga
        ? tr('找到作品，但没有可用横幅。可选取本地图片。')
        : tr('未匹配到作品。可换个名称搜索或选取本地图片。');
    final failedSources = result.failedSources;
    if (failedSources.isEmpty) {
      final source = _provider?.label ?? tr('在线来源');
      return '$source $outcome';
    }
    final details = failedSources.values.map(_message).toSet().join('。');
    if (_provider != null ||
        failedSources.length == SeriesArtworkProvider.values.length) {
      return trf('横幅搜索失败。{details}。', {'details': details});
    }
    return '$details。$outcome';
  }

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    final scaler = MediaQuery.textScalerOf(context);
    final caption = TextStyle(fontSize: 12, color: palette.textSecondary);
    return LayoutBuilder(
      builder: (context, constraints) {
        final field = TextField(
          key: const ValueKey('series-artwork-query'),
          controller: _query,
          enabled: widget.enabled,
          textInputAction: TextInputAction.search,
          inputFormatters: [
            LengthLimitingTextInputFormatter(
              SeriesArtworkCatalog.maxQueryLength,
            ),
          ],
          decoration: InputDecoration(
            hintText: tr('作品名称或原文名称'),
            prefixIcon: const Icon(CupertinoIcons.search, size: 18),
            isDense: true,
          ),
          onChanged: (_) => setState(() {}),
          onSubmitted: (_) => _search(),
        );
        final searchButton = FilledButton.tonalIcon(
          key: const ValueKey('series-artwork-search'),
          onPressed: widget.enabled && _query.text.trim().isNotEmpty
              ? _search
              : null,
          icon: const Icon(CupertinoIcons.search, size: 16),
          label: Text(tr('搜索横幅')),
        );
        final narrow = constraints.maxWidth < 360 || scaler.scale(14) > 20;
        final status =
            _error ??
            (_searching
                ? tr('正在搜索漫画横幅…')
                : _choosingId != null
                ? tr('正在载入候选背景…')
                : _selectedId != null
                ? tr('已载入候选背景，请确认预览后应用。')
                : null);
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: CNSpace.sm,
              runSpacing: CNSpace.xxs,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  tr('横幅来源'),
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    color: palette.textPrimary,
                  ),
                ),
                CNSegmentedButton<String>(
                  segments: [
                    ButtonSegment(
                      value: _automaticSource,
                      label: Text(tr('自动')),
                    ),
                    for (final provider in SeriesArtworkProvider.values)
                      ButtonSegment(
                        value: provider.name,
                        label: Text(provider.label),
                      ),
                  ],
                  selected: {_provider?.name ?? _automaticSource},
                  showSelectedIcon: false,
                  onSelectionChanged: widget.enabled
                      ? (values) => _changeProvider(values.single)
                      : null,
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(tr('按作品名称搜索，选中后预览。部分漫画没有横幅。'), style: caption),
            const SizedBox(height: 10),
            if (narrow)
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  field,
                  const SizedBox(height: 8),
                  Align(alignment: Alignment.centerRight, child: searchButton),
                ],
              )
            else
              Row(
                children: [
                  Expanded(child: field),
                  const SizedBox(width: 8),
                  searchButton,
                ],
              ),
            if (_searching) ...[
              const SizedBox(height: 10),
              const LinearProgressIndicator(minHeight: 2),
            ],
            if (_candidates.isNotEmpty) ...[
              const SizedBox(height: 12),
              SizedBox(
                // Reserve two title lines and adapt to accessibility text sizes.
                height: 110 + scaler.scale(13) * 2.6 + scaler.scale(11) * 2.8,
                child: ListView.separated(
                  key: const ValueKey('series-artwork-candidates'),
                  scrollDirection: Axis.horizontal,
                  scrollCacheExtent: const ScrollCacheExtent.pixels(0),
                  itemCount: _candidates.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 10),
                  itemBuilder: (context, index) {
                    final candidate = _candidates[index];
                    return SizedBox(
                      width: math.min(
                        260,
                        math.max(160, constraints.maxWidth * .8),
                      ),
                      child: _ArtworkCard(
                        key: ValueKey((
                          'series-artwork-candidate',
                          candidate.source,
                          candidate.id,
                        )),
                        candidate: candidate,
                        thumbnail: widget.enabled
                            ? _thumbnails.request(candidate)
                            : _noThumbnail,
                        selected: _selectedId == candidate.id,
                        loading: _choosingId == candidate.id,
                        onTap: widget.enabled && _choosingId == null
                            ? () => _select(candidate)
                            : null,
                      ),
                    );
                  },
                ),
              ),
            ],
            if (status != null) ...[
              const SizedBox(height: 10),
              Semantics(liveRegion: true, child: Text(status, style: caption)),
            ],
          ],
        );
      },
    );
  }
}

class _ArtworkCard extends StatelessWidget {
  const _ArtworkCard({
    super.key,
    required this.candidate,
    required this.thumbnail,
    required this.selected,
    required this.loading,
    this.onTap,
  });

  final SeriesArtworkCandidate candidate;
  final Future<Uint8List?> thumbnail;
  final bool selected;
  final bool loading;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    final width = candidate.width;
    final height = candidate.height;
    final info = width != null && height != null
        ? '${candidate.provider} · $width × $height'
        : trf('{provider} · 点击预览', {'provider': candidate.provider});
    final fallback = Center(
      child: Icon(CupertinoIcons.photo, color: palette.textSecondary, size: 26),
    );
    return Tooltip(
      message: trf('预览 {title}', {'title': candidate.title}),
      child: Material(
        color: palette.surfaceElevated,
        shape: RoundedRectangleBorder(
          borderRadius: CNRadius.card,
          side: BorderSide(
            color: selected ? palette.accent : palette.separator,
            width: selected ? 1.5 : 1,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Semantics(
            button: true,
            selected: selected,
            label: trf('预览 {title}', {'title': candidate.title}),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  height: 82,
                  child: ColoredBox(
                    color: palette.canvas,
                    child: FutureBuilder<Uint8List?>(
                      future: thumbnail,
                      builder: (context, snapshot) {
                        if (snapshot.connectionState ==
                            ConnectionState.waiting) {
                          return const Center(
                            child: SizedBox.square(
                              dimension: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                          );
                        }
                        final bytes = snapshot.data;
                        return bytes == null
                            ? fallback
                            : SeriesBackgroundArtwork(
                                bytes: bytes,
                                settings: const SeriesBackgroundSettings(
                                  fit: SeriesBackgroundFit.contain,
                                  focalY: 0,
                                ),
                                fallback: fallback,
                              );
                      },
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        candidate.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          height: 1.25,
                          fontWeight: FontWeight.w600,
                          color: palette.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        candidate.secondaryTitle ?? tr('漫画作品'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          height: 1.25,
                          color: palette.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          if (loading) ...[
                            const SizedBox.square(
                              dimension: 12,
                              child: CircularProgressIndicator(
                                strokeWidth: 1.5,
                              ),
                            ),
                            const SizedBox(width: 5),
                          ] else if (selected) ...[
                            Icon(
                              CupertinoIcons.checkmark_circle,
                              size: 13,
                              color: palette.accent,
                            ),
                            const SizedBox(width: 4),
                          ],
                          Expanded(
                            child: Text(
                              info,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11,
                                height: 1.25,
                                color: palette.textSecondary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Lazy cards share two thumbnail slots, leaving the catalog's third slot for
/// a selected image. Each query owns its queue, so a superseded query cannot
/// start queued work after cancellation. Bytes live only as long as this view.
class _ThumbnailQueue {
  _ThumbnailQueue(this.catalog, {Map<String, Uint8List>? completed})
    : _completed = Map.of(completed ?? const {});

  final SeriesArtworkCatalog catalog;
  final Map<String, Uint8List> _completed;
  Map<String, Uint8List> get completed => Map.of(_completed);
  final _waiting =
      Queue<
        ({SeriesArtworkCandidate candidate, Completer<Uint8List?> result})
      >();
  final _futures = <String, Future<Uint8List?>>{};
  int _active = 0;
  bool _disposed = false;

  Uint8List? completedImage(SeriesArtworkCandidate candidate) =>
      candidate.thumbnailUri == candidate.imageUri
      ? _completed[candidate.id]
      : null;

  Future<Uint8List?> request(SeriesArtworkCandidate candidate) =>
      _futures.putIfAbsent(candidate.id, () {
        final result = Completer<Uint8List?>();
        if (_disposed) {
          result.complete();
        } else if (_completed[candidate.id] case final bytes?) {
          result.complete(bytes);
        } else {
          _waiting.add((candidate: candidate, result: result));
          scheduleMicrotask(_drain);
        }
        return result.future;
      });

  void _drain() {
    while (!_disposed && _active < 2 && _waiting.isNotEmpty) {
      final job = _waiting.removeFirst();
      _active++;
      unawaited(_download(job.candidate, job.result));
    }
  }

  Future<void> _download(
    SeriesArtworkCandidate candidate,
    Completer<Uint8List?> result,
  ) async {
    try {
      final bytes = await catalog.download(candidate, thumbnail: true);
      if (!_disposed) _completed[candidate.id] = bytes;
      result.complete(_disposed ? null : bytes);
    } catch (_) {
      // A thumbnail failure never blocks choosing the full candidate image.
      result.complete();
    } finally {
      _active--;
      _drain();
    }
  }

  void dispose() {
    _disposed = true;
    for (final job in _waiting) {
      job.result.complete();
    }
    _waiting.clear();
    _futures.clear();
    _completed.clear();
  }
}
