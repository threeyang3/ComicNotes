import 'dart:math' as math;

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/foundation.dart' show listEquals, setEquals;
import 'package:flutter/material.dart';

import '../covers/comic_cover.dart';
import '../covers/cover_cache.dart';
import '../settings/app_preferences.dart';
import 'library_context_menu.dart';
import 'library_resource_link_menu.dart';
import 'library_window_toolbar.dart';
import 'media_library_filter.dart';
import 'media_library_filter_panel.dart';
import 'media_library_view_state.dart';
import 'library_macos_chrome.dart';
import 'publication_status.dart';
import 'series_volume_count.dart';

typedef MediaLibraryLayoutBuilder =
    Widget Function(Widget content, Widget actions, int resultCount);

/// A second way to browse the existing collection. The caller continues to own
/// reading, collection membership and the surrounding application navigation.
class MediaLibraryScreen extends StatefulWidget {
  const MediaLibraryScreen({
    super.key,
    required this.series,
    required this.wantToRead,
    required this.onShowSeries,
    this.onRead,
    this.onToggleWantToRead,
    this.metadataFor,
    this.personalRatingFor,
    this.personalTagsFor,
    this.metadataRevision,
    this.personalRevision,
    this.preferences = const AppPreferences(),
    this.covers,
    this.pageTools,
    this.desktopLayout,
    this.showHeading = true,
    this.opening = false,
    this.onCoverWidthChanged,
    this.onToggleCardField,
    this.viewState,
  });

  final List<SeriesSummary> series;
  final Set<SeriesId> wantToRead;
  final ValueChanged<SeriesSummary> onShowSeries;
  final ValueChanged<LibraryEntry>? onRead;
  final ValueChanged<SeriesSummary>? onToggleWantToRead;
  final Map<String, dynamic>? Function(String seriesId)? metadataFor;
  final num? Function(int subjectId)? personalRatingFor;
  final List<String>? Function(int subjectId)? personalTagsFor;
  final Object? metadataRevision;
  final Object? personalRevision;
  final AppPreferences preferences;
  final CoverCache? covers;
  final LibraryPageToolsBuilder? pageTools;
  final MediaLibraryLayoutBuilder? desktopLayout;
  final bool showHeading;
  final bool opening;
  final ValueChanged<double>? onCoverWidthChanged;
  final ValueChanged<MediaLibraryCardField>? onToggleCardField;
  final MediaLibraryViewState? viewState;

  @override
  State<MediaLibraryScreen> createState() => _MediaLibraryScreenState();
}

class _MediaLibraryScreenState extends State<MediaLibraryScreen> {
  final _localViewState = MediaLibraryViewState();
  MediaLibraryViewState get _viewState => widget.viewState ?? _localViewState;
  late final _search = TextEditingController(text: _viewState.filter.query);
  late final _scroll = ScrollController(
    keepScrollOffset: false,
    initialScrollOffset: _viewState.scrollOffset,
  )..addListener(_saveScrollOffset);

  void _saveScrollOffset() {
    if (_scroll.hasClients && _scroll.position.hasContentDimensions) {
      _viewState.scrollOffset = _scroll.offset.clamp(
        _scroll.position.minScrollExtent,
        _scroll.position.maxScrollExtent,
      );
    }
  }

  final _metadata = <String, Map<String, dynamic>?>{};
  final _ratings = <int, num?>{};
  final _personalTags = <int, List<String>?>{};
  final _volumeCounts = <SeriesId, int>{};
  MediaLibraryFilter get _filter => _viewState.filter;
  set _filter(MediaLibraryFilter value) => _viewState.filter = value;
  late MediaLibraryIndex _index;
  late List<MediaLibraryItem> _visible;
  MediaLibraryIndex? _selectedIndex;
  Object? _selectedFilter;
  Set<SeriesId> _selectedWantToRead = const {};
  bool? get _expanded => _viewState.expanded;
  set _expanded(bool? value) => _viewState.expanded = value;

  bool get _preferPersonal =>
      widget.preferences.seriesRatingSource == SeriesRatingSource.personal;

  bool _shows(MediaLibraryCardField field) =>
      !widget.preferences.hiddenMediaLibraryCardFields.contains(field);

  @override
  void initState() {
    super.initState();
    _reindex();
  }

