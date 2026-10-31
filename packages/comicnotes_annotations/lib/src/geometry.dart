import 'dart:math' as math;

class NormalizedPoint {
  const NormalizedPoint(this.x, this.y);

  final double x;
  final double y;
}

class NormalizedRect {
  NormalizedRect(this.left, this.top, this.right, this.bottom) {
    final values = [left, top, right, bottom];
    if (!values.every((value) => value.isFinite) ||
        left < 0 ||
        top < 0 ||
        right > 1 ||
        bottom > 1 ||
        left >= right ||
        top >= bottom) {
      throw ArgumentError(
        'Annotation rectangles must be non-empty and normalized',
      );
    }
  }

  final double left;
  final double top;
  final double right;
  final double bottom;

  @override
  bool operator ==(Object other) =>
      other is NormalizedRect &&
      other.left == left &&
      other.top == top &&
      other.right == right &&
      other.bottom == bottom;

  @override
  int get hashCode => Object.hash(left, top, right, bottom);

  static NormalizedRect? between(NormalizedPoint start, NormalizedPoint end) {
    final left = math.min(start.x, end.x).clamp(0.0, 1.0);
    final top = math.min(start.y, end.y).clamp(0.0, 1.0);
    final right = math.max(start.x, end.x).clamp(0.0, 1.0);
    final bottom = math.max(start.y, end.y).clamp(0.0, 1.0);
    return left < right && top < bottom
        ? NormalizedRect(left, top, right, bottom)
        : null;
  }

  Map<String, double> toJson() => {
    'left': left,
    'top': top,
    'right': right,
    'bottom': bottom,
  };

  factory NormalizedRect.fromJson(Map<String, Object?> json) => NormalizedRect(
    (json['left'] as num).toDouble(),
    (json['top'] as num).toDouble(),
    (json['right'] as num).toDouble(),
    (json['bottom'] as num).toDouble(),
  );
}
