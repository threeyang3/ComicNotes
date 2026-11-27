import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';

import 'series_background_artwork.dart';
import 'series_background_selection.dart';

/// The artwork composition of a series reading page.
enum SeriesReadingLayout { vertical, horizontal }

/// Artwork treatment shared by the reading viewport and its settings preview.
class SeriesBackdrop extends StatelessWidget {
  static const desktopArtworkTail = 74.0;
  static const desktopArtworkInset = CNSpace.xl;

  const SeriesBackdrop({
    super.key,
    required this.textEdge,
    required this.selection,
    this.bytes,
    this.cover,
    this.phone = false,
    this.posterLayout = false,
    this.artworkOpening = 0,
    this.scrollController,
  });

  /// Fraction of the viewport width occupied by text and foreground artwork.
  final double textEdge;
  final SeriesBackgroundSelection selection;
  final Uint8List? bytes;
  final Widget? cover;
  final bool phone;
  final bool posterLayout;
  final double artworkOpening;
  final ScrollController? scrollController;

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    final windowGlass = CNWindowGlassScope.isEnabled(context);
    final canvas = CNWindowGlassScope.color(context, palette.canvas);
    final coverImage = cover;
    if (selection.mode == SeriesBackgroundMode.blurredCover) {
      return _BlurredCoverBackdrop(
        canvas: canvas,
        palette: palette,
        cover: coverImage,
        textAtEnd: posterLayout,
        textEdge: textEdge,
        windowGlass: windowGlass,
      );
    }
    final desktopBanner = !phone && artworkOpening > 0;
    final automatic = coverImage == null
        ? const SizedBox.shrink()
        : phone
        ? _PhoneCoverArtwork(
            cover: coverImage,
            dark: palette.dark,
            strength: artworkOpening > 0 ? 1 : .30,
          )
        : FittedBox(
            fit: BoxFit.cover,
            clipBehavior: Clip.hardEdge,
            // Portrait covers usually put faces in the upper half.
            alignment: const AlignmentDirectional(-.14, -.46),
            child: coverImage,
          );
    final artwork = switch (selection.mode) {
      SeriesBackgroundMode.automatic => automatic,
      SeriesBackgroundMode.image => SeriesBackgroundArtwork(
        uri: selection.uri,
        bytes: bytes,
        settings: selection.settings,
        fallback: automatic,
        blendExposedEdges: !desktopBanner,
        fadeLowerEdge: desktopBanner,
      ),
      SeriesBackgroundMode.gradient ||
      SeriesBackgroundMode.blurredCover => const SizedBox.shrink(),
    };
    if (desktopBanner) {
      final bannerTint = Color.alphaBlend(
        palette.accent.withValues(alpha: palette.dark ? .09 : .05),
        canvas,
      );
      final banner = Padding(
        padding: const EdgeInsets.symmetric(horizontal: desktopArtworkInset),
        child: SizedBox(
          key: const ValueKey('series-desktop-banner-surface'),
          height: artworkOpening + desktopArtworkTail,
          width: double.infinity,
          child: ClipRRect(
            borderRadius: BorderRadius.vertical(
              bottom: CNRadius.surface.bottomLeft,
            ),
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [bannerTint, bannerTint, canvas],
                  stops: const [0, .52, 1],
                ),
              ),
              child: artwork,
            ),
          ),
        ),
      );
      final scroll = scrollController;
      return IgnorePointer(
        child: ExcludeSemantics(
          child: ColoredBox(
            color: canvas,
            child: ClipRect(
              child: Align(
                alignment: Alignment.topCenter,
                child: scroll == null
                    ? banner
                    : AnimatedBuilder(
                        animation: scroll,
                        child: banner,
                        builder: (_, child) => Transform.translate(
                          offset: Offset(
                            0,
                            scroll.hasClients
                                ? -math.max(0.0, scroll.offset)
                                : 0.0,
                          ),
                          child: child,
                        ),
                      ),
              ),
            ),
          ),
        ),
      );
    }
    final ambient = selection.mode == SeriesBackgroundMode.automatic;
    final textWash = ambient
        ? (palette.dark ? .88 : .92)
        : palette.dark
        ? .84
        : .89;
    final artworkWash = ambient
        ? (palette.dark ? .24 : .29)
        : (palette.dark ? .10 : .18);
    // Keep the wash stronger when text occupies most of the viewport.
    final edgeWash = Color.lerp(
      canvas.withValues(alpha: textWash),
      canvas.withValues(alpha: artworkWash),
      ((1 - textEdge) / .28).clamp(0.0, 1.0),
    )!;

    return IgnorePointer(
      child: ExcludeSemantics(
        child: Opacity(
          opacity: windowGlass ? .42 : 1,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (cover == null)
                DecoratedBox(
                  key: const ValueKey('series-background-gradient'),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topRight,
                      end: Alignment.bottomLeft,
                      colors: [
                        Color.alphaBlend(
                          Theme.of(context).colorScheme.primary.withValues(
                            alpha: palette.dark ? .24 : .14,
                          ),
                          canvas,
                        ),
                        canvas,
                      ],
                    ),
                  ),
                ),
              artwork,
              if (phone && selection.mode == SeriesBackgroundMode.automatic)
                if (scrollController case final controller?)
                  CustomPaint(
                    painter: _PhoneCoverScrollWash(
                      canvas,
                      artworkOpening,
                      controller,
                    ),
                  )
                else
                  const SizedBox.shrink()
              else if (artworkOpening > 0)
                CustomPaint(
                  painter: _ArtworkOpeningWash(
                    color: canvas,
                    opening: artworkOpening,
                    scrollController: scrollController,
                  ),
                )
              else ...[
                DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: AlignmentDirectional.centerStart,
                      end: AlignmentDirectional.centerEnd,
                      colors: [
                        canvas.withValues(alpha: .97),
                        canvas.withValues(alpha: textWash),
                        edgeWash,
                      ],
                      stops: [0, textEdge, 1],
                    ),
                  ),
                ),
                DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        canvas.withValues(alpha: .03),
                        canvas.withValues(alpha: .14),
                        canvas.withValues(alpha: .52),
                        canvas.withValues(alpha: .72),
                      ],
                      stops: const [0, .34, .64, 1],
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _BlurredCoverBackdrop extends StatelessWidget {
  const _BlurredCoverBackdrop({
    required this.canvas,
    required this.palette,
    required this.cover,
    required this.textAtEnd,
    required this.textEdge,
    required this.windowGlass,
  });

  final Color canvas;
  final CNPalette palette;
  final Widget? cover;
  final bool textAtEnd;
  final double textEdge;
  final bool windowGlass;

  @override
  Widget build(BuildContext context) {
    final wash = palette.canvas;
    final textWash = palette.dark ? .78 : .81;
    final ambientWash = palette.dark ? .55 : .56;
    return IgnorePointer(
      child: ExcludeSemantics(
        // Fade the cover and its contrast washes together so the washes don't
        // fill the parts of the window exposed by the translucent artwork.
        child: Opacity(
          opacity: windowGlass ? .48 : 1,
          child: DecoratedBox(
            key: const ValueKey('series-blurred-cover-background'),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: AlignmentDirectional.topStart,
                end: AlignmentDirectional.bottomEnd,
                colors: [
                  Color.alphaBlend(
                    palette.accent.withValues(alpha: palette.dark ? .17 : .11),
                    canvas,
                  ),
                  canvas,
                ],
              ),
            ),
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (cover case final image?) _BlurredCoverTexture(cover: image),
                DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: textAtEnd
                          ? AlignmentDirectional.centerEnd
                          : AlignmentDirectional.centerStart,
                      end: textAtEnd
                          ? AlignmentDirectional.centerStart
                          : AlignmentDirectional.centerEnd,
                      colors: [
                        wash.withValues(alpha: textWash),
                        wash.withValues(alpha: textWash),
                        wash.withValues(alpha: ambientWash),
                      ],
                      stops: [0, textAtEnd ? .54 : textEdge * .70, 1],
                    ),
                  ),
                ),
                DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        wash.withValues(alpha: 0),
                        wash.withValues(alpha: palette.dark ? .32 : .27),
                      ],
                      stops: const [.32, 1],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _BlurredCoverTexture extends StatelessWidget {
  const _BlurredCoverTexture({required this.cover});

  final Widget cover;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) {
      final width = bounds.maxWidth;
      final height = bounds.maxHeight;
      if (width <= 0 || height <= 0) return const SizedBox.shrink();
      const sample = Size(128, 192);
      final sigma = (math.min(width, height) * .10).clamp(34.0, 70.0);
      return ClipRect(
        child: FittedBox(
          // The full cover contributes color. Its original framing is kept
          // by the foreground poster; this texture only carries light and hue.
          fit: BoxFit.fill,
          child: SizedBox.fromSize(
            size: sample,
            child: ImageFiltered(
              imageFilter: ui.ImageFilter.blur(
                sigmaX: sigma * sample.width / width,
                sigmaY: sigma * sample.height / height,
                tileMode: TileMode.clamp,
              ),
              child: cover,
            ),
          ),
        ),
      );
    },
  );
}

