import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

/// A short-lived drawing of an already decoded reading viewport.
///
/// The caller records the page geometry in [picture] and supplies cloned image
/// handles in [images]. Cloning a ui.Image retains the same decoded surface; it
/// does not decode the source again or allocate a screenshot of the viewport.
/// Remove the animation from the tree before disposing its frame.
class ReaderCurlFrame {
  ReaderCurlFrame({
    required this.picture,
    required this.size,
    List<ui.Image> images = const [],
    List<int> sourcePages = const [],
  }) : images = List.unmodifiable(images),
       sourcePages = List.unmodifiable(sourcePages);

  final ui.Picture picture;
  final Size size;
  final List<ui.Image> images;

  /// Captured before preview navigation. Both front and mirrored verso use
  /// this immutable outgoing drawing, never the current/incoming page.
  final List<int> sourcePages;
  bool _disposed = false;

  bool get isDisposed => _disposed;

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    picture.dispose();
    for (final image in images) {
      image.dispose();
    }
  }
}

/// A curled sheet above the next page, which is already laid out underneath.
///
/// Only the painter listens to [progress], so animation frames do not rebuild
/// the reader, relayout pages or request images. The old picture is drawn at
/// most twice: once for the front and once, reflected, through the curved back.
/// The remaining work is a fixed number of paths and small gradients. There
/// are no screenshots, offscreen saveLayers, blur filters or custom shaders.
class ReaderPageCurl extends StatelessWidget {
  const ReaderPageCurl({
    super.key,
    required this.outgoing,
    required this.progress,
    required this.paperColor,
    this.axis = Axis.horizontal,
    this.reverse = false,
  });

  final ReaderCurlFrame outgoing;
  final Animation<double> progress;
  final Axis axis;

  /// False peels from right to left (bottom to top for a vertical turn).
  final bool reverse;
  final Color paperColor;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: ExcludeSemantics(
      child: RepaintBoundary(
        child: CustomPaint(
          painter: _PageCurlPainter(
            outgoing: outgoing,
            progress: progress,
            axis: axis,
            reverse: reverse,
            paperColor: paperColor,
          ),
          child: const SizedBox.expand(),
        ),
      ),
    ),
  );
}

class _PageCurlPainter extends CustomPainter {
  _PageCurlPainter({
    required this.outgoing,
    required this.progress,
    required this.axis,
    required this.reverse,
    required this.paperColor,
  }) : super(repaint: progress);

  final ReaderCurlFrame outgoing;
  final Animation<double> progress;
  final Axis axis;
  final bool reverse;
  final Color paperColor;

  static final _transpose = Float64List.fromList([
    0,
    1,
    0,
    0,
    1,
    0,
    0,
    0,
    0,
    0,
    1,
    0,
    0,
    0,
    0,
    1,
  ]);

