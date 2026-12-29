import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';

import 'reader_line_enhancement.dart';
import 'reader_page_rotation.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

enum ReaderGutterMode {
  off,
  automatic,
  manual;

  String get label => switch (this) {
    off => trToggle(false),
    automatic => tr('自动识别'),
    manual => tr('手动标注'),
  };
}

/// The last retained position on the left and the first on the right, each
/// relative to its own oriented source page.
@immutable
class ReaderGutterBounds {
  const ReaderGutterBounds(this.left, this.right);

  final double left, right;

  List<double> toJson() => [left, right];

  static ReaderGutterBounds? tryFromJson(Object? value) {
    if (value is! List || value.length != 2) return null;
    final left = value[0];
    final right = value[1];
    if (left is! num ||
        right is! num ||
        !(left >= 0 && left <= 1 && right >= 0 && right <= 1)) {
      return null;
    }
    return ReaderGutterBounds(left.toDouble(), right.toDouble());
  }

  ReaderGutterBounds forSpread({required bool paired}) => paired
      ? ReaderGutterBounds(left.clamp(.65, 1), right.clamp(0, .35))
      : ReaderGutterBounds(
          left.clamp(.2, .8),
          right.clamp(left.clamp(.2, .8), .8),
        );
}

/// Horizontal slices of an oriented page, packed together at the same scale.
/// ReaderPageRotation maps the resulting coordinates back to the source image.
@immutable
class ReaderPageCrop {
  const ReaderPageCrop(this.start, this.end, {this.gutter})
    : assert(end > start);

  final double start, end;
  final ReaderGutterBounds? gutter;

  static ReaderPageCrop removing(
    ReaderGutterBounds band, {
    double start = 0,
    double end = 1,
  }) {
    if (band.left >= band.right || band.right <= start || band.left >= end) {
      return ReaderPageCrop(start, end);
    }
    if (band.left <= start) return ReaderPageCrop(band.right, end);
    if (band.right >= end) return ReaderPageCrop(start, band.left);
    return ReaderPageCrop(start, end, gutter: band);
  }

  double get width => end - start - _removed;
  double get _removed =>
      gutter == null ? 0 : math.max(0, gutter!.right - gutter!.left);

  double sourceX(double displayX, {bool preferRight = true}) {
    final position = start + width * displayX;
    final gap = gutter;
    if (gap == null ||
        (preferRight ? position < gap.left : position <= gap.left)) {
      return position;
    }
    return position + _removed;
  }

  double displayX(double sourceX) {
    final gap = gutter;
    final removedBefore = gap == null
        ? 0.0
        : (sourceX - gap.left).clamp(0.0, _removed);
    return ((sourceX - removedBefore - start) / width).clamp(0, 1);
  }

  NormalizedRect? displayRegion(NormalizedRect region) {
    final left = displayX(region.left);
    final right = displayX(region.right);
    if (left >= right) return null;
    return NormalizedRect(left, region.top, right, region.bottom);
  }

  NormalizedRect sourceRegion(NormalizedRect region) => NormalizedRect(
    sourceX(region.left),
    region.top,
    sourceX(region.right, preferRight: false),
    region.bottom,
  );

  @override
  bool operator ==(Object other) =>
      other is ReaderPageCrop &&
      other.start == start &&
      other.end == end &&
      other.gutter?.left == gutter?.left &&
      other.gutter?.right == gutter?.right;

  @override
  int get hashCode => Object.hash(start, end, gutter?.left, gutter?.right);
}

class ReaderCropPainter extends CustomPainter {
  const ReaderCropPainter({
    required this.image,
    required this.rotation,
    required this.crop,
    this.colorFilter,
    this.linePainter,
    this.lineEnhancement = ReaderLineEnhancement.off,
  });

  final ui.Image image;
  final ReaderPageRotation rotation;
  final ReaderPageCrop crop;
  final ColorFilter? colorFilter;
  final ReaderLinePainter? linePainter;
  final ReaderLineEnhancement lineEnhancement;

  @override
  void paint(Canvas canvas, Size size) {
    final turns = rotation.quarterTurns;
    final width = (turns.isOdd ? image.height : image.width).toDouble();
    final height = (turns.isOdd ? image.width : image.height).toDouble();
    final paint = Paint()
      ..filterQuality = FilterQuality.medium
      ..colorFilter = colorFilter;
    canvas.save();
    canvas.scale(size.width / (width * crop.width), size.height / height);
    final band = crop.gutter;
    if (band == null || band.left == band.right) {
      _drawSlice(canvas, paint, width, height, crop.start, crop.end, 0);
    } else {
      _drawSlice(canvas, paint, width, height, crop.start, band.left, 0);
      _drawSlice(
        canvas,
        paint,
        width,
        height,
        band.right,
        crop.end,
        (band.left - crop.start) * width,
      );
    }
    canvas.restore();
  }

