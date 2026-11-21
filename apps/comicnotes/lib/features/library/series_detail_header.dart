import 'dart:math' as math;

import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';

import '../covers/comic_cover.dart';
import '../covers/cover_cache.dart';
import '../discovery/comic_discovery.dart';
import '../discovery/series_metadata_panel.dart';
import '../discovery/wikipedia_publication_panel.dart';
import '../settings/app_preferences.dart';
import 'edition_tags.dart';
import 'library_file_locations.dart';
import 'library_macos_chrome.dart';
import 'series_cover.dart';
import 'publication_status.dart';
import 'series_resource_overview.dart';
import 'series_volume_actions.dart';
import 'volume_display_name.dart';

class SeriesDetailHeader extends StatelessWidget {
  const SeriesDetailHeader({
    super.key,
    required this.summary,
    this.onContinue,
    this.onStart,
    this.fileAvailability = libraryFileAvailability,
    this.discovery,
    this.onContextMenu,
    this.wantToRead = false,
    this.onToggleWantToRead,
    this.buildShelfMenu,
    this.headlineSize,
    this.metadataSummary,
    this.iconOnlySecondaryActions = false,
    this.synopsis,
    this.readingContext,
  });

  static double actionHeight(BuildContext context) =>
      usesDesktopLibraryChrome(context)
      ? 36
      : CNTheme.usesTouchLayout(context)
      ? 44
      : 42;

  final SeriesSummary summary;
  final VoidCallback? onContinue;
  final VoidCallback? onStart;
  final LibraryFileAvailability Function(LibraryEntry) fileAvailability;
  final ComicDiscovery? discovery;
  final ValueChanged<Offset>? onContextMenu;
  final bool wantToRead;
  final VoidCallback? onToggleWantToRead;
  final Widget? Function(bool compact)? buildShelfMenu;
  final double? headlineSize;
  final Widget? metadataSummary;
  final bool iconOnlySecondaryActions;
  final Widget? synopsis, readingContext;

