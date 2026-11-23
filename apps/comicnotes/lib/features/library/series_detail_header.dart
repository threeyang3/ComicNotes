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
import 'library_card_hover.dart';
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
    this.showPublicationStatusInTitle = true,
    this.iconOnlySecondaryActions = false,
    this.synopsis,
    this.readingContext,
  });

  static double actionHeight(BuildContext context) =>
      usesDesktopLibraryChrome(context)
      ? 38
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
  final bool showPublicationStatusInTitle;
  final bool iconOnlySecondaryActions;
  final Widget? synopsis, readingContext;

  static ButtonStyle secondaryIconActionStyle(
    BuildContext context, {
    required bool active,
  }) {
    final palette = CNPalette.of(context);
    final size = Size.square(actionHeight(context));
    return ButtonStyle(
      minimumSize: WidgetStatePropertyAll(size),
      fixedSize: WidgetStatePropertyAll(size),
      padding: const WidgetStatePropertyAll(EdgeInsets.zero),
      shape: const WidgetStatePropertyAll(CircleBorder()),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      visualDensity: VisualDensity.standard,
      foregroundColor: WidgetStatePropertyAll(
        active ? palette.accent : palette.textSecondary,
      ),
      backgroundColor: WidgetStateProperty.resolveWith((states) {
        if (active) return palette.selected;
        if (states.contains(WidgetState.hovered)) return palette.hover;
        return palette.surfaceElevated.withValues(alpha: .72);
      }),
      side: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.focused)) {
          return BorderSide(color: palette.accent, width: 1.5);
        }
        return BorderSide(
          color: active
              ? palette.accent.withValues(alpha: .35)
              : palette.separator.withValues(alpha: .65),
          width: .6,
        );
      }),
      splashFactory: NoSplash.splashFactory,
    );
  }

  Widget _wantToReadAction(BuildContext context) {
    final palette = CNPalette.of(context);
    final tooltip = wantToRead ? '移出欲读清单' : '加入欲读清单';
    return IconButton(
      tooltip: tooltip,
      isSelected: wantToRead,
      style: secondaryIconActionStyle(context, active: wantToRead),
      onPressed: onToggleWantToRead,
      icon: CNSystemSymbol(
        wantToRead ? 'bookmark.fill' : 'bookmark',
        fallback: wantToRead
            ? CupertinoIcons.bookmark_fill
            : CupertinoIcons.bookmark,
        size: 18,
        color: wantToRead ? palette.accent : palette.textSecondary,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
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
    final pageRange = pageIndex == null
        ? null
        : '${pageIndex + 1}${pageCount > 0 ? ' / $pageCount' : ''}';
    final progressVolume = volume == series.title ? null : volume;
    final position = [
      if (pageRange != null) ...[
        ?progressVolume,
        '$pageRange${pageCount > 0 ? '' : ' $pageUnit'}',
      ] else ...[
        if (pageCount > 0) '$pageCount $pageUnit' else '未读',
      ],
    ].join(' · ');
    final positionSemantics = [
      if (pageRange != null) ...[
        ?progressVolume,
        '第 $pageRange $pageUnit',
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
                unavailable: unavailable,
              );
        final secondaryActions = [
          if (onToggleWantToRead != null) _wantToReadAction(context),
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
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: CNSpace.xxs,
                children: [
                  Semantics(
                    header: true,
                    child: Text.rich(
                      TextSpan(
                        children: [
                          TextSpan(
                            text: series.title,
                            style: CNTypography.display.copyWith(
                              fontSize: () {
                                final base =
                                    headlineSize ?? (compact ? 27 : 34);
                                final length = series.title.characters.length;
                                if (length > 20) return base - 8;
                                if (length > 14) return base - 5;
                                return base;
                              }(),
                              height: 1.22,
                              color: palette.textPrimary,
                            ),
                          ),
                          if (summary.hasPublicationStatus &&
                              showPublicationStatusInTitle) ...[
                            const WidgetSpan(child: SizedBox(width: 8)),
                            WidgetSpan(
                              alignment: PlaceholderAlignment.middle,
                              child: PublicationStatusBadge(
                                status: series.publicationStatus,
                                key: const ValueKey(
                                  'series-publication-status-label',
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  if (originalTitle.isNotEmpty &&
                      originalTitle != series.title.trim())
                    Text(
                      originalTitle,
                      style: CNTypography.bodySecondary.copyWith(
                        color: palette.textSecondary,
                      ),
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
            const SizedBox(height: CNSpace.sm),
            if (metadataSummary case final metadata?) ...[
              metadata,
              const SizedBox(height: 10),
            ],
            if (synopsis case final description?) ...[
              description,
              const SizedBox(height: 14),
            ],
            if (compactActions &&
                constraints.maxWidth >=
                    MediaQuery.textScalerOf(context).scale(260))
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
            if (readingAction != null || readingContext != null) ...[
              const SizedBox(height: CNSpace.xs),
              Wrap(
                spacing: CNSpace.sm,
                runSpacing: CNSpace.xxs,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (readingAction != null)
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: reading,
                      child: MouseRegion(
                        cursor: SystemMouseCursors.click,
                        child: Text(
                          position,
                          semanticsLabel: positionSemantics,
                          style: CNTypography.caption.copyWith(
                            color: palette.textSecondary,
                          ),
                        ),
                      ),
                    ),
                  ?readingContext,
                ],
              ),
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
    required this.unavailable,
  });

  final VoidCallback onPressed;
  final String label;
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
        EdgeInsets.symmetric(horizontal: CNSpace.md, vertical: 8),
      ),
      shape: const WidgetStatePropertyAll(StadiumBorder()),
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
    final content = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          unavailable ? CupertinoIcons.info_circle : CupertinoIcons.book,
          size: 17,
        ),
        const SizedBox(width: CNSpace.xs),
        Flexible(
          child: Text(
            label,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w600),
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
                CNDetailArtwork(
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
                  Positioned.fill(
                    child: LibraryCardHover(
                      builder: (context, hovered) => Align(
                        alignment: AlignmentDirectional.topEnd,
                        child: Padding(
                          padding: const EdgeInsets.all(6),
                          child: Semantics(
                            label: '系列封面',
                            button: true,
                            onTap: onManageCover,
                            excludeSemantics: true,
                            child: AnimatedOpacity(
                              duration: CNMotion.fast,
                              opacity: touch || hovered ? 1 : 0,
                              child: IgnorePointer(
                                ignoring: !touch && !hovered,
                                child: Material(
                                  borderRadius: CNRadius.control,
                                  color: CNPalette.of(
                                    context,
                                  ).surfaceElevated.withValues(alpha: .88),
                                  child: IconButton(
                                    tooltip: '系列封面',
                                    onPressed: onManageCover,
                                    style: touch
                                        ? seriesVolumeTouchStyle(context)
                                        : CNCompactWindowToolbar.buttonStyle(
                                            context,
                                          ),
                                    icon: const CNSystemSymbol(
                                      'photo',
                                      fallback: CupertinoIcons.photo,
                                      size: 16,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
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
        final toggleTooltip = _expanded ? '收起简介' : '展开简介';
        final touch = CNTheme.usesTouchLayout(context);
        Widget togglePill() => Tooltip(
          message: toggleTooltip,
          child: Semantics(
            button: true,
            label: toggleTooltip,
            child: InkWell(
              onTap: () => setState(() => _expanded = !_expanded),
              borderRadius: CNRadius.pill,
              child: Container(
                constraints: BoxConstraints(
                  minWidth: touch ? 36 : 26,
                  minHeight: touch ? 28 : 20,
                ),
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: palette.surfaceElevated.withValues(alpha: .88),
                  borderRadius: CNRadius.pill,
                  border: Border.all(
                    color: palette.separator.withValues(alpha: .6),
                    width: .5,
                  ),
                ),
                child: Icon(
                  _expanded
                      ? CupertinoIcons.chevron_up
                      : CupertinoIcons.ellipsis,
                  size: _expanded ? 12 : 14,
                  color: palette.textSecondary,
                ),
              ),
            ),
          ),
        );

        final textBlock = SelectionArea(
          child: Text(
            widget.description,
            maxLines: _expanded ? null : widget.previewLines,
            overflow: _expanded ? null : TextOverflow.fade,
            softWrap: true,
            style: style,
          ),
        );
        if (!widget.showTitle && !canExpand) return textBlock;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (widget.showTitle) ...[
              Semantics(
                header: true,
                child: Text(
                  '作品简介',
                  style: CNTypography.label.copyWith(
                    color: palette.textPrimary,
                  ),
                ),
              ),
              const SizedBox(height: 2),
            ],
            if (canExpand)
              GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTap: () => setState(() => _expanded = !_expanded),
                child: Stack(
                  children: [
                    textBlock,
                    if (!_expanded)
                      PositionedDirectional(
                        end: 0,
                        bottom: 0,
                        child: Container(
                          padding: const EdgeInsetsDirectional.only(start: 28),
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: AlignmentDirectional.centerStart,
                              end: AlignmentDirectional.centerEnd,
                              colors: [
                                palette.canvas.withValues(alpha: 0),
                                palette.canvas.withValues(alpha: .92),
                                palette.canvas,
                              ],
                              stops: const [0, .45, 1],
                            ),
                          ),
                          child: togglePill(),
                        ),
                      ),
                  ],
                ),
              )
            else
              textBlock,
            if (canExpand && _expanded)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: togglePill(),
                ),
              ),
          ],
        );
      },
    );
  }
}
