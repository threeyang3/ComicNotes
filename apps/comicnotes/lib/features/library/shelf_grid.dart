import 'dart:math' as math;
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';

/// Align covers with the content header and keep sizes close to the preset.
class ShelfGrid extends StatelessWidget {
  const ShelfGrid({
    super.key,
    required this.coverWidth,
    required this.itemCount,
    required this.itemBuilder,
    this.findChildIndexCallback,
    this.metadataMinHeight = 24,
    this.reserveTitle = true,
  });
  final double coverWidth;
  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;
  final ChildIndexGetter? findChildIndexCallback;
  final double metadataMinHeight;
  final bool reserveTitle;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final margin = constraints.maxWidth < 480 ? 16.0 : 32.0;
      final preferredGap = constraints.maxWidth < 480 ? 18.0 : 28.0;
      final available = math.max(1.0, constraints.maxWidth - margin * 2);
      final columns = math.max(
        1,
        // Admit the next column a little before it can fit at its full
        // preferred size so the previous row doesn't need oversized covers.
        ((available + preferredGap) / (coverWidth + preferredGap) + .22)
            .floor(),
      );
      final width = math.min(
        coverWidth * 1.08,
        (available - preferredGap * (columns - 1)) / columns,
      );
      final gap = columns == 1
          ? preferredGap
          : ((available - width * columns) / (columns - 1)).clamp(
              preferredGap,
              preferredGap + 12,
            );
      final trailingSpace =
          constraints.maxWidth -
          margin -
          (width * columns + gap * (columns - 1));
      final titleHeight = reserveTitle
          ? 9 + MediaQuery.textScalerOf(context).scale(12) * 1.35 * 2 + 4
          : CNSpace.xs;
      final subtitleHeight = math.max(
        metadataMinHeight,
        MediaQuery.textScalerOf(context).scale(12) * 1.5,
      );
      return GridView.builder(
        key: const PageStorageKey('library-shelf-grid'),
        padding: EdgeInsets.fromLTRB(
          margin,
          18,
          math.max(0, trailingSpace),
          32,
        ),
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: columns,
          crossAxisSpacing: gap,
          mainAxisSpacing: 28,
          mainAxisExtent:
              width / CNLayout.posterAspectRatio + titleHeight + subtitleHeight,
        ),
        itemCount: itemCount,
        itemBuilder: itemBuilder,
        findChildIndexCallback: findChildIndexCallback,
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
                    ? const Icon(
                        CupertinoIcons.check_mark,
                        color: Colors.white,
                        size: 15,
                      )
                    : null,
              ),
            ),
          ),
        ],
      );
    },
  );
}
