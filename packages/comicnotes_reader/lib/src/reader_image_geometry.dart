import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:flutter/rendering.dart';

import 'reader_gutter.dart';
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
