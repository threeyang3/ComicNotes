import 'dart:math' as math;

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';

import '../covers/comic_cover.dart';
import '../covers/cover_cache.dart';
import '../settings/app_preferences.dart'
    show HomeLayout, HomeProgressStyle, SeriesVolumeCountMode;
import 'library_card_hover.dart';
import 'library_context_menu.dart';
import 'library_home_feature.dart';
import 'library_sort.dart';
import 'library_resource_link_menu.dart';
import 'library_window_toolbar.dart'
    show LibraryPageHeading, LibraryPageToolsBuilder;
import 'series_cover.dart';
import 'series_resume_resolver.dart';
import 'series_volume_count.dart';
import 'publication_section.dart';
import 'publication_status.dart';
import 'volume_display_name.dart';

/// A reading-focused landing page; collection membership is owned by the caller.
class LibraryHome extends StatelessWidget {
  const LibraryHome({
    super.key,
    required this.series,
    this.selectedReadingScope,
    required this.wantToRead,
    this.covers,
    required this.onRead,
    this.onReadFromBeginning,
    required this.onShowSeries,
    required this.onToggleWantToRead,
    required this.onShowLibrary,
    required this.onShowWantToRead,
    required this.onShowReading,
    this.onCloseReading,
    required this.onShowRecentAdded,
    this.onImport,
    this.onBrowseSources,
    this.onTitleLongPress,
    this.phone = false,
    this.layout = HomeLayout.coverShelves,
    this.pageTools,
    this.showHeading = true,
    this.opening = false,
    this.showPublicationStatusOnCovers = true,
    this.coverWidth = 160,
    this.showComicTitles = true,
    this.progressStyle = HomeProgressStyle.bar,
    this.volumeCountMode = SeriesVolumeCountMode.allEditions,
    this.activitySummary,
  });

  final List<SeriesSummary> series;
  final SeriesSummary? Function(SeriesSummary)? selectedReadingScope;
  final Set<SeriesId> wantToRead;
  final CoverCache? covers;
  final ValueChanged<LibraryEntry> onRead;
  final ValueChanged<LibraryEntry>? onReadFromBeginning;
  final ValueChanged<SeriesSummary> onShowSeries, onToggleWantToRead;
  final VoidCallback onShowLibrary, onShowWantToRead, onShowReading;

