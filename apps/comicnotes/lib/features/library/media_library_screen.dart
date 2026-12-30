import 'dart:async';
import 'dart:math' as math;

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/foundation.dart' show listEquals, mapEquals, setEquals;
import 'package:flutter/material.dart';

import '../discovery/metadata_identity.dart';
import '../covers/comic_cover.dart';
import '../covers/cover_cache.dart';
import '../settings/app_preferences.dart';
import 'edition_tags.dart' show editionTagAccessibleLabel;
import 'library_context_menu.dart';
import 'library_resource_link_menu.dart';
import 'library_window_toolbar.dart';
import 'media_library_filter.dart';
import 'media_library_filter_panel.dart';
import 'media_library_view_state.dart';
import 'library_macos_chrome.dart';
import 'publication_status.dart' show publicationStatusCover;
import 'series_volume_count.dart';

typedef MediaLibraryLayoutBuilder =
    Widget Function(Widget content, Widget actions, int resultCount);

/// Browses the works supplied by a library section. The caller owns reading,
/// collection membership and the surrounding application navigation.
class MediaLibraryScreen extends StatefulWidget {
  const MediaLibraryScreen({
    super.key,
    required this.series,
    required this.wantToRead,
    required this.onShowSeries,
    this.title,
    this.emptyState,
    this.extraActions = const [],
    this.combineSearchAndStatus = false,
    this.showWantedCategory = true,
    this.onRead,
    this.onReadFromBeginning,
    this.selectedReadingScope,
    this.singleBooks = false,
    this.bookEditionLabels = const {},
    this.onShowBookMenu,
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
    this.phone = false,
    this.opening = false,
    this.onCoverWidthChanged,
    this.onToggleCardField,
    this.viewState,
  });

  final List<SeriesSummary> series;
  final Set<SeriesId> wantToRead;
  final String? title;
  final Widget? emptyState;
  final List<Widget> extraActions;
  final bool combineSearchAndStatus;
  final bool showWantedCategory;
  final ValueChanged<SeriesSummary> onShowSeries;
  final ValueChanged<LibraryEntry>? onRead;
  final ValueChanged<LibraryEntry>? onReadFromBeginning;
  final SeriesSummary? Function(SeriesSummary)? selectedReadingScope;
  final bool singleBooks;
  final Map<DocumentId, String> bookEditionLabels;
  final Future<void> Function(BuildContext, LibraryEntry, Offset)?
  onShowBookMenu;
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
  final bool phone;
  final bool opening;
  final ValueChanged<double>? onCoverWidthChanged;
  final ValueChanged<MediaLibraryCardField>? onToggleCardField;
  final MediaLibraryViewState? viewState;

  @override
  State<MediaLibraryScreen> createState() => _MediaLibraryScreenState();
}

class _MediaLibraryScreenState extends State<MediaLibraryScreen> {
  static const _progressTrackHeight = 3.0;
  static const _progressStatusGap = 3.0;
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
  final _volumeCounts = <SeriesId, String>{};
  MediaLibraryFilter get _filter {
    final filter = _viewState.filter;
    if (!widget.showWantedCategory &&
        filter.category == MediaLibraryCategory.wanted) {
      return filter.copyWith(category: MediaLibraryCategory.all);
    }
    return filter;
  }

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