/// Keep the fitted cover's own bounds so the feather follows the image edges.
class _PhoneCoverArtwork extends StatelessWidget {
  const _PhoneCoverArtwork({
    required this.cover,
    required this.dark,
    required this.strength,
  });

  final Widget cover;
  final bool dark;
  final double strength;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final width = math.min(304.0, constraints.maxWidth * .70);
      final height = math.min(
        constraints.maxHeight * .65,
        width / CNLayout.posterAspectRatio,
      );
      final direction = Directionality.of(context);
      return Align(
        alignment: AlignmentDirectional.topEnd,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: width, maxHeight: height),
          child: ShaderMask(
            blendMode: BlendMode.dstIn,
            shaderCallback: (bounds) => const LinearGradient(
              begin: AlignmentDirectional.centerStart,
              end: AlignmentDirectional.centerEnd,
              stops: [0, .18, .72, .87, 1],
              colors: [
                Colors.transparent,
                Color(0x05FFFFFF),
                Colors.white,
                Color(0xD9FFFFFF),
                Colors.transparent,
              ],
            ).createShader(bounds, textDirection: direction),
            child: ShaderMask(
              blendMode: BlendMode.dstIn,
              shaderCallback: (bounds) => LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                stops: const [0, .045, .24, .52, 1],
                colors: [
                  Colors.transparent,
                  Colors.white.withValues(alpha: (dark ? .87 : .96) * strength),
                  Colors.white.withValues(alpha: (dark ? .34 : .56) * strength),
                  Colors.white.withValues(alpha: (dark ? .17 : .33) * strength),
                  Colors.transparent,
                ],
              ).createShader(bounds),
              child: cover,
            ),
          ),
        ),
      );
    },
  );
}