  @override
  void didUpdateWidget(MediaLibraryScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    final metadataChanged =
        oldWidget.metadataRevision != widget.metadataRevision ||
        oldWidget.metadataFor != widget.metadataFor;
    final personalChanged =
        (oldWidget.personalRevision ?? oldWidget.metadataRevision) !=
            (widget.personalRevision ?? widget.metadataRevision) ||
        (widget.personalRevision == null &&
            widget.metadataRevision == null &&
            (oldWidget.personalRatingFor != widget.personalRatingFor ||
                oldWidget.personalTagsFor != widget.personalTagsFor));
    if (metadataChanged) _metadata.clear();
    if (personalChanged) {
      _ratings.clear();
      _personalTags.clear();
    }
    if (oldWidget.viewState != widget.viewState) {
      _search.text = _filter.query;
    }
    if (metadataChanged ||
        personalChanged ||
        !_sameSeries(oldWidget.series, widget.series) ||
        oldWidget.preferences.communityTagVisibility !=
            widget.preferences.communityTagVisibility) {
      _reindex();
    } else {
      _select();
    }
    if (oldWidget.preferences.seriesVolumeCountMode !=
        widget.preferences.seriesVolumeCountMode) {
      _volumeCounts.clear();
    }
  }

  bool _sameSeries(List<SeriesSummary> previous, List<SeriesSummary> current) {
    if (identical(previous, current)) return true;
    if (previous.length != current.length) return false;
    for (var index = 0; index < previous.length; index++) {
      final a = previous[index], b = current[index];
      if (a.series != b.series ||
          a.lastRead != b.lastRead ||
          !listEquals(a.documents, b.documents) ||
          !listEquals(a.publications, b.publications)) {
        return false;
      }
    }
    return true;
  }

  void _reindex() {
    final ids = {for (final summary in widget.series) summary.series.id.value};
    _metadata.removeWhere((id, _) => !ids.contains(id));
    _index = MediaLibraryIndex(
      widget.series,
      metadataFor: (id) {
        if (!_metadata.containsKey(id)) {
          _metadata[id] = widget.metadataFor?.call(id);
        }
        return _metadata[id];
      },
      personalRatingFor: (id) {
        if (!_ratings.containsKey(id)) {
          _ratings[id] = widget.personalRatingFor?.call(id);
        }
        return _ratings[id];
      },
      personalTagsFor: (id) {
        if (!_personalTags.containsKey(id)) {
          final tags = widget.personalTagsFor?.call(id);
          _personalTags[id] = tags == null ? null : List.unmodifiable(tags);
        }
        return _personalTags[id];
      },
      communityTagVisibility: widget.preferences.communityTagVisibility,
    );
    final subjects = {
      for (final value in _metadata.values)
        if (value?['id'] case final int id) id,
    };
    _ratings.removeWhere((id, _) => !subjects.contains(id));
    _personalTags.removeWhere((id, _) => !subjects.contains(id));
    _volumeCounts.clear();
    _select();
  }

  void _select() {
    final selection = (
      _filter.category,
      _filter.sort,
      _filter.query,
      _filter.tag,
      _filter.status,
      _filter.year,
      _preferPersonal,
    );
    final wanted = _filter.category == MediaLibraryCategory.wanted
        ? widget.wantToRead
        : const <SeriesId>{};
    if (identical(_selectedIndex, _index) &&
        _selectedFilter == selection &&
        setEquals(_selectedWantToRead, wanted)) {
      return;
    }
    _selectedIndex = _index;
    _selectedFilter = selection;
    _selectedWantToRead = Set.of(wanted);
    _visible = _index.select(
      _filter,
      wantToRead: widget.wantToRead,
      preferPersonalRating: _preferPersonal,
    );
  }

  void _change(MediaLibraryFilter value) => setState(() {
    _filter = value;
    _select();
  });

  void _clear() {
    _search.clear();
    _change(MediaLibraryFilter(sort: _filter.sort));
  }

