import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/painting.dart';

const _maxDecodedPixels = 12 * 1024 * 1024;
const _maxDecodeWidth = 4096;
const _maxDecodeHeight = 8192;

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

/// Picks a finer image from the physical size of the projected source page.
/// Fit the width and height together so a wider request cannot shrink tall
/// pages by lowering their allowed decode height.
int? readerDetailDecodeWidth(
  double physicalWidth, {
  required ui.Image image,
  required ResizeImage current,
}) {
  if (!physicalWidth.isFinite || physicalWidth <= image.width) return null;
  if (image.width < current.width! - 1 && image.height < current.height! - 1) {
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
  return width > image.width && width != current.width ? width : null;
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
    var entry = _byBytes[bytes];
    if (entry == null) {
      // Oversized pages may bypass the encoded cache's eviction callback.
      // Reap their expired weak records in batches during long sessions.
      if (--_registrationsUntilPrune == 0) {
        _entries.removeWhere((entry) => entry.bytes.target == null);
        _registrationsUntilPrune = 32;
      }
      entry = _ReaderImageEntry(bytes);
      _byBytes[bytes] = entry;
      _entries.add(entry);
    }
    entry.widths.add(provider.width!);
    return provider;
  }

  void evict(Uint8List bytes, {int? width}) {
    final entry = _byBytes[bytes];
    if (entry == null) return;
    final widths = entry.widths;
    if (width != null) {
      final targetWidth = width.clamp(1, _maxDecodeWidth);
      if (widths.remove(targetWidth)) _evict(bytes, {targetWidth});
      if (widths.isEmpty) {
        _byBytes[bytes] = null;
        _entries.remove(entry);
      }
      return;
    }
    _byBytes[bytes] = null;
    _entries.remove(entry);
    _evict(bytes, widths);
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
      }
    }
    _entries.clear();
    _registrationsUntilPrune = 32;
  }

  void dispose() => clear();

  static void _evict(Uint8List bytes, Set<int> widths) {
    for (final width in widths) {
      final key = readerImageProvider(
        bytes,
        width: width,
      ).obtainKey(ImageConfiguration.empty);
      unawaited(
        key.then<void>((value) {
          // Active widgets own their frames until they detach. Do not evict
          // live references and create a duplicate decoder for the same page.
          imageCache.evict(value, includeLive: false);
        }),
      );
    }
    widths.clear();
  }
}

class _ReaderImageEntry {
  _ReaderImageEntry(Uint8List bytes) : bytes = WeakReference(bytes);

  final WeakReference<Uint8List> bytes;
  final widths = <int>{};
}
