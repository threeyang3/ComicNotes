import 'dart:math' as math;
import 'dart:typed_data';

import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';

import '../covers/comic_cover.dart';
import '../covers/cover_cache.dart';
import 'library_card_hover.dart';
import 'library_macos_chrome.dart';
import 'series_backdrop.dart';
import 'series_background_selection.dart';
import 'series_cover.dart';
import 'series_volume_actions.dart';
import 'series_workspace_shell.dart';

double _cinematicArtworkWidth(double width) {
  final available = math.max(
    0.0,
    width - SeriesWorkspaceLayout.horizontalInset(width) * 2,
  );
  final preferred = width >= 720
      ? (available * .18).clamp(160.0, 208.0)
      : (available * .26).clamp(80.0, 112.0);
  return math.min(available, preferred);
}

/// The artwork stays behind the reading viewport while its sections scroll.
class SeriesReadingBackdrop extends StatelessWidget {
  const SeriesReadingBackdrop({
    super.key,
    required this.summary,
    required this.child,
    this.covers,
    this.coverRefresh = 0,
    this.backgroundUri,
    this.backgroundSelection,
    this.backgroundBytes,
    this.cachedOnly = false,
    this.phone = false,
    this.artworkOpening = 0,
    this.scrollController,
  });

  final SeriesSummary summary;
  final Widget child;
  final CoverCache? covers;
  final int coverRefresh;
  final Uri? backgroundUri;
  final SeriesBackgroundSelection? backgroundSelection;
  final Uint8List? backgroundBytes;
  final bool cachedOnly;
  final bool phone;
  final double artworkOpening;
  final ScrollController? scrollController;

  @override
  Widget build(BuildContext context) {
    final selection =
        backgroundSelection ??
        SeriesBackgroundSelection(
          mode: backgroundUri == null
              ? SeriesBackgroundMode.automatic
              : SeriesBackgroundMode.image,
          uri: backgroundUri,
          settings: SeriesBackgroundSettings.legacy,
        );
    final entry =
        summary.publications.isEmpty ||
            (backgroundSelection != null &&
                selection.mode != SeriesBackgroundMode.automatic)
        ? null
        : seriesCoverEntry(summary);
    if (entry == null && selection.mode == SeriesBackgroundMode.automatic) {
      return child;
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        if (width <= 0) return child;
        final artworkWidth = _cinematicArtworkWidth(width);
        final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
        final textEdge =
            ((artworkWidth +
                        SeriesWorkspaceLayout.horizontalInset(width) * 2 +
                        540 * math.max(1.0, scale)) /
                    width)
                .clamp(.45, .88);
        final cover = entry == null
            ? null
            : ComicCover(
                key: ValueKey((summary.series.id, coverRefresh, 'backdrop')),
                document: entry.document,
                title: summary.series.title,
                seriesCover: seriesArtworkUri(summary),
                applyFolderCover: summary.series.coverUri == null,
                cache: covers,
                priority: CoverPriority.foreground,
                cachedOnly: cachedOnly,
                showPlaceholder: false,
              );
        return Stack(
          fit: StackFit.expand,
          children: [
            RepaintBoundary(
              child: SeriesBackdrop(
                key: const ValueKey('series-cinematic-background'),
                textEdge: textEdge,
                selection: selection,
                bytes: backgroundBytes,
                phone: phone,
                artworkOpening: artworkOpening,
                scrollController: scrollController,
                cover: cover == null || phone
                    ? cover
                    : ConstrainedBox(
                        constraints: BoxConstraints(
                          maxWidth: artworkWidth,
                          maxHeight: artworkWidth / CNLayout.posterAspectRatio,
                        ),
                        child: cover,
                      ),
              ),
            ),
            child,
          ],
        );
      },
    );
  }
}

/// The reading overview's foreground cover, actions, and work information.
class SeriesCinematicHero extends StatelessWidget {
  const SeriesCinematicHero({
    super.key,
    required this.summary,
    required this.header,
    this.covers,
    this.synopsis,
    this.coverRefresh = 0,
    this.onManageCover,
    this.cachedOnly = false,
    this.showArtwork = true,
    this.trailingInset = 0,
  });

  final SeriesSummary summary;
  final Widget header;
  final CoverCache? covers;
  final Widget? synopsis;
  final int coverRefresh;
  final VoidCallback? onManageCover;
  final double trailingInset;
  final bool showArtwork;