  /// When expanded, keep the home reading scope and return to the shelves here.
  final VoidCallback? onCloseReading;
  final VoidCallback onShowRecentAdded;
  final VoidCallback? onImport;
  final VoidCallback? onBrowseSources;
  final VoidCallback? onTitleLongPress;
  final bool phone;
  final HomeLayout layout;
  final LibraryPageToolsBuilder? pageTools;
  final bool showHeading;
  final bool opening;
  final bool showPublicationStatusOnCovers;
  final double coverWidth;
  final bool showComicTitles;
  final HomeProgressStyle progressStyle;
  final SeriesVolumeCountMode volumeCountMode;
  final Widget? activitySummary;

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    final androidTablet =
        Theme.of(context).platform == TargetPlatform.android &&
        CNTheme.usesTouchLayout(context);
    final refreshedShelves =
        !phone &&
        layout == HomeLayout.coverShelves &&
        (CNTheme.usesDesktopControls(context) || androidTablet);
    return SizedBox.expand(
      child: ColoredBox(
        color: CNWindowGlassScope.color(
          context,
          libraryHomeCanvas(palette),
          opacity: refreshedShelves ? (palette.dark ? .90 : .94) : 0,
        ),
        child: FocusTraversalGroup(
          child: LayoutBuilder(
            builder: (context, constraints) => _home(
              context,
              width: constraints.maxWidth,
              height: constraints.maxHeight,
              inset: constraints.maxWidth < 500 ? 20 : 32,
              refreshedShelves: refreshedShelves,
            ),
          ),
        ),
      ),
    );
  }

  Widget _home(
    BuildContext context, {
    required double width,
    required double height,
    required double inset,
    required bool refreshedShelves,
  }) {
    final available = series
        .where((item) => item.documents.isNotEmpty)
        .toList();
    final reading = <({SeriesSummary series, SeriesResume resume})>[];
    final scopes = <SeriesId, SeriesSummary>{};
    for (final summary in available) {
      final selected = selectedReadingScope?.call(summary);
      if (selected != null) scopes[summary.series.id] = selected;
      final resume = resolveSeriesResume(selected ?? summary);
      if (resume != null && resume.canContinue) {
        reading.add((series: summary, resume: resume));
      }
    }
    reading.sort((a, b) {
      final aTime = a.resume.updatedAt;
      final bTime = b.resume.updatedAt;
      final time = switch ((aTime, bTime)) {
        (final a?, final b?) => b.compareTo(a),
        (null, _) => bTime == null ? 0 : 1,
        (_, null) => -1,
      };
      return time != 0
          ? time
          : a.series.series.id.value.compareTo(b.series.series.id.value);
    });
    // A series can continue at a new volume even when no individual file
    // has a resume position. Expand the resolved shelf before trimming it.
    if (onCloseReading case final close?) {
      return _allReading(context, reading, close, width, inset);
    }
    final wanted = available
        .where((item) => wantToRead.contains(item.series.id))
        .toList();
    final recent = LibrarySort.recentAdded.sortSeries(available);
    final palette = CNPalette.of(context);
    final compact = layout == HomeLayout.compactList;
    final phoneActivity = phone ? activitySummary : null;
    final feature = layout == HomeLayout.readingFocus
        ? reading.firstOrNull
        : null;
    // The focus layout stacks rows vertically on a phone. Keep the full
    // queue one tap away without burying new arrivals below seven rows.
    final displayedReading = reading
        .take(phone && feature != null ? 3 : 8)
        .toList();
    final readingIds = {
      for (final item in displayedReading) item.series.series.id,
    };
    final displayedWanted = refreshedShelves
        ? wanted.where((item) => !readingIds.contains(item.series.id)).toList()
        : wanted;
    final desktopShelves =
        refreshedShelves && CNTheme.usesDesktopControls(context);
    // Keep both lower shelves in view on short desktops, preserving the
    // relative size chosen in settings. Larger text can still grow vertically.
    final shelfWidth = desktopShelves
        ? coverWidth * (height / 1000).clamp(.75, 1.0)
        : coverWidth;

    Widget poster(
      SeriesSummary summary,
      String section, {
      SeriesResume? resume,
      bool asRow = false,
    }) => _HomePoster(
      key: ValueKey('home-$section:${summary.series.id.value}'),
      section: section,
      summary: summary,
      readingEntry: resume?.entry,
      nextVolumeLabel: resume?.nextVolumeLabel,
      readingScope: scopes[summary.series.id],
      covers: covers,
      wanted: wantToRead.contains(summary.series.id),
      opening: opening,
      showPublicationStatusOnCovers: showPublicationStatusOnCovers,
      showComicTitle: desktopShelves || showComicTitles,
      progressStyle: progressStyle,
      volumeCountMode: volumeCountMode,
      compact: compact || asRow,
      cleanShelf: refreshedShelves,
      onRead: () {
        final reading =
            scopes[summary.series.id] ?? primarySeriesReadingScope(summary);
        final target = resume ?? resolveSeriesResume(reading);
        if (target != null) {
          _openResume(target);
          return;
        }
        onRead(
          reading.publications.isEmpty
              ? reading.documents.first
              : firstSeriesEntry(reading),
        );
      },
      onShowSeries: () => onShowSeries(summary),
      onToggleWantToRead: () => onToggleWantToRead(summary),
    );

    final recentShelf = _HomeSection(
      id: 'recent-added',
      inset: compact ? 0 : inset,
      coverWidth: shelfWidth,
      title: tr('最近加入'),
      onShowAll: onShowRecentAdded,
      compact: compact,
      tighterSpacing: refreshedShelves || phone,
      children: [
        for (final summary in recent.take(8)) poster(summary, 'recent-added'),
      ],
    );
    final sections = [
      _HomeSection(
        id: 'reading',
        inset: compact ? 0 : inset,
        coverWidth: coverWidth,
        title: tr('继续阅读'),
        count: reading.length,
        onShowAll: reading.isEmpty ? null : onShowReading,
        large: feature == null,
        highlighted: layout == HomeLayout.coverShelves && !refreshedShelves,
        resumeShelf: refreshedShelves,
        tighterSpacing: refreshedShelves || phone,
        compact: compact,
        feature: feature == null ? null : _readingFeature(context, feature),
        empty: _SectionHint(
          message: tr('从书库打开一本漫画，下次就能从这里继续。'),
          action: TextButton(
            key: const ValueKey('home-open-library'),
            onPressed: onShowLibrary,
            style: TextButton.styleFrom(
              textStyle: _text(palette.accent, 13, FontWeight.w500),
            ),
            child: Text(tr('浏览书库')),
          ),
        ),
        children: [
          for (final item in displayedReading.skip(feature == null ? 0 : 1))
            if (refreshedShelves)
              _resumeCard(context, item.series, item.resume)
            else
              poster(
                item.series,
                'reading',
                resume: item.resume,
                asRow: feature != null,
              ),
        ],
      ),
      if (!compact) recentShelf,
      if (!phone || wanted.isNotEmpty)
        _HomeSection(
          id: 'want-to-read',
          inset: compact ? 0 : inset,
          coverWidth: shelfWidth,
          title: tr('欲读清单'),
          count: wanted.length,
          onShowAll: wanted.isEmpty ? null : onShowWantToRead,
          compact: compact,
          tighterSpacing: refreshedShelves || phone,
          trailing: refreshedShelves && displayedWanted.length <= 4
              ? activitySummary
              : null,
          empty: _SectionHint(
            message: wanted.isEmpty
                ? tr('右键单击或长按作品，选择“加入欲读清单”。')
                : tr('欲读作品已显示在「继续阅读」中。'),
          ),
          children: [
            for (final summary in displayedWanted.take(8))
              poster(summary, 'want-to-read'),
          ],
        ),
      if (refreshedShelves &&
          displayedWanted.length > 4 &&
          activitySummary != null)
        Padding(
          padding: EdgeInsets.fromLTRB(inset, CNSpace.md, inset, 0),
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: activitySummary!,
          ),
        ),
      if (compact) recentShelf,
    ];

    final heading = Padding(
      padding: EdgeInsets.fromLTRB(
        inset,
        pageTools == null ? 15 : 8,
        inset,
        12,
      ),
      child: _heading(palette),
    );
    final scroller = SingleChildScrollView(
      key: const ValueKey('library-home-scroll'),
      padding: EdgeInsets.only(
        bottom: 24 + (phone ? MediaQuery.paddingOf(context).bottom : 0),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (pageTools == null)
            if (showHeading) heading else const SizedBox(height: 12),
          if (available.isEmpty)
            if (phone)
              _PhoneEmptyHome(
                onImport: onImport,
                onBrowseSources: onBrowseSources,
              )
            else
              Padding(
                padding: EdgeInsets.symmetric(horizontal: inset),
                child: _EmptyHome(onImport: onImport),
              )
          else if (compact)
            Padding(
              padding: EdgeInsets.symmetric(horizontal: inset),
              child: _CompactSections(
                width: width - inset * 2,
                sections: sections,
              ),
            )
          else
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: refreshedShelves ? 6 : CNSpace.sm,
              children: [
                ...sections,
                if (phoneActivity != null)
                  Padding(
                    padding: EdgeInsets.symmetric(horizontal: inset),
                    child: phoneActivity,
                  ),
              ],
            ),
        ],
      ),
    );
    return pageTools == null
        ? scroller
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              heading,
              Expanded(child: scroller),
            ],
          );
  }

  Widget _allReading(
    BuildContext context,
    List<({SeriesSummary series, SeriesResume resume})> reading,
    VoidCallback close,
    double width,
    double inset,
  ) {
    final palette = CNPalette.of(context);
    final heading = Row(
      children: [
        BackButton(key: const ValueKey('home-reading-back'), onPressed: close),
        Expanded(
          child: Semantics(
            header: true,
            child: Text(
              tr('继续阅读'),
              style: _text(palette.textPrimary, 20, FontWeight.w600),
            ),
          ),
        ),
      ],
    );
    const gap = 16.0;
    final columns = math.max(1, (width - inset * 2 + gap) ~/ (320 + gap));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(inset, 8, inset, 12),
          child: pageTools == null
              ? heading
              : LibraryPageHeading(heading: heading, buildTools: pageTools!),
        ),
        Expanded(
          child: reading.isEmpty
              ? CNEmptyState(title: tr('从书库打开一本漫画，下次就能从这里继续。'))
              : ListView.builder(
                  key: const ValueKey('home-reading-list'),
                  padding: EdgeInsets.fromLTRB(
                    inset,
                    0,
                    inset,
                    24 + (phone ? MediaQuery.paddingOf(context).bottom : 0),
                  ),
                  itemCount: (reading.length / columns).ceil(),
                  itemBuilder: (context, row) {
                    final start = row * columns;
                    return Padding(
                      padding: const EdgeInsets.only(bottom: gap),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: gap,
                        children: [
                          for (final item in reading.skip(start).take(columns))
                            Expanded(
                              child: _resumeCard(
                                context,
                                item.series,
                                item.resume,
                              ),
                            ),
                          for (var i = reading.length - start; i < columns; i++)
                            const Spacer(),
                        ],
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _resumeCard(
    BuildContext context,
    SeriesSummary summary,
    SeriesResume target,
  ) {
    final entry = target.entry;
    final nextVolume = target.nextVolumeLabel;
    final id = summary.series.id.value;
    final title = summary.series.title;
    final progress = nextVolume == null && entry.document.pageCount > 0
        ? entry.progressFraction
        : null;
    final volume = _shortVolumeName(entry) ?? _currentVolume(entry, title);
    final resume = opening ? null : () => _openResume(target);
    final showPagePosition = progressStyle == HomeProgressStyle.bar;
    final touch = CNTheme.usesTouchLayout(context);
    return KeyedSubtree(
      key: ValueKey('home-reading:$id'),
      child: HomeResumeCard(
        key: ValueKey('home-reading-open:$id'),
        compactArtwork: !touch && onCloseReading == null,
        artwork: ComicCover(
          document: entry.document,
          title: title,
          cache: covers,
          seriesCover: entry.publication.coverUri,
          fit: BoxFit.cover,
          alignment: Alignment.topCenter,
          centerLandscapeInFrame: true,
        ),
        glowArtwork: ComicCover(
          document: entry.document,
          title: title,
          cache: covers,
          seriesCover: entry.publication.coverUri,
          showPlaceholder: false,
          fit: BoxFit.cover,
          alignment: Alignment.topCenter,
        ),
        title: title,
        actionLabel: target.actionLabel,
        subtitle:
            nextVolume ??
            [
              if (volume.isNotEmpty) volume,
              progress == null || (touch && showPagePosition)
                  ? _pagePosition(entry)
                  : '${(progress * 100).round()}%',
            ].join(' · '),
        progress: touch && !showPagePosition ? null : progress,
        positionTooltip: !touch && showPagePosition && progress != null
            ? _pagePosition(entry)
            : null,
        onResume: resume,
        onDetails: () => onShowSeries(summary),
        onMenu: (point) => _showHomeSeriesMenu(
          context,
          point,
          summary: summary,
          reading: true,
          wanted: wantToRead.contains(summary.series.id),
          onRead: resume,
          onShowSeries: () => onShowSeries(summary),
          onToggleWantToRead: () => onToggleWantToRead(summary),
        ),
      ),
    );
  }

  Widget _heading(CNPalette palette) {
    final label = Semantics(
      header: true,
      child: Text(
        phone ? tr('在读') : tr('主页'),
        key: const ValueKey('home-title'),
        style: _text(
          palette.textPrimary,
          phone ? 34 : 30,
          FontWeight.w700,
        ).copyWith(height: 1.25),
      ),
    );
    final title = onTitleLongPress == null
        ? label
        : Align(
            alignment: AlignmentDirectional.centerStart,
            child: GestureDetector(
              excludeFromSemantics: true,
              onLongPress: onTitleLongPress,
              child: label,
            ),
          );
    if (pageTools case final buildTools?) {
      return LibraryPageHeading(heading: title, buildTools: buildTools);
    }
    return title;
  }

  Widget _readingFeature(
    BuildContext context,
    ({SeriesSummary series, SeriesResume resume}) feature,
  ) {
    final summary = feature.series;
    final entry = feature.resume.entry;
    final nextVolume = feature.resume.nextVolumeLabel;
    return HomeReadingFeature(
      key: ValueKey('home-reading-feature:${summary.series.id.value}'),
      phone: phone,
      cover: _homeCover(
        entry,
        summary: summary,
        reading: true,
        covers: covers,
        showStatus: showPublicationStatusOnCovers,
        contain: true,
      ),
      title: summary.series.title,
      actionLabel: feature.resume.actionLabel,
      volume: nextVolume == null
          ? _currentVolume(entry, summary.series.title)
          : '',
      position: nextVolume ?? _pagePosition(entry),
      progress: nextVolume == null && entry.document.pageCount > 0
          ? entry.progressFraction
          : null,
      percentageOnly: progressStyle == HomeProgressStyle.percentage,
      onContinue: opening ? null : () => _openResume(feature.resume),
      onDetails: () => onShowSeries(summary),
      onMenu: (point) => _showHomeSeriesMenu(
        context,
        point,
        summary: summary,
        reading: true,
        wanted: wantToRead.contains(summary.series.id),
        onRead: opening ? null : () => _openResume(feature.resume),
        onShowSeries: () => onShowSeries(summary),
        onToggleWantToRead: () => onToggleWantToRead(summary),
      ),
    );
  }

  void _openResume(SeriesResume target) {
    final open = target.startsAtBeginning
        ? onReadFromBeginning ?? onRead
        : onRead;
    open(target.entry);
  }
}

class _CompactSections extends StatelessWidget {
  const _CompactSections({required this.width, required this.sections});
  final double width;
  final List<Widget> sections;

  Widget _columns(List<Widget> children) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: 26,
    children: [for (final child in children) Expanded(child: child)],
  );

  @override
  Widget build(BuildContext context) {
    if (width >= 980) return _columns(sections);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        if (width >= 690) ...[
          sections.first,
          _columns(sections.sublist(1)),
        ] else
          ...sections,
      ],
    );
  }
}

