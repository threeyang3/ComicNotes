import 'dart:math' as math;

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';

import '../covers/comic_cover.dart';
import '../covers/cover_cache.dart';
import '../settings/app_preferences.dart'
    show HomeProgressStyle, SeriesVolumeCountMode;
import 'library_card_hover.dart';
import 'library_context_menu.dart';
import 'library_resource_link_menu.dart';
import 'series_cover.dart';
import 'series_volume_count.dart';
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
    this.opening = false,
    this.showPublicationStatusOnCovers = true,
    this.coverWidth = 160,
    this.showComicTitles = true,
    this.progressStyle = HomeProgressStyle.bar,
    this.volumeCountMode = SeriesVolumeCountMode.allEditions,
  });

  final List<SeriesSummary> series;
  final Set<SeriesId> wantToRead;
  final CoverCache? covers;
  final ValueChanged<LibraryEntry> onRead;
  final ValueChanged<SeriesSummary> onShowSeries, onToggleWantToRead;
  final VoidCallback onShowLibrary, onShowWantToRead, onShowReading;
  final VoidCallback onShowRecentAdded;
  final bool opening;
  final bool showPublicationStatusOnCovers;
  final double coverWidth;
  final bool showComicTitles;
  final HomeProgressStyle progressStyle;
  final SeriesVolumeCountMode volumeCountMode;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: Theme.of(context).scaffoldBackgroundColor,
    child: FocusTraversalGroup(
      child: LayoutBuilder(
        builder: (context, constraints) =>
            _shelves(context, inset: constraints.maxWidth < 500 ? 20 : 32),
      ),
    ),
  );

  Widget _shelves(BuildContext context, {required double inset}) {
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
      showComicTitle: showComicTitles,
      progressStyle: progressStyle,
      volumeCountMode: volumeCountMode,
      onRead: () => onRead(
        readingEntry ??
            _resumeEntry(summary) ??
            (summary.publications.isEmpty
                ? summary.documents.first
                : firstSeriesEntry(summary)),
      ),
      onShowSeries: () => onShowSeries(summary),
      onToggleWantToRead: () => onToggleWantToRead(summary),
    );

    return SingleChildScrollView(
      key: const ValueKey('library-home-scroll'),
      padding: const EdgeInsets.only(bottom: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(inset, 15, inset, 12),
            child: Semantics(
              header: true,
              child: Text(
                '主页',
                key: const ValueKey('home-title'),
                style: _text(
                  palette.textPrimary,
                  30,
                  FontWeight.w700,
                ).copyWith(height: 1.25),
              ),
            ),
          ),
          if (available.isEmpty)
            Padding(
              padding: EdgeInsets.symmetric(horizontal: inset),
              child: const _EmptyHome(),
            )
          else ...[
            _HomeSection(
              id: 'reading',
              inset: inset,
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
            _HomeSection(
              id: 'want-to-read',
              inset: inset,
              coverWidth: coverWidth,
              title: '欲读清单',
              onShowAll: wanted.isEmpty ? null : onShowWantToRead,
              empty: const _SectionHint(message: '右键单击或长按作品，选择“加入欲读清单”。'),
              children: [
                for (final summary in wanted.take(8))
                  poster(summary, 'want-to-read'),
              ],
            ),
            _HomeSection(
              id: 'recent-added',
              inset: inset,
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
  const _EmptyHome();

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
          Text('从左上角的「导入漫画」开始。', style: _text(palette.textSecondary, 13)),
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
    required this.inset,
  });
  final String id, title;
  final List<Widget> children;
  final VoidCallback? onShowAll;
  final Widget? empty;
  final bool large;
  final double coverWidth, inset;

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
    final canvas = Theme.of(context).scaffoldBackgroundColor;
    final background = palette.skin != CNSkin.classic
        ? switch (widget.id) {
            'reading' => Color.lerp(
              canvas,
              palette.accent,
              palette.dark ? .10 : .06,
            )!,
            'want-to-read' => Color.lerp(canvas, palette.surfaceElevated, .8)!,
            _ => Color.lerp(canvas, palette.sidebar, .72)!,
          }
        : switch ((widget.id, palette.dark)) {
            ('reading', true) => const Color(0xFF252B33),
            ('want-to-read', true) => const Color(0xFF2D282D),
            (_, true) => const Color(0xFF252927),
            ('reading', false) => const Color(0xFFEDF2F8),
            ('want-to-read', false) => const Color(0xFFF4EEF2),
            (_, false) => const Color(0xFFEDF1EE),
          };
    final title = Text(
      widget.title,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: _text(palette.textPrimary, 20, FontWeight.w600),
    );
    final onShowAll = widget.onShowAll;
    return Material(
      color: background,
      child: Padding(
        padding: EdgeInsets.fromLTRB(widget.inset, 15, widget.inset, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Semantics(
              header: true,
              child: onShowAll == null
                  ? title
                  : Tooltip(
                      message: '查看${widget.title}',
                      child: TextButton(
                        key: ValueKey('home-show-${widget.id}'),
                        onPressed: onShowAll,
                        style: TextButton.styleFrom(
                          foregroundColor: palette.textPrimary,
                          padding: EdgeInsets.zero,
                          minimumSize: const Size(0, 32),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Flexible(child: title),
                            const SizedBox(width: 5),
                            Icon(
                              CupertinoIcons.chevron_right,
                              size: 14,
                              color: palette.textSecondary,
                            ),
                          ],
                        ),
                      ),
                    ),
            ),
            const SizedBox(height: 12),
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
                        padding: const EdgeInsets.only(bottom: 12),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          spacing: 22,
                          children: [
                            for (final poster in widget.children)
                              SizedBox(width: width, child: poster),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
          ],
        ),
      ),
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
    required this.showComicTitle,
    required this.progressStyle,
    required this.volumeCountMode,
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
  final bool showPublicationStatusOnCovers, showComicTitle;
  final HomeProgressStyle progressStyle;
  final SeriesVolumeCountMode volumeCountMode;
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

    final percentageMode = progressStyle == HomeProgressStyle.percentage;
    final progressEntry = readingEntry ?? summary.lastRead;
    final progressVolume = progressEntry == null
        ? null
        : volumeDisplayName(progressEntry, includeVolumeTitle: true);
    final shortProgressVolume = progressEntry == null
        ? null
        : _shortVolumeName(progressEntry);
    final percentage =
        progressEntry == null || progressEntry.document.pageCount <= 0
        ? null
        : '${(progressEntry.progressFraction * 100).round()}%';
    final compactPosition = percentage ?? (reading ? position : null);
    final title = summary.series.title;
    final showCoverAction = percentageMode && reading && showDetails;

    Widget detailsButton() => IconButton(
      tooltip: '查看作品详情',
      style: CNCompactWindowToolbar.buttonStyle(context),
      onPressed: onShowSeries,
      icon: const Icon(CupertinoIcons.info_circle, size: 16),
    );

    String? captionVolume(String? value) =>
        !showComicTitle && value == title ? null : value;
    final subtitle = reading
        ? captionVolume(volume)
        : '${seriesVolumeCount(summary, volumeCountMode)} 卷';

    Future<void> showMenuAt(Offset point) async {
      final action = await showLibraryContextMenu(context, point, _menuItems());
      if (context.mounted && action != null) _selectAction(context, action);
    }

    return Semantics(
      label: showComicTitle ? null : title,
      child: GestureDetector(
        onLongPressStart: (details) => showMenuAt(details.globalPosition),
        child: InkWell(
          key: ValueKey('home-$section-open:${summary.series.id.value}'),
          onTap: primary,
          onSecondaryTapDown: (details) => showMenuAt(details.globalPosition),
          borderRadius: BorderRadius.circular(4),
          focusColor: palette.accent.withValues(alpha: .18),
          hoverColor: Colors.transparent,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AspectRatio(
                aspectRatio: CNLayout.posterAspectRatio,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      publicationStatusCover(
                        ComicCover(
                          document: entry.document,
                          title: title,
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
                      if (showCoverAction)
                        PositionedDirectional(
                          top: 6,
                          end: 6,
                          child: Material(
                            color: Theme.of(
                              context,
                            ).scaffoldBackgroundColor.withValues(alpha: .92),
                            borderRadius: CNRadius.control,
                            child: detailsButton(),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 9),
              if (showComicTitle) ...[
                Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: _text(palette.textPrimary, 13, FontWeight.w500),
                ),
                const SizedBox(height: 4),
              ],
              if (percentageMode && compactPosition != null)
                _HomeProgressLine(
                  volume: captionVolume(progressVolume),
                  shortVolume: captionVolume(shortProgressVolume),
                  position: compactPosition,
                )
              else if (subtitle != null)
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: _text(palette.textSecondary, 12),
                ),
              if (!percentageMode && reading) ...[
                const SizedBox(height: 9),
                CNProgressBar(
                  value: entry.progressFraction,
                  semanticLabel: '$title阅读进度',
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
                      child: showDetails ? detailsButton() : null,
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

final _leadingVolumeLabel = RegExp(r'^第\s*[0-9０-９一二三四五六七八九十百零〇两]+\s*[卷巻册冊]');

String? _shortVolumeName(LibraryEntry entry) {
  if (volumeNumber(entry) != null) return volumeDisplayName(entry);
  // Older imports may only retain the volume number as a title prefix.
  if (entry.publication.type != PublicationType.volume ||
      entry.publication.title == entry.series.title) {
    return null;
  }
  return _leadingVolumeLabel.stringMatch(entry.publication.title.trimLeft());
}

class _HomeProgressLine extends StatelessWidget {
  const _HomeProgressLine({
    required this.volume,
    required this.shortVolume,
    required this.position,
  });

  final String? volume, shortVolume;
  final String position;

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    final volumeStyle = _text(palette.textSecondary, 12);
    final positionStyle = _text(palette.textPrimary, 12, FontWeight.w600);
    final direction = Directionality.of(context);
    final scaler = MediaQuery.textScalerOf(context);
    double width(String text, TextStyle style) => TextPainter.computeWidth(
      text: TextSpan(text: text, style: style),
      textDirection: direction,
      textScaler: scaler,
      maxLines: 1,
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final available =
            constraints.maxWidth - width(position, positionStyle) - 8;
        final label = [volume, shortVolume].nonNulls
            .where((label) => width(label, volumeStyle) <= available)
            .firstOrNull;
        final line = Row(
          children: [
            if (label != null) ...[
              Expanded(child: Text(label, style: volumeStyle, maxLines: 1)),
              const SizedBox(width: 8),
            ] else
              const Spacer(),
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: constraints.maxWidth),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: AlignmentDirectional.centerEnd,
                child: Text(position, style: positionStyle, maxLines: 1),
              ),
            ),
          ],
        );
        return volume == null || label == volume
            ? line
            : Tooltip(message: volume!, child: line);
      },
    );
  }
}