  Widget _wantToReadAction(BuildContext context, {required bool compact}) {
    final palette = CNPalette.of(context);
    final mac = usesDesktopLibraryChrome(context);
    final touch = CNTheme.usesTouchLayout(context);
    final tooltip = wantToRead ? '移出欲读清单' : '加入欲读清单';
    if (compact) {
      return CNGlass(
        background: false,
        child: IconButton(
          tooltip: tooltip,
          color: wantToRead ? palette.accent : null,
          style: mac
              ? macLibraryIconStyle(context, active: wantToRead)
              : touch
              ? seriesVolumeTouchStyle(
                  context,
                  foreground: wantToRead ? palette.accent : null,
                )
              : null,
          onPressed: onToggleWantToRead,
          icon: const Icon(CupertinoIcons.bookmark, size: 17),
        ),
      );
    }

    return Tooltip(
      message: tooltip,
      child: TextButton(
        onPressed: onToggleWantToRead,
        style:
            TextButton.styleFrom(
              foregroundColor: wantToRead
                  ? palette.accent
                  : palette.textSecondary,
              backgroundColor: mac
                  ? (wantToRead
                        ? palette.selected
                        : macLibraryControlGroup(context).color)
                  : palette.hover.withValues(alpha: .6),
              minimumSize: Size(0, actionHeight(context)),
              padding: const EdgeInsets.symmetric(horizontal: 10),
              textStyle: mac ? const TextStyle(fontSize: 13) : null,
              shape: mac ? macLibraryControlShape : const StadiumBorder(),
              splashFactory: mac ? NoSplash.splashFactory : null,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              visualDensity: VisualDensity.standard,
            ).copyWith(
              side: mac
                  ? macLibraryFocusSide(
                      context,
                      idle: BorderSide(color: palette.separator, width: .5),
                    )
                  : null,
            ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              wantToRead
                  ? CupertinoIcons.bookmark_solid
                  : CupertinoIcons.bookmark,
              size: 16,
            ),
            const SizedBox(width: 5),
            Text(wantToRead ? '已在欲读' : '加入欲读'),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    final mac = usesDesktopLibraryChrome(context);
    final touch = CNTheme.usesTouchLayout(context);
    final series = summary.series;
    final originalTitle = series.originalTitle?.trim() ?? '';
    final reading = onContinue ?? onStart;
    final current =
        summary.lastRead ??
        (summary.publications.isEmpty ? null : firstSeriesEntry(summary));
    final unavailable =
        current != null &&
        fileAvailability(current) != LibraryFileAvailability.readable;
    final pageCount = current?.document.pageCount ?? 0;
    final pageUnit = current?.document.isReflowableEpub == true ? '节' : '页';
    final pageIndex = current?.progress?.pageIndex;
    final volume = current == null ? null : volumeDisplayName(current);
    final position = [
      if (pageIndex != null) ...[
        if (volume != null && volume != series.title) volume,
        '第 ${pageIndex + 1}${pageCount > 0 ? ' / $pageCount' : ''} $pageUnit',
      ] else ...[
        '未读',
        if (pageCount > 0) '$pageCount $pageUnit',
      ],
    ].join(' · ');
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 440;
        final compactActions = touch || constraints.maxWidth < 500;
        final readingAction = reading == null
            ? null
            : _SeriesReadingAction(
                onPressed: reading,
                label: unavailable
                    ? '暂不可读'
                    : onContinue == null
                    ? '开始阅读'
                    : '继续阅读',
                position: position,
                unavailable: unavailable,
              );
        final secondaryActions = [
          if (onToggleWantToRead != null)
            _wantToReadAction(
              context,
              compact: compactActions || iconOnlySecondaryActions,
            ),
          ?buildShelfMenu?.call(compactActions || iconOnlySecondaryActions),
        ];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onSecondaryTapUp: onContextMenu == null
                  ? null
                  : (details) => onContextMenu!(details.globalPosition),
              onLongPressStart: onContextMenu == null
                  ? null
                  : (details) => onContextMenu!(details.globalPosition),
              child: Wrap(
                spacing: 12,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Semantics(
                    header: true,
                    child: Text(
                      series.title,
                      style: TextStyle(
                        fontSize:
                            headlineSize ??
                            (touch
                                ? (compact ? 22 : 26)
                                : (compact ? 24 : (mac ? 28 : 30))),
                        height: 1.18,
                        fontWeight: FontWeight.w700,
                        color: palette.textPrimary,
                      ),
                    ),
                  ),
                  if (originalTitle.isNotEmpty &&
                      originalTitle != series.title.trim())
                    Text(
                      originalTitle,
                      style: TextStyle(
                        fontSize: compact ? 12 : 14,
                        color: palette.textSecondary,
                      ),
                    ),
                  if (summary.hasPublicationStatus)
                    PublicationStatusBadge(
                      status: series.publicationStatus,
                      key: const ValueKey('series-publication-status-label'),
                    ),
                ],
              ),
            ),
            if (discovery case final model?
                when !iconOnlySecondaryActions && summary.hasPublicationStatus)
              SeriesPublicationStatus(
                model: model,
                seriesId: summary.series.id.value,
                onPressed: () => showSeriesPublicationReferenceDialog(
                  context,
                  model: model,
                  seriesId: summary.series.id.value,
                ),
              ),
            SizedBox(height: touch ? 8 : 10),
            if (metadataSummary case final metadata?) ...[
              metadata,
              const SizedBox(height: 10),
            ],
            if (synopsis case final description?) ...[
              description,
              const SizedBox(height: 14),
            ],
            if (compactActions && constraints.maxWidth >= 260)
              Row(
                spacing: 8,
                children: [
                  if (readingAction != null) Flexible(child: readingAction),
                  ...secondaryActions,
                ],
              )
            else
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [?readingAction, ...secondaryActions],
              ),
            if (readingContext case final details?) ...[
              const SizedBox(height: 10),
              details,
            ],
          ],
        );
      },
    );
  }
}

class _SeriesReadingAction extends StatelessWidget {
  const _SeriesReadingAction({
    required this.onPressed,
    required this.label,
    required this.position,
    required this.unavailable,
  });

  final VoidCallback onPressed;
  final String label, position;
  final bool unavailable;

