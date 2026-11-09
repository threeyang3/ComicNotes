import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/painting.dart';

/// Bound the decoded surface as well as the encoded page cache. Width alone
/// leaves very tall scans free to allocate hundreds of megabytes per frame.
ResizeImage readerImageProvider(Uint8List bytes, {required int width}) {
  final targetWidth = width.clamp(1, 4096);
  final targetHeight = math.min(8192, 12 * 1024 * 1024 ~/ targetWidth);
  return ResizeImage(
    MemoryImage(bytes),
    width: targetWidth,
    height: targetHeight,
    policy: ResizeImagePolicy.fit,
  );
}

/// Releases only this reader's decoded images when its bytes leave the cache
/// or the reader closes. Weak references avoid retaining the encoded book just
/// to remember which Flutter image-cache keys need eviction.
class ReaderImageScope {
  final _widths = Expando<Set<int>>();
  final _entries = <({WeakReference<Uint8List> bytes, Set<int> widths})>[];

  ResizeImage image(Uint8List bytes, {required int width}) {
    final provider = readerImageProvider(bytes, width: width);
    var widths = _widths[bytes];
    if (widths == null) {
      widths = <int>{};
      _widths[bytes] = widths;
      _entries.add((bytes: WeakReference(bytes), widths: widths));
    }
    widths.add(provider.width!);
    return provider;
  }

  void evict(Uint8List bytes, {int? width}) {
    final widths = _widths[bytes];
    if (widths == null) return;
    if (width != null) {
      final targetWidth = width.clamp(1, 4096);
      if (widths.remove(targetWidth)) _evict(bytes, {targetWidth});
      if (widths.isEmpty) _widths[bytes] = null;
      return;
    }
    _widths[bytes] = null;
    _evict(bytes, widths);
  }

  void dispose() {
    for (final entry in _entries) {
      final bytes = entry.bytes.target;
      if (bytes != null) _evict(bytes, entry.widths);
    }
    _entries.clear();
  }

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
