import 'package:flutter/widgets.dart';

import 'reader_page_curl.dart';

/// Slides the departing decoded half-page out while the current viewport enters.
///
/// The child remains mounted in the same place when the turn finishes. Moving
/// it only changes paint offsets; the outgoing picture shares existing images
/// and never captures pixels or reads the document a second time.
class ReaderPageSlide extends StatelessWidget {
  const ReaderPageSlide({
    super.key,
    required this.child,
    required this.outgoing,
    required this.outgoingBounds,
    required this.progress,
    required this.axis,
    required this.reverse,
  });

  final Widget child;
  final ReaderCurlFrame? outgoing;
  final Rect outgoingBounds;
  final Animation<double> progress;
  final Axis axis;
  final bool reverse;

  @override
  Widget build(BuildContext context) {
    final direction = reverse ? -1.0 : 1.0;
    final offset = axis == Axis.horizontal
        ? Offset(direction, 0)
        : Offset(0, direction);
    return ClipRect(
      child: Stack(
        fit: StackFit.expand,
        children: [
          SlideTransition(
            position: outgoing == null
                ? const AlwaysStoppedAnimation(Offset.zero)
                : progress.drive(Tween(begin: offset, end: Offset.zero)),
            child: child,
          ),
          if (outgoing case final frame?)
            IgnorePointer(
              child: ExcludeSemantics(
                child: RepaintBoundary(
                  child: CustomPaint(
                    painter: _OutgoingPagePainter(
                      frame,
                      outgoingBounds,
                      progress,
                      offset,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _OutgoingPagePainter extends CustomPainter {
  _OutgoingPagePainter(this.frame, this.bounds, this.progress, this.direction)
    : super(repaint: progress);

  final ReaderCurlFrame frame;
  final Rect bounds;
  final Animation<double> progress;
  final Offset direction;

  @override
  void paint(Canvas canvas, Size size) {
    if (frame.isDisposed || frame.size.isEmpty || bounds.isEmpty) return;
    final t = progress.value.clamp(0.0, 1.0);
    if (t >= 1) return;
    canvas.save();
    canvas.translate(
      bounds.left - direction.dx * size.width * t,
      bounds.top - direction.dy * size.height * t,
    );
    canvas.scale(
      bounds.width / frame.size.width,
      bounds.height / frame.size.height,
    );
    canvas.drawPicture(frame.picture);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_OutgoingPagePainter oldDelegate) =>
      frame != oldDelegate.frame ||
      bounds != oldDelegate.bounds ||
      progress != oldDelegate.progress ||
      direction != oldDelegate.direction;
}