LibraryEntry _coverEntry(SeriesSummary summary) => summary.publications.isEmpty
    ? summary.documents.first
    : seriesCoverEntry(summary);

String _pagePosition(LibraryEntry entry) {
  final page = entry.progress!.pageIndex + 1;
  final total = entry.document.pageCount;
  return total > 0 ? '$page / $total' : 'P.$page';
}

String _currentVolume(LibraryEntry entry, String seriesTitle) {
  final volume = volumeDisplayName(entry, includeVolumeTitle: true);
  return volume == seriesTitle ? '' : volume;
}

Widget _homeCover(
  LibraryEntry entry, {
  required SeriesSummary summary,
  required bool reading,
  required CoverCache? covers,
  required bool showStatus,
  bool contain = false,
  bool fill = false,
}) => publicationStatusCover(
  ComicCover(
    document: entry.document,
    title: summary.series.title,
    cache: covers,
    centerInFrame: contain,
    centerLandscapeInFrame: fill,
    fit: fill ? BoxFit.cover : BoxFit.contain,
    alignment: fill ? Alignment.topCenter : null,
    applyFolderCover: reading || summary.series.coverUri == null,
    seriesCover: reading
        ? entry.publication.coverUri
        : seriesArtworkUri(summary),
  ),
  summary.series.publicationStatus,
  coverEntry: entry,
  showStatus:
      showStatus &&
      summary.series.publicationStatus != PublicationStatus.unknown,
);