  void _drawSlice(
    Canvas canvas,
    Paint paint,
    double width,
    double height,
    double start,
    double end,
    double x,
  ) {
    if (start >= end) return;
    canvas.save();
    canvas.clipRect(Rect.fromLTWH(x, 0, width * (end - start), height));
    canvas.translate(x - start * width, 0);
    switch (rotation.quarterTurns) {
      case 1:
        canvas.translate(image.height.toDouble(), 0);
        canvas.rotate(math.pi / 2);
      case 2:
        canvas.translate(image.width.toDouble(), image.height.toDouble());
        canvas.rotate(math.pi);
      case 3:
        canvas.translate(0, image.width.toDouble());
        canvas.rotate(-math.pi / 2);
    }
    final painter = linePainter;
    if (painter == null || lineEnhancement == ReaderLineEnhancement.off) {
      canvas.drawImage(image, Offset.zero, paint);
    } else {
      final source = rotation.toSourceRect(NormalizedRect(start, 0, end, 1));
      final w = image.width.toDouble();
      final h = image.height.toDouble();
      final slice = Rect.fromLTRB(
        source.left * w,
        source.top * h,
        source.right * w,
        source.bottom * h,
      );
      painter.paint(
        canvas: canvas,
        image: image,
        source: slice,
        destination: slice,
        colorFilter: colorFilter,
        enhancement: lineEnhancement,
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(ReaderCropPainter oldDelegate) =>
      oldDelegate.image != image ||
      oldDelegate.crop != crop ||
      oldDelegate.colorFilter != colorFilter ||
      oldDelegate.linePainter != linePainter ||
      oldDelegate.lineEnhancement != lineEnhancement ||
      oldDelegate.rotation.quarterTurns != rotation.quarterTurns;
}

/// Detect only narrow, almost entirely white vertical runs. Work on a small
/// decoded preview and require artwork immediately beyond a candidate run.
class ReaderGutterDetector {
  const ReaderGutterDetector(this.pixels, this.width, this.height, this.turns);

  final ByteData pixels;
  final int width, height, turns;
  int get columns => turns.isOdd ? height : width;
  int get rows => turns.isOdd ? width : height;

  bool _whiteColumn(int column) {
    var nearWhite = 0;
    for (var row = 0; row < rows; row++) {
      final (x, y) = switch (turns) {
        1 => (row, height - 1 - column),
        2 => (width - 1 - column, height - 1 - row),
        3 => (width - 1 - row, column),
        _ => (column, row),
      };
      final offset = (y * width + x) * 4;
      final r = pixels.getUint8(offset);
      final g = pixels.getUint8(offset + 1);
      final b = pixels.getUint8(offset + 2);
      final lowest = math.min(r, math.min(g, b));
      if (pixels.getUint8(offset + 3) < 250 || lowest < 225) return false;
      if (lowest < 244 || math.max(r, math.max(g, b)) - lowest > 10) {
        if (++nearWhite > rows ~/ 200) return false;
      }
    }
    return true;
  }

  double innerMargin({required bool fromLeft}) {
    if (columns < 16 || rows < 16) return 0;
    final limit = (columns * .12).floor();
    var count = 0;
    while (count <= limit &&
        _whiteColumn(fromLeft ? count : columns - 1 - count)) {
      count++;
    }
    return count >= 2 && count <= limit ? count / columns : 0;
  }

  ReaderGutterBounds? centerBand() {
    if (columns < rows * 1.15 || rows < 16) return null;
    final middle = columns ~/ 2;
    final search = (columns * .025).ceil();
    int? seed;
    for (var distance = 0; distance <= search; distance++) {
      if (_whiteColumn(middle - distance)) {
        seed = middle - distance;
        break;
      }
      if (distance > 0 && _whiteColumn(middle + distance)) {
        seed = middle + distance;
        break;
      }
    }
    if (seed == null) return null;
    final limit = (columns * .12).floor();
    var left = seed;
    var right = seed + 1;
    while (right - left <= limit && _whiteColumn(left - 1)) {
      left--;
    }
    while (right - left <= limit && _whiteColumn(right)) {
      right++;
    }
    // Two-pane display (including wide split mode) needs a boundary for
    // each half. If artwork occupies the exact center, keep both guides on
    // the detected band and let the projection split at its midpoint.
    return right - left >= 2 && right - left <= limit
        ? ReaderGutterBounds(left / columns, right / columns)
        : null;
  }
}
