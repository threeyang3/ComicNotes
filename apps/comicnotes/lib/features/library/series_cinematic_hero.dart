import 'dart:io';
import 'dart:math' as math;

import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';

import '../covers/comic_cover.dart';
import '../covers/cover_cache.dart';
import '../covers/cover_image.dart';
import 'library_macos_chrome.dart';
import 'series_cover.dart';
import 'series_volume_actions.dart';

/// A complete book cover and compact information over a static artwork backdrop.
/// Automatic decoration shares the foreground cover's source and decode size;
/// a separate user background has its own fixed, bounded decode dimensions.
/// reading and metadata actions remain owned by the caller through slots.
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
    this.backgroundUri,
  });

  final SeriesSummary summary;
  final Widget header;
  final CoverCache? covers;
  final Widget? synopsis;
  final int coverRefresh;
  final VoidCallback? onManageCover;
  final Uri? backgroundUri;

  /// By default this replaces the existing detail cover's foreground request.
  /// A caller that already owns a cover loader may opt into cache-only display.
  final bool cachedOnly;

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    final touch = Theme.of(context).platform == TargetPlatform.iOS;
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.hasBoundedWidth
            ? constraints.maxWidth
            : MediaQuery.sizeOf(context).width;
        final inset = width < 650 ? CNSpace.md : CNSpace.xl;
        final available = math.max(0.0, width - inset * 2);
        final coverWidth = width >= 720
            ? (available * .18).clamp(160.0, 208.0)
            : (available * .26).clamp(80.0, 112.0);
        final artworkWidth = math.min(coverWidth, available);
        final maximumArtworkHeight = artworkWidth / CNLayout.posterAspectRatio;
        final minimumControlHeight = onManageCover == null
            ? 0.0
            : (touch ? 44.0 : 32.0) + CNSpace.xxs * 2;
        final gap = width < 650 ? CNSpace.md : CNSpace.xl;
        final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
        final sideBySide =
            available - coverWidth - gap >= 280 * math.max(1.0, scale);
        final hasArtwork = summary.publications.isNotEmpty;
        final selectedEntry = hasArtwork ? seriesCoverEntry(summary) : null;
        final selectedArtwork = hasArtwork ? seriesArtworkUri(summary) : null;
        final informationWidth = math.min(
          540.0,
          math.max(0.0, available - artworkWidth - gap),
        );
        // Keep the text on a calm surface while the unused right-hand area
        // shows the artwork. This is a pair of ordinary gradient paints, not
        // an image filter or a separate asset-generation pipeline.
        final protectedEnd = sideBySide
            ? ((inset + artworkWidth + gap + informationWidth) / width).clamp(
                .45,
                .90,
              )
            : .90;
        final dark = Theme.of(context).brightness == Brightness.dark;

        Widget automaticBackground() => hasArtwork
            ? FittedBox(
                fit: BoxFit.cover,
                alignment: const Alignment(0, -.5),
                child: SizedBox(
                  width: artworkWidth,
                  height: maximumArtworkHeight,
                  child: ComicCover(
                    key: ValueKey((
                      summary.series.id,
                      coverRefresh,
                      'backdrop',
                    )),
                    document: selectedEntry!.document,
                    title: summary.series.title,
                    seriesCover: selectedArtwork,
                    applyFolderCover: summary.series.coverUri == null,
                    cache: covers,
                    // Both layers join the same first-load source request.
                    cachedOnly: cachedOnly,
                    priority: CoverPriority.foreground,
                    showPlaceholder: false,
                    fit: BoxFit.cover,
                    alignment: Alignment.topCenter,
                  ),
                ),
              )
            : const SizedBox.expand();

        final customBackground = backgroundUri?.scheme == 'file'
            ? backgroundUri
            : null;

        Widget backdrop() => Positioned.fill(
          child: ClipRect(
            key: const ValueKey('series-cinematic-background'),
            child: IgnorePointer(
              child: ExcludeSemantics(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (customBackground != null)
                      Image(
                        key: ValueKey((
                          'series-custom-background',
                          customBackground,
                        )),
                        image: coverImageProvider(
                          File.fromUri(customBackground),
                          width: 1024,
                          height: 768,
                        ),
                        fit: BoxFit.cover,
                        alignment: const Alignment(0, -.5),
                        excludeFromSemantics: true,
                        errorBuilder: (_, _, _) => automaticBackground(),
                      )
                    else
                      automaticBackground(),
                    DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: [
                            palette.canvas.withValues(alpha: dark ? .97 : .98),
                            palette.canvas.withValues(alpha: dark ? .90 : .94),
                            palette.canvas.withValues(alpha: dark ? .35 : .45),
                            palette.canvas.withValues(alpha: dark ? .12 : .22),
                          ],
                          stops: [
                            0,
                            protectedEnd,
                            protectedEnd + (1 - protectedEnd) * .5,
                            1,
                          ],
                        ),
                      ),
                    ),
                    DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            palette.canvas.withValues(alpha: 0),
                            palette.canvas.withValues(alpha: .08),
                            palette.canvas,
                          ],
                          stops: const [0, .6, 1],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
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
                      ClipRRect(
                        borderRadius: CNRadius.card,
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
                        PositionedDirectional(
                          top: CNSpace.xxs,
                          end: CNSpace.xxs,
                          child: Material(
                            color: palette.surfaceElevated,
                            borderRadius: CNRadius.control,
                            child: IconButton(
                              tooltip: '系列封面',
                              onPressed: onManageCover,
                              style: touch
                                  ? seriesVolumeTouchStyle(context)
                                  : usesMacLibraryChrome(context)
                                  ? macLibraryIconStyle(
                                      context,
                                      size: const Size.square(32),
                                    )
                                  : CNCompactWindowToolbar.buttonStyle(context),
                              icon: const Icon(CupertinoIcons.photo, size: 16),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              )
            : null;

        Widget information() => Column(
          key: const ValueKey('series-cinematic-content'),
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            header,
            if (synopsis case final value?) ...[
              const SizedBox(height: CNSpace.md),
              value,
            ],
          ],
        );

        final content = artwork == null
            ? information()
            : sideBySide
            ? Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  artwork,
                  SizedBox(width: gap),
                  Expanded(
                    child: Align(
                      alignment: Alignment.topLeft,
                      child: ConstrainedBox(
                        constraints: BoxConstraints(maxWidth: informationWidth),
                        child: information(),
                      ),
                    ),
                  ),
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
        return ColoredBox(
          color: palette.canvas,
          child: Stack(
            children: [
              if ((hasArtwork || customBackground != null) && artworkWidth > 0)
                backdrop(),
              Padding(
                padding: EdgeInsets.fromLTRB(
                  inset,
                  CNSpace.lg,
                  inset,
                  CNSpace.lg,
                ),
                child: content,
              ),
            ],
          ),
        );
      },
    );
  }
}