Future<void> _showHomeSeriesMenu(
  BuildContext context,
  Offset point, {
  required SeriesSummary summary,
  required bool reading,
  required bool wanted,
  required VoidCallback? onRead,
  required VoidCallback onShowSeries,
  required VoidCallback onToggleWantToRead,
}) async {
  final command = await showLibraryContextMenu(
    context,
    point,
    seriesOverviewMenuItems(
      context,
      series: summary.series,
      resume: reading,
      wantToRead: wanted,
      onRead: onRead,
      onDetails: onShowSeries,
      onToggleWantToRead: onToggleWantToRead,
    ),
  );
  if (context.mounted) command?.run?.call();
}

TextStyle _text(Color color, double size, [FontWeight? weight]) =>
    TextStyle(fontSize: size, height: 1.35, fontWeight: weight, color: color);

Color libraryHomeCanvas(CNPalette palette) =>
    Color.lerp(palette.canvas, palette.accent, palette.dark ? .035 : .02)!;

class _EmptyHome extends StatelessWidget {
  const _EmptyHome({this.onImport});

  final VoidCallback? onImport;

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
            tr('开始你的书库'),
            style: _text(palette.textPrimary, 20, FontWeight.w600),
          ),
          const SizedBox(height: 8),
          if (onImport case final importFiles?)
            FilledButton.icon(
              onPressed: importFiles,
              icon: const Icon(CupertinoIcons.plus, size: 16),
              label: Text(tr('导入本地漫画…')),
            )
          else
            Text(
              CNTheme.usesTouchLayout(context)
                  ? tr('从顶部的「导入漫画」开始。')
                  : tr('从左上角的「导入漫画」开始。'),
              style: _text(palette.textSecondary, 13),
            ),
        ],
      ),
    );
  }
}

