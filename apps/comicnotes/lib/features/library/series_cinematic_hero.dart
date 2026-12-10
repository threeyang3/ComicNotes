import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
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
    this.posterLayout = false,
    this.portraitStyle = false,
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
  final bool posterLayout;
  final bool portraitStyle;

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
    if ((posterLayout || portraitStyle) &&
        selection.mode == SeriesBackgroundMode.automatic) {
      final palette = CNPalette.of(context);
      final canvas = CNWindowGlassScope.color(context, palette.canvas);
      return DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: AlignmentDirectional.topStart,
            end: AlignmentDirectional.bottomEnd,
            colors: [
              Color.alphaBlend(
                palette.accent.withValues(alpha: palette.dark ? .07 : .065),
                canvas,
              ),
              canvas,
            ],
          ),
        ),
        child: Stack(
          fit: StackFit.passthrough,
          children: [
            if (summary.publications.isNotEmpty)
              Positioned.fill(
                child: _SeriesPosterGlow(
                  cover: ComicCover(
                    key: ValueKey((summary.series.id, coverRefresh, 'glow')),
                    document: seriesCoverEntry(summary).document,
                    title: summary.series.title,
                    seriesCover: seriesArtworkUri(summary),
                    applyFolderCover: summary.series.coverUri == null,
                    cache: covers,
                    cachedOnly: cachedOnly,
                    priority: CoverPriority.foreground,
                    showPlaceholder: false,
                    fit: BoxFit.cover,
                  ),
                ),
              ),
            child,
          ],
        ),
      );
    }
    final blurredCover = selection.mode == SeriesBackgroundMode.blurredCover;
    final usesCover =
        backgroundSelection == null ||
        selection.mode == SeriesBackgroundMode.automatic ||
        blurredCover;
    final entry = usesCover && summary.publications.isNotEmpty
        ? seriesCoverEntry(summary)
        : null;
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
                cachedOnly: cachedOnly || blurredCover,
                showPlaceholder: false,
                fit: blurredCover ? BoxFit.fill : BoxFit.contain,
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
                posterLayout: posterLayout,
                artworkOpening: artworkOpening,
                scrollController: scrollController,
                cover: cover == null || phone || blurredCover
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

class _SeriesPosterGlow extends StatelessWidget {
  const _SeriesPosterGlow({required this.cover});

