import 'dart:ui' as ui;

import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart'
    show BuildContext, GlobalKey, SingleChildRenderObjectWidget;

import 'reader_gutter.dart';
import 'reader_line_enhancement.dart';
import 'reader_page_rotation.dart';

/// Maps between window coordinates and the normalized source of a painted page.
final class ReaderImageGeometry {
  const ReaderImageGeometry._(
    this._box,
    this.source,
    this.destination, {
    ReaderPageRotation? rotation,
    ReaderPageCrop? crop,
  }) : _rotation = rotation,
       _crop = crop;

  final RenderBox _box;

  /// The visible region in normalized coordinates before mapping the crop.
  final Rect source;

  /// The painted rectangle in the render box's local coordinates.
  final Rect destination;
  final ReaderPageRotation? _rotation;
  final ReaderPageCrop? _crop;

  static ReaderImageGeometry? fromRenderObject(
    RenderObject? box, {
    ReaderCropPainter? crop,
  }) {
    if (box is! RenderBox ||
        !box.attached ||
        !box.hasSize ||
        box.size.isEmpty) {
      return null;
    }
    if (crop != null) {
      return ReaderImageGeometry._(
        box,
        const Rect.fromLTWH(0, 0, 1, 1),
        Offset.zero & box.size,
        rotation: crop.rotation,
        crop: crop.crop,
      );
    }
    if (box is! RenderImage || box.image == null) return null;
    final image = box.image!;
    final size = Size(image.width / box.scale, image.height / box.scale);
    final fitted = applyBoxFit(box.fit ?? BoxFit.scaleDown, size, box.size);
    final alignment = box.alignment.resolve(box.textDirection);
    final source = alignment.inscribe(fitted.source, Offset.zero & size);
    return ReaderImageGeometry._(
      box,
      Rect.fromLTWH(
        source.left / size.width,
        source.top / size.height,
        source.width / size.width,
        source.height / size.height,
      ),
      alignment.inscribe(fitted.destination, Offset.zero & box.size),
    );
  }

  Rect get globalBounds => Rect.fromPoints(
    _box.localToGlobal(destination.topLeft),
    _box.localToGlobal(destination.bottomRight),
  );

  bool containsGlobal(Offset point) =>
      destination.contains(_box.globalToLocal(point));

  /// Draws only the fitted source pixels, in the keyed image's coordinate space.
  bool paintEnhanced(
    Canvas canvas,
    ReaderLinePainter? linePainter, {
    required ui.Image image,
    required ReaderLineEnhancement lineEnhancement,
    ReaderCropPainter? crop,
    ColorFilter? tone,
  }) {
    final box = _box;
    if (crop != null) {
      ReaderCropPainter(
        image: image,
        rotation: crop.rotation,
        crop: crop.crop,
        colorFilter: tone,
        linePainter: linePainter,
        lineEnhancement: lineEnhancement,
      ).paint(canvas, box.size);
      return true;
    }
    // Material's accessibility inversion belongs to the original RenderImage.
    if (box is! RenderImage || box.invertColors || destination.isEmpty) {
      return false;
    }
    final pixels = Rect.fromLTRB(
      source.left * image.width,
      source.top * image.height,
      source.right * image.width,
      source.bottom * image.height,
    );
    if (linePainter == null) {
      canvas.drawImageRect(
        image,
        pixels,
        destination,
        Paint()
          ..colorFilter = tone
          ..filterQuality = FilterQuality.medium,
      );
    } else {
      linePainter.paint(
        canvas: canvas,
        image: image,
        source: pixels,
        destination: destination,
        colorFilter: tone,
        enhancement: lineEnhancement,
      );
    }
    return true;
  }

  Rect get fullGlobalBounds {
    final width = destination.width / (_crop?.width ?? source.width);
    final height = destination.height / source.height;
    return MatrixUtils.transformRect(
      _box.getTransformTo(null),
      Rect.fromLTWH(
        destination.left - (_crop?.start ?? source.left) * width,
        destination.top - source.top * height,
        width,
        height,
      ),
    );
  }

  NormalizedRect? sourceRegionFor(Rect global) {
    final first = pointAt(global.topLeft);
    final last = pointAt(global.bottomRight, preferRight: false);
    return NormalizedRect.between(
      NormalizedPoint(first.dx, first.dy),
      NormalizedPoint(last.dx, last.dy),
    );
  }

  Offset pointAt(Offset global, {bool preferRight = true}) {
    final local = _box.globalToLocal(global);
    final x = ((local.dx - destination.left) / destination.width).clamp(
      0.0,
      1.0,
    );
    final display = NormalizedPoint(
      _crop?.sourceX(x, preferRight: preferRight) ??
          source.left + source.width * x,
      source.top +
          source.height *
              ((local.dy - destination.top) / destination.height).clamp(
                0.0,
                1.0,
              ),
    );
    final sourcePoint = _rotation?.toSourcePoint(display) ?? display;
    return Offset(sourcePoint.x, sourcePoint.y);
  }

