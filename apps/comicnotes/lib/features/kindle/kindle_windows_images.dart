import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:image/image.dart' as img;

import 'kindle_options.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

Future<List<({Uint8List bytes, int width, int height})>>
renderWindowsKindleImages(
  Uint8List bytes,
  KindleOptions options,
  bool rtl, {
  required bool isCover,
  required double quality,
  required double scale,
  required bool enhanceContrast,
}) async {
  if (bytes.isEmpty ||
      bytes.length > 64 * 1024 * 1024 ||
      !scale.isFinite ||
      scale <= 0 ||
      scale > 1 ||
      !quality.isFinite ||
      quality < 0 ||
      quality > 1) {
    throw FormatException(tr('无效的漫画页或转换参数。'));
  }
  final width = math.max(1, (options.size.width * scale).round());
  final height = math.max(1, (options.size.height * scale).round());
  final decoded = await _decodePage(bytes, maxEdge: math.max(width, height));
  final pageWidth = decoded.width;
  final pageHeight = decoded.height;
  final pixels = decoded.pixels;
  final cover = isCover ? options.cover : null;
  final spread = options.spread;
  final jpegQuality = (quality * 100).round().clamp(1, 100);
  return Isolate.run(
    () => _renderPage(
      pixels.materialize().asUint8List(),
      pageWidth,
      pageHeight,
      width,
      height,
      rtl: rtl,
      cover: cover,
      spread: spread,
      quality: jpegQuality,
      enhanceContrast: !isCover && enhanceContrast,
    ),
    debugName: 'manjian-kindle-jpeg',
  );
}

Future<({TransferableTypedData pixels, int width, int height})> _decodePage(
  Uint8List bytes, {
  required int maxEdge,
}) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
  ui.ImageDescriptor? descriptor;
  ui.Codec? codec;
  ui.Image? image;
  try {
    descriptor = await ui.ImageDescriptor.encoded(buffer);
    final width = descriptor.width;
    final height = descriptor.height;
    if (width <= 0 ||
        height <= 0 ||
        width > 32768 ||
        height > 32768 ||
        width * height > 64 * 1024 * 1024) {
      throw FormatException(tr('漫画页的像素尺寸超过转换上限。'));
    }
    // A decoded landscape spread can yield two full-resolution device pages.
    // A portrait page needs only one target edge.
    final decodeEdge = width > height ? maxEdge * 2 : maxEdge;
    final factor = math.min(
      1.0,
      math.min(
        decodeEdge / math.max(width, height),
        math.sqrt((12 * 1024 * 1024) / (width * height)),
      ),
    );
    codec = await descriptor.instantiateCodec(
      targetWidth: math.max(1, (width * factor).floor()),
      targetHeight: math.max(1, (height * factor).floor()),
    );
    image = (await codec.getNextFrame()).image;
    final pixels = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    if (pixels == null) throw FormatException(tr('无法读取页面像素。'));
    return (
      pixels: TransferableTypedData.fromList([
        pixels.buffer.asUint8List(pixels.offsetInBytes, pixels.lengthInBytes),
      ]),
      width: image.width,
      height: image.height,
    );
  } finally {
    image?.dispose();
    codec?.dispose();
    descriptor?.dispose();
    buffer.dispose();
  }
}

