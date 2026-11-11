import 'dart:math' as math;
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';

/// Equal book columns with bounded cover sizes and balanced outer margins.
class ShelfGrid extends StatelessWidget {
  const ShelfGrid({
    super.key,
    required this.coverWidth,
    required this.itemCount,
    required this.itemBuilder,
    this.metadataMinHeight = 24,
    this.reserveTitle = true,
  });
  final double coverWidth;
  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;
  final double metadataMinHeight;
  final bool reserveTitle;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final margin = constraints.maxWidth < 480 ? 16.0 : 32.0;
      final gap = constraints.maxWidth < 480 ? 18.0 : 28.0;
      final available = math.max(1.0, constraints.maxWidth - margin * 2);
      final columns = math.max(
        1,
        // Keep each cell at least as wide as the selected preset, then cap the
        // expansion below. Rounding to the nearest capacity previously let
        // adjacent presets collapse onto the same final width.
        ((available + gap) / (coverWidth + gap)).floor(),
      );
      final width = math.min(
        coverWidth * 1.15,
        (available - gap * (columns - 1)) / columns,
      );
      final inset = math.max(
        0.0,
        (constraints.maxWidth - (width * columns + gap * (columns - 1))) / 2,
      );
      final titleHeight = reserveTitle
          ? 9 + MediaQuery.textScalerOf(context).scale(12) * 1.35 * 2 + 4
          : CNSpace.xs;
      final subtitleHeight = math.max(
        metadataMinHeight,
        MediaQuery.textScalerOf(context).scale(12) * 1.5,
      );
      return GridView.builder(
        key: const PageStorageKey('library-shelf-grid'),
        padding: EdgeInsets.fromLTRB(inset, 18, inset, 32),
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: columns,
          crossAxisSpacing: gap,
          mainAxisSpacing: 28,
          mainAxisExtent:
              width / CNLayout.posterAspectRatio + titleHeight + subtitleHeight,
        ),
        itemCount: itemCount,
        itemBuilder: itemBuilder,
      );
    },
  );
}

Widget shelfSelectionCover(Widget cover, bool? selected) {
  if (selected == null) return cover;
  return Builder(
    builder: (context) {
      final accent = CNPalette.of(context).accent;
      return Stack(
        fit: StackFit.expand,
        children: [
          cover,
          if (selected)
            DecoratedBox(
              decoration: BoxDecoration(
                color: accent.withValues(alpha: .14),
                border: Border.all(color: accent, width: 2),
              ),
            ),
          Positioned(
            top: 8,
            right: 8,
            child: ExcludeSemantics(
              child: Container(
                width: 24,
                height: 24,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: selected ? accent : Colors.black54,
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white, width: 1.5),
                ),
                child: selected
                    ? const Icon(Icons.check, color: Colors.white, size: 16)
                    : null,
              ),
            ),
          ),
        ],
      );
    },
  );
}
