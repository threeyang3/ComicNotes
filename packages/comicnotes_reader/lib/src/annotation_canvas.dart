import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';

import 'reader_preferences.dart';

class AnnotationCanvas extends StatefulWidget {
  const AnnotationCanvas({
    super.key,
    required this.enabled,
    this.regions = const [],
    this.points = const [],
    this.displayMode = ReaderAnnotationDisplay.filled,
    this.draftRegions = const [],
    this.draftPoint,
    this.onRegionCreated,
    this.onPointTapped,
    this.dragStartBehavior = DragStartBehavior.start,
  });

  final bool enabled;
  final List<NormalizedRect> regions;
  final List<NormalizedPoint> points;
  final ReaderAnnotationDisplay displayMode;
  final List<NormalizedRect> draftRegions;
  final NormalizedPoint? draftPoint;
  final ValueChanged<NormalizedRect>? onRegionCreated;

  /// Global viewport coordinates allow callers to project onto the painted page.
  final ValueChanged<Offset>? onPointTapped;
  final DragStartBehavior dragStartBehavior;

  @override
  State<AnnotationCanvas> createState() => _AnnotationCanvasState();
}

class _AnnotationCanvasState extends State<AnnotationCanvas> {
  NormalizedRect? _draft;
  Offset? _start;
  bool get _drawsRegion => widget.enabled && widget.onPointTapped == null;

  @override
  void didUpdateWidget(covariant AnnotationCanvas oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_drawsRegion) {
      _draft = null;
      _start = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      dragStartBehavior: widget.dragStartBehavior,
      onTapUp: widget.enabled && widget.onPointTapped != null
          ? (details) => widget.onPointTapped?.call(details.globalPosition)
          : null,
      onPanStart: _drawsRegion
          ? (details) => _start = details.localPosition
          : null,
      onPanUpdate: _drawsRegion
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
      onPanEnd: _drawsRegion
          ? (_) {
              final draft = _draft;
              _start = null;
              _draft = null;
              if (draft != null) widget.onRegionCreated?.call(draft);
              setState(() {});
            }
          : null,
      onPanCancel: _drawsRegion
          ? () => setState(() {
              _draft = null;
              _start = null;
            })
          : null,
      child: CustomPaint(
        painter: _AnnotationPainter(
          regions: widget.regions,
          points: widget.points,
          displayMode: widget.displayMode,
          draftRegions: widget.draftRegions,
          draftPoint: widget.draftPoint,
          activeRegion: _drawsRegion ? _draft : null,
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
    required this.points,
    required this.displayMode,
    required this.draftRegions,
    required this.draftPoint,
    required this.activeRegion,
  });

  final List<NormalizedRect> regions;
  final List<NormalizedPoint> points;
  final ReaderAnnotationDisplay displayMode;
  final List<NormalizedRect> draftRegions;
  final NormalizedPoint? draftPoint;
  final NormalizedRect? activeRegion;

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = Paint()
      ..color = CNColors.accent
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    if (displayMode != ReaderAnnotationDisplay.hidden) {
      final fill = displayMode == ReaderAnnotationDisplay.filled
          ? (Paint()..color = CNColors.accent.withValues(alpha: .2))
          : null;
      for (final region in regions) {
        _paintRegion(canvas, size, region, stroke, fill);
      }
      for (final point in points) {
        _paintPoint(canvas, size, point, stroke, fill);
      }
    }
    final draftFill = Paint()..color = CNColors.accent.withValues(alpha: .28);
    for (final region in draftRegions) {
      _paintRegion(canvas, size, region, stroke, draftFill);
    }
    if (activeRegion case final region?) {
      _paintRegion(canvas, size, region, stroke, draftFill);
    }
    if (draftPoint case final point?) {
      _paintPoint(canvas, size, point, stroke, draftFill);
    }
  }

  void _paintRegion(
    Canvas canvas,
    Size size,
    NormalizedRect region,
    Paint stroke,
    Paint? fill,
  ) {
    final rect = Rect.fromLTRB(
      region.left * size.width,
      region.top * size.height,
      region.right * size.width,
      region.bottom * size.height,
    );
    if (fill != null) canvas.drawRect(rect, fill);
    canvas.drawRect(rect, stroke);
  }

  void _paintPoint(
    Canvas canvas,
    Size size,
    NormalizedPoint point,
    Paint stroke,
    Paint? fill,
  ) {
    const radius = 5.0;
    final center = Offset(point.x * size.width, point.y * size.height);
    if (fill != null) canvas.drawCircle(center, radius, fill);
    canvas.drawCircle(center, radius, stroke);
  }

  @override
  bool shouldRepaint(_AnnotationPainter oldDelegate) =>
      !listEquals(oldDelegate.regions, regions) ||
      !listEquals(oldDelegate.points, points) ||
      oldDelegate.displayMode != displayMode ||
      !listEquals(oldDelegate.draftRegions, draftRegions) ||
      oldDelegate.draftPoint != draftPoint ||
      oldDelegate.activeRegion != activeRegion;
}