List<({Uint8List bytes, int width, int height})> _renderPage(
  Uint8List source,
  int width,
  int height,
  int targetWidth,
  int targetHeight, {
  required bool rtl,
  required KindleCover? cover,
  required KindleSpread spread,
  required int quality,
  required bool enhanceContrast,
}) {
  // Flutter supplies premultiplied RGBA. Composite against white before JPEG
  // conversion so transparent margins retain the same appearance as macOS.
  final rgb = Uint8List(width * height * 3);
  for (var input = 0, output = 0; input < source.length; input += 4) {
    final white = 255 - source[input + 3];
    rgb[output++] = source[input] + white;
    rgb[output++] = source[input + 1] + white;
    rgb[output++] = source[input + 2] + white;
  }
  final full = img.Image.fromBytes(
    width: width,
    height: height,
    bytes: rgb.buffer,
    numChannels: 3,
  );

  final ratio = width / height;
  if (cover != null) {
    var page = full;
    if (cover != KindleCover.fit && ratio >= 1.08) {
      final frontWidth = math.min(
        width,
        math.max(1, (height * targetWidth / targetHeight).round()),
      );
      final offset = switch (cover) {
        KindleCover.left => 0,
        KindleCover.right => width - frontWidth,
        _ when ratio >= 1.75 =>
          (width * (rtl ? .478 : .522)).round() - (rtl ? frontWidth : 0),
        _ => rtl ? 0 : width - frontWidth,
      };
      page = img.copyCrop(
        full,
        x: offset.clamp(0, width - frontWidth),
        y: 0,
        width: frontWidth,
        height: height,
      );
      if (ratio >= 1.75 &&
          (cover == KindleCover.smart || cover == KindleCover.fill)) {
        page = _trimJacketMargin(page, onLeft: rtl);
      }
    }
    return [_encode(page, targetWidth, targetHeight, quality, cover: cover)];
  }
  if (ratio <= 1.16 || width < 2) {
    return [
      _encode(
        full,
        targetWidth,
        targetHeight,
        quality,
        enhanceContrast: enhanceContrast,
      ),
    ];
  }

  img.Image rotate() => img.copyRotate(full, angle: rtl ? 90 : 270);
  if (spread == KindleSpread.rotate ||
      (spread != KindleSpread.split && ratio >= 1.80)) {
    return [
      _encode(
        rotate(),
        targetWidth,
        targetHeight,
        quality,
        enhanceContrast: enhanceContrast,
      ),
    ];
  }

  final middle = width ~/ 2;
  final left = img.copyCrop(full, x: 0, y: 0, width: middle, height: height);
  final right = img.copyCrop(
    full,
    x: middle,
    y: 0,
    width: width - middle,
    height: height,
  );
  return [
    for (final image in rtl ? [right, left] : [left, right])
      _encode(
        image,
        targetWidth,
        targetHeight,
        quality,
        enhanceContrast: enhanceContrast,
      ),
    if (spread == KindleSpread.both && _artworkCrossesCenter(full))
      _encode(
        rotate(),
        math.max(1, (targetWidth * .75).floor()),
        math.max(1, (targetHeight * .75).floor()),
        quality,
        enhanceContrast: enhanceContrast,
      ),
  ];
}

({Uint8List bytes, int width, int height}) _encode(
  img.Image image,
  int targetWidth,
  int targetHeight,
  int quality, {
  KindleCover? cover,
  bool enhanceContrast = false,
}) {
  if (cover == KindleCover.fill) {
    final width = math.min(
      image.width,
      math.max(1, (image.height * targetWidth / targetHeight).round()),
    );
    final height = math.min(
      image.height,
      math.max(1, (image.width * targetHeight / targetWidth).round()),
    );
    image = img.copyCrop(
      image,
      x: (image.width - width) ~/ 2,
      y: (image.height - height) ~/ 2,
      width: width,
      height: height,
    );
    image = _resize(image, targetWidth, targetHeight);
  } else {
    final fit = math.min(
      targetWidth / image.width,
      targetHeight / image.height,
    );
    final factor = cover == null ? math.min(1.0, fit) : fit;
    image = _resize(
      image,
      math.max(1, (image.width * factor).round()),
      math.max(1, (image.height * factor).round()),
    );
    if (cover != null && cover != KindleCover.smart) {
      final canvas = img.Image(width: targetWidth, height: targetHeight);
      img.fill(canvas, color: img.ColorRgb8(255, 255, 255));
      image = img.compositeImage(
        canvas,
        image,
        dstX: (targetWidth - image.width) ~/ 2,
        dstY: (targetHeight - image.height) ~/ 2,
        blend: img.BlendMode.direct,
      );
    }
  }
  if (enhanceContrast) _deepenFadedInk(image);
  return (
    bytes: img.encodeJpg(image, quality: quality),
    width: image.width,
    height: image.height,
  );
}

img.Image _resize(img.Image image, int width, int height) =>
    width == image.width && height == image.height
    ? image
    : img.copyResize(
        image,
        width: width,
        height: height,
        interpolation: img.Interpolation.linear,
      );

int _gray(img.Pixel pixel) =>
    ((299 * pixel.r + 587 * pixel.g + 114 * pixel.b) / 1000).round();