  final Widget cover;

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    final fromLeft = Directionality.of(context) == TextDirection.ltr;
    return IgnorePointer(
      child: ExcludeSemantics(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final width = math.min(1040.0, constraints.maxWidth * .86);
            final height = math.min(580.0, constraints.maxHeight * .76);
            if (width <= 0 || height <= 0) return const SizedBox.shrink();
            final spread = ((width - 360) / 600).clamp(0.0, 1.0);
            final opacity = palette.dark
                ? .18 + .06 * spread
                : .12 + .04 * spread;
            return Align(
              alignment: AlignmentDirectional.topStart,
              child: SizedBox(
                key: const ValueKey('series-poster-ambient-glow'),
                width: width,
                height: height,
                child: ClipRect(
                  child: RepaintBoundary(
                    child: ShaderMask(
                      blendMode: BlendMode.dstIn,
                      shaderCallback: (bounds) {
                        // Keep the glow near the cover and fade it to zero
                        // before it reaches any edge of the effect bounds.
                        final transform =
                            Matrix4.diagonal3Values(
                              bounds.width * .42,
                              bounds.height * .36,
                              1,
                            )..setTranslationRaw(
                              bounds.left +
                                  bounds.width * (fromLeft ? .42 : .58),
                              bounds.top + bounds.height * .36,
                              0,
                            );
                        return ui.Gradient.radial(
                          Offset.zero,
                          1,
                          [
                            Colors.white.withValues(alpha: opacity),
                            Colors.white.withValues(alpha: opacity * .82),
                            Colors.white.withValues(alpha: opacity * .25),
                            Colors.transparent,
                          ],
                          const [0, .52, .82, 1],
                          TileMode.clamp,
                          transform.storage,
                        );
                      },
                      child: ImageFiltered(
                        imageFilter: ui.ImageFilter.blur(
                          sigmaX: 55,
                          sigmaY: 55,
                          tileMode: TileMode.decal,
                        ),
                        child: Padding(
                          padding: EdgeInsetsDirectional.fromSTEB(
                            width * .08,
                            height * .08,
                            width * .12,
                            height * .25,
                          ),
                          // Only a small cover sample is needed for the glow.
                          child: FittedBox(
                            fit: BoxFit.fill,
                            child: SizedBox(
                              width: 128,
                              height: 128 / CNLayout.posterAspectRatio,
                              child: cover,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class SeriesPosterColumn extends StatelessWidget {
  const SeriesPosterColumn({
    super.key,
    required this.summary,
    required this.controls,
    this.covers,
    this.coverRefresh = 0,
    this.cachedOnly = false,
  });

  final SeriesSummary summary;
  final Widget controls;
  final CoverCache? covers;
  final int coverRefresh;
  final bool cachedOnly;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (summary.publications.isNotEmpty)
          Expanded(
            child: SeriesPortraitCover(
              summary: summary,
              width: constraints.maxWidth,
              covers: covers,
              coverRefresh: coverRefresh,
              cachedOnly: cachedOnly,
            ),
          ),
        controls,
      ],
    ),
  );
}

/// The wide column supplies its remaining height. The standalone cover keeps
/// the natural poster proportions when the page uses a single scroll view.
class SeriesPortraitCover extends StatelessWidget {
  const SeriesPortraitCover({
    super.key,
    required this.summary,
    required this.width,
    this.covers,
    this.coverRefresh = 0,
    this.cachedOnly = false,
  });

  final SeriesSummary summary;
  final double width;
  final CoverCache? covers;
  final int coverRefresh;
  final bool cachedOnly;

  @override
  Widget build(BuildContext context) {
    if (summary.publications.isEmpty) return const SizedBox.shrink();
    final posterHeight = width / CNLayout.posterAspectRatio;
    return SizedBox(
      key: const ValueKey('series-cinematic-artwork'),
      width: width,
      height: posterHeight,
      child: _FeatheredSeriesPoster(
        child: ExcludeSemantics(
          child: ComicCover(
            key: ValueKey((summary.series.id, coverRefresh)),
            document: seriesCoverEntry(summary).document,
            title: summary.series.title,
            seriesCover: seriesArtworkUri(summary),
            applyFolderCover: summary.series.coverUri == null,
            cache: covers,
            cachedOnly: cachedOnly,
            priority: CoverPriority.foreground,
            fit: BoxFit.cover,
            alignment: Alignment.topCenter,
          ),
        ),
      ),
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
    this.layout = SeriesReadingLayout.vertical,
  });

  final SeriesSummary summary;
  final Widget header;
  final CoverCache? covers;
  final Widget? synopsis;
  final int coverRefresh;
  final VoidCallback? onManageCover;
  final double trailingInset;
  final bool showArtwork;
  final SeriesReadingLayout layout;

  /// By default this replaces the existing detail cover's foreground request.
  /// A caller that already owns a cover loader may opt into cache-only display.
  final bool cachedOnly;

  @override
  Widget build(BuildContext context) {
    final horizontal = layout == SeriesReadingLayout.horizontal;
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.hasBoundedWidth
            ? constraints.maxWidth
            : MediaQuery.sizeOf(context).width;
        final inset = SeriesWorkspaceLayout.horizontalInset(width);
        final available = math.max(0.0, width - inset * 2 - trailingInset);
        final artworkWidth = math.min(available, _cinematicArtworkWidth(width));
        final gap = width < 720 ? CNSpace.md : CNSpace.xxl;
        final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
        final compactSideBySide = width >= 388 && width < 720 && scale <= 1.15;
        final sideBySide =
            available - artworkWidth - gap >=
            (compactSideBySide ? 236 : 280 * math.max(1.0, scale));
        final hasArtwork =
            showArtwork && !horizontal && summary.publications.isNotEmpty;
        final informationWidth = math.min(
          540.0,
          math.max(0.0, available - artworkWidth - gap),
        );
        final artwork = hasArtwork
            ? _SeriesReadingCover(
                summary: summary,
                width: artworkWidth,
                covers: covers,
                coverRefresh: coverRefresh,
                cachedOnly: cachedOnly,
                onManageCover: onManageCover,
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
            horizontal
                ? 0
                : width < 720
                ? CNSpace.lg
                : CNSpace.xxl,
            inset + trailingInset,
            horizontal
                ? CNSpace.sm
                : width < 720
                ? CNSpace.lg
                : CNSpace.xl,
          ),
          child: content,
        );
      },
    );
  }
}

class _SeriesReadingCover extends StatelessWidget {
  const _SeriesReadingCover({
    required this.summary,
    required this.width,
    required this.covers,
    required this.coverRefresh,
    required this.cachedOnly,
    this.onManageCover,
  });

  final SeriesSummary summary;
  final double width;
  final CoverCache? covers;
  final int coverRefresh;
  final bool cachedOnly;
  final VoidCallback? onManageCover;

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    final touch = CNTheme.usesTouchLayout(context);
    final maxHeight = width / CNLayout.posterAspectRatio;
    const manageCoverInset = 6.0;
    final minimumControlHeight = onManageCover == null
        ? 0.0
        : (touch ? 44.0 : 32.0) + manageCoverInset * 2;
    final cover = ExcludeSemantics(
      child: ComicCover(
        key: ValueKey((summary.series.id, coverRefresh)),
        document: seriesCoverEntry(summary).document,
        title: summary.series.title,
        seriesCover: seriesArtworkUri(summary),
        applyFolderCover: summary.series.coverUri == null,
        cache: covers,
        cachedOnly: cachedOnly,
        priority: CoverPriority.foreground,
        adaptiveHeight: true,
        fit: BoxFit.contain,
        alignment: Alignment.topCenter,
      ),
    );
    return SizedBox(
      key: const ValueKey('series-cinematic-artwork'),
      width: width,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          minHeight: math.min(minimumControlHeight, maxHeight),
          maxHeight: maxHeight,
        ),
        child: Stack(
          children: [
            CNDetailArtwork(child: cover),
            if (onManageCover case final manage?)
              Positioned.fill(
                child: LibraryCardHover(
                  builder: (context, hovered) => Align(
                    alignment: AlignmentDirectional.topEnd,
                    child: Padding(
                      padding: const EdgeInsets.all(manageCoverInset),
                      child: Semantics(
                        label: tr('系列封面'),
                        button: true,
                        onTap: manage,
                        excludeSemantics: true,
                        child: AnimatedOpacity(
                          duration: CNMotion.fast,
                          opacity: touch || hovered ? 1 : 0,
                          child: IgnorePointer(
                            ignoring: !touch && !hovered,
                            child: Material(
                              color: palette.surfaceElevated.withValues(
                                alpha: .88,
                              ),
                              borderRadius: CNRadius.control,
                              child: IconButton(
                                tooltip: tr('系列封面'),
                                onPressed: manage,
                                style: touch
                                    ? seriesVolumeTouchStyle(context)
                                    : usesDesktopLibraryChrome(context)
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
    );
  }
}

class _FeatheredSeriesPoster extends StatelessWidget {
  const _FeatheredSeriesPoster({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final direction = Directionality.of(context);
    return ShaderMask(
      key: const ValueKey('series-poster-artwork-feather'),
      blendMode: BlendMode.dstIn,
      shaderCallback: (bounds) => const LinearGradient(
        begin: AlignmentDirectional.centerStart,
        end: AlignmentDirectional.centerEnd,
        colors: [
          Colors.transparent,
          Color(0x29FFFFFF),
          Color(0x80FFFFFF),
          Color(0xD6FFFFFF),
          Colors.white,
          Colors.white,
          Color(0xD6FFFFFF),
          Color(0x80FFFFFF),
          Color(0x29FFFFFF),
          Colors.transparent,
        ],
        stops: [0, .0125, .025, .0375, .05, .84, .88, .92, .96, 1],
      ).createShader(bounds, textDirection: direction),
      child: ShaderMask(
        blendMode: BlendMode.dstIn,
        shaderCallback: (bounds) => const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Colors.transparent,
            Color(0x29FFFFFF),
            Color(0x80FFFFFF),
            Color(0xD6FFFFFF),
            Colors.white,
            Colors.white,
            Color(0xD6FFFFFF),
            Color(0x80FFFFFF),
            Color(0x29FFFFFF),
            Colors.transparent,
          ],
          stops: [0, .0125, .025, .0375, .05, .80, .86, .91, .96, 1],
        ).createShader(bounds),
        child: child,
      ),
    );
  }
}
