import 'dart:math' as math;

import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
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
import 'series_backdrop.dart';
import 'series_cover.dart';
import 'publication_status.dart';
import 'series_resource_overview.dart';
import 'series_volume_actions.dart';
import 'volume_display_name.dart';

enum SeriesDetailHeaderSection { all, posterInformation }

class SeriesDetailHeader extends StatelessWidget {
  const SeriesDetailHeader({
    super.key,
    required this.summary,
    this.onContinue,
    this.onStart,
    this.readingTarget,
    this.readingActionLabel,
    this.readingPositionLabel,
    this.additionalAction,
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
    this.synopsisTags,
    this.readingContext,
    this.readingEditionLabel,
    this.layout = SeriesReadingLayout.vertical,
    this.section = SeriesDetailHeaderSection.all,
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
  final LibraryEntry? readingTarget;
  final String? readingActionLabel, readingPositionLabel;
  final Widget? additionalAction;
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
  final Widget? synopsis, synopsisTags, readingContext;
  final String? readingEditionLabel;
  final SeriesReadingLayout layout;
  final SeriesDetailHeaderSection section;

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
    final tooltip = wantToRead ? tr('移出欲读清单') : tr('加入欲读清单');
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
    final horizontal = layout == SeriesReadingLayout.horizontal;
    final series = summary.series;
    final originalTitle = series.originalTitle?.trim() ?? '';
    final reading = onContinue ?? onStart;
    final current =
        readingTarget ??
        summary.lastRead ??
        (summary.publications.isEmpty ? null : firstSeriesEntry(summary));
    final unavailable =
        current != null &&
        fileAvailability(current) != LibraryFileAvailability.readable;
    final pageCount = current?.document.pageCount ?? 0;
    final pageUnit = current?.document.isReflowableEpub == true
        ? tr('节')
        : tr('页');
    final pageIndex = current?.progress?.pageIndex;
    // A next-volume or reread target starts at the beginning, even if the
    // file still has an old cursor after a manual change to its read status.
    final showProgress =
        readingPositionLabel == null && pageIndex != null && pageCount > 0;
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
        if (pageCount > 0) '$pageCount $pageUnit' else tr('未读'),
      ],
    ].join(' · ');
    final positionSemantics = [
      if (pageRange != null) ...[
        ?progressVolume,
        trf('第 {range} {unit}', {'range': pageRange, 'unit': pageUnit}),
      ] else ...[
        tr('未读'),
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
                    ? tr('暂不可读')
                    : readingActionLabel ??
                          (onContinue == null ? tr('开始阅读') : tr('继续阅读')),
                unavailable: unavailable,
              );
        final secondaryActions = [
          if (onToggleWantToRead != null) _wantToReadAction(context),
          ?buildShelfMenu?.call(compactActions || iconOnlySecondaryActions),
        ];
        final actionButtons = [?readingAction, ...secondaryActions];
        Widget positionLabel(TextStyle style) => GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: reading,
          child: MouseRegion(
            cursor: reading == null
                ? MouseCursor.defer
                : SystemMouseCursors.click,
            child: Text(
              readingPositionLabel ?? position,
              semanticsLabel: readingPositionLabel ?? positionSemantics,
              style: style,
            ),
          ),
        );
        final readingControls = Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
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
                children: actionButtons,
              ),
            if (readingAction != null || readingContext != null) ...[
              const SizedBox(height: CNSpace.xs),
              Wrap(
                spacing: CNSpace.sm,
                runSpacing: CNSpace.xxs,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (readingAction != null)
                    positionLabel(
                      CNTypography.caption.copyWith(
                        color: palette.textPrimary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ?readingContext,
                ],
              ),
              if (showProgress) ...[
                const SizedBox(height: CNSpace.xxs),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 320),
                  child: CNProgressBar(
                    value: current!.progressFraction,
                    height: 3,
                    semanticLabel: tr('当前卷阅读进度'),
                  ),
                ),
              ],
            ],
            if (additionalAction case final action?) ...[
              const SizedBox(height: CNSpace.xs),
              action,
            ],
          ],
        );
        final hasOriginalTitle =
            originalTitle.isNotEmpty && originalTitle != series.title.trim();
        final posterInformation =
            section == SeriesDetailHeaderSection.posterInformation;
        final originalTitleLabel = hasOriginalTitle && !horizontal
            ? Text(
                originalTitle,
                style: CNTypography.bodySecondary.copyWith(
                  color: palette.textSecondary,
                  fontSize: posterInformation ? 16 : null,
                ),
              )
            : null;
        final title = Semantics(
          header: true,
          child: Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: series.title,
                  style: CNTypography.display.copyWith(
                    fontSize: () {
                      final base = headlineSize ?? (compact ? 27 : 34);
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
                      key: const ValueKey('series-publication-status-label'),
                    ),
                  ),
                ],
              ],
            ),
          ),
        );
        final titleBlock = GestureDetector(
          behavior: HitTestBehavior.opaque,
          onSecondaryTapUp: onContextMenu == null
              ? null
              : (details) => onContextMenu!(details.globalPosition),
          onLongPressStart: onContextMenu == null
              ? null
              : (details) => onContextMenu!(details.globalPosition),
          child: posterInformation
              ? Wrap(
                  spacing: CNSpace.xs,
                  runSpacing: CNSpace.xxs,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [title, ?originalTitleLabel],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: CNSpace.xxs,
                  children: [title, ?originalTitleLabel],
                ),
        );
        if (posterInformation) {
          return Column(
            key: const ValueKey('series-poster-information'),
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: CNSpace.xs,
            children: [titleBlock, ?metadataSummary, ?synopsisTags, ?synopsis],
          );
        }
        final identity = horizontal && hasOriginalTitle
            ? Tooltip(message: originalTitle, child: titleBlock)
            : titleBlock;
        if (horizontal) {
          final progress = pageRange == null && readingPositionLabel == null
              ? null
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: CNSpace.xxs,
                  children: [
                    Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      spacing: CNSpace.sm,
                      runSpacing: CNSpace.xxs,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        positionLabel(
                          CNTypography.bodySecondary.copyWith(
                            color: palette.textPrimary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        if (readingEditionLabel case final edition?)
                          Text(
                            edition,
                            style: CNTypography.caption.copyWith(
                              color: palette.textSecondary,
                            ),
                          ),
                      ],
                    ),
                    if (showProgress)
                      CNProgressBar(
                        value: current!.progressFraction,
                        height: 4,
                        semanticLabel: tr('当前卷阅读进度'),
                      ),
                    if (readingContext case final contextLabel?)
                      Align(
                        alignment: AlignmentDirectional.centerEnd,
                        child: contextLabel,
                      ),
                  ],
                );
          return _SeriesBannerHeader(
            width: constraints.maxWidth,
            identity: identity,
            metadata: metadataSummary,
            actions: actionButtons,
            synopsis: synopsis,
            tags: synopsisTags,
            progress: progress,
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            identity,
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
            readingControls,
            if (synopsis case final description?) ...[
              const SizedBox(height: CNSpace.sm),
              description,
            ],
          ],
        );
      },
    );
  }
}

