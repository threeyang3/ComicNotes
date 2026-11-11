import 'dart:math' as math;

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../covers/comic_cover.dart';
import '../covers/cover_cache.dart';
import '../search/global_search_page.dart';
import 'library_card_hover.dart';
import 'library_context_menu.dart';
import 'library_resource_link_menu.dart';
import 'series_cover.dart';
import 'publication_status.dart';
import 'volume_display_name.dart';

/// A reading-focused landing page; collection membership is owned by the caller.
class LibraryHome extends StatelessWidget {
  const LibraryHome({
    super.key,
    required this.series,
    required this.wantToRead,
    this.covers,
    required this.onRead,
    required this.onShowSeries,
    required this.onToggleWantToRead,
    required this.onShowLibrary,
    required this.onShowWantToRead,
    required this.onShowReading,
    required this.onShowRecentAdded,
    required this.onImport,
    this.searchController,
    this.onSearch,
    this.onExitSearch,
    this.searchResults,
    this.opening = false,
    this.showPublicationStatusOnCovers = true,
    this.coverWidth = 160,
    this.onCoverWidth,
  });

  final List<SeriesSummary> series;
  final Set<SeriesId> wantToRead;
  final CoverCache? covers;
  final ValueChanged<LibraryEntry> onRead;
  final ValueChanged<SeriesSummary> onShowSeries, onToggleWantToRead;
  final VoidCallback onShowLibrary, onShowWantToRead, onShowReading;
  final VoidCallback onShowRecentAdded, onImport;
  final GlobalSearchController? searchController;
  final VoidCallback? onSearch, onExitSearch;
  final Widget? searchResults;
  final bool opening;
  final bool showPublicationStatusOnCovers;
  final double coverWidth;
  final ValueChanged<double>? onCoverWidth;

  @override
  Widget build(BuildContext context) {
    final search = searchController;
    return CallbackShortcuts(
      bindings: {
        if (search != null)
          const SingleActivator(LogicalKeyboardKey.escape):
              onExitSearch ?? search.clear,
      },
      child: ColoredBox(
        color: Theme.of(context).scaffoldBackgroundColor,
        child: FocusTraversalGroup(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(32, 24, 32, 16),
                child: _header(context),
              ),
              Expanded(child: searchResults ?? _shelves(context)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _header(BuildContext context) {
    final title = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          '主页',
          style: _text(CNPalette.of(context).textPrimary, 32, FontWeight.w700),
        ),
        if (onCoverWidth != null)
          CNPopupMenuButton<double>(
            tooltip: '主页封面尺寸',
            icon: const Icon(CupertinoIcons.square_grid_2x2, size: 18),
            onSelected: onCoverWidth,
            itemBuilder: (_) => [
              for (final size in <double, String>{
                128: '小',
                160: '中',
                200: '大',
                240: '特大',
              }.entries)
                CNCheckedMenuItem(
                  value: size.key,
                  checked: coverWidth == size.key,
                  child: Text('封面尺寸：${size.value}'),
                ),
            ],
          ),
      ],
    );
    final search = searchController;
    if (search == null) return title;
    final field = GlobalSearchField(
      controller: search,
      onTap: onSearch,
      onClear: onExitSearch,
      onChanged: (text) {
        if (text.trim().isNotEmpty) onSearch?.call();
      },
      onSubmitted: (_) => onSearch?.call(),
    );
    return LayoutBuilder(
      builder: (context, constraints) => constraints.maxWidth < 440
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 12,
              children: [title, field],
            )
          : Row(
              children: [
                Expanded(child: title),
                SizedBox(
                  width: math.min(360, constraints.maxWidth * .62),
                  child: field,
                ),
              ],
            ),
    );
  }

