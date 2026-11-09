import 'dart:math' as math;

import 'package:comicnotes_annotations/comicnotes_annotations.dart';

/// A page-local display adjustment. Annotation coordinates remain on the
/// unrotated source; the aspect ratio lets restored spreads be laid out before
/// decoding the page again.
class ReaderPageRotation {
  const ReaderPageRotation({
    required this.quarterTurns,
    required this.sourceAspectRatio,
  }) : assert(quarterTurns >= 0 && quarterTurns < 4),
       assert(sourceAspectRatio > 0);

  final int quarterTurns;
  final double sourceAspectRatio;

  double get aspectRatio =>
      quarterTurns.isOdd ? 1 / sourceAspectRatio : sourceAspectRatio;
  bool get isWide => aspectRatio > 1;

  NormalizedPoint toDisplayPoint(NormalizedPoint point) =>
      _turnPoint(point, quarterTurns);
  NormalizedPoint toSourcePoint(NormalizedPoint point) =>
      _turnPoint(point, (4 - quarterTurns) % 4);

  NormalizedRect toDisplayRect(NormalizedRect region) =>
      _turnRect(region, quarterTurns);
  NormalizedRect toSourceRect(NormalizedRect region) =>
      _turnRect(region, (4 - quarterTurns) % 4);

  Map<String, Object> toJson() => {
    'quarterTurns': quarterTurns,
    'sourceAspectRatio': sourceAspectRatio,
  };

  static ReaderPageRotation? tryFromJson(Object? value) {
    if (value is! Map) return null;
    final turns = value['quarterTurns'];
    final ratio = value['sourceAspectRatio'];
    if (turns is! int ||
        turns < 0 ||
        turns > 3 ||
        ratio is! num ||
        !ratio.isFinite ||
        ratio <= 0) {
      return null;
    }
    return ReaderPageRotation(
      quarterTurns: turns,
      sourceAspectRatio: ratio.toDouble(),
    );
  }

  static NormalizedPoint _turnPoint(NormalizedPoint point, int turns) =>
      switch (turns) {
        1 => NormalizedPoint(1 - point.y, point.x),
        2 => NormalizedPoint(1 - point.x, 1 - point.y),
        3 => NormalizedPoint(point.y, 1 - point.x),
        _ => point,
      };

  static NormalizedRect _turnRect(NormalizedRect region, int turns) {
    if (turns == 0) return region;
    final first = _turnPoint(NormalizedPoint(region.left, region.top), turns);
    final last = _turnPoint(
      NormalizedPoint(region.right, region.bottom),
      turns,
    );
    return NormalizedRect(
      math.min(first.x, last.x),
      math.min(first.y, last.y),
      math.max(first.x, last.x),
      math.max(first.y, last.y),
    );
  }
}
