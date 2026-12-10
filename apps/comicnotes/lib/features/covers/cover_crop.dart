import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:crypto/crypto.dart';

import '../sync/organization_cover_assets.dart';
import 'cover_cache.dart';

/// Read the selected cover, or reopen the comic to avoid cropping a thumbnail.
/// The document and its offline/source lease are always closed after the read.
Future<Uint8List> readCoverCropSource(
  CoverCache covers,
  DocumentId documentId, {
  Uri? coverUri,
}) async {
  if (coverUri?.scheme == 'file') {
    return File.fromUri(coverUri!).readAsBytes();
  }
  final document = await covers.openDocument(documentId);
  try {
    if (document.pageCount == 0) {
      throw FormatException(tr('漫画中没有可用的封面'));
    }
    return await document.coverBytes();
  } finally {
    await document.close();
  }
}

enum CoverCropPreset {
  free,
  standardCoverFrame,
  portrait,
  book,
  square,
  landscape,
  leftHalf,
  rightHalf,
}

const double standardCoverAspectRatio = CNLayout.posterAspectRatio;

double? coverCropAspectRatio(CoverCropPreset preset) => switch (preset) {
  CoverCropPreset.standardCoverFrame ||
  CoverCropPreset.portrait => standardCoverAspectRatio,
  CoverCropPreset.book => 3 / 4,
  CoverCropPreset.square => 1,
  CoverCropPreset.landscape => 16 / 9,
  _ => null,
};

/// Coordinates are fractions of the decoded image, independent of the dialog
/// size. Half-page presets keep the whole height, including on spread covers.
ui.Rect coverCropForPreset(CoverCropPreset preset, ui.Size imageSize) {
  if (preset == CoverCropPreset.leftHalf) {
    return const ui.Rect.fromLTWH(0, 0, .5, 1);
  }
  if (preset == CoverCropPreset.rightHalf) {
    return const ui.Rect.fromLTWH(.5, 0, .5, 1);
  }
  if (preset == CoverCropPreset.standardCoverFrame) {
    return const StandardCoverFrame().cropFor(imageSize);
  }
  final aspectRatio = coverCropAspectRatio(preset);
  if (aspectRatio == null) return const ui.Rect.fromLTWH(0, 0, 1, 1);
  final ratio = aspectRatio / imageSize.aspectRatio;
  final width = math.min(1.0, ratio);
  final height = math.min(1.0, 1 / ratio);
  return ui.Rect.fromLTWH((1 - width) / 2, (1 - height) / 2, width, height);
}

/// The size is a fraction of the largest 2:3 crop that fits. The position is
/// measured over the remaining travel on each axis, so an edge stays aligned
/// even when covers in a batch have different source dimensions.
class StandardCoverFrame {
  const StandardCoverFrame()
    : _scale = .85,
      _position = const ui.Offset(.5, .5);

  const StandardCoverFrame._(this._scale, this._position);

  factory StandardCoverFrame.fromCrop(ui.Rect crop, ui.Size imageSize) {
    final largest = coverCropForPreset(CoverCropPreset.portrait, imageSize);
    double travelFraction(double start, double length) {
      final travel = 1 - length;
      return travel < 1e-9 ? .5 : (start / travel).clamp(0.0, 1.0);
    }

    return StandardCoverFrame._(
      (crop.width / largest.width).clamp(0.0, 1.0),
      ui.Offset(
        travelFraction(crop.left, crop.width),
        travelFraction(crop.top, crop.height),
      ),
    );
  }

  final double _scale;
  final ui.Offset _position;

  ui.Rect cropFor(ui.Size imageSize) {
    final largest = coverCropForPreset(CoverCropPreset.portrait, imageSize);
    final width = largest.width * _scale;
    final height = largest.height * _scale;
    return ui.Rect.fromLTWH(
      (1 - width) * _position.dx,
      (1 - height) * _position.dy,
      width,
      height,
    );
  }
}

ui.Rect moveCoverCrop(ui.Rect crop, ui.Offset delta) => ui.Rect.fromLTWH(
  (crop.left + delta.dx).clamp(0.0, 1 - crop.width),
  (crop.top + delta.dy).clamp(0.0, 1 - crop.height),
  crop.width,
  crop.height,
);

