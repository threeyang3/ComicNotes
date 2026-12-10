import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import 'cover_crop.dart';

/// Displays and edits a normalized selection within the fitted source image.
class CoverCropPreview extends StatefulWidget {
  const CoverCropPreview({
    super.key,
    required this.image,
    this.sourceSize,
    required this.crop,
    required this.aspectRatio,
    required this.editable,
    this.showOriginal = false,
    required this.onChanged,
  });

  final ui.Image image;

  /// Size before decoding the bounded working frame, if available.
  final Size? sourceSize;
  final Rect crop;
  final double? aspectRatio;
  final bool editable;
  final bool showOriginal;
  final ValueChanged<Rect> onChanged;

  @override
  State<CoverCropPreview> createState() => _CropPreviewState();
}

class _CropPreviewState extends State<CoverCropPreview> {
  Rect _dragCrop = Rect.zero;
  Offset _dragStart = Offset.zero;

  void _startDrag(DragStartDetails details) {
    _dragCrop = widget.crop;
    _dragStart = details.globalPosition;
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final image = widget.image;
      final crop = widget.crop;
      final size = constraints.biggest;
      final imageSize =
          widget.sourceSize ??
          Size(image.width.toDouble(), image.height.toDouble());
      final fitted = applyBoxFit(
        BoxFit.contain,
        imageSize,
        Size(math.max(1, size.width - 48), math.max(1, size.height - 48)),
      ).destination;
      final imageRect = Alignment.center.inscribe(fitted, Offset.zero & size);
      final selection = Rect.fromLTWH(
        imageRect.left + crop.left * fitted.width,
        imageRect.top + crop.top * fitted.height,
        crop.width * fitted.width,
        crop.height * fitted.height,
      );
      final handleSize = math.min(40.0, selection.shortestSide * .65);
      Offset normalize(Offset delta) =>
          Offset(delta.dx / fitted.width, delta.dy / fitted.height);
      return Stack(
        children: [
          Positioned.fromRect(
            rect: imageRect,
            child: RawImage(
              image: image,
              fit: BoxFit.fill,
              filterQuality: FilterQuality.medium,
            ),
          ),
          if (!widget.showOriginal) ...[
            Positioned.fill(
              child: IgnorePointer(
                child: CustomPaint(
                  painter: _CropOverlay(
                    imageRect,
                    selection,
                    Theme.of(context).colorScheme.primary,
                  ),
                ),
              ),
            ),
            if (widget.editable) ...[
              Positioned.fromRect(
                rect: selection,
                child: MouseRegion(
                  cursor: SystemMouseCursors.move,
                  child: GestureDetector(
                    key: const ValueKey('cover-crop-selection'),
                    behavior: HitTestBehavior.opaque,
                    dragStartBehavior: DragStartBehavior.down,
                    onPanStart: _startDrag,
                    onPanUpdate: (event) => widget.onChanged(
                      moveCoverCrop(
                        _dragCrop,
                        normalize(event.globalPosition - _dragStart),
                      ),
                    ),
                    child: const SizedBox.expand(),
                  ),
                ),
              ),
              for (final (fromLeft, fromTop) in [
                (true, true),
                (false, true),
                (true, false),
                (false, false),
              ])
                Positioned(
                  left:
                      (fromLeft ? selection.left : selection.right) -
                      handleSize / 2,
                  top:
                      (fromTop ? selection.top : selection.bottom) -
                      handleSize / 2,
                  width: handleSize,
                  height: handleSize,
                  child: Semantics(
                    label: switch ((fromTop, fromLeft)) {
                      (true, true) => tr('调整上左角'),
                      (true, false) => tr('调整上右角'),
                      (false, true) => tr('调整下左角'),
                      (false, false) => tr('调整下右角'),
                    },
                    child: MouseRegion(
                      cursor: fromLeft == fromTop
                          ? SystemMouseCursors.resizeUpLeftDownRight
                          : SystemMouseCursors.resizeUpRightDownLeft,
                      child: GestureDetector(
                        key: ValueKey('cover-crop-handle-$fromLeft-$fromTop'),
                        behavior: HitTestBehavior.opaque,
                        dragStartBehavior: DragStartBehavior.down,
                        onPanStart: _startDrag,
                        onPanUpdate: (event) => widget.onChanged(
                          resizeCoverCrop(
                            _dragCrop,
                            normalize(event.globalPosition - _dragStart),
                            fromLeft: fromLeft,
                            fromTop: fromTop,
                            imageSize: imageSize,
                            aspectRatio: widget.aspectRatio,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ],
        ],
      );
    },
  );
}

class _CropOverlay extends CustomPainter {
  const _CropOverlay(this.image, this.crop, this.color);
  final Rect image;
  final Rect crop;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final shade = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(image)
      ..addRect(crop);
    canvas.drawPath(shade, Paint()..color = Colors.black54);
    canvas.drawRect(
      crop,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
    final grid = Paint()
      ..color = Colors.white54
      ..strokeWidth = 1;
    for (var step = 1; step < 3; step++) {
      final x = crop.left + crop.width * step / 3;
      final y = crop.top + crop.height * step / 3;
      canvas.drawLine(Offset(x, crop.top), Offset(x, crop.bottom), grid);
      canvas.drawLine(Offset(crop.left, y), Offset(crop.right, y), grid);
    }
    for (final corner in [
      crop.topLeft,
      crop.topRight,
      crop.bottomLeft,
      crop.bottomRight,
    ]) {
      canvas.drawCircle(corner, 6, Paint()..color = color);
      canvas.drawCircle(corner, 3, Paint()..color = Colors.white);
    }
  }

  @override
  bool shouldRepaint(_CropOverlay oldDelegate) =>
      oldDelegate.image != image ||
      oldDelegate.crop != crop ||
      oldDelegate.color != color;
}
