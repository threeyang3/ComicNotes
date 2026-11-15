import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:comicnotes_annotations/comicnotes_annotations.dart';

import 'reader_page_rotation.dart';

/// Encodes oriented full pages in physical left-to-right order, without screen
/// overlays. Rotation is composed directly into the export, never into an
/// extra full-size intermediate image.
Future<Uint8List> encodeReaderShareImage(
  List<Uint8List> pages, {
  List<int>? quarterTurns,
}) async {
  if (pages.isEmpty ||
      (quarterTurns != null && quarterTurns.length != pages.length)) {
    throw ArgumentError('Each shared page needs one orientation');
  }
  final turns =
      quarterTurns?.map((turn) => turn % 4).toList() ??
      List.filled(pages.length, 0);
  return _encodePages(pages, turns);
}

/// Encodes the two page regions in the saved physical left-to-right order.
/// The placement reproduces the original selection, including unequal page
/// heights, without capturing interface overlays or scaling with the window.
Future<Uint8List> encodeReaderSpreadCapture(
  List<Uint8List> pages,
  AnnotationSpreadCapture spread,
) async {
  if (pages.length != 2) throw ArgumentError('A spread needs two pages');
  return _encodePages(pages, [
    spread.left.quarterTurns,
    spread.right.quarterTurns,
  ], spread: spread);
}

Future<Uint8List> _encodePages(
  List<Uint8List> pages,
  List<int> turns, {
  AnnotationSpreadCapture? spread,
}) async {
  final buffers = <ui.ImmutableBuffer>[];
  final descriptors = <ui.ImageDescriptor>[];
  final images = <ui.Image>[];
  try {
    for (final page in pages) {
      final buffer = await ui.ImmutableBuffer.fromUint8List(page);
      buffers.add(buffer);
      descriptors.add(await ui.ImageDescriptor.encoded(buffer));
    }
    final widths = [
      for (var index = 0; index < descriptors.length; index++)
        turns[index].isOdd
            ? descriptors[index].height
            : descriptors[index].width,
    ];
    final heights = [
      for (var index = 0; index < descriptors.length; index++)
        turns[index].isOdd
            ? descriptors[index].width
            : descriptors[index].height,
    ];
    final width = widths.reduce((a, b) => a + b);
    final height = heights.reduce(math.max);
    // Keep normal pages at their original size. Bound unusually large pages
    // before decoding and compositing to keep the reader responsive.
    final scale = _boundedImageScale(width.toDouble(), height.toDouble());
    for (final descriptor in descriptors) {
      final codec = await descriptor.instantiateCodec(
        targetWidth: math.max(1, (descriptor.width * scale).floor()),
        targetHeight: math.max(1, (descriptor.height * scale).floor()),
      );
      try {
        images.add((await codec.getNextFrame()).image);
      } finally {
        codec.dispose();
      }
    }

    if (spread != null) return await _renderSpread(images, spread);
    if (images.length == 1 && turns.single == 0)
      return await _png(images.single);
    final renderedWidths = [
      for (var index = 0; index < images.length; index++)
        turns[index].isOdd ? images[index].height : images[index].width,
    ];
    final renderedHeights = [
      for (var index = 0; index < images.length; index++)
        turns[index].isOdd ? images[index].width : images[index].height,
    ];
    final mergedWidth = renderedWidths.reduce((a, b) => a + b);
    final mergedHeight = renderedHeights.reduce(math.max);
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    canvas.drawColor(const ui.Color(0xffffffff), ui.BlendMode.src);
    var x = 0.0;
    for (var index = 0; index < images.length; index++) {
      final page = images[index];
      canvas.save();
      canvas.translate(x, (mergedHeight - renderedHeights[index]) / 2);
      _paintOrientedPage(canvas, page, turns[index]);
      canvas.restore();
      x += renderedWidths[index];
    }
    final picture = recorder.endRecording();
    try {
      final merged = await picture.toImage(mergedWidth, mergedHeight);
      try {
        return await _png(merged);
      } finally {
        merged.dispose();
      }
    } finally {
      picture.dispose();
    }
  } finally {
    for (final image in images) {
      image.dispose();
    }
    for (final descriptor in descriptors) {
      descriptor.dispose();
    }
    for (final buffer in buffers) {
      buffer.dispose();
    }
  }
}

