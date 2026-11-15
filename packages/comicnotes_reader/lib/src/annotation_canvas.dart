import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter/material.dart';

class AnnotationCanvas extends StatefulWidget {
  const AnnotationCanvas({
    super.key,
    required this.enabled,
    this.regions = const [],
    this.onRegionCreated,
    this.dragStartBehavior = DragStartBehavior.start,
  });

  final bool enabled;
  final List<NormalizedRect> regions;
  final ValueChanged<NormalizedRect>? onRegionCreated;
  final DragStartBehavior dragStartBehavior;

  @override
  State<AnnotationCanvas> createState() => _AnnotationCanvasState();
}

class _AnnotationCanvasState extends State<AnnotationCanvas> {
  NormalizedRect? _draft;
  Offset? _start;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      dragStartBehavior: widget.dragStartBehavior,
      onPanStart: widget.enabled
          ? (details) => _start = details.localPosition
          : null,
      onPanUpdate: widget.enabled
          ? (details) {
              final start = _start;
              final size = context.size;
              if (start == null ||
                  size == null ||
                  size.width == 0 ||
                  size.height == 0) {
                return;
              }
              setState(() {
                _draft = NormalizedRect.between(
                  _toNormalized(start, size),
                  _toNormalized(details.localPosition, size),
                );
              });
            }
          : null,
      onPanEnd: widget.enabled
          ? (_) {
              final draft = _draft;
              _start = null;
              _draft = null;
              if (draft != null) widget.onRegionCreated?.call(draft);
              setState(() {});
            }
          : null,
      onPanCancel: widget.enabled
          ? () => setState(() {
              _draft = null;
              _start = null;
            })
          : null,
      child: CustomPaint(
        painter: _AnnotationPainter(
          regions: widget.regions,
          draft: _draft,
          enabled: widget.enabled,
        ),
        child: const SizedBox.expand(),
      ),
    );
  }

  static NormalizedPoint _toNormalized(Offset point, Size size) =>
      NormalizedPoint(
        (point.dx / size.width).clamp(0.0, 1.0),
        (point.dy / size.height).clamp(0.0, 1.0),
      );
}

class _AnnotationPainter extends CustomPainter {
  const _AnnotationPainter({
    required this.regions,
    required this.draft,
    required this.enabled,
  });

  final List<NormalizedRect> regions;
  final NormalizedRect? draft;
  final bool enabled;

  @override
  void paint(Canvas canvas, Size size) {
    final fill = Paint()..color = CNColors.accent.withValues(alpha: .2);
    final stroke = Paint()
      ..color = CNColors.accent
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    for (final region in regions) {
      final rect = _rect(region, size);
      canvas.drawRect(rect, fill);
      canvas.drawRect(rect, stroke);
    }
    if (enabled && draft != null) {
      final draftFill = Paint()..color = CNColors.accent.withValues(alpha: .28);
      final draftStroke = Paint()
        ..color = CNColors.accent
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2;
      final rect = _rect(draft!, size);
      canvas.drawRect(rect, draftFill);
      canvas.drawRect(rect, draftStroke);
    }
  }

  Rect _rect(NormalizedRect region, Size size) => Rect.fromLTRB(
    region.left * size.width,
    region.top * size.height,
    region.right * size.width,
    region.bottom * size.height,
  );

  @override
  bool shouldRepaint(_AnnotationPainter oldDelegate) =>
      oldDelegate.regions != regions ||
      oldDelegate.draft != draft ||
      oldDelegate.enabled != enabled;
}