  @override
  Widget build(BuildContext context) {
    final mac = usesDesktopLibraryChrome(context);
    final palette = CNPalette.of(context);
    final style = ButtonStyle(
      minimumSize: WidgetStatePropertyAll(
        Size(0, SeriesDetailHeader.actionHeight(context)),
      ),
      padding: const WidgetStatePropertyAll(
        EdgeInsets.symmetric(horizontal: 12, vertical: 5),
      ),
      shape: WidgetStatePropertyAll(
        mac ? macLibraryControlShape : const StadiumBorder(),
      ),
      side: mac
          ? macLibraryFocusSide(
              context,
              idle: unavailable
                  ? BorderSide(color: palette.separator)
                  : BorderSide.none,
              accented: !unavailable,
            )
          : null,
      textStyle: mac
          ? const WidgetStatePropertyAll(TextStyle(fontSize: 13))
          : null,
      splashFactory: mac ? NoSplash.splashFactory : null,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      visualDensity: VisualDensity.standard,
    );
    final color = unavailable
        ? CNPalette.of(context).textSecondary
        : Theme.of(context).colorScheme.onPrimary.withValues(alpha: .85);
    final content = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          mac
              ? (unavailable ? CupertinoIcons.info_circle : CupertinoIcons.book)
              : (unavailable ? Icons.info_outline : Icons.menu_book_rounded),
          size: 17,
        ),
        const SizedBox(width: 7),
        Flexible(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontWeight: FontWeight.w600,
                  height: 1.2,
                ),
              ),
              Tooltip(
                message: position,
                excludeFromSemantics: true,
                child: Text(
                  position,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    height: 1.2,
                    fontWeight: FontWeight.w400,
                    color: color,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
    return unavailable
        ? OutlinedButton(onPressed: onPressed, style: style, child: content)
        : FilledButton(onPressed: onPressed, style: style, child: content);
  }
}

class SeriesDetailCoverRail extends StatelessWidget {
  const SeriesDetailCoverRail({
    super.key,
    required this.summary,
    required this.compact,
    this.readingEditions = const [],
    this.covers,
    this.discovery,
    this.appPreferences,
    this.onBrowseAuthor,
    this.relatedLinks,
    this.activity,
    this.onManageCover,
    this.showCover = true,
    this.showSources = true,
  });

  final SeriesSummary summary;
  final bool compact;
  final List<SeriesResourceEdition> readingEditions;
  final CoverCache? covers;
  final ComicDiscovery? discovery;
  final AppPreferencesStore? appPreferences;
  final ValueChanged<String>? onBrowseAuthor;
  final Widget? relatedLinks;
  final Widget? activity;
  final VoidCallback? onManageCover;
  final bool showCover;
  final bool showSources;

