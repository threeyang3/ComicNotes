import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:flutter/rendering.dart';

import 'reader_page_rotation.dart';

/// Maps between window coordinates and the normalized source of a painted page.
final class ReaderImageGeometry {
  const ReaderImageGeometry._(
    this._box,
    this.source,
    this.destination, {
    ReaderPageRotation? rotation,
  }) : _rotation = rotation;

  final RenderBox _box;

  /// The visible region in normalized coordinates of the oriented image.
  final Rect source;

  /// The painted rectangle in the render box's local coordinates.
  final Rect destination;
  final ReaderPageRotation? _rotation;

  static ReaderImageGeometry? fromRenderObject(
    RenderObject? box, {
    ({int half, ReaderPageRotation rotation})? split,
  }) {
    if (box is! RenderBox ||
        !box.attached ||
        !box.hasSize ||
        box.size.isEmpty) {
      return null;
    }
    if (split != null) {
      return ReaderImageGeometry._(
        box,
        Rect.fromLTWH(split.half / 2, 0, .5, 1),
        Offset.zero & box.size,
        rotation: split.rotation,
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
    final width = destination.width / source.width;
    final height = destination.height / source.height;
    return MatrixUtils.transformRect(
      _box.getTransformTo(null),
      Rect.fromLTWH(
        destination.left - source.left * width,
        destination.top - source.top * height,
        width,
        height,
      ),
    );
  }

  NormalizedRect? sourceRegionFor(Rect global) {
    final first = pointAt(global.topLeft);
    final last = pointAt(global.bottomRight);
    return NormalizedRect.between(
      NormalizedPoint(first.dx, first.dy),
      NormalizedPoint(last.dx, last.dy),
    );
  }

  Offset pointAt(Offset global) {
    final local = _box.globalToLocal(global);
    final display = NormalizedPoint(
      source.left +
          source.width *
              ((local.dx - destination.left) / destination.width).clamp(
                0.0,
                1.0,
              ),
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
                ((display.x - source.left) / source.width).clamp(0.0, 1.0),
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
