import 'dart:async';

import 'package:flutter/material.dart';

import 'reader_page_curl.dart';
import 'reader_preferences.dart';

/// Keep one transition waiting for the full destination spread. A slow
/// source must not pin a captured frame or hide a loading/error indicator.
final class ReaderTurnReadiness {
  final _pending = <int>{};
  Timer? _timeout;

  bool get waiting => _pending.isNotEmpty;
  bool includesAny(Iterable<int> pages) => pages.any(_pending.contains);

  void start(Iterable<int> pages, VoidCallback onTimeout) {
    cancel();
    _pending.addAll(pages);
    if (!waiting) return;
    _timeout = Timer(const Duration(milliseconds: 500), () {
      cancel();
      onTimeout();
    });
  }

  /// Only the last outstanding page can start the animation, exactly once.
  bool ready(int page) {
    if (!_pending.remove(page) || waiting) return false;
    cancel();
    return true;
  }

  void cancel() {
    _timeout?.cancel();
    _timeout = null;
    _pending.clear();
  }
}

class ReaderPageTurnPreview extends StatelessWidget {
  const ReaderPageTurnPreview({
    super.key,
    required this.effect,
    required this.frame,
    required this.progress,
    required this.axis,
    required this.reverse,
  });

  final ReaderTurnEffect effect;
  final ReaderCurlFrame frame;
  final Animation<double> progress;
  final Axis axis;
  final bool reverse;

  @override
  Widget build(BuildContext context) => switch (effect) {
    ReaderTurnEffect.curl => ReaderPageCurl(
      key: const ValueKey('reader-page-curl'),
      outgoing: frame,
      progress: progress,
      axis: axis,
      reverse: reverse,
      paperColor: Theme.of(context).brightness == Brightness.dark
          ? const Color(0xffc9c7c2)
          : const Color(0xfffbfaf6),
    ),
    ReaderTurnEffect.fade => FadeTransition(
      key: const ValueKey('reader-drag-page-fade'),
      opacity: ReverseAnimation(progress),
      child: RepaintBoundary(
        child: CustomPaint(painter: _StaticPageFramePainter(frame)),
      ),
    ),
    ReaderTurnEffect.slide => RepaintBoundary(
      key: const ValueKey('reader-drag-page-slide'),
      child: CustomPaint(
        painter: _InteractivePageFramePainter(frame, progress, axis, reverse),
      ),
    ),
    ReaderTurnEffect.none => const SizedBox.shrink(),
  };
}

class _StaticPageFramePainter extends CustomPainter {
  const _StaticPageFramePainter(this.frame);

  final ReaderCurlFrame frame;

  @override
  void paint(Canvas canvas, Size size) {
    if (frame.isDisposed || frame.size.isEmpty) return;
    canvas.drawPicture(frame.picture);
  }

  @override
  bool shouldRepaint(_StaticPageFramePainter oldDelegate) =>
      frame != oldDelegate.frame;
}

class _InteractivePageFramePainter extends CustomPainter {
  _InteractivePageFramePainter(
    this.frame,
    this.progress,
    this.axis,
    this.reverse,
  ) : super(repaint: progress);

  final ReaderCurlFrame frame;
  final Animation<double> progress;
  final Axis axis;
  final bool reverse;

  @override
  void paint(Canvas canvas, Size size) {
    if (frame.isDisposed || frame.size.isEmpty) return;
    final t = progress.value.clamp(0.0, 1.0);
    if (t >= 1) return;
    final direction = reverse ? -1.0 : 1.0;
    final offset = axis == Axis.horizontal
        ? Offset(-direction * size.width * t, 0)
        : Offset(0, -direction * size.height * t);
    canvas.save();
    canvas.translate(offset.dx, offset.dy);
    canvas.drawPicture(frame.picture);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_InteractivePageFramePainter oldDelegate) =>
      frame != oldDelegate.frame ||
      progress != oldDelegate.progress ||
      axis != oldDelegate.axis ||
      reverse != oldDelegate.reverse;
}