  Offset globalAt(Offset point) {
    final sourcePoint = NormalizedPoint(point.dx, point.dy);
    final display = _rotation?.toDisplayPoint(sourcePoint) ?? sourcePoint;
    return _box.localToGlobal(
      Offset(
        destination.left +
            destination.width *
                (_crop?.displayX(display.x) ??
                    ((display.x - source.left) / source.width).clamp(0.0, 1.0)),
        destination.top +
            destination.height *
                ((display.y - source.top) / source.height).clamp(0.0, 1.0),
      ),
    );
  }
}

/// Draws the fitted page matte and optional display enhancement without
/// changing the original image's layout, key, or capture geometry.
class ReaderPageMatte extends SingleChildRenderObjectWidget {
  const ReaderPageMatte({
    required this.imageKey,
    required this.color,
    required super.child,
    this.linePainter,
    this.lineEnhancement = ReaderLineEnhancement.off,
    this.superResolvedImage,
    this.tone,
  });

  final GlobalKey imageKey;
  final Color? color;
  final ReaderLinePainter? linePainter;
  final ReaderLineEnhancement lineEnhancement;
  final ui.Image? superResolvedImage;
  final ColorFilter? tone;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderReaderPageMatte(
        imageKey,
        color,
        linePainter,
        lineEnhancement,
        superResolvedImage,
        tone,
      );

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderReaderPageMatte renderObject,
  ) => renderObject.update(
    imageKey,
    color,
    linePainter,
    lineEnhancement,
    superResolvedImage,
    tone,
  );
}

class _RenderReaderPageMatte extends RenderProxyBox {
  _RenderReaderPageMatte(
    this._imageKey,
    this._color,
    this._linePainter,
    this._lineEnhancement,
    ui.Image? superResolvedImage,
    this._tone,
  ) : _superResolvedImage = superResolvedImage?.clone();

  GlobalKey _imageKey;
  Color? _color;
  ReaderLinePainter? _linePainter;
  ReaderLineEnhancement _lineEnhancement;
  ui.Image? _superResolvedImage;
  ColorFilter? _tone;

  void update(
    GlobalKey imageKey,
    Color? color,
    ReaderLinePainter? linePainter,
    ReaderLineEnhancement lineEnhancement,
    ui.Image? superResolvedImage,
    ColorFilter? tone,
  ) {
    final previous = _superResolvedImage;
    final sameImage = previous == null
        ? superResolvedImage == null
        : superResolvedImage != null && previous.isCloneOf(superResolvedImage);
    if (_imageKey == imageKey &&
        _color == color &&
        _linePainter == linePainter &&
        _lineEnhancement == lineEnhancement &&
        sameImage &&
        _tone == tone) {
      return;
    }
    _imageKey = imageKey;
    _color = color;
    _linePainter = linePainter;
    _lineEnhancement = lineEnhancement;
    if (!sameImage) {
      _superResolvedImage = superResolvedImage?.clone();
      previous?.dispose();
    }
    _tone = tone;
    markNeedsPaint();
  }

  @override
  void dispose() {
    _superResolvedImage?.dispose();
    super.dispose();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final linePainter = _linePainter;
    final color = _color;
    final superResolved = _superResolvedImage;
    if (color == null && linePainter == null && superResolved == null) {
      super.paint(context, offset);
      return;
    }
    final imageBox = _imageKey.currentContext?.findRenderObject();
    final painter = imageBox is RenderCustomPaint ? imageBox.painter : null;
    final crop = painter is ReaderCropPainter ? painter : null;
    final geometry = ReaderImageGeometry.fromRenderObject(imageBox, crop: crop);
    if (geometry != null) {
      final transform = geometry._box.getTransformTo(this);
      final canvas = context.canvas;
      if (color != null) {
        final paper = MatrixUtils.transformRect(
          transform,
          geometry.destination,
        );
        if (paper.isFinite && !paper.isEmpty) {
          canvas.drawRect(paper.shift(offset), Paint()..color = color);
        }
      }
      final image =
          superResolved ??
          (imageBox is RenderImage ? imageBox.image : crop?.image);
      if ((linePainter != null || superResolved != null) && image != null) {
        canvas.save();
        canvas.translate(offset.dx, offset.dy);
        canvas.transform(transform.storage);
        final painted = geometry.paintEnhanced(
          canvas,
          superResolved == null ? linePainter : null,
          image: image,
          lineEnhancement: _lineEnhancement,
          crop: crop,
          tone: _tone,
        );
        canvas.restore();
        if (painted) return;
      }
    }
    super.paint(context, offset);
  }
}

/// Maps a normalized selection into window coordinates and clips it to the reader.
Rect readerSelectionBounds(
  NormalizedRect selection, {
  required RenderBox box,
  required RenderBox viewport,
}) {
  final local = Rect.fromLTRB(
    selection.left * box.size.width,
    selection.top * box.size.height,
    selection.right * box.size.width,
    selection.bottom * box.size.height,
  );
  return MatrixUtils.transformRect(box.getTransformTo(null), local).intersect(
    MatrixUtils.transformRect(
      viewport.getTransformTo(null),
      Offset.zero & viewport.size,
    ),
  );
}