  String get _title => widget.title ?? tr('媒体库');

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
      _searchDebounce?.cancel();
      _search.text = _filter.query;
    }
    if (metadataChanged ||
        personalChanged ||
        oldWidget.singleBooks != widget.singleBooks ||
        (!widget.singleBooks &&
            (oldWidget.selectedReadingScope != widget.selectedReadingScope ||
                oldWidget.preferences.seriesResourceEditions !=
                    widget.preferences.seriesResourceEditions ||
                oldWidget.preferences.seriesReadingEditions !=
                    widget.preferences.seriesReadingEditions ||
                oldWidget.preferences.seriesDetailStyle !=
                    widget.preferences.seriesDetailStyle ||
                oldWidget.preferences.readingEditionsWhileFiltering !=
                    widget.preferences.readingEditionsWhileFiltering)) ||
        !mapEquals(oldWidget.bookEditionLabels, widget.bookEditionLabels) ||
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
      singleBooks: widget.singleBooks,
      selectedReadingScope: widget.selectedReadingScope,
      bookEditionLabels: widget.bookEditionLabels,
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
      for (final value in _metadata.values) ?bangumiSubjectId(value),
    };
    _ratings.removeWhere((id, _) => !subjects.contains(id));
    _personalTags.removeWhere((id, _) => !subjects.contains(id));
    _volumeCounts.clear();
    _select();
  }

  static Object _options(MediaLibraryFilter filter) =>
      (filter.category, filter.sort, filter.tag, filter.status, filter.year);

  void _select() {
    final filter = _filter;
    final selection = (_options(filter), filter.query, _preferPersonal);
    final wanted = filter.category == MediaLibraryCategory.wanted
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
      filter,
      wantToRead: widget.wantToRead,
      preferPersonalRating: _preferPersonal,
    );
  }

  Timer? _searchDebounce;

  void _change(MediaLibraryFilter value) {
    _searchDebounce?.cancel();
    final current = _filter;
    final query = _search.text;
    if (query.isNotEmpty &&
        value.query == query &&
        query != current.query &&
        _options(value) == _options(current)) {
      _searchDebounce = Timer(const Duration(milliseconds: 120), () {
        if (mounted) _apply(_filter.copyWith(query: query));
      });
      return;
    }
    // A category, facet or menu can still carry the last rendered query.
    // Apply the user's choice immediately with the text currently on screen.
    _apply(value.query == query ? value : value.copyWith(query: query));
  }

  void _apply(MediaLibraryFilter value) {
    setState(() {
      _filter = value;
      _select();
    });
  }

  void _clear() {
    _search.clear();
    _change(MediaLibraryFilter(sort: _filter.sort));
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _search.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    final desktopLayout = widget.desktopLayout;
    final windowsWorkspace =
        desktopLayout != null &&
        !widget.phone &&
        !CNTheme.usesTouchLayout(context) &&
        Theme.of(context).platform == TargetPlatform.windows;
    final content = ColoredBox(
      color: CNWindowGlassScope.color(context, palette.canvas),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final inset = widget.phone
              ? 20.0
              : mediaLibraryContentInset(constraints.maxWidth);
          final bottomInset = widget.phone
              ? MediaQuery.paddingOf(context).bottom
              : 0.0;
          final expanded = _expanded ?? false;
          final grid = _grid(constraints.maxWidth, inset, context);
          final showHeading = desktopLayout == null && widget.showHeading;
          final title = Text(
            _title,
            key: const ValueKey('media-library-title'),
            style: Theme.of(context).textTheme.headlineMedium?.copyWith(
              fontSize: widget.phone ? 34 : 28,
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
                          showWantedCategory: widget.showWantedCategory,
                          combineSearchAndStatus: widget.combineSearchAndStatus,
                          windowsWorkspace: windowsWorkspace,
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
                                  widget.singleBooks
                                      ? trf('{count} 本', {
                                          'count': _visible.length,
                                        })
                                      : trf('{count} 部作品', {
                                          'count': _visible.length,
                                        }),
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
                                  child: Text(tr('清除筛选')),
                                ),
                            ],
                          ),
                        ),
                      ),
                    if (_visible.isEmpty)
                      SliverFillRemaining(
                        hasScrollBody: false,
                        child: Padding(
                          padding: EdgeInsets.only(bottom: bottomInset),
                          child: _empty(context),
                        ),
                      )
                    else
                      SliverPadding(
                        padding: EdgeInsets.fromLTRB(
                          inset,
                          desktopLayout == null ? 8 : 14,
                          inset,
                          32 + bottomInset,
                        ),
                        sliver: SliverGrid(
                          gridDelegate:
                              SliverGridDelegateWithFixedCrossAxisCount(
                                crossAxisCount: grid.columns,
                                crossAxisSpacing: grid.gap,
                                mainAxisSpacing: 18,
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
        tooltip: tr('卡片显示'),
        icon: const Icon(CupertinoIcons.eye, size: 19),
        style: style,
        elevation: 3,
        shadowColor: const Color(0x40000000),
        position: PopupMenuPosition.under,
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
    ...widget.extraActions,
  ];

  ({int columns, double gap, double height}) _grid(
    double viewport,
    double inset,
    BuildContext context,
  ) {
    final preferred = widget.phone
        ? 112.0
        : widget.preferences.mediaLibraryCoverWidth.clamp(104.0, 240.0);
    final available = math.max(1.0, viewport - inset * 2);
    final gap = viewport < 520 ? 14.0 : 20.0;
    final columns = math.max(
      1,
      ((available + gap) / (preferred + gap)).round(),
    );
    final width = (available - gap * (columns - 1)) / columns;
    final titleHeight = _shows(MediaLibraryCardField.title)
        ? 9 + MediaQuery.textScalerOf(context).scale(12) * 1.35
        : 0.0;
    final detailsHeight =
        _shows(MediaLibraryCardField.year) ||
            _shows(MediaLibraryCardField.volumeCount)
        ? CNSpace.xxs +
              _lineHeight(context, Theme.of(context).textTheme.labelMedium) +
              2
        : 0.0;
    final footerHeight = _readingFooterHeight(context);
    return (
      columns: columns,
      gap: gap,
      height:
          width / CNLayout.posterAspectRatio +
          titleHeight +
          detailsHeight +
          (footerHeight > 0 ? CNSpace.xxs + footerHeight : 0),
    );
  }

  double _lineHeight(BuildContext context, TextStyle? style) =>
      (MediaQuery.textScalerOf(context).scale(style?.fontSize ?? 11) *
              (style?.height ?? 1.5))
          .ceilToDouble();

  double _readingButtonSize(BuildContext context) =>
      CNTheme.usesTouchLayout(context) ? 44 : 32;

  double _readingFooterHeight(BuildContext context) {
    final statusHeight = _shows(MediaLibraryCardField.readingProgress)
        ? _lineHeight(context, Theme.of(context).textTheme.labelSmall) +
              _progressTrackHeight +
              _progressStatusGap +
              1
        : 0.0;
    return math.max(
      statusHeight,
      widget.onRead == null ? 0.0 : _readingButtonSize(context),
    );
  }

  Widget _poster(MediaLibraryItem item) {
    final summary = item.summary;
    final book = item.book;
    final itemId = book?.document.id.value ?? summary.series.id.value;
    final wanted = widget.wantToRead.contains(summary.series.id);
    final toggleWanted = widget.onToggleWantToRead;
    final wantedLabel = wanted ? tr('移出欲读清单') : tr('加入欲读清单');
    final score = _shows(MediaLibraryCardField.rating)
        ? item.rating(preferPersonal: _preferPersonal)?.toStringAsFixed(1)
        : null;
    final ratingSource = item.usesPersonalRating(_preferPersonal)
        ? tr('我的评分')
        : tr('评分');
    final showProgress = _shows(MediaLibraryCardField.readingProgress);
    final details = [
      if (_shows(MediaLibraryCardField.volumeCount)) _collectionOrEdition(item),
      if (_shows(MediaLibraryCardField.year))
        item.year != null ? '${item.year}' : tr('年份未标注'),
    ];
    final canRead = !widget.opening && widget.onRead != null;
    final target = item.resume;
    final readLabel =
        target?.actionLabel ??
        (item.readingEntry.hasResumePosition ? tr('继续阅读') : tr('打开阅读'));
    final progress = item.progress;
    final readButtonSize = Size.square(_readingButtonSize(context));
    final progressLabel = item.completed
        ? book == null
              ? tr('馆藏已读完')
              : tr('已读完')
        : item.started
        ? progress == null
              ? tr('阅读中 · 页数未知')
              : trf('阅读中 {percent}%', {'percent': (progress * 100).round()})
        : tr('未读');
    void read() {
      final open = target?.startsAtBeginning == true
          ? widget.onReadFromBeginning ?? widget.onRead
          : widget.onRead;
      open?.call(item.readingEntry);
    }

    Future<void> showMenu(Offset point) async {
      final showBookMenu = widget.onShowBookMenu;
      if (book != null && showBookMenu != null) {
        await showBookMenu(context, book, point);
        return;
      }
      final command =
          await showLibraryContextMenu<LibraryMenuCommand>(context, point, [
            LibraryMenuCommand(
              readLabel,
              CupertinoIcons.book,
              canRead ? read : null,
            ).item(context),
            LibraryMenuCommand(
              tr('查看作品详情'),
              CupertinoIcons.info_circle,
              () => widget.onShowSeries(summary),
            ).item(context),
            if (toggleWanted != null)
              LibraryMenuCommand(
                wantedLabel,
                wanted ? CupertinoIcons.bookmark_fill : CupertinoIcons.bookmark,
                () => toggleWanted(summary),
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
      key: book == null
          ? ValueKey('media-poster-$itemId')
          : ValueKey(book.document.id),
      onSecondaryTapDown: (details) => showMenu(details.globalPosition),
      onLongPressStart: (details) => showMenu(details.globalPosition),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          CNPosterCard(
            title: item.title,
            titleMaxLines: 1,
            alignMetadata: true,
            showTitle: _shows(MediaLibraryCardField.title),
            subtitle: details.isEmpty ? null : details.join(' · '),
            cover: Stack(
              fit: StackFit.expand,
              children: [
                publicationStatusCover(
                  ComicCover(
                    document: item.coverEntry.document,
                    title: item.title,
                    seriesCover: item.artworkUri,
                    applyFolderCover:
                        book != null ||
                        !item.hasPublicationStatus ||
                        summary.series.coverUri == null,
                    cache: widget.covers,
                    centerLandscapeInFrame: true,
                    fit: BoxFit.cover,
                  ),
                  summary.series.publicationStatus,
                  coverEntry: item.coverEntry,
                  showStatus: widget.preferences.showPublicationStatusOnCovers,
                ),
                if (score != null)
                  PositionedDirectional(
                    start: 6,
                    end: 6,
                    bottom: 6,
                    child: Align(
                      alignment: AlignmentDirectional.bottomEnd,
                      child: _MediaCoverRating(
                        score: score,
                        label: '$ratingSource $score',
                      ),
                    ),
                  ),
                if (_shows(MediaLibraryCardField.wantToReadBookmark) &&
                    (wanted || toggleWanted != null))
                  Positioned(
                    top: 0,
                    right: 0,
                    child: _MediaCoverBookmark(
                      itemId: itemId,
                      wanted: wanted,
                      label: wantedLabel,
                      onPressed: toggleWanted == null
                          ? null
                          : () => toggleWanted(summary),
                    ),
                  ),
              ],
            ),
            semanticLabel: [
              item.title,
              ...details,
              if (score != null) '$ratingSource $score',
              if (showProgress) progressLabel,
            ].join(tr('，')),
            onTap: () => widget.onShowSeries(summary),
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
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (progress != null) ...[
                            CNProgressBar(
                              value: progress,
                              height: _progressTrackHeight,
                              semanticLabel: book == null
                                  ? tr('系列阅读进度')
                                  : tr('单本阅读进度'),
                            ),
                            const SizedBox(height: _progressStatusGap),
                          ],
                          Tooltip(
                            message: progressLabel,
                            child: Text(
                              progressLabel,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.labelSmall,
                            ),
                          ),
                        ],
                      ),
                    ),
                  if (showProgress && widget.onRead != null)
                    const SizedBox(width: 6),
                  if (widget.onRead != null)
                    IconButton(
                      key: ValueKey('media-read-$itemId'),
                      tooltip: readLabel,
                      onPressed: canRead ? read : null,
                      style: usesDesktopLibraryChrome(context)
                          ? macLibraryIconStyle(context, size: readButtonSize)
                          : IconButton.styleFrom(
                              fixedSize: readButtonSize,
                              minimumSize: readButtonSize,
                              padding: EdgeInsets.zero,
                              visualDensity: VisualDensity.standard,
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

  String _collectionOrEdition(MediaLibraryItem item) {
    if (item.book != null) {
      return item.editionLabel.isEmpty
          ? tr('单本')
          : item.editionLabel
                .split(' · ')
                .map(editionTagAccessibleLabel)
                .join(' · ');
    }
    final summary = item.summary;
    final count = _volumeCounts.putIfAbsent(
      summary.series.id,
      () => seriesCollectionCountLabel(
        summary,
        widget.preferences.seriesVolumeCountMode,
      ),
    );
    return trf('馆藏 {count}', {'count': count});
  }

  Widget _empty(BuildContext context) {
    final scopeEmpty = _index.length == 0;
    if (widget.emptyState case final emptyState? when scopeEmpty) {
      return emptyState;
    }
    return Padding(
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
            scopeEmpty
                ? trf('{title}还没有作品', {'title': _title})
                : tr('没有符合条件的作品'),
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 8),
          Text(
            scopeEmpty ? tr('导入文件后，就能在这里浏览自己的馆藏。') : tr('调整搜索或筛选条件，再试一次。'),
            style: TextStyle(color: CNPalette.of(context).textSecondary),
            textAlign: TextAlign.center,
          ),
          if (_filter.conditionCount > 0)
            Padding(
              padding: const EdgeInsets.only(top: 14),
              child: TextButton(onPressed: _clear, child: Text(tr('显示全部作品'))),
            ),
        ],
      ),
    );
  }
}

class _MediaCoverRating extends StatelessWidget {
  const _MediaCoverRating({required this.score, required this.label});

  final String score;
  final String label;

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    return Tooltip(
      message: label,
      triggerMode: TooltipTriggerMode.manual,
      excludeFromSemantics: true,
      child: ExcludeSemantics(
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: palette.surfaceElevated.withValues(
              alpha: MediaQuery.highContrastOf(context) ? 1 : .94,
            ),
            borderRadius: CNRadius.pill,
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 3,
              children: [
                Icon(
                  CupertinoIcons.star_fill,
                  size: 11,
                  color: palette.dark
                      ? const Color(0xFFF1C46D)
                      : const Color(0xFF996700),
                ),
                Flexible(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      score,
                      style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        color: palette.textPrimary,
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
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

class _MediaCoverBookmark extends StatelessWidget {
  const _MediaCoverBookmark({
    required this.itemId,
    required this.wanted,
    required this.label,
    required this.onPressed,
  });

  final String itemId;
  final bool wanted;
  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    const inset = EdgeInsets.only(top: 8, right: 8);
    Icon mark(IconData icon) => Icon(
      icon,
      size: 14,
      color: Colors.white,
      shadows: const [Shadow(color: Colors.black87, blurRadius: 3)],
    );
    if (onPressed == null) {
      return Padding(
        padding: inset,
        child: Tooltip(
          message: tr('欲读清单'),
          child: mark(CupertinoIcons.bookmark_fill),
        ),
      );
    }
    final size = Size.square(CNTheme.usesTouchLayout(context) ? 44 : 32);
    return Semantics(
      container: true,
      child: IconButton(
        key: ValueKey('media-wanted-$itemId'),
        tooltip: label,
        isSelected: wanted,
        onPressed: onPressed,
        icon: mark(CupertinoIcons.bookmark),
        selectedIcon: mark(CupertinoIcons.bookmark_fill),
        style: IconButton.styleFrom(
          fixedSize: size,
          minimumSize: size,
          alignment: Alignment.topRight,
          padding: inset,
          visualDensity: VisualDensity.standard,
          backgroundColor: Colors.transparent,
          overlayColor: Colors.transparent,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          shape: const RoundedRectangleBorder(borderRadius: CNRadius.control),
        ).copyWith(side: macLibraryFocusSide(context)),
      ),
    );
  }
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
    tooltip: tr('媒体库封面尺寸'),
    icon: const Icon(CupertinoIcons.square_grid_2x2, size: 19),
    style: style,
    onSelected: onChanged,
    itemBuilder: (_) => [
      for (final (index, option) in AppPreferences.libraryCoverWidths.indexed)
        CNCheckedMenuItem<double>(
          value: option,
          checked: width == option,
          child: Text(libraryCoverSizeLabels[index]),
        ),
    ],
  );
}
