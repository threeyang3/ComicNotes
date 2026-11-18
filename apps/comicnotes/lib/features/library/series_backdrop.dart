import 'dart:io';
import 'dart:math' as math;

import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';

import '../covers/cover_image.dart';

/// The reading header and its settings preview use the same placement and wash.
class SeriesBackdrop extends StatelessWidget {
  const SeriesBackdrop({
    super.key,
    required this.textEdge,
    this.backgroundUri,
    this.cover,
  });

  /// Fraction of the header width occupied by text and foreground artwork.
  final double textEdge;
  final Uri? backgroundUri;
  final Widget? cover;

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    final canvas = palette.canvas;
    final uri = backgroundUri;
    final custom = uri != null && uri.scheme == 'file';
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final leading = rtl ? Alignment.centerRight : Alignment.centerLeft;
    final trailing = rtl ? Alignment.centerLeft : Alignment.centerRight;

    Widget wash(
      List<Color> colors,
      List<double> stops, {
      required Alignment start,
      required Alignment end,
    }) => DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: start,
          end: end,
          colors: colors,
          stops: stops,
        ),
      ),
    );

    Widget feather(Widget artwork, {required bool automatic}) => Stack(
      children: [
        artwork,
        Positioned.fill(
          child: wash(
            [
              canvas,
              canvas.withValues(
                alpha: automatic ? (palette.dark ? .66 : .72) : .20,
              ),
              automatic ? canvas : canvas.withValues(alpha: .10),
            ],
            automatic ? const [0, .54, 1] : const [0, .47, 1],
            start: leading,
            end: trailing,
          ),
        ),
        Positioned.fill(
          child: wash(
            [
              canvas,
              canvas.withValues(alpha: 0),
              canvas.withValues(alpha: .05),
              canvas,
            ],
            const [0, .18, .67, 1],
            start: Alignment.topCenter,
            end: Alignment.bottomCenter,
          ),
        ),
      ],
    );

    Widget automatic(Size size) => cover == null
        ? const SizedBox.shrink()
        : ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: size.width * .48,
              maxHeight: size.height,
            ),
            child: feather(
              FittedBox(fit: BoxFit.scaleDown, child: cover),
              automatic: true,
            ),
          );

    return IgnorePointer(
      child: ExcludeSemantics(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final size = constraints.biggest;
            final art = custom
                ? ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: size.width * .82,
                      maxHeight: size.height,
                    ),
                    child: Image(
                      key: ValueKey(('series-custom-background', uri)),
                      image: coverImageProvider(
                        File.fromUri(uri),
                        width: 1024,
                        height: 768,
                      ),
                      fit: BoxFit.contain,
                      errorBuilder: (_, _, _) => automatic(size),
                      frameBuilder: (_, child, frame, _) => frame == null
                          ? const SizedBox.shrink()
                          : feather(child, automatic: false),
                    ),
                  )
                : automatic(size);
            return Stack(
              fit: StackFit.expand,
              children: [
                Align(
                  alignment: trailing,
                  child: Padding(
                    padding: EdgeInsetsDirectional.only(
                      end: custom ? 0 : math.min(size.width * .05, 56),
                    ),
                    child: art,
                  ),
                ),
                wash(
                  [
                    canvas,
                    canvas.withValues(alpha: palette.dark ? .84 : .91),
                    canvas.withValues(alpha: 0),
                  ],
                  [0, textEdge, math.min(1, textEdge + .24)],
                  start: leading,
                  end: trailing,
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