  @override
  void paint(Canvas canvas, Size size) {
    if (outgoing.isDisposed || size.isEmpty || outgoing.size.isEmpty) return;
    final t = progress.value.clamp(0.0, 1.0);
    if (t >= 1) return;
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    if (t <= 0) {
      _drawOriginal(canvas, size);
      canvas.restore();
      return;
    }

    // All geometry is calculated as a right-to-left turn. Transposition and
    // reflection change the fold direction without flipping the page's text.
    final vertical = axis == Axis.vertical;
    final width = vertical ? size.height : size.width;
    final height = vertical ? size.width : size.height;
    if (vertical) canvas.transform(_transpose);
    if (reverse) {
      canvas.translate(width, 0);
      canvas.scale(-1, 1);
    }

    final lift = math.sin(math.pi * t);
    final edge = width * (1 - t);
    final slant = width * .075 * lift;
    final bow = width * .025 * lift;
    final fold = width * .27 * lift;
    final top = edge + slant;
    final control = edge + 2 * bow;
    final bottom = edge - slant;
    final backTop = top - fold * .56;
    final backControl = control - fold * .78;
    final backBottom = bottom - fold;

    Path band(
      double outerTop,
      double outerControl,
      double outerBottom,
      double innerTop,
      double innerControl,
      double innerBottom,
    ) => Path()
      ..moveTo(outerTop, 0)
      ..quadraticBezierTo(outerControl, height / 2, outerBottom, height)
      ..lineTo(innerBottom, height)
      ..quadraticBezierTo(innerControl, height / 2, innerTop, 0)
      ..close();

    // A tapered contact shadow moves with the lifted sheet. A gradient clipped
    // to its curved outline stays soft without blur or an offscreen saveLayer.
    final shadowDepth = width * .050 * lift;
    final shadowBounds = Rect.fromLTRB(bottom, 0, top + shadowDepth, height);
    canvas.drawPath(
      band(
        top + shadowDepth,
        control + shadowDepth,
        bottom + shadowDepth,
        top,
        control,
        bottom,
      ),
      Paint()
        ..shader = LinearGradient(
          colors: [
            const Color(0xff000000).withValues(alpha: .22 * lift),
            const Color(0xff000000).withValues(alpha: .08 * lift),
            const Color(0xff000000).withValues(alpha: 0),
          ],
          stops: const [0, .35, 1],
        ).createShader(shadowBounds),
    );

    final front = Path()
      ..moveTo(0, 0)
      ..lineTo(top, 0)
      ..quadraticBezierTo(control, height / 2, bottom, height)
      ..lineTo(0, height)
      ..close();
    canvas.save();
    canvas.clipPath(front);
    _drawInFoldCoordinates(canvas, size, width);
    // The printed face catches light just before bending back. Shading the
    // face as well as the underside gives the fold a rounded paper thickness.
    final bendWidth = width * .055 * lift;
    final bendBounds = Rect.fromLTRB(bottom - bendWidth, 0, top, height);
    canvas.drawPath(
      band(
        top,
        control,
        bottom,
        top - bendWidth,
        control - bendWidth,
        bottom - bendWidth,
      ),
      Paint()
        ..shader = LinearGradient(
          colors: [
            const Color(0xffffffff).withValues(alpha: 0),
            const Color(0xffffffff).withValues(alpha: .15 * lift),
            const Color(0xff000000).withValues(alpha: .12 * lift),
          ],
          stops: const [0, .58, 1],
        ).createShader(bendBounds),
    );
    canvas.restore();

    // A little shadow underneath the returning edge separates the folded
    // underside from the still-flat front of the page.
    final innerShadow = width * .018 * lift;
    canvas.drawPath(
      band(
        backTop,
        backControl,
        backBottom,
        backTop - innerShadow,
        backControl - innerShadow,
        backBottom - innerShadow,
      ),
      Paint()..color = const Color(0xff000000).withValues(alpha: .12 * lift),
    );

    final back = band(top, control, bottom, backTop, backControl, backBottom);
    canvas.save();
    canvas.clipPath(back);
    canvas.drawColor(paperColor, BlendMode.srcOver);
    canvas.save();
    // Reflect the printed side across the slanted fold. The very faint ink is
    // visible through the paper; the curved outline supplies its bending edge.
    canvas.transform(
      Float64List.fromList([
        -1,
        0,
        0,
        0,
        -4 * slant / height,
        1,
        0,
        0,
        0,
        0,
        1,
        0,
        2 * (edge + slant),
        0,
        0,
        1,
      ]),
    );
    _drawInFoldCoordinates(canvas, size, width);
    canvas.restore();
    // The underside should read as the translucent verso of the departing
    // sheet. Keep its mirrored ink legible while the paper tint and lighting
    // still make it distinct from the untouched front of the next page.
    canvas.drawColor(paperColor.withValues(alpha: .52), BlendMode.srcOver);
    final shadingBounds = Rect.fromLTRB(backBottom, 0, top, height);
    canvas.drawRect(
      shadingBounds,
      Paint()
        ..shader = LinearGradient(
          colors: [
            const Color(0xff000000).withValues(alpha: .22 * lift),
            const Color(0xffffffff).withValues(alpha: .05 * lift),
            const Color(0xffffffff).withValues(alpha: .33 * lift),
            const Color(0xff000000).withValues(alpha: .19 * lift),
          ],
          stops: const [0, .24, .67, 1],
        ).createShader(shadingBounds),
    );
    canvas.restore();

    final rim = Path()
      ..moveTo(top, 0)
      ..quadraticBezierTo(control, height / 2, bottom, height);
    canvas.drawPath(
      rim,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = .8
        ..color = const Color(0xffffffff).withValues(alpha: .48 * lift),
    );
    final returningEdge = Path()
      ..moveTo(backTop, 0)
      ..quadraticBezierTo(backControl, height / 2, backBottom, height);
    canvas.drawPath(
      returningEdge,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = .7
        ..color = paperColor.withValues(alpha: .85 * lift),
    );
    canvas.restore();
  }

  void _drawOriginal(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(
      size.width / outgoing.size.width,
      size.height / outgoing.size.height,
    );
    canvas.drawPicture(outgoing.picture);
    canvas.restore();
  }

  void _drawInFoldCoordinates(Canvas canvas, Size size, double width) {
    canvas.save();
    if (reverse) {
      canvas.translate(width, 0);
      canvas.scale(-1, 1);
    }
    if (axis == Axis.vertical) canvas.transform(_transpose);
    _drawOriginal(canvas, size);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_PageCurlPainter oldDelegate) =>
      oldDelegate.outgoing != outgoing ||
      oldDelegate.progress != progress ||
      oldDelegate.axis != axis ||
      oldDelegate.reverse != reverse ||
      oldDelegate.paperColor != paperColor;
}