class _PhoneEmptyHome extends StatelessWidget {
  const _PhoneEmptyHome({this.onImport, this.onBrowseSources});

  final VoidCallback? onImport, onBrowseSources;

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 38, 24, 28),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 316),
          child: Column(
            children: [
              const _PhoneBookArtwork(),
              const SizedBox(height: 18),
              Text(
                tr('添加第一本漫画'),
                textAlign: TextAlign.center,
                style: _text(palette.textPrimary, 27, FontWeight.w700),
              ),
              const SizedBox(height: 8),
              Text(
                tr('从本机或网盘导入，自动保存进度。'),
                textAlign: TextAlign.center,
                style: _text(palette.textSecondary, 15),
              ),
              const SizedBox(height: 24),
              if (onImport != null)
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: onImport,
                    style: FilledButton.styleFrom(
                      backgroundColor: palette.accent,
                      foregroundColor: Theme.of(context).colorScheme.onPrimary,
                      padding: const EdgeInsets.symmetric(
                        vertical: 12,
                        horizontal: 18,
                      ),
                      minimumSize: const Size(0, 50),
                      textStyle: CNTheme.withSystemFont(
                        const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    icon: const CNSystemSymbol(
                      'folder',
                      fallback: CupertinoIcons.folder,
                      size: 23,
                    ),
                    label: Text(tr('导入本地文件')),
                  ),
                ),
              if (onBrowseSources != null)
                Padding(
                  padding: const EdgeInsets.only(top: 7),
                  child: TextButton.icon(
                    onPressed: onBrowseSources,
                    style: TextButton.styleFrom(minimumSize: const Size(0, 44)),
                    icon: const CNSystemSymbol(
                      'icloud',
                      fallback: CupertinoIcons.cloud,
                      size: 21,
                    ),
                    label: Text(tr('浏览网盘')),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PhoneBookArtwork extends StatelessWidget {
  const _PhoneBookArtwork();

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    return ExcludeSemantics(
      child: SizedBox(
        width: 184,
        height: 140,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Positioned(
              left: 30,
              top: 26,
              child: Transform.rotate(
                angle: -.23,
                child: _cover(
                  Color.lerp(palette.canvas, palette.accent, .18)!,
                  palette.accent.withValues(alpha: .20),
                ),
              ),
            ),
            Positioned(
              left: 67,
              top: 9,
              child: Transform.rotate(
                angle: .15,
                child: _cover(
                  Color.lerp(palette.surfaceElevated, palette.accent, .07)!,
                  palette.accent.withValues(alpha: .15),
                  symbol: CNSystemSymbol(
                    'book',
                    fallback: CupertinoIcons.book,
                    size: 48,
                    color: palette.accent,
                  ),
                  shadow: palette.accent.withValues(
                    alpha: palette.dark ? .15 : .16,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _cover(Color color, Color border, {Widget? symbol, Color? shadow}) =>
      DecoratedBox(
        decoration: BoxDecoration(
          color: color,
          border: Border.all(color: border, width: .8),
          borderRadius: const BorderRadiusDirectional.only(
            topStart: Radius.circular(9),
            bottomStart: Radius.circular(9),
            topEnd: Radius.circular(15),
            bottomEnd: Radius.circular(15),
          ),
          boxShadow: [
            if (shadow != null)
              BoxShadow(
                color: shadow,
                blurRadius: 18,
                offset: const Offset(0, 8),
              ),
          ],
        ),
        child: SizedBox(width: 86, height: 110, child: Center(child: symbol)),
      );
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
    this.count = 0,
    this.onShowAll,
    this.empty,
    this.feature,
    this.trailing,
    this.large = false,
    this.highlighted = false,
    this.compact = false,
    this.resumeShelf = false,
    this.tighterSpacing = false,
    required this.coverWidth,
    required this.inset,
  });
  final String id, title;
  final int count;
  final List<Widget> children;
  final VoidCallback? onShowAll;
  final Widget? empty, feature, trailing;
  final bool large, highlighted, compact, resumeShelf, tighterSpacing;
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
    // Split the gutter around the surface to keep all three shelves aligned.
    final outerInset = widget.highlighted ? widget.inset / 2 : 0.0;
    final innerInset = widget.inset - outerInset;
    final title = Text(
      widget.title,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: _text(
        palette.textPrimary,
        widget.compact || widget.id != 'reading' ? 18 : 21,
        FontWeight.w600,
      ),
    );
    final onShowAll = widget.onShowAll;
    final content = Material(
      type: widget.highlighted
          ? MaterialType.canvas
          : MaterialType.transparency,
      color: widget.highlighted
          ? Color.lerp(
              libraryHomeCanvas(palette),
              palette.accent,
              palette.dark ? .08 : .04,
            )
          : null,
      borderRadius: widget.highlighted
          ? const BorderRadius.all(Radius.circular(16))
          : null,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          innerInset,
          widget.tighterSpacing ? 6 : 15,
          innerInset,
          widget.tighterSpacing ? 4 : 16,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Semantics(
              header: true,
              child: onShowAll == null
                  ? title
                  : Tooltip(
                      message: trf('查看{title}', {'title': widget.title}),
                      child: TextButton(
                        key: ValueKey('home-show-${widget.id}'),
                        onPressed: onShowAll,
                        style: TextButton.styleFrom(
                          foregroundColor: palette.textPrimary,
                          padding: EdgeInsets.zero,
                          minimumSize: Size(
                            0,
                            CNTheme.usesTouchLayout(context) ? 44 : 32,
                          ),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Flexible(child: title),
                            if (widget.count > 0) ...[
                              const SizedBox(width: 8),
                              Text(
                                '${widget.count}',
                                semanticsLabel: trf('{count} 部作品', {
                                  'count': widget.count,
                                }),
                                style: _text(
                                  palette.textSecondary,
                                  14,
                                  FontWeight.w500,
                                ),
                              ),
                            ],
                            const SizedBox(width: 5),
                            Icon(
                              CupertinoIcons.chevron_right,
                              size: 14,
                              color: palette.accent,
                            ),
                          ],
                        ),
                      ),
                    ),
            ),
            SizedBox(height: widget.tighterSpacing ? 6 : 12),
            if (widget.feature case final feature?)
              _featuredReading(feature, palette.separator)
            else if (widget.children.isEmpty && widget.trailing == null)
              widget.empty ?? const SizedBox.shrink()
            else if (widget.compact)
              _rows(palette.separator)
            else
              _shelfWithTrailing(),
          ],
        ),
      ),
    );
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: outerInset),
      child: content,
    );
  }

  Widget _shelfWithTrailing() {
    final rail = widget.children.isEmpty
        ? widget.empty ?? const SizedBox.shrink()
        : LayoutBuilder(
            builder: (context, constraints) {
              final available = constraints.maxWidth;
              final gap = widget.resumeShelf ? 18.0 : 22.0;
              final visible = available >= 1100
                  ? 3.2
                  : available >= 790
                  ? 2.3
                  : available >= 520
                  ? 1.65
                  : 1.1;
              final width = widget.resumeShelf
                  ? math.min(
                      available,
                      math.max(
                        288.0,
                        (available - gap * visible.floor()) / visible,
                      ),
                    )
                  : math.min(
                      widget.coverWidth * (widget.large ? 1.15 : .85),
                      available,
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
                    padding: EdgeInsets.only(
                      bottom: widget.tighterSpacing ? 6 : 12,
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: gap,
                      children: [
                        for (final poster in widget.children)
                          SizedBox(width: width, child: poster),
                      ],
                    ),
                  ),
                ),
              );
            },
          );
    final trailing = widget.trailing;
    if (trailing == null) return rail;
    return LayoutBuilder(
      builder: (context, constraints) => constraints.maxWidth >= 860
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 22,
              children: [
                Expanded(child: rail),
                SizedBox(
                  width: (constraints.maxWidth * .22).clamp(272.0, 302.0),
                  child: trailing,
                ),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: CNSpace.sm,
              children: [rail, trailing],
            ),
    );
  }

  Widget _rows(Color separator) => Column(
    children: [
      for (final (index, row) in widget.children.indexed) ...[
        if (index > 0) Divider(height: 1, color: separator),
        row,
      ],
    ],
  );

  Widget _featuredReading(Widget feature, Color separator) {
    if (widget.children.isEmpty) return feature;
    final rows = _rows(separator);
    return LayoutBuilder(
      builder: (context, constraints) => constraints.maxWidth >= 930
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 24,
              children: [
                Expanded(flex: 2, child: feature),
                Expanded(child: rows),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 14,
              children: [feature, rows],
            ),
    );
  }
}