class _SeriesBannerHeader extends StatelessWidget {
  const _SeriesBannerHeader({
    required this.width,
    required this.identity,
    required this.metadata,
    required this.actions,
    required this.synopsis,
    required this.tags,
    required this.progress,
  });

  final double width;
  final Widget identity;
  final Widget? metadata, synopsis, tags, progress;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    final information = Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: CNSpace.md,
      runSpacing: CNSpace.xxs,
      children: [identity, ?metadata],
    );
    final buttons = ConstrainedBox(
      constraints: BoxConstraints(maxWidth: scaler.scale(260)),
      child: Wrap(
        alignment: WrapAlignment.end,
        spacing: CNSpace.xs,
        runSpacing: CNSpace.xs,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: actions,
      ),
    );
    final description = synopsis;
    final badges = tags;
    final progressInfo = progress;
    final overview = description == null && badges == null
        ? null
        : _SeriesBannerPanel(
            key: const ValueKey('series-banner-overview'),
            child: LayoutBuilder(
              builder: (context, constraints) =>
                  description != null &&
                      badges != null &&
                      constraints.maxWidth >= scaler.scale(780)
                  ? Row(
                      spacing: CNSpace.md,
                      children: [
                        Expanded(child: description),
                        ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth: constraints.maxWidth * .28,
                          ),
                          child: badges,
                        ),
                      ],
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: CNSpace.xs,
                      children: [?description, ?badges],
                    ),
            ),
          );
    final position = progressInfo == null
        ? null
        : _SeriesBannerPanel(
            key: const ValueKey('series-banner-progress'),
            child: progressInfo,
          );
    final positionWidth = (width * .24).clamp(
      scaler.scale(240),
      scaler.scale(380),
    );
    final pairDetails =
        overview != null &&
        position != null &&
        width - positionWidth - CNSpace.sm >= scaler.scale(460);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: CNSpace.xxs,
      children: [
        Container(
          key: const ValueKey('series-desktop-banner-footer'),
          constraints: const BoxConstraints(
            minHeight: SeriesBackdrop.desktopArtworkTail,
          ),
          alignment: AlignmentDirectional.bottomStart,
          padding: const EdgeInsets.fromLTRB(
            CNSpace.md,
            CNSpace.xs,
            CNSpace.md,
            CNSpace.xs,
          ),
          child: actions.isEmpty
              ? information
              : width >= scaler.scale(700)
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  spacing: CNSpace.lg,
                  children: [
                    Expanded(child: information),
                    buttons,
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: CNSpace.xs,
                  children: [
                    information,
                    Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: buttons,
                    ),
                  ],
                ),
        ),
        if (pairDetails)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: CNSpace.sm,
            children: [
              Expanded(child: overview),
              SizedBox(width: positionWidth, child: position),
            ],
          )
        else if (overview != null || position != null)
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: CNSpace.sm,
            children: [
              ?overview,
              if (position != null)
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: scaler.scale(460)),
                    child: position,
                  ),
                ),
            ],
          ),
      ],
    );
  }
}