  /// By default this replaces the existing detail cover's foreground request.
  /// A caller that already owns a cover loader may opt into cache-only display.
  final bool cachedOnly;

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    final touch = CNTheme.usesTouchLayout(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.hasBoundedWidth
            ? constraints.maxWidth
            : MediaQuery.sizeOf(context).width;
        final inset = SeriesWorkspaceLayout.horizontalInset(width);
        final available = math.max(0.0, width - inset * 2 - trailingInset);
        final artworkWidth = math.min(available, _cinematicArtworkWidth(width));
        final maximumArtworkHeight = artworkWidth / CNLayout.posterAspectRatio;
        const manageCoverInset = 6.0;
        final minimumControlHeight = onManageCover == null
            ? 0.0
            : (touch ? 44.0 : 32.0) + manageCoverInset * 2;
        final gap = width < 720 ? CNSpace.md : CNSpace.xxl;
        final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
        final compactSideBySide = width >= 388 && width < 720 && scale <= 1.15;
        final sideBySide =
            available - artworkWidth - gap >=
            (compactSideBySide ? 236 : 280 * math.max(1.0, scale));
        final hasArtwork = showArtwork && summary.publications.isNotEmpty;
        final selectedEntry = hasArtwork ? seriesCoverEntry(summary) : null;
        final selectedArtwork = hasArtwork ? seriesArtworkUri(summary) : null;
        final informationWidth = math.min(
          540.0,
          math.max(0.0, available - artworkWidth - gap),
        );
        final artwork = hasArtwork
            ? SizedBox(
                key: const ValueKey('series-cinematic-artwork'),
                width: artworkWidth,
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    // A panorama may be shorter than its manage button; only
                    // reserve that control's height, never a banner's height.
                    minHeight: math.min(
                      minimumControlHeight,
                      maximumArtworkHeight,
                    ),
                    maxHeight: maximumArtworkHeight,
                  ),
                  child: Stack(
                    children: [
                      CNDetailArtwork(
                        child: ExcludeSemantics(
                          child: ComicCover(
                            key: ValueKey((summary.series.id, coverRefresh)),
                            document: selectedEntry!.document,
                            title: summary.series.title,
                            seriesCover: selectedArtwork,
                            applyFolderCover: summary.series.coverUri == null,
                            cache: covers,
                            cachedOnly: cachedOnly,
                            priority: CoverPriority.foreground,
                            adaptiveHeight: true,
                            fit: BoxFit.contain,
                            alignment: Alignment.topCenter,
                          ),
                        ),
                      ),
                      if (onManageCover != null)
                        Positioned.fill(
                          child: LibraryCardHover(
                            builder: (context, hovered) => Align(
                              alignment: AlignmentDirectional.topEnd,
                              child: Padding(
                                padding: const EdgeInsets.all(manageCoverInset),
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
                                        color: palette.surfaceElevated
                                            .withValues(alpha: .88),
                                        borderRadius: CNRadius.control,
                                        child: IconButton(
                                          tooltip: '系列封面',
                                          onPressed: onManageCover,
                                          style: touch
                                              ? seriesVolumeTouchStyle(context)
                                              : usesDesktopLibraryChrome(
                                                  context,
                                                )
                                              ? macLibraryIconStyle(
                                                  context,
                                                  size: const Size.square(32),
                                                )
                                              : CNCompactWindowToolbar.buttonStyle(
                                                  context,
                                                ),
                                          icon: const CNSystemSymbol(
                                            'photo',
                                            fallback: CupertinoIcons.photo,
                                            size: 18,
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
              )
            : null;

        Widget information({bool includeSynopsis = true}) => Column(
          key: const ValueKey('series-cinematic-content'),
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            header,
            if (includeSynopsis && synopsis != null) ...[
              const SizedBox(height: CNSpace.md),
              synopsis!,
            ],
          ],
        );

        final content = artwork == null
            ? information()
            : sideBySide
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      artwork,
                      SizedBox(width: gap),
                      Expanded(
                        child: Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: ConstrainedBox(
                            constraints: BoxConstraints(
                              maxWidth: informationWidth,
                            ),
                            child: information(
                              includeSynopsis: !compactSideBySide,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (synopsis case final description?
                      when compactSideBySide) ...[
                    const SizedBox(height: CNSpace.md),
                    description,
                  ],
                ],
              )
            : Column(
                key: const ValueKey('series-cinematic-content'),
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Reading remains before the artwork on narrow or large-text
                  // layouts, instead of pushing it below a full-width image.
                  header,
                  const SizedBox(height: CNSpace.md),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      artwork,
                      if (synopsis case final value?) ...[
                        SizedBox(width: gap),
                        Expanded(child: value),
                      ],
                    ],
                  ),
                ],
              );
        return Padding(
          padding: EdgeInsetsDirectional.fromSTEB(
            inset,
            width < 720 ? CNSpace.lg : CNSpace.xxl,
            inset + trailingInset,
            width < 720 ? CNSpace.lg : CNSpace.xl,
          ),
          child: content,
        );
      },
    );
  }
}