  @override
  void dispose() {
    _search.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    final desktopLayout = widget.desktopLayout;
    final content = ColoredBox(
      color: palette.canvas,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final inset = constraints.maxWidth < 520 ? 18.0 : 32.0;
          final expanded = _expanded ?? false;
          final grid = _grid(constraints.maxWidth, inset, context);
          final showHeading = desktopLayout == null && widget.showHeading;
          final title = Text(
            '媒体库',
            key: const ValueKey('media-library-title'),
            style: Theme.of(context).textTheme.headlineMedium?.copyWith(
              fontSize: 28,
              fontWeight: FontWeight.w700,
              color: palette.textPrimary,
            ),
          );
          final buildTools = widget.pageTools;
          final tools = showHeading
              ? _displayMenus(
                  buildTools != null
                      ? LibraryPageTools.buttonStyle(context)
                      : null,
                )
              : const <Widget>[];
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!showHeading) const SizedBox(height: 12),
              if (showHeading)
                Padding(
                  padding: EdgeInsets.fromLTRB(inset, 16, inset, 12),
                  child: buildTools != null
                      ? LibraryPageHeading(
                          heading: title,
                          buildTools: buildTools,
                          actions: tools,
                        )
                      : Row(
                          children: [
                            Expanded(child: title),
                            ...tools,
                          ],
                        ),
                ),
              Expanded(
                child: CustomScrollView(
                  key: const ValueKey('media-library-scroll'),
                  controller: _scroll,
                  slivers: [
                    SliverPadding(
                      padding: EdgeInsets.symmetric(horizontal: inset),
                      sliver: SliverToBoxAdapter(
                        child: MediaLibraryFilterPanel(
                          index: _index,
                          filter: _filter,
                          search: _search,
                          expanded: expanded,
                          preferPersonalRating: _preferPersonal,
                          showInlineControls: desktopLayout == null,
                          onChanged: _change,
                          onToggleExpanded: () =>
                              setState(() => _expanded = !expanded),
                        ),
                      ),
                    ),
                    if (desktopLayout == null)
                      SliverPadding(
                        padding: EdgeInsets.fromLTRB(inset, 15, inset, 6),
                        sliver: SliverToBoxAdapter(
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  '${_visible.length} 部作品',
                                  key: const ValueKey('media-result-count'),
                                  style: TextStyle(
                                    color: palette.textSecondary,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ),
                              if (_filter.conditionCount > 0)
                                TextButton(
                                  key: const ValueKey('media-clear-filters'),
                                  onPressed: _clear,
                                  child: const Text('清除筛选'),
                                ),
                            ],
                          ),
                        ),
                      ),
                    if (_visible.isEmpty)
                      SliverFillRemaining(
                        hasScrollBody: false,
                        child: _empty(context),
                      )
                    else
                      SliverPadding(
                        padding: EdgeInsets.fromLTRB(
                          inset,
                          desktopLayout == null ? 8 : 14,
                          inset,
                          32,
                        ),
                        sliver: SliverGrid(
                          gridDelegate:
                              SliverGridDelegateWithFixedCrossAxisCount(
                                crossAxisCount: grid.columns,
                                crossAxisSpacing: grid.gap,
                                mainAxisSpacing: 24,
                                mainAxisExtent: grid.height,
                              ),
                          delegate: SliverChildBuilderDelegate(
                            (context, index) => _poster(_visible[index]),
                            childCount: _visible.length,
                            addAutomaticKeepAlives: false,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
    if (desktopLayout == null) return content;
    final style = LibraryWindowToolbar.buttonStyle(context);
    return desktopLayout(
      content,
      Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          MediaLibrarySortMenu(
            key: const ValueKey('media-sort'),
            filter: _filter,
            preferPersonalRating: _preferPersonal,
            onChanged: _change,
            style: style,
          ),
          MediaLibraryFilterPopover(
            index: _index,
            filter: _filter,
            onChanged: _change,
            onClear: _clear,
          ),
          ..._displayMenus(style),
        ],
      ),
      _visible.length,
    );
  }

  List<Widget> _displayMenus(ButtonStyle? style) => [
    if (widget.onCoverWidthChanged case final onChanged?)
      MediaLibraryCoverMenu(
        width: widget.preferences.mediaLibraryCoverWidth,
        onChanged: onChanged,
        style: style,
      ),
    if (widget.onToggleCardField case final onToggle?)
      CNPopupMenuButton<MediaLibraryCardField>(
        tooltip: '卡片显示',
        icon: const Icon(CupertinoIcons.eye, size: 19),
        style: style,
        onSelected: onToggle,
        itemBuilder: (_) => [
          for (final field in MediaLibraryCardField.values)
            CNCheckedMenuItem(
              value: field,
              checked: _shows(field),
              child: Text(field.label),
            ),
        ],
      ),
  ];

  ({int columns, double gap, double height}) _grid(
    double viewport,
    double inset,
    BuildContext context,
  ) {
    final preferred = widget.preferences.mediaLibraryCoverWidth.clamp(
      104.0,
      240.0,
    );
    final available = math.max(1.0, viewport - inset * 2);
    final gap = viewport < 520 ? 14.0 : 20.0;
    final columns = math.max(
      1,
      ((available + gap) / (preferred + gap)).round(),
    );
    final width = (available - gap * (columns - 1)) / columns;
    final textScale = MediaQuery.textScalerOf(context);
    final showDetails =
        _shows(MediaLibraryCardField.year) ||
        _shows(MediaLibraryCardField.volumeCount) ||
        _shows(MediaLibraryCardField.rating);
    final showProgress = _shows(MediaLibraryCardField.readingProgress);
    return (
      columns: columns,
      gap: gap,
      height:
          width / CNLayout.posterAspectRatio +
          (_shows(MediaLibraryCardField.title)
              ? 9 + textScale.scale(12) * 1.35 * 2
              : 0) +
          (showDetails
              ? CNSpace.xxs + math.max(22.0, textScale.scale(12) * 1.5)
              : 0) +
          (showProgress ? CNSpace.xs + 3 : 0) +
          (showProgress || widget.onRead != null
              ? CNSpace.xxs + _readingFooterHeight(context)
              : 0) +
          6,
    );
  }

  double _readingFooterHeight(BuildContext context) => math.max(
    Theme.of(context).platform == TargetPlatform.iOS ? 44.0 : 32.0,
    MediaQuery.textScalerOf(context).scale(11) * 1.5,
  );

  Widget _poster(MediaLibraryItem item) {
    final summary = item.summary;
    final wanted = widget.wantToRead.contains(summary.series.id);
    final rating = _shows(MediaLibraryCardField.rating)
        ? item.rating(preferPersonal: _preferPersonal)
        : null;
    final showProgress = _shows(MediaLibraryCardField.readingProgress);
    final count = _volumeCounts.putIfAbsent(
      summary.series.id,
      () =>
          seriesVolumeCount(summary, widget.preferences.seriesVolumeCountMode),
    );
    final details = [
      if (_shows(MediaLibraryCardField.volumeCount)) '馆藏 $count 卷',
      if (_shows(MediaLibraryCardField.year)) '${item.year ?? '年份未标注'}',
    ];
    final canRead = !widget.opening && widget.onRead != null;
    final resume = item.readingEntry.hasResumePosition;
    final progress = item.progress;
    final progressLabel = item.completed
        ? '馆藏已读完'
        : item.started
        ? progress == null
              ? '阅读中 · 页数未知'
              : '阅读中 · ${(progress * 100).round()}%'
        : '未读';
    void read() => widget.onRead?.call(item.readingEntry);
    Future<void> showMenu(Offset point) async {
      final command =
          await showLibraryContextMenu<LibraryMenuCommand>(context, point, [
            LibraryMenuCommand(
              resume ? '继续阅读' : '打开阅读',
              CupertinoIcons.book,
              canRead ? read : null,
            ).item(context),
            LibraryMenuCommand(
              '查看作品详情',
              CupertinoIcons.info_circle,
              () => widget.onShowSeries(summary),
            ).item(context),
            if (widget.onToggleWantToRead != null)
              LibraryMenuCommand(
                wanted ? '移出欲读清单' : '加入欲读清单',
                wanted ? CupertinoIcons.bookmark_fill : CupertinoIcons.bookmark,
                () => widget.onToggleWantToRead!(summary),
              ).item(context),
            const PopupMenuDivider(),
            for (final command in seriesResourceLinkCommands(
              context,
              summary.series,
            ))
              command.item(context),
          ]);
      if (mounted) command?.run?.call();
    }

    return GestureDetector(
      key: ValueKey('media-poster-${summary.series.id.value}'),
      onSecondaryTapDown: (details) => showMenu(details.globalPosition),
      onLongPressStart: (details) => showMenu(details.globalPosition),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: CNPosterCard(
              title: summary.series.title,
              alignMetadata: true,
              showTitle: _shows(MediaLibraryCardField.title),
              subtitle: details.isEmpty ? null : details.join(' · '),
              trailing: rating == null
                  ? null
                  : Tooltip(
                      message:
                          '${item.usesPersonalRating(_preferPersonal) ? '我的评分' : '评分'} ${rating.toStringAsFixed(1)}',
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            CupertinoIcons.star_fill,
                            size: 11,
                            color: CNPalette.of(context).dark
                                ? const Color(0xFFF1C46D)
                                : const Color(0xFF996700),
                          ),
                          const SizedBox(width: 3),
                          Text(
                            rating.toStringAsFixed(1),
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
              cover: Stack(
                fit: StackFit.expand,
                children: [
                  publicationStatusCover(
                    ComicCover(
                      document: item.coverEntry.document,
                      title: summary.series.title,
                      seriesCover: item.artworkUri,
                      applyFolderCover: summary.series.coverUri == null,
                      cache: widget.covers,
                      centerLandscapeInFrame: true,
                      fit: BoxFit.cover,
                    ),
                    summary.series.publicationStatus,
                    showStatus:
                        widget.preferences.showPublicationStatusOnCovers,
                  ),
                  if (wanted)
                    const Positioned(
                      left: 8,
                      bottom: 10,
                      child: Tooltip(
                        message: '欲读清单',
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: Color(0xC0202024),
                            shape: BoxShape.circle,
                          ),
                          child: Padding(
                            padding: EdgeInsets.all(7),
                            child: Icon(
                              CupertinoIcons.bookmark_fill,
                              size: 14,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              progress: showProgress ? progress : null,
              progressSemanticLabel: '系列阅读进度',
              semanticLabel: [
                summary.series.title,
                ...details,
                if (showProgress) progressLabel,
              ].join('，'),
              onTap: () => widget.onShowSeries(summary),
            ),
          ),
          if (showProgress || widget.onRead != null) ...[
            const SizedBox(height: CNSpace.xxs),
            SizedBox(
              height: _readingFooterHeight(context),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  if (showProgress)
                    Expanded(
                      child: Tooltip(
                        message: progressLabel,
                        child: Text(
                          progressLabel,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.labelSmall,
                        ),
                      ),
                    ),
                  if (widget.onRead != null)
                    IconButton(
                      key: ValueKey('media-read-${summary.series.id.value}'),
                      tooltip: resume ? '继续阅读' : '打开阅读',
                      onPressed: canRead ? read : null,
                      style: usesMacLibraryChrome(context)
                          ? macLibraryIconStyle(
                              context,
                              size: const Size.square(32),
                            )
                          : IconButton.styleFrom(
                              minimumSize: Size.square(
                                Theme.of(context).platform == TargetPlatform.iOS
                                    ? 44
                                    : 32,
                              ),
                              padding: EdgeInsets.zero,
                              foregroundColor: CNPalette.of(
                                context,
                              ).textSecondary,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                      icon: const Icon(CupertinoIcons.book, size: 17),
                    ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _empty(BuildContext context) => Padding(
    padding: const EdgeInsets.all(28),
    child: Column(
      mainAxisAlignment: MainAxisAlignment.center,
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          CupertinoIcons.square_grid_2x2,
          size: 38,
          color: CNPalette.of(context).textTertiary,
        ),
        const SizedBox(height: 14),
        Text(
          _index.length == 0 ? '媒体库还没有作品' : '没有符合条件的作品',
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 8),
        Text(
          _index.length == 0 ? '导入漫画后，就能在这里浏览自己的馆藏。' : '试试其他题材或年份，也可以清除筛选。',
          style: TextStyle(color: CNPalette.of(context).textSecondary),
          textAlign: TextAlign.center,
        ),
        if (_filter.conditionCount > 0)
          Padding(
            padding: const EdgeInsets.only(top: 14),
            child: TextButton(onPressed: _clear, child: const Text('显示全部作品')),
          ),
      ],
    ),
  );
}

class MediaLibraryCoverMenu extends StatelessWidget {
  const MediaLibraryCoverMenu({
    super.key,
    required this.width,
    required this.onChanged,
    this.style,
  });

  final double width;
  final ValueChanged<double> onChanged;
  final ButtonStyle? style;

  @override
  Widget build(BuildContext context) => CNPopupMenuButton<double>(
    tooltip: '媒体库封面尺寸',
    icon: const Icon(CupertinoIcons.square_grid_2x2, size: 19),
    style: style,
    onSelected: onChanged,
    itemBuilder: (_) => [
      for (final (index, option) in AppPreferences.libraryCoverWidths.indexed)
        CheckedPopupMenuItem<double>(
          value: option,
          checked: width == option,
          child: Text(const ['小封面', '中封面', '大封面', '特大封面'][index]),
        ),
    ],
  );
}