typedef _HomeCollection = ({
  String total,
  String? unread,
  LibraryEntry? lastRead,
});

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
    required this.compact,
    required this.cleanShelf,
    required this.onRead,
    required this.onShowSeries,
    required this.onToggleWantToRead,
    this.readingEntry,
    this.nextVolumeLabel,
    this.readingScope,
    this.covers,
  });
  final String section;
  final SeriesSummary summary;
  final LibraryEntry? readingEntry;
  final String? nextVolumeLabel;
  final SeriesSummary? readingScope;
  final CoverCache? covers;
  final bool wanted, opening, compact, cleanShelf;
  final bool showPublicationStatusOnCovers, showComicTitle;
  final HomeProgressStyle progressStyle;
  final SeriesVolumeCountMode volumeCountMode;
  final VoidCallback onRead, onShowSeries, onToggleWantToRead;

  _HomeCollection _collection() {
    final scope = readingScope ?? primarySeriesReadingScope(summary);
    // Count unread publications in the chosen reading scope, not files.
    // Artwork and extras are counted as books only in their own collections.
    final unread = scope.unreadCount;
    final unreadLabel = switch (unread) {
      0 => null,
      _ when unread == scope.publicationCount => tr('未读'),
      // Counts across different editions cannot be compared with the length
      // of a single edition when no preferred edition was selected.
      _
          when readingScope == null &&
              volumeCountMode == SeriesVolumeCountMode.largestEdition =>
        tr('有未读'),
      _ when scope.publications.any(PublicationSection.main.includes) => trf(
        '未读 {count} 卷',
        {'count': unread},
      ),
      _ => trf('未读 {count} 册', {'count': unread}),
    };
    return (
      total: seriesCollectionCountLabel(summary, volumeCountMode),
      unread: unreadLabel,
      lastRead: unread == scope.publicationCount ? null : scope.lastRead,
    );
  }

  @override
  Widget build(BuildContext context) {
    // Hover and keyboard focus change controls, not the edition or counts.
    final collection = readingEntry == null ? _collection() : null;
    return LibraryCardHover(
      builder: (context, showDetails) =>
          _buildCard(context, showDetails, collection),
    );
  }

  Widget _buildCard(
    BuildContext context,
    bool showDetails,
    _HomeCollection? collection,
  ) {
    final palette = CNPalette.of(context);
    final entry = readingEntry ?? _coverEntry(summary);
    final reading = readingEntry != null;
    final primary = reading ? (opening ? null : onRead) : onShowSeries;
    final volume = volumeDisplayName(entry, includeVolumeTitle: true);
    final position = reading && nextVolumeLabel == null
        ? _pagePosition(entry)
        : '';

    final percentageMode = progressStyle == HomeProgressStyle.percentage;
    final progressEntry = readingEntry ?? collection?.lastRead;
    final progressVolume = progressEntry == null
        ? null
        : volumeDisplayName(progressEntry, includeVolumeTitle: true);
    final shortProgressVolume = progressEntry == null
        ? null
        : _shortVolumeName(progressEntry);
    final percentage =
        nextVolumeLabel != null ||
            progressEntry == null ||
            progressEntry.document.pageCount <= 0
        ? null
        : '${(progressEntry.progressFraction * 100).round()}%';
    final compactPosition = percentage ?? (reading ? position : null);
    final title = summary.series.title;

    Widget detailsButton() => IconButton(
      tooltip: tr('查看作品详情'),
      style: CNCompactWindowToolbar.buttonStyle(context),
      onPressed: onShowSeries,
      icon: const Icon(CupertinoIcons.info_circle, size: 16),
    );

    String? captionVolume(String? value) =>
        !showComicTitle && value == title ? null : value;
    final subtitle =
        nextVolumeLabel ??
        (reading ? captionVolume(volume) : collection!.total);
    final caption = nextVolumeLabel == null
        ? [?captionVolume(shortProgressVolume), ?compactPosition]
        : [nextVolumeLabel!];
    final shelfProgress =
        !cleanShelf ||
            nextVolumeLabel != null ||
            (percentageMode && CNTheme.usesTouchLayout(context)) ||
            progressEntry == null ||
            !progressEntry.hasResumePosition ||
            progressEntry.document.pageCount <= 0
        ? null
        : progressEntry.progressFraction;

    Future<void> showMenuAt(Offset point) => _showHomeSeriesMenu(
      context,
      point,
      summary: summary,
      reading: reading,
      wanted: wanted,
      onRead: opening ? null : onRead,
      onShowSeries: onShowSeries,
      onToggleWantToRead: onToggleWantToRead,
    );
    final artwork = _homeCover(
      entry,
      summary: summary,
      reading: reading,
      covers: covers,
      showStatus:
          !compact &&
          showPublicationStatusOnCovers &&
          (!cleanShelf || showDetails),
      contain: compact,
      fill: cleanShelf,
    );

    return Semantics(
      label: compact || showComicTitle ? null : title,
      child: GestureDetector(
        onLongPressStart: (details) => showMenuAt(details.globalPosition),
        child: InkWell(
          key: ValueKey('home-$section-open:${summary.series.id.value}'),
          onTap: primary,
          onSecondaryTapDown: (details) => showMenuAt(details.globalPosition),
          borderRadius: BorderRadius.circular(4),
          focusColor: palette.accent.withValues(alpha: .18),
          hoverColor: compact ? palette.hover : Colors.transparent,
          child: compact
              ? _CompactHomeRow(
                  artwork: artwork,
                  title: title,
                  subtitle:
                      nextVolumeLabel ??
                      (reading
                          ? _currentVolume(entry, title)
                          : collection!.total),
                  unreadLabel: collection?.unread,
                  position: nextVolumeLabel != null
                      ? null
                      : percentageMode
                      ? compactPosition
                      : reading
                      ? position
                      : null,
                  progress:
                      nextVolumeLabel == null &&
                          !percentageMode &&
                          reading &&
                          entry.document.pageCount > 0
                      ? entry.progressFraction
                      : null,
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    AspectRatio(
                      aspectRatio: CNLayout.posterAspectRatio,
                      child: AnimatedContainer(
                        duration: CNMotion.fast,
                        decoration: BoxDecoration(
                          borderRadius: CNRadius.card,
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(
                                alpha: showDetails
                                    ? (palette.dark ? .32 : .16)
                                    : (palette.dark ? .18 : .08),
                              ),
                              blurRadius: showDetails ? 14 : 6,
                              offset: Offset(0, showDetails ? 5 : 2),
                            ),
                          ],
                        ),
                        child: ClipRRect(
                          borderRadius: CNRadius.card,
                          child: DecoratedBox(
                            position: DecorationPosition.foreground,
                            decoration: BoxDecoration(
                              borderRadius: CNRadius.card,
                              border: Border.all(
                                color: palette.separator.withValues(alpha: .45),
                                width: .5,
                              ),
                            ),
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                artwork,
                                if (shelfProgress case final value?)
                                  PositionedDirectional(
                                    bottom: 0,
                                    start: 0,
                                    end: 0,
                                    child: CNProgressBar(
                                      value: value,
                                      height: 2.5,
                                      semanticLabel: trf('{title}阅读进度', {
                                        'title': title,
                                      }),
                                    ),
                                  ),
                                if (showDetails)
                                  PositionedDirectional(
                                    bottom: 6,
                                    end: 6,
                                    child: Material(
                                      color: palette.surfaceElevated.withValues(
                                        alpha: .88,
                                      ),
                                      borderRadius: CNRadius.control,
                                      child: reading
                                          ? detailsButton()
                                          : IconButton(
                                              tooltip: tr('开始阅读'),
                                              style:
                                                  CNCompactWindowToolbar.buttonStyle(
                                                    context,
                                                  ),
                                              onPressed: opening
                                                  ? null
                                                  : onRead,
                                              icon: const CNSystemSymbol(
                                                'play.fill',
                                                fallback:
                                                    CupertinoIcons.play_fill,
                                                size: 14,
                                              ),
                                            ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 9),
                    if (showComicTitle) ...[
                      Text(
                        title,
                        maxLines: cleanShelf ? 1 : 2,
                        overflow: TextOverflow.ellipsis,
                        style: _text(palette.textPrimary, 13, FontWeight.w500),
                      ),
                      const SizedBox(height: 4),
                    ],
                    if (nextVolumeLabel case final next?)
                      Text(
                        next,
                        style: _text(palette.textPrimary, 12, FontWeight.w600),
                      )
                    else if (collection?.unread case final label?)
                      _HomeUnreadCaption(
                        label: label,
                        detail:
                            progressEntry?.isReading == true &&
                                caption.isNotEmpty &&
                                (cleanShelf || percentageMode)
                            ? caption.join(' · ')
                            : collection!.total,
                      )
                    else if (cleanShelf)
                      Text(
                        caption.isEmpty
                            ? (subtitle ?? '')
                            : caption.join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: _text(palette.textSecondary, 12),
                      )
                    else if (percentageMode && compactPosition != null)
                      _HomeProgressLine(
                        volume: captionVolume(progressVolume),
                        shortVolume: captionVolume(shortProgressVolume),
                        position: compactPosition,
                      )
                    else if (!percentageMode && reading) ...[
                      _HomeProgressLine(
                        volume: subtitle,
                        shortVolume: captionVolume(_shortVolumeName(entry)),
                        position: position,
                      ),
                      const SizedBox(height: 6),
                      CNProgressBar(
                        value: entry.progressFraction,
                        semanticLabel: trf('{title}阅读进度', {'title': title}),
                      ),
                    ] else if (subtitle != null)
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: _text(palette.textSecondary, 12),
                      ),
                  ],
                ),
        ),
      ),
    );
  }
}

class _HomeUnreadCaption extends StatelessWidget {
  const _HomeUnreadCaption({required this.label, required this.detail});

  final String label, detail;

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: CNSpace.xs,
      runSpacing: CNSpace.xxs,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          spacing: CNSpace.xxs,
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                color: palette.accent,
                shape: BoxShape.circle,
              ),
              child: const SizedBox.square(dimension: 6),
            ),
            Flexible(
              child: Text(
                label,
                style: _text(palette.textPrimary, 12, FontWeight.w500),
              ),
            ),
          ],
        ),
        Text(
          detail,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: _text(palette.textSecondary, 12),
        ),
      ],
    );
  }
}