bool _artworkCrossesCenter(img.Image image) {
  if (image.width < 160 || image.height < 128) return false;
  const width = 480, height = 384, center = width ~/ 2;
  const top = 12, bottom = height - top;
  final preview = _resize(image, width, height);
  bool isWhiteColumn(int x) {
    var white = 0;
    for (var y = top; y < bottom; y++) {
      if (_gray(preview.getPixel(x, y)) >= 240) white++;
    }
    return white * 10 >= (bottom - top) * 9;
  }

  var leftEdge = center, rightEdge = center;
  final candidates = List.generate(15, (i) => center - 7 + i)
    ..sort((a, b) => (a - center).abs().compareTo((b - center).abs()));
  final gutter = candidates.where(isWhiteColumn).firstOrNull;
  if (gutter != null) {
    leftEdge = gutter;
    rightEdge = gutter + 1;
    while (leftEdge > center - 18 && isWhiteColumn(leftEdge - 1)) {
      leftEdge--;
    }
    while (rightEdge < center + 19 && isWhiteColumn(rightEdge)) {
      rightEdge++;
    }
    if (rightEdge - leftEdge > 9) return false;
  }

  const stripWidth = 4, bandHeight = 5;
  final left = <double>[], right = <double>[];
  for (var y = top; y < bottom; y += bandHeight) {
    double mean(int start) {
      var sum = 0;
      for (var row = y; row < y + bandHeight; row++) {
        for (var x = start; x < start + stripWidth; x++) {
          sum += _gray(preview.getPixel(x, row));
        }
      }
      return sum / (stripWidth * bandHeight);
    }

    left.add(mean(leftEdge - stripWidth));
    right.add(mean(rightEdge));
  }
  final count = left.length;
  final leftMean = left.reduce((a, b) => a + b) / count;
  final rightMean = right.reduce((a, b) => a + b) / count;
  var covariance = 0.0, leftVariance = 0.0, rightVariance = 0.0;
  var ink = 0, matchingInk = 0;
  for (var i = 0; i < left.length; i++) {
    final a = left[i], b = right[i];
    final da = a - leftMean, db = b - rightMean;
    covariance += da * db;
    leftVariance += da * da;
    rightVariance += db * db;
    if (a < 221 && b < 221) {
      ink++;
      if ((a - b).abs() <= 42) matchingInk++;
    }
  }
  // A seam alone does not prove continuous artwork; require shared tone
  // changes and substantial ink on both sides before adding an overview.
  return ink >= count * .30 &&
      matchingInk * 2 >= ink &&
      leftVariance >= count * 400 &&
      rightVariance >= count * 400 &&
      covariance / math.sqrt(leftVariance * rightVariance) >= .76;
}

img.Image _trimJacketMargin(img.Image image, {required bool onLeft}) {
  final width = math.min(image.width, 512);
  final height = math.min(image.height, 192);
  if (width < 32 || height < 32) return image;
  final preview = _resize(image, width, height);
  final padding = height ~/ 20;
  bool isWhite(int offset) {
    final x = onLeft ? offset : width - 1 - offset;
    var white = 0;
    for (var y = padding; y < height - padding; y++) {
      if (_gray(preview.getPixel(x, y)) >= 242) white++;
    }
    return white * 100 >= (height - padding * 2) * 94;
  }

  final limit = width * 12 ~/ 100;
  var edge = 0;
  while (edge < limit && isWhite(edge)) {
    edge++;
  }
  if (edge < 2 || edge >= limit || isWhite(edge + 1) || isWhite(edge + 2)) {
    return image;
  }
  final cut = (edge * image.width / width).ceil();
  return img.copyCrop(
    image,
    x: onLeft ? cut : 0,
    y: 0,
    width: image.width - cut,
    height: image.height,
  );
}

void _deepenFadedInk(img.Image image) {
  final histogram = List.filled(256, 0);
  var samples = 0, colored = 0, light = 0;
  for (var y = 0; y < image.height; y += 4) {
    for (var x = (y ~/ 4) % 4; x < image.width; x += 4) {
      final pixel = image.getPixel(x, y);
      final r = pixel.r, g = pixel.g, b = pixel.b;
      if (math.max(r, math.max(g, b)) - math.min(r, math.min(g, b)) > 12) {
        colored++;
      }
      histogram[g.toInt()]++;
      if (g >= 235) light++;
      samples++;
    }
  }
  if (samples < 200 || colored * 200 >= samples || light * 20 < samples) {
    return;
  }
  final rank = math.max(1, samples ~/ 80);
  var sum = 0;
  final blackPoint = histogram.indexWhere((count) {
    sum += count;
    return sum >= rank;
  });
  if (blackPoint < 32 || blackPoint > 100) return;
  final strength = math.min(16, (blackPoint - 20) * 2 ~/ 3);
  final curve = [
    for (var level = 0; level < 256; level++)
      level -
          (strength * math.min(level / 64, math.max(0, (224 - level) / 160)))
              .round(),
  ];
  for (final pixel in image) {
    pixel
      ..r = curve[pixel.r.toInt()]
      ..g = curve[pixel.g.toInt()]
      ..b = curve[pixel.b.toInt()];
  }
}