double _boundedImageScale(double width, double height) => math.min(
  1.0,
  math.min(
    8192 / math.max(width, height),
    math.sqrt(24000000 / (width * height)),
  ),
);

Future<Uint8List> _renderSpread(
  List<ui.Image> images,
  AnnotationSpreadCapture spread,
) async {
  final pages = [spread.left, spread.right];
  final crops = [
    for (final (index, page) in pages.indexed)
      _orientedCrop(images[index], page),
  ];
  final placements = [spread.left.placement, spread.right.placement];
  final ratio = spread.aspectRatio;
  final ui.Size size;
  final List<ui.Rect> destinations;
  if (ratio != null && placements.every((placement) => placement != null)) {
    // Use the denser source region as the resolution reference, even when the
    // two pages were reduced to different displayed widths.
    var height = 0.0;
    for (final (index, placement) in placements.nonNulls.indexed) {
      final widthFraction = placement.right - placement.left;
      final heightFraction = placement.bottom - placement.top;
      height = math.max(
        height,
        math.max(
          crops[index].width / (widthFraction * ratio),
          crops[index].height / heightFraction,
        ),
      );
    }
    size = ui.Size(height * ratio, height);
    destinations = [
      for (final placement in placements.nonNulls)
        ui.Rect.fromLTRB(
          placement.left * size.width,
          placement.top * size.height,
          placement.right * size.width,
          placement.bottom * size.height,
        ),
    ];
  } else {
    final height = math.max(crops.first.height, crops.last.height);
    size = ui.Size(crops.first.width + crops.last.width, height);
    destinations = [
      ui.Rect.fromLTWH(
        0,
        (height - crops.first.height) / 2,
        crops.first.width,
        crops.first.height,
      ),
      ui.Rect.fromLTWH(
        crops.first.width,
        (height - crops.last.height) / 2,
        crops.last.width,
        crops.last.height,
      ),
    ];
  }
  final scale = _boundedImageScale(size.width, size.height);
  final width = (size.width * scale).round().clamp(1, 8192);
  final height = (size.height * scale).round().clamp(1, 8192);
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder)
    ..drawColor(const ui.Color(0xffffffff), ui.BlendMode.src)
    ..scale(width / size.width, height / size.height);
  for (final (index, image) in images.indexed) {
    final crop = crops[index];
    final destination = destinations[index];
    canvas
      ..save()
      ..clipRect(destination, doAntiAlias: false)
      ..translate(destination.left, destination.top)
      ..scale(destination.width / crop.width, destination.height / crop.height)
      ..translate(-crop.left, -crop.top);
    _paintOrientedPage(
      canvas,
      image,
      pages[index].quarterTurns,
      filterQuality: ui.FilterQuality.medium,
    );
    canvas.restore();
  }
  final picture = recorder.endRecording();
  try {
    final image = await picture.toImage(width, height);
    try {
      return await _png(image);
    } finally {
      image.dispose();
    }
  } finally {
    picture.dispose();
  }
}

ui.Rect _orientedCrop(ui.Image image, AnnotationSpreadPage page) {
  final turns = page.quarterTurns;
  final width = turns.isOdd ? image.height : image.width;
  final height = turns.isOdd ? image.width : image.height;
  final region = ReaderPageRotation(
    quarterTurns: turns,
    sourceAspectRatio: image.width / image.height,
  ).toDisplayRect(page.region);
  return ui.Rect.fromLTRB(
    width * region.left,
    height * region.top,
    width * region.right,
    height * region.bottom,
  );
}

void _paintOrientedPage(
  ui.Canvas canvas,
  ui.Image image,
  int turns, {
  ui.FilterQuality filterQuality = ui.FilterQuality.none,
}) {
  switch (turns) {
    case 1:
      canvas.translate(image.height.toDouble(), 0);
      canvas.rotate(math.pi / 2);
    case 2:
      canvas.translate(image.width.toDouble(), image.height.toDouble());
      canvas.rotate(math.pi);
    case 3:
      canvas.translate(0, image.width.toDouble());
      canvas.rotate(-math.pi / 2);
  }
  canvas.drawImage(
    image,
    ui.Offset.zero,
    ui.Paint()..filterQuality = filterQuality,
  );
}

Future<Uint8List> _png(ui.Image image) async {
  final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
  if (bytes == null) throw StateError('Could not encode reader image');
  return bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes);
}
