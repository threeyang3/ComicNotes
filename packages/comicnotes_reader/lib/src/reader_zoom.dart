import 'dart:async';

import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';

abstract final class ReaderZoom {
  static const min = 1.0;
  static const max = 4.0;
  static const step = 1.25;

  /// Preserve the point under the cursor while zooming. When zooming out at
  /// a panned edge, stop at the boundary instead of exposing empty canvas.
  static Matrix4 anchored({
    required Size viewport,
    required Offset anchor,
    required Offset scene,
    required double scale,
  }) {
    final target = scale.clamp(min, max);
    if (target == min) return Matrix4.identity();
    final translation = anchor - scene * target;
    return Matrix4.diagonal3Values(target, target, 1)..setTranslationRaw(
      translation.dx.clamp(viewport.width * (1 - target), 0.0),
      translation.dy.clamp(viewport.height * (1 - target), 0.0),
      0,
    );
  }
}

/// A transient readout for pinch, wheel, double-tap and keyboard zoom. Only
/// whole percent changes rebuild this overlay; panning never restarts it.
class ReaderZoomFeedback extends StatefulWidget {
  const ReaderZoomFeedback({super.key, required this.scale});
  final ValueListenable<double> scale;

  @override
  State<ReaderZoomFeedback> createState() => _ReaderZoomFeedbackState();
}

class _ReaderZoomFeedbackState extends State<ReaderZoomFeedback> {
  int? _percent;
  Timer? _hide;

  @override
  void initState() {
    super.initState();
    widget.scale.addListener(_changed);
  }

  @override
  void didUpdateWidget(ReaderZoomFeedback oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.scale == widget.scale) return;
    oldWidget.scale.removeListener(_changed);
    widget.scale.addListener(_changed);
    _hide?.cancel();
    _percent = null;
  }

  void _changed() {
    final percent = (widget.scale.value * 100).round();
    if (_percent == percent) return;
    setState(() => _percent = percent);
    _hide?.cancel();
    _hide = Timer(const Duration(milliseconds: 1100), () {
      setState(() => _percent = null);
    });
  }

  @override
  void dispose() {
    _hide?.cancel();
    widget.scale.removeListener(_changed);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final percent = _percent;
    if (percent == null) return const SizedBox.shrink();
    final palette = CNPalette.of(context);
    return IgnorePointer(
      child: SafeArea(
        child: Align(
          alignment: const Alignment(0, -.55),
          child: Semantics(
            key: const ValueKey('reader-zoom-feedback'),
            label: tr('缩放'),
            value: '$percent%',
            liveRegion: true,
            excludeSemantics: true,
            child: DecoratedBox(
              decoration: ShapeDecoration(
                color: palette.surfaceElevated,
                shape: StadiumBorder(
                  side: BorderSide(color: palette.separator),
                ),
                shadows: const [
                  BoxShadow(color: Colors.black26, blurRadius: 6),
                ],
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 7,
                ),
                child: Text(
                  '$percent%',
                  maxLines: 1,
                  style: TextStyle(
                    color: palette.textPrimary,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