class _PhoneCoverScrollWash extends CustomPainter {
  _PhoneCoverScrollWash(this.color, this.opening, this.controller)
    : super(repaint: controller);

  final Color color;
  final double opening;
  final ScrollController controller;

  @override
  void paint(Canvas canvas, Size size) {
    final offset = controller.hasClients ? controller.offset : 0.0;
    final progress = (offset / (opening + 96)).clamp(0.0, 1.0);
    if (progress == 0) return;
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = color.withValues(alpha: progress),
    );
  }

  @override
  bool shouldRepaint(covariant _PhoneCoverScrollWash oldDelegate) =>
      oldDelegate.color != color ||
      oldDelegate.opening != opening ||
      oldDelegate.controller != controller;
}

/// Keep the original artwork still and cover its bright area as the foreground
/// moves up, without reloading the image.
class _ArtworkOpeningWash extends CustomPainter {
  _ArtworkOpeningWash({
    required this.color,
    required this.opening,
    required this.scrollController,
  }) : super(repaint: scrollController);

  final Color color;
  final double opening;
  final ScrollController? scrollController;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final scroll = scrollController;
    final offset = scroll != null && scroll.hasClients ? scroll.offset : 0.0;
    final visible = (opening - offset).clamp(0.0, opening);
    final progress = visible / opening;
    final area = Offset.zero & size;
    final gradient = LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [
        color.withValues(alpha: .94 - progress * .88),
        color.withValues(alpha: .94 - progress * .72),
        color.withValues(alpha: .94),
        color,
      ],
      stops: [
        0,
        (visible * .50 / size.height).clamp(0.0, 1.0),
        ((visible + CNSpace.sm) / size.height).clamp(0.0, 1.0),
        1,
      ],
    );
    canvas.drawRect(area, Paint()..shader = gradient.createShader(area));
  }

  @override
  bool shouldRepaint(covariant _ArtworkOpeningWash oldDelegate) =>
      oldDelegate.color != color ||
      oldDelegate.opening != opening ||
      oldDelegate.scrollController != scrollController;
}
