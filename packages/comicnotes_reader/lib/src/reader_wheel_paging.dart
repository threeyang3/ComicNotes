import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

/// Converts mouse wheel deltas into a single page turn per wheel burst.
class ReaderWheelPaging {
  static const _idleInterval = Duration(milliseconds: 140);
  static const _distance = 32.0;

  Duration? _lastEvent;
  double _delta = 0;
  bool _turned = false;

  void reset() {
    _lastEvent = null;
    _delta = 0;
    _turned = false;
  }

  bool? add(
    PointerScrollEvent event, {
    required Axis axis,
    required bool rightToLeft,
  }) {
    final Offset(dx: x, dy: y) = event.scrollDelta;
    final delta = axis == Axis.horizontal && x.abs() > y.abs()
        ? (rightToLeft ? -x : x)
        : y;
    if (delta == 0) return null;

    final previous = _lastEvent;
    if (previous == null ||
        event.timeStamp - previous >= _idleInterval ||
        event.timeStamp < previous) {
      reset();
    }
    _lastEvent = event.timeStamp;
    if (_turned) return null;
    if (_delta.sign != delta.sign) _delta = 0;
    _delta += delta;
    if (_delta.abs() < _distance) return null;
    _turned = true;
    return _delta > 0;
  }
}

enum ReaderWheelTarget { viewer, page, translation }

/// Suppresses InteractiveViewer's direct scale updates while turning a page
/// or scrolling a translation bubble.
/// The viewport brackets the signal using listeners inside and outside it.
class ReaderWheelTransformationController extends TransformationController {
  ReaderWheelTarget wheelTarget = ReaderWheelTarget.viewer;

  @override
  set value(Matrix4 matrix) {
    if (wheelTarget == ReaderWheelTarget.viewer) super.value = matrix;
  }
}
