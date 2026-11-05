import 'dart:ui' as ui;

import 'package:flutter/material.dart';

typedef CoverEdgeColors = ({List<Color> top, List<Color> bottom});

const _columns = 16;
const _rows = 4;
const _blurWeights = [1, 4, 6, 4, 1];
final _colorStops = List.generate(
  _columns,
  (column) => column / (_columns - 1),
);

class LandscapeCoverMatte extends CustomPainter {
  const LandscapeCoverMatte(
    this.colors,
    this.aspectRatio,
    this.base,
    this.dark,
  );

  final CoverEdgeColors colors;
  final double aspectRatio;
  final Color base;
  final bool dark;

  // Reuse small palettes across tile lifetimes and thumbnail decode sizes.
  // The same file identity also lets simultaneous tiles share the sampling work.
  static final _cache = <FileImage, Future<CoverEdgeColors?>>{};

  static Future<CoverEdgeColors?> sample(FileImage source, ui.Image image) {
    final cached = _cache.remove(source);
    final result = cached ?? _sample(image);
    _cache[source] = result;
    if (_cache.length > 128) _cache.remove(_cache.keys.first);
    if (cached == null) {
      result.then((colors) {
        if (colors == null && identical(_cache[source], result)) {
          _cache.remove(source);
        }
      });
    }
    return result;
  }

  static Future<CoverEdgeColors?> _sample(ui.Image image) async {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    final width = image.width.toDouble();
    final height = image.height.toDouble();
    final edgeHeight = height * .16;
    final paint = Paint()..filterQuality = FilterQuality.medium;
    for (var band = 0; band < 2; band++) {
      canvas.drawImageRect(
        image,
        Rect.fromLTWH(
          0,
          band == 0 ? 0 : height - edgeHeight,
          width,
          edgeHeight,
        ),
        Rect.fromLTWH(
          0,
          (band * _rows).toDouble(),
          _columns.toDouble(),
          _rows.toDouble(),
        ),
        paint,
      );
    }
    final picture = recorder.endRecording();
    ui.Image? atlas;
    try {
      atlas = await picture.toImage(_columns, _rows * 2);
      final pixels = await atlas.toByteData();
      if (pixels == null) return null;

      List<Color> readBand(int firstRow) => List.generate(_columns, (column) {
        var red = 0, green = 0, blue = 0, alpha = 0;
        for (var tap = 0; tap < _blurWeights.length; tap++) {
          final x = (column + tap - _blurWeights.length ~/ 2).clamp(
            0,
            _columns - 1,
          );
          final weight = _blurWeights[tap];
          for (var y = firstRow; y < firstRow + _rows; y++) {
            final offset = (y * _columns + x) * 4;
            red += pixels.getUint8(offset) * weight;
            green += pixels.getUint8(offset + 1) * weight;
            blue += pixels.getUint8(offset + 2) * weight;
            alpha += pixels.getUint8(offset + 3) * weight;
          }
        }
        if (alpha == 0) return Colors.transparent;
        // The raster returns premultiplied pixels. Preserve transparent edges.
        return Color.fromARGB(
          (alpha / (_rows * 16)).round(),
          (red * 255 / alpha).round(),
          (green * 255 / alpha).round(),
          (blue * 255 / alpha).round(),
        );
      });

      return (top: readBand(0), bottom: readBand(_rows));
    } catch (_) {
      // Artwork can still render on the theme matte if rasterization fails.
      return null;
    } finally {
      atlas?.dispose();
      picture.dispose();
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    final bandHeight = (size.height - size.width / aspectRatio) / 2;
    if (bandHeight <= 0) return;
    _paintBand(canvas, size.width, colors.top, 0, bandHeight);
    _paintBand(
      canvas,
      size.width,
      colors.bottom,
      size.height,
      size.height - bandHeight,
    );
  }

  void _paintBand(
    Canvas canvas,
    double width,
    List<Color> colors,
    double outer,
    double inner,
  ) {
    final band = Rect.fromPoints(Offset(0, outer), Offset(width, inner));
    final strength = dark ? .72 : .47;
    final edge = [
      for (final color in colors)
        Color.alphaBlend(color.withValues(alpha: color.a * strength), base),
    ];
    final paint = Paint()
      ..shader = ui.Gradient.linear(
        band.centerLeft,
        band.centerRight,
        edge,
        _colorStops,
      );
    canvas.drawRect(band, paint);
    paint.shader = ui.Gradient.linear(Offset(0, outer), Offset(0, inner), [
      base,
      base.withValues(alpha: 0),
    ]);
    canvas.drawRect(band, paint);
  }

  @override
  bool shouldRepaint(LandscapeCoverMatte oldDelegate) =>
      oldDelegate.colors != colors ||
      oldDelegate.aspectRatio != aspectRatio ||
      oldDelegate.base != base ||
      oldDelegate.dark != dark;
}
