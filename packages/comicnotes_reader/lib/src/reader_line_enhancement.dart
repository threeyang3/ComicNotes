import 'dart:ui' as ui;
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

enum ReaderLineEnhancement {
  off('关闭'),
  light('轻度'),
  strong('较强');

  const ReaderLineEnhancement(this._label);

  final String _label;
  String get label => tr(_label);
}

/// Draws a decoded page or slice with a display-only luminance filter.
/// Callers keep their existing image layout, rotation and clipping.
final class ReaderLinePainter {
  ReaderLinePainter._(this._program);

  static Future<ReaderLinePainter?> load() async {
    try {
      final program = await ui.FragmentProgram.fromAsset(
        'packages/comicnotes_reader/shaders/reader_line_enhancement.frag',
      );
      return ReaderLinePainter._(program);
    } on Exception {
      return null;
    }
  }

  ui.FragmentProgram? _program;
  ui.FragmentShader? _shader;
  final _paint = ui.Paint()
    ..isAntiAlias = false
    ..filterQuality = ui.FilterQuality.medium;

  /// [source] is in decoded image pixels, [destination] in canvas coordinates.
  void paint({
    required ui.Canvas canvas,
    required ui.Image image,
    required ui.Rect source,
    required ui.Rect destination,
    ui.ColorFilter? colorFilter,
    ReaderLineEnhancement enhancement = ReaderLineEnhancement.light,
  }) {
    if (!source.isFinite || !destination.isFinite || destination.isEmpty)
      return;
    final cropped = source.intersect(
      ui.Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
    );
    if (cropped.isEmpty) return;
    _paint.colorFilter = colorFilter;
    final program = _program;
    if (program == null || enhancement == ReaderLineEnhancement.off) {
      canvas.drawImageRect(image, cropped, destination, _paint..shader = null);
      return;
    }
    // Canvas records a copy of the uniforms and sampler references at draw
    // time. Later slices can retarget this shader without altering a curl.
    final shader = _shader ??= program.fragmentShader();
    // A wider sample reaches both sides of softer edges in low-resolution scans.
    final (gain, limit, radius) = enhancement == ReaderLineEnhancement.strong
        ? (1.55, 0.155, 1.5)
        : (0.50, 0.065, 1.0);
    shader
      ..setFloat(0, image.width.toDouble())
      ..setFloat(1, image.height.toDouble())
      ..setFloat(2, cropped.left)
      ..setFloat(3, cropped.top)
      ..setFloat(4, cropped.width)
      ..setFloat(5, cropped.height)
      ..setFloat(6, destination.left)
      ..setFloat(7, destination.top)
      ..setFloat(8, destination.width)
      ..setFloat(9, destination.height)
      ..setFloat(10, gain)
      ..setFloat(11, limit)
      ..setFloat(12, radius)
      ..setImageSampler(0, image, filterQuality: ui.FilterQuality.medium);
    canvas.drawRect(destination, _paint..shader = shader);
  }

  void dispose() {
    _program = null;
    _paint.shader = null;
    _shader?.dispose();
    _shader = null;
  }
}
