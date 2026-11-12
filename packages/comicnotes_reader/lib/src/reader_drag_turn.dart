import 'package:flutter/widgets.dart';

/// Small, deterministic gesture policy shared by mouse and touch drags.
/// Taps still use their existing zones; a drag may start in the page's centre.
class ReaderDragTurn {
  const ReaderDragTurn._();
  static const slop = 8.0;

  static double primary(Offset offset, Axis axis) =>
      axis == Axis.horizontal ? offset.dx : offset.dy;

  static bool followsAxis(Offset offset, Axis axis) {
    final main = primary(offset, axis).abs();
    final cross = primary(
      offset,
      axis == Axis.horizontal ? Axis.vertical : Axis.horizontal,
    ).abs();
    return main >= slop && main >= cross * 1.15;
  }

  static bool forward(
    double distance, {
    required Axis axis,
    required bool rightToLeft,
  }) => axis == Axis.vertical
      ? distance < 0
      : (rightToLeft ? distance > 0 : distance < 0);

  static bool reverseCurl(
    bool forward, {
    required Axis axis,
    required bool rightToLeft,
  }) => axis == Axis.vertical ? !forward : forward == rightToLeft;

  static double progress(double distance, double extent) =>
      extent <= 0 ? 0 : (distance.abs() / (extent * .78)).clamp(0.0, .92);

  static bool shouldCommit({
    required double distance,
    required double progress,
    required double velocity,
    required bool forward,
    required Axis axis,
    required bool rightToLeft,
  }) {
    // A drag returned to its origin must cancel, even after a large excursion.
    if (distance.abs() < slop || progress <= 0) return false;
    return distance.abs() >= 120 ||
        progress >= .16 ||
        (ReaderDragTurn.forward(
                  velocity,
                  axis: axis,
                  rightToLeft: rightToLeft,
                ) ==
                forward &&
            velocity.abs() >= 260);
  }
}
