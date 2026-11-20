import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/painting.dart';

const _maxDecodedPixels = 12 * 1024 * 1024;
const _maxDecodeWidth = 4096;
const _maxDecodeHeight = 8192;

/// The viewport recipe is part of the image-cache key. The codec supplies the
/// intrinsic dimensions, so computing it does not require a separate probe.
typedef ReaderViewportDecode = ({
  int width,
  int height,
  BoxFit fit,
  bool rotated,
  double? cropWidth,
  bool splitWide,
});

int _viewportPixels(double size, double devicePixelRatio) {
  const step = 64;
  if (!size.isFinite || size <= 0) return 0;
  final pixels = (size * devicePixelRatio).floor().clamp(1, _maxDecodeHeight);
  final quantized = pixels ~/ step * step;
  // A loose Image uses its decoded size as its logical intrinsic size. Do
  // not make it smaller than the slot at a low device pixel ratio.
  return quantized >= size ? quantized : pixels;
}

ReaderViewportDecode readerViewportDecode(
  Size slot, {
  required double devicePixelRatio,
  required BoxFit fit,
  bool rotated = false,
  double? cropWidth,
  bool splitWide = false,
}) => (
  width: fit == BoxFit.fitHeight
      ? 0
      : _viewportPixels(slot.width, devicePixelRatio),
  height: fit == BoxFit.fitWidth
      ? 0
      : _viewportPixels(slot.height, devicePixelRatio),
  fit: fit,
  rotated: rotated,
  cropWidth: cropWidth != null && cropWidth > 0 ? cropWidth : null,
  splitWide: splitWide,
);

// For contain the decoded area cannot exceed the fitted slot, expanded by
// the inverse crop fraction because the codec still returns the whole image.
// A one-dimensional fit can need more pixels than its visible slot.
int readerViewportDecodePixelLimit(
  ReaderViewportDecode target, {
  Uint8List? bytes,
}) {
  final dimensions = bytes == null ? null : _sourceDimensions[bytes];
  if (dimensions != null) {
    final size = _viewportTargetSize(
      target,
      dimensions.width,
      dimensions.height,
    );
    return size.width! * size.height!;
  }
  if (target.fit != BoxFit.contain || target.width == 0 || target.height == 0) {
    return _maxDecodedPixels;
  }
  final cropWidth = target.cropWidth ?? (target.splitWide ? .5 : 1);
  return math.min(
    _maxDecodedPixels,
    (target.width * target.height / cropWidth).ceil(),
  );
}

/// Bound the decoded surface as well as the encoded page cache. Width alone
/// leaves very tall scans free to allocate hundreds of megabytes per frame.
ResizeImage readerImageProvider(Uint8List bytes, {required int width}) {
  final targetWidth = width.clamp(1, _maxDecodeWidth);
  final targetHeight = math.min(
    _maxDecodeHeight,
    _maxDecodedPixels ~/ targetWidth,
  );
  return _ReaderResizeImage(
    MemoryImage(bytes),
    width: targetWidth,
    height: targetHeight,
  );
}

ResizeImage readerViewportImageProvider(
  Uint8List bytes,
  ReaderViewportDecode target,
) => _ReaderResizeImage(
  _ViewportMemoryImage(bytes, target),
  width: _maxDecodeWidth,
  height: _maxDecodeHeight,
);

// Prepared and displayed images can come from different scopes, but both
// own the same bytes and need the intrinsic aspect even on a cache hit.
final _sourceDimensions = Expando<({int width, int height})>();

