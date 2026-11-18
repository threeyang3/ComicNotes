import 'dart:io';

import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';

/// Artwork treatment shared by the reading viewport and its settings preview.
class SeriesBackdrop extends StatelessWidget {
  const SeriesBackdrop({
    super.key,
    required this.textEdge,
    this.backgroundUri,
    this.cover,
  });

  /// Fraction of the viewport width occupied by text and foreground artwork.
  final double textEdge;
  final Uri? backgroundUri;
  final Widget? cover;

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    final canvas = palette.canvas;
    final uri = backgroundUri;
    final custom = uri != null && uri.scheme == 'file';
    final automatic = cover == null
        ? const SizedBox.shrink()
        : FittedBox(
            fit: BoxFit.cover,
            clipBehavior: Clip.hardEdge,
            // Portrait covers usually put faces in the upper half.
            alignment: const AlignmentDirectional(-.14, -.46),
            child: cover,
          );
    final artwork = custom
        ? Image(
            key: ValueKey(('series-custom-background', uri)),
            // The managed store already bounds background pixel dimensions.
            image: FileImage(File.fromUri(uri)),
            fit: BoxFit.cover,
            alignment: const AlignmentDirectional(-.10, -.16),
            errorBuilder: (_, _, _) => automatic,
          )
        : automatic;
    final textWash = palette.dark ? .84 : .89;
    final artworkWash = palette.dark ? .10 : .18;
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
            artwork,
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
        ),
      ),
    );
  }
}