class _CompactHomeRow extends StatelessWidget {
  const _CompactHomeRow({
    required this.artwork,
    required this.title,
    required this.subtitle,
    this.unreadLabel,
    required this.position,
    required this.progress,
  });

  final Widget artwork;
  final String title, subtitle;
  final String? position, unreadLabel;
  final double? progress;

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        spacing: 10,
        children: [
          SizedBox(
            width: 36,
            child: AspectRatio(
              aspectRatio: CNLayout.posterAspectRatio,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(3),
                child: artwork,
              ),
            ),
          ),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 3,
              children: [
                Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: _text(palette.textPrimary, 13, FontWeight.w600),
                ),
                if (unreadLabel case final label?)
                  _HomeUnreadCaption(label: label, detail: subtitle)
                else if (subtitle.isNotEmpty)
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: _text(palette.textSecondary, 12),
                  ),
                if (position case final value?)
                  Text(
                    value,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: _text(palette.textSecondary, 11),
                  ),
                if (progress case final value?)
                  CNProgressBar(
                    value: value,
                    semanticLabel: trf('{title}阅读进度', {'title': title}),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

final _leadingVolumeLabel = RegExp(
  r'^第\s*[0-9０-９一二三四五六七八九十百零〇两]+\s*[卷巻册冊]', // l10n-ignore
); // l10n-ignore

String? _shortVolumeName(LibraryEntry entry) {
  if (volumeNumber(entry) != null) return volumeDisplayName(entry);
  // Older imports may only retain the volume number as a title prefix.
  if (entry.publication.type != PublicationType.volume ||
      entry.publication.title == entry.series.title) {
    return null;
  }
  final label = _leadingVolumeLabel.stringMatch(
    entry.publication.title.trimLeft(),
  );
  return AppLocale.isJapanese && label != null
      ? label.replaceFirst(RegExp(r'[卷册冊]$'), '巻') // l10n-ignore
      : label;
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