/// Picks a finer image from the physical size of the projected source page.
/// Fit the width and height together so a wider request cannot shrink tall
/// pages by lowering their allowed decode height.
int? readerDetailDecodeWidth(
  double physicalWidth, {
  required ui.Image image,
  required ResizeImage current,
  int? sourceWidth,
}) {
  if (!physicalWidth.isFinite || physicalWidth <= image.width) return null;
  if (sourceWidth != null && image.width >= sourceWidth) return null;
  final viewportDecode = current.imageProvider is _ViewportMemoryImage;
  if (!viewportDecode &&
      image.width < current.width! - 1 &&
      image.height < current.height! - 1) {
    // Both limits had spare room, so the decoder already used the original.
    return null;
  }
  final aspect = image.width / image.height;
  final maximum = math.min(
    _maxDecodeWidth,
    math.min(
      (_maxDecodeHeight * aspect).floor(),
      math.sqrt(_maxDecodedPixels * aspect).floor(),
    ),
  );
  const step = 256;
  final target =
      (math.min(physicalWidth, _maxDecodeWidth) / step).ceil() * step;
  final width = math.min(maximum, target);
  return width > image.width && (viewportDecode || width != current.width)
      ? width
      : null;
}

class _ViewportMemoryImage extends MemoryImage {
  const _ViewportMemoryImage(super.bytes, this.target);

  final ReaderViewportDecode target;

  @override
  bool operator ==(Object other) =>
      other is _ViewportMemoryImage && super == other && target == other.target;

  @override
  int get hashCode => Object.hash(super.hashCode, target);

  ui.TargetImageSize targetSize(int width, int height) {
    _sourceDimensions[bytes] = (width: width, height: height);
    return _viewportTargetSize(target, width, height);
  }
}

ui.TargetImageSize _viewportTargetSize(
  ReaderViewportDecode target,
  int width,
  int height,
) {
  final displayWidth = target.rotated ? height : width;
  final displayHeight = target.rotated ? width : height;
  final crop =
      target.cropWidth ??
      (target.splitWide && displayWidth > displayHeight ? .5 : 1.0);
  final widthScale = target.width / (displayWidth * crop);
  final heightScale = target.height / displayHeight;
  final fitScale = switch (target.fit) {
    BoxFit.fitWidth => widthScale,
    BoxFit.fitHeight => heightScale,
    _ => math.min(widthScale, heightScale),
  };
  final dimensionScale = math.min(
    _maxDecodeWidth / width,
    _maxDecodeHeight / height,
  );
  final pixelScale = math.sqrt(_maxDecodedPixels / (width * height));
  final scale = math.min(
    fitScale > 0 ? math.min(1.0, fitScale) : 1.0,
    math.min(dimensionScale, pixelScale),
  );
  return ui.TargetImageSize(
    width: math.max(1, (width * scale).floor()),
    height: math.max(1, (height * scale).floor()),
  );
}

/// Keep ResizeImage's key and fitting policy, including its rounding for normal
/// pages. The framework's fit callback can round an extreme aspect ratio to
/// zero before constructing TargetImageSize, which asserts in debug mode.
class _ReaderResizeImage extends ResizeImage {
  const _ReaderResizeImage(
    super.imageProvider, {
    required int width,
    required int height,
  }) : super(width: width, height: height, policy: ResizeImagePolicy.fit);

  @override
  ImageStreamCompleter loadImage(
    ResizeImageKey key,
    ImageDecoderCallback decode,
  ) => super.loadImage(key, (
    ui.ImmutableBuffer buffer, {
    ui.TargetImageSizeCallback? getTargetSize,
  }) {
    return decode(
      buffer,
      getTargetSize: (intrinsicWidth, intrinsicHeight) {
        if (imageProvider case final _ViewportMemoryImage source) {
          return source.targetSize(intrinsicWidth, intrinsicHeight);
        }
        final aspect = intrinsicWidth / intrinsicHeight;
        if (intrinsicWidth > width! && width! / aspect < 1) {
          return ui.TargetImageSize(width: width, height: 1);
        }
        if (intrinsicHeight > height! && height! * aspect < 1) {
          return ui.TargetImageSize(width: 1, height: height);
        }
        return getTargetSize?.call(intrinsicWidth, intrinsicHeight) ??
            const ui.TargetImageSize();
      },
    );
  });
}

/// Releases only this reader's decoded images when its bytes leave the cache
/// or the reader closes. Weak references avoid retaining the encoded book just
/// to remember which Flutter image-cache keys need eviction.
class ReaderImageScope {
  final _byBytes = Expando<_ReaderImageEntry>();
  final _entries = <_ReaderImageEntry>{};
  int _registrationsUntilPrune = 32;

