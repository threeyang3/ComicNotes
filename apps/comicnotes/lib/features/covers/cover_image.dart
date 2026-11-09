import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';

/// Covers share stable decode sizes while a window is being resized. Both
/// dimensions are bounded, including user-selected artwork and long strips
/// that have not passed through the thumbnail cache.
ImageProvider coverImageProvider(File file, {int? width, int? height}) =>
    _CoverFileImage(
      file,
      _bucket(width ?? 1024, 1024),
      _bucket(height ?? 1536, 1536),
    );

int _bucket(int dimension, int maximum) =>
    ((dimension.clamp(1, maximum) + 63) ~/ 64) * 64;

class _CoverFileImage extends FileImage {
  const _CoverFileImage(super.file, this.maxWidth, this.maxHeight);

  final int maxWidth, maxHeight;

  @override
  ImageStreamCompleter loadImage(FileImage key, ImageDecoderCallback decode) =>
      super.loadImage(
        key,
        (buffer, {getTargetSize}) => decode(
          buffer,
          getTargetSize: (width, height) {
            final scale = math.min(
              1.0,
              math.min(maxWidth / width, maxHeight / height),
            );
            return ui.TargetImageSize(
              width: math.max(1, (width * scale).floor()),
              height: math.max(1, (height * scale).floor()),
            );
          },
        ),
      );

  @override
  bool operator ==(Object other) =>
      other is _CoverFileImage &&
      super == other &&
      maxWidth == other.maxWidth &&
      maxHeight == other.maxHeight;

  @override
  int get hashCode => Object.hash(super.hashCode, maxWidth, maxHeight);
}