  Widget _shelves(BuildContext context) {
    final available = series
        .where((item) => item.documents.isNotEmpty)
        .toList();
    final reading = <({SeriesSummary series, LibraryEntry entry})>[];
    for (final summary in available) {
      final entry = _resumeEntry(summary);
      if (entry != null) reading.add((series: summary, entry: entry));
    }
    reading.sort((a, b) {
      final time = b.entry.progress!.updatedAt.compareTo(
        a.entry.progress!.updatedAt,
      );
      return time != 0
          ? time
          : a.series.series.id.value.compareTo(b.series.series.id.value);
    });
    final wanted = available
        .where((item) => wantToRead.contains(item.series.id))
        .toList();
    final recent = [...available]
      ..sort((a, b) {
        final time = _latestAdded(b).compareTo(_latestAdded(a));
        return time != 0
            ? time
            : a.series.id.value.compareTo(b.series.id.value);
      });
    final palette = CNPalette.of(context);

    Widget poster(
      SeriesSummary summary,
      String section, {
      LibraryEntry? readingEntry,
    }) => _HomePoster(
      key: ValueKey('home-$section:${summary.series.id.value}'),
      section: section,
      summary: summary,
      readingEntry: readingEntry,
      covers: covers,
      wanted: wantToRead.contains(summary.series.id),
      opening: opening,
      showPublicationStatusOnCovers: showPublicationStatusOnCovers,
      onRead: () =>
          onRead(readingEntry ?? _resumeEntry(summary) ?? _coverEntry(summary)),
      onShowSeries: () => onShowSeries(summary),
      onToggleWantToRead: () => onToggleWantToRead(summary),
    );

    return SingleChildScrollView(
      key: const ValueKey('library-home-scroll'),
      padding: const EdgeInsets.fromLTRB(32, 12, 32, 40),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (available.isEmpty)
            _EmptyHome(onImport: onImport)
          else ...[
            _HomeSection(
              id: 'reading',
              coverWidth: coverWidth,
              title: '继续阅读',
              onShowAll: reading.isEmpty ? null : onShowReading,
              large: true,
              empty: _SectionHint(
                message: '从书库打开一本漫画，下次就能从这里继续。',
                action: TextButton(
                  key: const ValueKey('home-open-library'),
                  onPressed: onShowLibrary,
                  style: TextButton.styleFrom(
                    textStyle: _text(palette.accent, 13, FontWeight.w500),
                  ),
                  child: const Text('浏览书库'),
                ),
              ),
              children: [
                for (final item in reading.take(8))
                  poster(item.series, 'reading', readingEntry: item.entry),
              ],
            ),
            const SizedBox(height: 34),
            _HomeSection(
              id: 'want-to-read',
              coverWidth: coverWidth,
              title: '欲读清单',
              onShowAll: wanted.isEmpty ? null : onShowWantToRead,
              empty: const _SectionHint(message: '右键单击或长按作品，选择“加入欲读清单”。'),
              children: [
                for (final summary in wanted.take(8))
                  poster(summary, 'want-to-read'),
              ],
            ),
            const SizedBox(height: 34),
            _HomeSection(
              id: 'recent-added',
              coverWidth: coverWidth,
              title: '最近加入',
              onShowAll: onShowRecentAdded,
              children: [
                for (final summary in recent.take(8))
                  poster(summary, 'recent-added'),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

LibraryEntry? _resumeEntry(SeriesSummary summary) {
  LibraryEntry? selected;
  // The most recent edition may still be on the last page.
  for (final entry in summary.documents) {
    final progress = entry.progress;
    if (progress == null || !entry.hasResumePosition) continue;
    if (selected == null ||
        progress.updatedAt.isAfter(selected.progress!.updatedAt)) {
      selected = entry;
    }
  }
  return selected;
}

DateTime _latestAdded(SeriesSummary summary) => summary.documents
    .map((entry) => entry.document.createdAt)
    .reduce((a, b) => a.isAfter(b) ? a : b);

LibraryEntry _coverEntry(SeriesSummary summary) => summary.publications.isEmpty
    ? summary.documents.first
    : seriesCoverEntry(summary);

TextStyle _text(Color color, double size, [FontWeight? weight]) => TextStyle(
  fontFamily: '.AppleSystemUIFont',
  fontFamilyFallback: const ['PingFang SC'],
  fontSize: size,
  height: 1.35,
  fontWeight: weight,
  color: color,
);

class _EmptyHome extends StatelessWidget {
  const _EmptyHome({required this.onImport});
  final VoidCallback onImport;

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(CupertinoIcons.book, size: 36, color: palette.textSecondary),
          const SizedBox(height: 20),
          Text(
            '开始你的书库',
            style: _text(palette.textPrimary, 20, FontWeight.w600),
          ),
          const SizedBox(height: 8),
          Text(
            '导入漫画后，即可在这里继续阅读和整理欲读清单。',
            style: _text(palette.textSecondary, 13),
          ),
          const SizedBox(height: 20),
          FilledButton.icon(
            key: const ValueKey('home-import'),
            onPressed: onImport,
            icon: const Icon(CupertinoIcons.plus, size: 16),
            label: const Text('导入漫画'),
          ),
        ],
      ),
    );
  }
}

class _SectionHint extends StatelessWidget {
  const _SectionHint({required this.message, this.action});
  final String message;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(message, style: _text(CNPalette.of(context).textSecondary, 13)),
        if (action != null) ...[const SizedBox(height: 6), action!],
      ],
    ),
  );
}