  @override
  Widget build(BuildContext context) {
    final series = summary.series;
    final touch = CNTheme.usesTouchLayout(context);
    final sources = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (discovery case final model?)
          SeriesMetadataPanel(
            model: model,
            seriesId: series.id.value,
            title: series.title,
            author: series.author,
            onBrowseAuthor: onBrowseAuthor,
            appPreferences: appPreferences,
            relatedLinks: relatedLinks,
          )
        else ...[
          SeriesCredits(author: series.author, onBrowseAuthor: onBrowseAuthor),
          if (relatedLinks case final links?)
            Padding(padding: const EdgeInsets.only(top: 2), child: links),
        ],
      ],
    );
    final details = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (showSources) sources,
        ListenableBuilder(
          listenable: Listenable.merge([appPreferences]),
          builder: (context, _) =>
              appPreferences?.value.seriesReadingStatusSource ==
                  SeriesReadingStatusSource.bangumi
              ? const SizedBox.shrink()
              : _LocalReadingStatus(editions: readingEditions),
        ),
        if (discovery case final model?)
          SeriesMetadataTagsPanel(
            model: model,
            seriesId: series.id.value,
            appPreferences: appPreferences,
          ),
        ?activity,
      ],
    );
    if (!showCover) return details;
    return LayoutBuilder(
      builder: (context, constraints) {
        final coverWidth = compact
            ? (touch
                  ? (constraints.maxWidth * .27).clamp(76.0, 126.0)
                  : math.max(112.0, constraints.maxWidth / 3))
            : double.infinity;
        final cover = GestureDetector(
          behavior: HitTestBehavior.opaque,
          onSecondaryTapUp: onManageCover == null
              ? null
              : (_) => onManageCover!(),
          onLongPressStart: onManageCover == null
              ? null
              : (_) => onManageCover!(),
          child: SizedBox(
            width: coverWidth,
            child: Stack(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: ComicCover(
                    title: series.title,
                    seriesCover: seriesArtworkUri(summary),
                    applyFolderCover: summary.series.coverUri == null,
                    document: seriesCoverEntry(summary).document,
                    cache: covers,
                    priority: CoverPriority.foreground,
                    adaptiveHeight: true,
                  ),
                ),
                if (onManageCover != null)
                  PositionedDirectional(
                    top: 4,
                    end: 4,
                    child: Material(
                      borderRadius: CNRadius.control,
                      color: CNPalette.of(context).surfaceElevated,
                      child: IconButton(
                        tooltip: '系列封面',
                        onPressed: onManageCover,
                        style: touch
                            ? seriesVolumeTouchStyle(context)
                            : CNCompactWindowToolbar.buttonStyle(context),
                        icon: const Icon(CupertinoIcons.photo, size: 16),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
        return compact
            ? Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  cover,
                  SizedBox(width: touch ? 10 : 12),
                  Expanded(child: details),
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  cover,
                  SizedBox(height: touch ? 8 : 10),
                  details,
                ],
              );
      },
    );
  }
}

class _LocalReadingStatus extends StatelessWidget {
  const _LocalReadingStatus({required this.editions});

  final List<SeriesResourceEdition> editions;

  String _status(Iterable<LibraryEntry> entries) {
    final total = {for (final entry in entries) entry.publication.id}.length;
    final complete = {
      for (final entry in entries)
        if (entry.isRead) entry.publication.id,
    }.length;
    if (complete == total) return '已读';
    if (complete == 0 && !entries.any((entry) => entry.isReading)) {
      return '未读';
    }
    final unit = editions.any((edition) => edition.otherEntries.isNotEmpty)
        ? '项'
        : '卷';
    return '在读 · 已读 $complete / $total $unit';
  }

  @override
  Widget build(BuildContext context) {
    if (editions.isEmpty) return const SizedBox.shrink();
    final palette = CNPalette.of(context);
    final touch = CNTheme.usesTouchLayout(context);
    final entries = editions.expand((edition) => edition.entries);
    final versions = <String>{};
    final labelsByDisplay = <String, String>{};
    for (final entry in entries) {
      final labels = editionLabelsForEntry(entry);
      versions.add((labels.toList()..sort()).join(' · '));
      for (final label in labels.isEmpty ? const ['未注明版本'] : labels) {
        labelsByDisplay.putIfAbsent(editionTagDisplayLabel(label), () => label);
      }
    }
    return Padding(
      padding: EdgeInsets.only(top: touch ? 10 : 16, bottom: touch ? 6 : 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Divider(height: 1, color: palette.separator),
          SizedBox(height: touch ? 7 : 10),
          Wrap(
            spacing: 5,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (versions.length > 1)
                for (final label in labelsByDisplay.values)
                  EditionTag(label: label),
              Text(
                _status(entries),
                style: CNTypography.bodySecondary.copyWith(
                  color: palette.textSecondary,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class SeriesSynopsis extends StatefulWidget {
  const SeriesSynopsis({
    super.key,
    required this.description,
    this.previewLines = 3,
    this.showTitle = true,
  });

  final String description;
  final int previewLines;
  final bool showTitle;

  @override
  State<SeriesSynopsis> createState() => _SeriesSynopsisState();
}

class _SeriesSynopsisState extends State<SeriesSynopsis> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    final style = CNTypography.bodySecondary.copyWith(
      height: 1.5,
      color: palette.textSecondary,
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final painter = TextPainter(
          text: TextSpan(
            text: widget.description,
            style: DefaultTextStyle.of(context).style.merge(style),
          ),
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
          locale: Localizations.maybeLocaleOf(context),
          maxLines: widget.previewLines,
        )..layout(maxWidth: constraints.maxWidth);
        final canExpand = painter.didExceedMaxLines;
        painter.dispose();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (widget.showTitle) ...[
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Flexible(
                    child: Text(
                      '作品简介',
                      style: CNTypography.label.copyWith(
                        color: palette.textPrimary,
                      ),
                    ),
                  ),
                  if (canExpand)
                    IconButton(
                      tooltip: _expanded ? '收起简介' : '展开简介',
                      onPressed: () => setState(() => _expanded = !_expanded),
                      color: palette.textSecondary,
                      constraints: const BoxConstraints(
                        minWidth: 32,
                        minHeight: 32,
                      ),
                      padding: const EdgeInsets.all(6),
                      icon: Icon(
                        _expanded ? Icons.expand_less : Icons.expand_more,
                        size: 17,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 2),
            ],
            SelectionArea(
              child: Text(
                widget.description,
                maxLines: _expanded ? null : widget.previewLines,
                overflow: _expanded ? null : TextOverflow.ellipsis,
                style: style,
              ),
            ),
            if (!widget.showTitle && canExpand)
              TextButton(
                onPressed: () => setState(() => _expanded = !_expanded),
                style: TextButton.styleFrom(
                  minimumSize: Size(
                    0,
                    CNTheme.usesTouchLayout(context) ? 44 : 28,
                  ),
                  padding: EdgeInsets.zero,
                  textStyle: CNTypography.caption,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: Text(_expanded ? '收起简介' : '展开简介'),
              ),
          ],
        );
      },
    );
  }
}