  @visibleForTesting
  int get trackedPages => _entries.length;

  ResizeImage image(Uint8List bytes, {required int width}) {
    final provider = readerImageProvider(bytes, width: width);
    _track(bytes).widths.add(provider.width!);
    return provider;
  }

  ResizeImage viewportImage(Uint8List bytes, ReaderViewportDecode target) {
    _track(bytes).viewports.add(target);
    return readerViewportImageProvider(bytes, target);
  }

  int? sourceWidth(Uint8List bytes) => _sourceDimensions[bytes]?.width;

  bool isOriginalSize(Uint8List bytes, ui.Image image) =>
      _sourceDimensions[bytes] == (width: image.width, height: image.height);

  double? sourceAspectRatio(Uint8List bytes) {
    final dimensions = _sourceDimensions[bytes];
    return dimensions == null ? null : dimensions.width / dimensions.height;
  }

  _ReaderImageEntry _track(Uint8List bytes) {
    return _byBytes[bytes] ??= () {
      // Oversized pages may bypass the encoded cache's eviction callback.
      // Reap their expired weak records in batches during long sessions.
      if (--_registrationsUntilPrune == 0) {
        _entries.removeWhere((entry) => entry.bytes.target == null);
        _registrationsUntilPrune = 32;
      }
      final entry = _ReaderImageEntry(bytes);
      _entries.add(entry);
      return entry;
    }();
  }

  void evict(Uint8List bytes, {int? width}) {
    final entry = _byBytes[bytes];
    if (entry == null) return;
    final widths = entry.widths;
    if (width != null) {
      final targetWidth = width.clamp(1, _maxDecodeWidth);
      if (widths.remove(targetWidth)) _evict(bytes, {targetWidth});
      if (widths.isEmpty && entry.viewports.isEmpty) {
        _byBytes[bytes] = null;
        _entries.remove(entry);
      }
      return;
    }
    _byBytes[bytes] = null;
    _entries.remove(entry);
    _evict(bytes, widths);
    _evictViewports(bytes, entry.viewports);
  }

  void evictViewport(Uint8List bytes, ReaderViewportDecode target) {
    final entry = _byBytes[bytes];
    if (entry == null || !entry.viewports.remove(target)) return;
    _forgetProvider(readerViewportImageProvider(bytes, target));
    if (entry.viewports.isEmpty && entry.widths.isEmpty) {
      _byBytes[bytes] = null;
      _entries.remove(entry);
    }
  }

  /// Drop this reader's keep-alive decoded surfaces after memory pressure.
  /// Mounted images retain their own frames; subsequent requests register new
  /// variants normally, so closing the reader still releases those variants.
  void clear() {
    for (final entry in _entries) {
      final bytes = entry.bytes.target;
      if (bytes != null) {
        _byBytes[bytes] = null;
        _evict(bytes, entry.widths);
        _evictViewports(bytes, entry.viewports);
      }
    }
    _entries.clear();
    _registrationsUntilPrune = 32;
  }

  void dispose() => clear();

  static void _evict(Uint8List bytes, Set<int> widths) {
    for (final width in widths) {
      _forgetProvider(readerImageProvider(bytes, width: width));
    }
    widths.clear();
  }

  static void _evictViewports(
    Uint8List bytes,
    Set<ReaderViewportDecode> viewports,
  ) {
    for (final target in viewports) {
      _forgetProvider(readerViewportImageProvider(bytes, target));
    }
    viewports.clear();
  }

  static void _forgetProvider(ResizeImage provider) {
    final key = provider.obtainKey(ImageConfiguration.empty);
    unawaited(
      key.then<void>((value) {
        // Keep live frames for any viewport that has already adopted them.
        imageCache.evict(value, includeLive: false);
      }),
    );
  }
}

class _ReaderImageEntry {
  _ReaderImageEntry(Uint8List bytes) : bytes = WeakReference(bytes);

  final WeakReference<Uint8List> bytes;
  final widths = <int>{};
  final viewports = <ReaderViewportDecode>{};
}
