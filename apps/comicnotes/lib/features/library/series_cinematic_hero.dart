import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';

import '../covers/comic_cover.dart';
import '../covers/cover_cache.dart';
import 'series_cover.dart';

/// A single, bounded cover supplies the large artwork. Reading and metadata
/// actions remain owned by the existing detail screen and enter through slots.
/// There is no separate backdrop fetch, extraction, blur or animation.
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
  });

  final SeriesSummary summary;
  final Widget header;
  final CoverCache? covers;
  final Widget? synopsis;
  final int coverRefresh;
  final VoidCallback? onManageCover;

  /// By default this replaces the existing detail cover's foreground request.
  /// A caller that already owns a cover loader may opt into cache-only display.
  final bool cachedOnly;

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    final base = palette.canvas;
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.hasBoundedWidth
            ? constraints.maxWidth
            : MediaQuery.sizeOf(context).width;
        final compact = width < 720;
        final inset = width < 480 ? 18.0 : (compact ? 24.0 : 36.0);
        final hasArtwork = summary.publications.isNotEmpty;
        final artwork = hasArtwork
            ? ComicCover(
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
              )
            : null;

        Widget backdrop() => ExcludeSemantics(
          child: IgnorePointer(
            child: Stack(
              fit: StackFit.expand,
              children: [
                DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topRight,
                      end: Alignment.bottomLeft,
                      colors: [palette.selected, base],
                    ),
                  ),
                ),
                ?artwork,
              ],
            ),
          ),
        );

        Widget manageCover() => IconButton(
          tooltip: '系列封面',
          onPressed: onManageCover,
          style: IconButton.styleFrom(
            minimumSize: const Size.square(44),
            backgroundColor: base.withValues(alpha: .92),
            foregroundColor: palette.textPrimary,
            side: BorderSide(color: palette.separator.withValues(alpha: .7)),
          ),
          icon: const Icon(CupertinoIcons.photo, size: 18),
        );

        final text = Column(
          key: const ValueKey('series-cinematic-content'),
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            header,
            if (synopsis case final value?) ...[
              const SizedBox(height: 18),
              value,
            ],
          ],
        );
        final content = compact
            ? Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (hasArtwork)
                    SizedBox(
                      key: const ValueKey('series-cinematic-artwork'),
                      height: (width * .55).clamp(176.0, 300.0),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          backdrop(),
                          DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                stops: const [0, .5, 1],
                                colors: [
                                  base.withValues(alpha: 0),
                                  base.withValues(alpha: .05),
                                  base,
                                ],
                              ),
                            ),
                          ),
                          if (onManageCover != null)
                            PositionedDirectional(
                              top: 12,
                              end: 12,
                              child: manageCover(),
                            ),
                        ],
                      ),
                    ),
                  Padding(
                    padding: EdgeInsets.fromLTRB(inset, 16, inset, 28),
                    child: text,
                  ),
                ],
              )
            : Stack(
                children: [
                  PositionedDirectional(
                    key: const ValueKey('series-cinematic-artwork'),
                    top: 0,
                    bottom: 0,
                    end: 0,
                    width: width * .64,
                    child: backdrop(),
                  ),
                  Positioned.fill(
                    child: IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: AlignmentDirectional.centerStart,
                            end: AlignmentDirectional.centerEnd,
                            stops: const [0, .34, .58, .86, 1],
                            colors: [
                              base,
                              base,
                              base.withValues(alpha: .84),
                              base.withValues(alpha: .1),
                              base.withValues(alpha: 0),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  Positioned.fill(
                    child: IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            stops: const [0, .68, 1],
                            colors: [
                              base.withValues(alpha: 0),
                              base.withValues(alpha: 0),
                              base,
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      minHeight: (width * .38).clamp(340.0, 480.0),
                    ),
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(inset, 36, inset, 36),
                      child: SizedBox(width: width * .54 - inset, child: text),
                    ),
                  ),
                  if (onManageCover != null && hasArtwork)
                    PositionedDirectional(
                      top: 16,
                      end: 16,
                      child: manageCover(),
                    ),
                ],
              );
        return ColoredBox(
          color: base,
          child: SizedBox(width: width, child: content),
        );
      },
    );
  }
}