class _SeriesBannerPanel extends StatelessWidget {
  const _SeriesBannerPanel({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    return Container(
      constraints: const BoxConstraints(minHeight: 64),
      padding: const EdgeInsets.symmetric(horizontal: CNSpace.md, vertical: 8),
      decoration: BoxDecoration(
        color: Color.alphaBlend(
          palette.accent.withValues(alpha: palette.dark ? .06 : .025),
          palette.surfaceElevated,
        ),
        border: Border.all(color: palette.separator.withValues(alpha: .65)),
        borderRadius: CNRadius.control,
      ),
      child: child,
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
                            label: tr('系列封面'),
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
                                    tooltip: tr('系列封面'),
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
    if (complete == total) return tr('已读');
    if (complete == 0 && !entries.any((entry) => entry.isReading)) {
      return tr('未读');
    }
    final unit = editions.any((edition) => edition.otherEntries.isNotEmpty)
        ? tr('项')
        : tr('卷');
    return trf('在读 · 已读 {complete} / {total} {unit}', {
      'complete': complete,
      'total': total,
      'unit': unit,
    });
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
      for (final label in labels.isEmpty ? [tr('未注明版本')] : labels) {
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
    this.compactPreview = false,
  });

  final String description;
  final int previewLines;
  final bool showTitle;
  final bool compactPreview;

  @override
  State<SeriesSynopsis> createState() => _SeriesSynopsisState();
}

class _SeriesSynopsisState extends State<SeriesSynopsis> {
  static const _inlineToggleSize = Size(30, 20);
  bool _expanded = false;
  Object? _layoutCacheKey;
  ({bool canExpand, ({String text, Rect button})? compact})? _layoutCache;

  ({String text, Rect button}) _compactSynopsis(
    TextPainter painter,
    double width,
  ) {
    final style = painter.text!.style!;
    final fontSize = style.fontSize!;
    final size =
        _inlineToggleSize * (painter.textScaler.scale(fontSize) / fontSize);
    // Measure the button as part of the paragraph and render it beside the
    // selectable text so it can receive focus independently.
    void layoutWithButton(String text) {
      painter.text = TextSpan(
        style: style,
        text: text,
        children: const [
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: SizedBox.shrink(),
          ),
        ],
      );
      painter
        ..setPlaceholderDimensions([
          PlaceholderDimensions(
            size: size,
            alignment: PlaceholderAlignment.middle,
          ),
        ])
        ..layout(maxWidth: width);
    }

    var text = widget.description;
    if (_expanded) {
      painter.maxLines = null;
    } else {
      final line = painter.computeLineMetrics().last;
      final position = painter.getPositionForOffset(
        Offset(line.left + line.width / 2, line.baseline - line.ascent / 2),
      );
      final end = painter.getLineBoundary(position).end;
      final prefix = text.substring(0, end).trimRight().characters;
      var low = 0;
      var high = prefix.length;
      while (low < high) {
        final middle = (low + high + 1) ~/ 2;
        layoutWithButton(prefix.take(middle).toString().trimRight());
        if (painter.didExceedMaxLines) {
          high = middle - 1;
        } else {
          low = middle;
        }
      }
      text = prefix.take(low).toString().trimRight();
    }
    layoutWithButton(text);
    return (
      text: text,
      button: painter.inlinePlaceholderBoxes!.single.toRect(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    final style = CNTypography.bodySecondary.copyWith(
      height: 1.5,
      color: widget.compactPreview
          ? palette.textPrimary
          : palette.textSecondary,
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final direction = Directionality.of(context);
        final scaler = MediaQuery.textScalerOf(context);
        final locale = Localizations.maybeLocaleOf(context);
        final mergedStyle = DefaultTextStyle.of(context).style.merge(style);
        final cacheKey = (
          widget.description,
          widget.previewLines,
          widget.compactPreview,
          _expanded,
          constraints.maxWidth,
          scaler,
          direction,
          locale,
          mergedStyle,
        );
        late final bool canExpand;
        late final ({String text, Rect button})? compact;
        if (_layoutCacheKey == cacheKey && _layoutCache != null) {
          canExpand = _layoutCache!.canExpand;
          compact = _layoutCache!.compact;
        } else {
          final painter = TextPainter(
            text: TextSpan(text: widget.description, style: mergedStyle),
            textDirection: direction,
            textScaler: scaler,
            locale: locale,
            maxLines: widget.previewLines,
          )..layout(maxWidth: constraints.maxWidth);
          canExpand = painter.didExceedMaxLines;
          compact = widget.compactPreview && canExpand
              ? _compactSynopsis(painter, constraints.maxWidth)
              : null;
          painter.dispose();
          _layoutCacheKey = cacheKey;
          _layoutCache = (canExpand: canExpand, compact: compact);
        }
        final toggleTooltip = _expanded ? tr('收起简介') : tr('展开简介');
        final touch = CNTheme.usesTouchLayout(context);
        final toggleMark = Container(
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
            _expanded ? CupertinoIcons.chevron_up : CupertinoIcons.ellipsis,
            size: _expanded ? 12 : 14,
            color: palette.textSecondary,
          ),
        );
        final togglePill = Tooltip(
          message: toggleTooltip,
          excludeFromSemantics: true,
          child: Semantics(
            button: true,
            label: toggleTooltip,
            child: InkWell(
              onTap: () => setState(() => _expanded = !_expanded),
              borderRadius: CNRadius.pill,
              child: toggleMark,
            ),
          ),
        );

        final text = Text(
          compact?.text ?? widget.description,
          maxLines: _expanded ? null : widget.previewLines,
          overflow: _expanded ? null : TextOverflow.fade,
          style: style,
        );
        final textBlock = SelectionArea(child: text);
        if (compact != null) {
          return Stack(
            children: [
              ConstrainedBox(
                constraints: BoxConstraints(
                  minWidth: constraints.maxWidth,
                  minHeight: compact.button.bottom,
                ),
                child: textBlock,
              ),
              Positioned.fromRect(
                rect: compact.button,
                child: Padding(
                  padding: const EdgeInsetsDirectional.only(start: 4),
                  child: togglePill,
                ),
              ),
            ],
          );
        }
        if (!widget.showTitle && !canExpand) return textBlock;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (widget.showTitle) ...[
              Semantics(
                header: true,
                child: Text(
                  tr('作品简介'),
                  style: CNTypography.label.copyWith(
                    color: palette.textPrimary,
                  ),
                ),
              ),
              const SizedBox(height: 2),
            ],
            if (canExpand && !widget.compactPreview)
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
                          child: togglePill,
                        ),
                      ),
                  ],
                ),
              )
            else
              textBlock,
            if (canExpand && _expanded && !widget.compactPreview)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: togglePill,
                ),
              ),
          ],
        );
      },
    );
  }
}