class _HomeSection extends StatefulWidget {
  const _HomeSection({
    required this.id,
    required this.title,
    required this.children,
    this.onShowAll,
    this.empty,
    this.large = false,
    required this.coverWidth,
  });
  final String id, title;
  final List<Widget> children;
  final VoidCallback? onShowAll;
  final Widget? empty;
  final bool large;
  final double coverWidth;

  @override
  State<_HomeSection> createState() => _HomeSectionState();
}

class _HomeSectionState extends State<_HomeSection> {
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                widget.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: _text(palette.textPrimary, 20, FontWeight.w600),
              ),
            ),
            if (widget.onShowAll != null)
              TextButton(
                key: ValueKey('home-show-${widget.id}'),
                onPressed: widget.onShowAll,
                style: TextButton.styleFrom(
                  textStyle: _text(palette.accent, 13, FontWeight.w500),
                ),
                child: const Text('显示全部'),
              ),
          ],
        ),
        const SizedBox(height: 14),
        if (widget.children.isEmpty)
          widget.empty ?? const SizedBox.shrink()
        else
          LayoutBuilder(
            builder: (context, constraints) {
              final width = math.min(
                widget.coverWidth * (widget.large ? 1.15 : .85),
                constraints.maxWidth,
              );
              return ScrollConfiguration(
                behavior: ScrollConfiguration.of(
                  context,
                ).copyWith(scrollbars: false),
                child: Scrollbar(
                  controller: _scroll,
                  child: SingleChildScrollView(
                    key: ValueKey('home-shelf-${widget.id}'),
                    controller: _scroll,
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.only(bottom: 14),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (var i = 0; i < widget.children.length; i++) ...[
                          if (i > 0) const SizedBox(width: 24),
                          SizedBox(width: width, child: widget.children[i]),
                        ],
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
      ],
    );
  }
}

enum _HomeAction { read, details, wantToRead, copyLink, copyMarkdownLink }

class _HomePoster extends StatelessWidget {
  const _HomePoster({
    super.key,
    required this.section,
    required this.summary,
    required this.wanted,
    required this.opening,
    required this.showPublicationStatusOnCovers,
    required this.onRead,
    required this.onShowSeries,
    required this.onToggleWantToRead,
    this.readingEntry,
    this.covers,
  });
  final String section;
  final SeriesSummary summary;
  final LibraryEntry? readingEntry;
  final CoverCache? covers;
  final bool wanted, opening;
  final bool showPublicationStatusOnCovers;
  final VoidCallback onRead, onShowSeries, onToggleWantToRead;

  List<PopupMenuEntry<_HomeAction>> _menuItems() => [
    libraryContextMenuItem(
      value: _HomeAction.read,
      enabled: !opening,
      icon: CupertinoIcons.book,
      label: readingEntry != null ? '继续阅读' : '打开阅读',
    ),
    libraryContextMenuItem(
      value: _HomeAction.details,
      icon: CupertinoIcons.info_circle,
      label: '查看作品详情',
    ),
    const PopupMenuDivider(),
    libraryContextMenuItem(
      value: _HomeAction.wantToRead,
      icon: CupertinoIcons.bookmark,
      label: wanted ? '移出欲读清单' : '加入欲读清单',
    ),
    const PopupMenuDivider(),
    ...resourceLinkMenuItems(
      uriAction: _HomeAction.copyLink,
      markdownAction: _HomeAction.copyMarkdownLink,
      uriLabel: '复制作品链接',
    ),
  ];

  void _selectAction(BuildContext context, _HomeAction action) {
    switch (action) {
      case _HomeAction.read:
        onRead();
      case _HomeAction.details:
        onShowSeries();
      case _HomeAction.wantToRead:
        onToggleWantToRead();
      case _HomeAction.copyLink:
      case _HomeAction.copyMarkdownLink:
        copySeriesResourceLink(
          context,
          summary.series,
          markdown: action == _HomeAction.copyMarkdownLink,
        );
    }
  }

  @override
  Widget build(BuildContext context) => LibraryCardHover(builder: _buildCard);

  Widget _buildCard(BuildContext context, bool showDetails) {
    final palette = CNPalette.of(context);
    final entry = readingEntry ?? _coverEntry(summary);
    final reading = readingEntry != null;
    final primary = reading ? (opening ? null : onRead) : onShowSeries;
    final volume = volumeDisplayName(entry, includeVolumeTitle: true);
    final progress = entry.progress;
    final position = !reading
        ? ''
        : entry.document.pageCount > 0
        ? '第 ${progress!.pageIndex + 1} / ${entry.document.pageCount} 页'
        : '第 ${progress!.pageIndex + 1} 页';

    Future<void> showMenuAt(Offset point) async {
      final action = await showLibraryContextMenu(context, point, _menuItems());
      if (context.mounted && action != null) _selectAction(context, action);
    }

    return GestureDetector(
      onLongPressStart: (details) => showMenuAt(details.globalPosition),
      child: InkWell(
        key: ValueKey('home-$section-open:${summary.series.id.value}'),
        onTap: primary,
        onSecondaryTapDown: (details) => showMenuAt(details.globalPosition),
        borderRadius: BorderRadius.circular(4),
        focusColor: palette.accent.withValues(alpha: .18),
        hoverColor: palette.hover.withValues(alpha: .45),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AspectRatio(
              aspectRatio: CNLayout.posterAspectRatio,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(3),
                child: publicationStatusCover(
                  ComicCover(
                    document: entry.document,
                    title: summary.series.title,
                    cache: covers,
                    applyFolderCover:
                        reading || summary.series.coverUri == null,
                    seriesCover: reading
                        ? entry.publication.coverUri
                        : seriesArtworkUri(summary),
                  ),
                  summary.series.publicationStatus,
                  showStatus: showPublicationStatusOnCovers,
                ),
              ),
            ),
            const SizedBox(height: 10),
            Text(
              summary.series.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: _text(palette.textPrimary, 13, FontWeight.w500),
            ),
            const SizedBox(height: 4),
            Text(
              reading ? volume : '${summary.publicationCount} 卷',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: _text(palette.textSecondary, 12),
            ),
            if (reading) ...[
              const SizedBox(height: 9),
              CNProgressBar(
                value: entry.progressFraction,
                semanticLabel: '${summary.series.title}阅读进度',
              ),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      position,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: _text(palette.textSecondary, 11),
                    ),
                  ),
                  SizedBox.square(
                    dimension: 30,
                    child: showDetails
                        ? IconButton(
                            tooltip: '查看作品详情',
                            style: CNCompactWindowToolbar.buttonStyle(context),
                            onPressed: onShowSeries,
                            icon: const Icon(
                              CupertinoIcons.info_circle,
                              size: 16,
                            ),
                          )
                        : null,
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