/// Resize a corner while keeping its opposite corner anchored. Ratio-locked
/// selections stop at the image edge without distorting or leaving the image.
ui.Rect resizeCoverCrop(
  ui.Rect crop,
  ui.Offset delta, {
  required bool fromLeft,
  required bool fromTop,
  required ui.Size imageSize,
  double? aspectRatio,
}) {
  final anchorX = fromLeft ? crop.right : crop.left;
  final anchorY = fromTop ? crop.bottom : crop.top;
  final maxWidth = fromLeft ? anchorX : 1 - anchorX;
  final maxHeight = fromTop ? anchorY : 1 - anchorY;
  var width = crop.width + (fromLeft ? -delta.dx : delta.dx);
  var height = crop.height + (fromTop ? -delta.dy : delta.dy);
  if (aspectRatio == null) {
    width = width.clamp(math.min(.04, maxWidth), maxWidth);
    height = height.clamp(math.min(.04, maxHeight), maxHeight);
  } else {
    final ratio = aspectRatio / imageSize.aspectRatio;
    if ((delta.dy / crop.height).abs() > (delta.dx / crop.width).abs()) {
      width = height * ratio;
    }
    final maximum = math.min(maxWidth, maxHeight * ratio);
    width = width.clamp(math.min(math.max(.04, .04 * ratio), maximum), maximum);
    height = width / ratio;
  }
  return ui.Rect.fromLTWH(
    fromLeft ? anchorX - width : anchorX,
    fromTop ? anchorY - height : anchorY,
    width,
    height,
  );
}

/// Decode once into a bounded working image. Both dimensions are explicit so
/// a long strip cannot produce a full-resolution decode or a zero-width frame.
/// The caller owns and must dispose the returned image.
Future<ui.Image> decodeCoverCropPreview(
  Uint8List bytes, {
  int maxEdge = 1600,
}) async {
  if (maxEdge < 1) throw ArgumentError.value(maxEdge, 'maxEdge');
  final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
  ui.ImageDescriptor? descriptor;
  ui.Codec? codec;
  try {
    descriptor = await ui.ImageDescriptor.encoded(buffer);
    final scale = math.min(
      1.0,
      maxEdge / math.max(descriptor.width, descriptor.height),
    );
    codec = await descriptor.instantiateCodec(
      targetWidth: math.max(1, (descriptor.width * scale).round()),
      targetHeight: math.max(1, (descriptor.height * scale).round()),
    );
    return (await codec.getNextFrame()).image;
  } finally {
    codec?.dispose();
    descriptor?.dispose();
    buffer.dispose();
  }
}

/// Export only the selected pixels, bounded by the destination dimensions.
/// Saving never reopens or decodes the original image at full resolution.
Future<Uint8List> encodeCoverCrop(
  ui.Image image,
  ui.Rect crop, {
  int maxWidth = 440,
  int maxHeight = 660,
}) async {
  if (!crop.isFinite ||
      crop.isEmpty ||
      crop.left < -1e-9 ||
      crop.top < -1e-9 ||
      crop.right > 1 + 1e-9 ||
      crop.bottom > 1 + 1e-9) {
    throw ArgumentError.value(crop, 'crop', tr('选区必须位于图片内'));
  }
  crop = crop.intersect(const ui.Rect.fromLTWH(0, 0, 1, 1));
  final source = ui.Rect.fromLTWH(
    crop.left * image.width,
    crop.top * image.height,
    crop.width * image.width,
    crop.height * image.height,
  );
  final scale = math.min(
    1.0,
    math.min(maxWidth / source.width, maxHeight / source.height),
  );
  final width = math.max(1, (source.width * scale).round());
  final height = math.max(1, (source.height * scale).round());
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  canvas.drawImageRect(
    image,
    source,
    ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
    ui.Paint()..filterQuality = ui.FilterQuality.high,
  );
  final picture = recorder.endRecording();
  ui.Image? output;
  try {
    output = await picture.toImage(width, height);
    final png = await output.toByteData(format: ui.ImageByteFormat.png);
    if (png == null) throw FormatException(tr('无法生成封面图片'));
    return png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes);
  } finally {
    output?.dispose();
    picture.dispose();
  }
}

/// Durable, content-addressed cover asset already understood by organization
/// sync. Catalog changes remain the caller's responsibility after Save.
Future<Uri> saveCoverCrop(
  ui.Image image,
  ui.Rect crop,
  Directory applicationSupport,
) async {
  final bytes = await encodeCoverCrop(image, crop);
  final digest = sha256.convert(bytes).toString();
  final assets = OrganizationCoverAssets(applicationSupport);
  if (!assets.write(digest, bytes)) {
    throw FileSystemException(tr('无法保存裁剪封面'));
  }
  return Uri.parse(assets.decode('manjian-cover:$digest'));
}
