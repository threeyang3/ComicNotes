import 'dart:math' as math;
import 'dart:typed_data';

import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';

import 'series_background_artwork.dart';
import 'series_background_selection.dart';

/// Artwork treatment shared by the reading viewport and its settings preview.
class SeriesBackdrop extends StatelessWidget {
  const SeriesBackdrop({
    super.key,
    required this.textEdge,
    required this.selection,
    this.bytes,
    this.cover,
    this.phone = false,
    this.artworkOpening = 0,
    this.scrollController,
  });

  /// Fraction of the viewport width occupied by text and foreground artwork.
  final double textEdge;
  final SeriesBackgroundSelection selection;
  final Uint8List? bytes;
  final Widget? cover;
  final bool phone;
  final double artworkOpening;
  final ScrollController? scrollController;

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    final canvas = palette.canvas;
    final coverImage = cover;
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
        blendExposedEdges: true,
      ),
      SeriesBackgroundMode.gradient => const SizedBox.shrink(),
    };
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
    );
  }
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
