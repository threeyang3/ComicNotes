import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'reader_page_cache.dart';

/// A replaceable interest in a scrubber preview. The caller owns the image
/// returned by [future] and must dispose that handle when it stops displaying it.
class ReaderPreviewRequest {
  ReaderPreviewRequest._(this.future, this._release);

  final Future<ui.Image> future;
  void Function()? _release;

  void dispose() {
    _release?.call();
    _release = null;
  }
}

/// Small decoded previews live independently of the reading position's encoded
/// page cache. No full-page bytes are retained by these images or their keys.
/// Cold previews share the page cache's concurrency and visible-page priority.
class ReaderPreviewCache {
  ReaderPreviewCache({
    required this.pages,
    this.maxImages = 12,
    this.maxBytes = 4 * 1024 * 1024,
    this.maxConcurrentLoads = 2,
    this.decode = decodeReaderPreview,
  });

  final ReaderPageCache pages;
  final int maxImages, maxBytes, maxConcurrentLoads;
  final Future<ui.Image> Function(Uint8List) decode;
  final LinkedHashMap<int, ui.Image> _ready = LinkedHashMap();
  final LinkedHashMap<int, _PreviewRead> _pending = LinkedHashMap();
  int _bytes = 0;
  int _active = 0;
  bool _closed = false;

  int get cachedImages => _ready.length;
  int get cachedBytes => _bytes;

  /// Return an owned handle immediately, without another read, decode or timer.
  ui.Image? cached(int page) {
    final image = _ready.remove(page);
    if (image == null) return null;
    _ready[page] = image;
    return image.clone();
  }

  ReaderPreviewRequest request(int page) {
    if (_closed) {
      return ReaderPreviewRequest._(
        Future.error(StateError('Reader preview cache is closed')),
        null,
      );
    }
    final image = cached(page);
    if (image != null) {
      return ReaderPreviewRequest._(Future.value(image), null);
    }
    final read = _pending.putIfAbsent(page, () => _PreviewRead(page));
    final result = Completer<ui.Image>();
    read.consumers.add(result);
    _pump();
    return ReaderPreviewRequest._(result.future, () {
      if (result.isCompleted) return;
      read.consumers.remove(result);
      result.future.ignore();
      result.completeError(StateError('Reader preview request released'));
      if (read.consumers.isNotEmpty) return;
      if (identical(_pending[page], read)) _pending.remove(page);
      // Releasing this consumer never cancels a viewport using the same page.
      read.pageRequest?.dispose();
      _pump();
    });
  }

  void _pump() {
    if (_closed) return;
    while (_active < maxConcurrentLoads) {
      final next = _pending.values.where((read) => !read.started).lastOrNull;
      if (next == null) return;
      next.started = true;
      _active++;
      unawaited(_load(next));
    }
  }

  Future<void> _load(_PreviewRead read) async {
    ui.Image? image;
    var retained = false;
    try {
      final request = read.pageRequest = pages.request(
        read.page,
        priority: ReaderPagePriority.preview,
      );
      final bytes = await request.future;
      if (_closed || read.consumers.isEmpty) return;
      image = await decode(bytes);
      if (_closed || read.consumers.isEmpty) return;
      for (final consumer in read.consumers) {
        consumer.complete(image.clone());
      }
      final size = image.width * image.height * 4;
      if (maxImages > 0 && size <= maxBytes) {
        _ready[read.page] = image;
        retained = true;
        _bytes += size;
        while (_ready.length > maxImages || _bytes > maxBytes) {
          final removed = _ready.remove(_ready.keys.first)!;
          _bytes -= removed.width * removed.height * 4;
          removed.dispose();
        }
      }
    } catch (error, stack) {
      for (final consumer in read.consumers) {
        if (!consumer.isCompleted) consumer.completeError(error, stack);
      }
    } finally {
      if (!retained) image?.dispose();
      read.consumers.clear();
      read.pageRequest?.dispose();
      if (identical(_pending[read.page], read)) _pending.remove(read.page);
      _active--;
      _pump();
    }
  }

  /// Drop offscreen previews after a memory warning, including unfinished work.
  /// A mounted preview owns its own image handle and remains safe to paint.
  void clear() {
    for (final image in _ready.values) {
      image.dispose();
    }
    _ready.clear();
    _bytes = 0;
    final pending = _pending.values.toList();
    _pending.clear();
    for (final read in pending) {
      for (final consumer in read.consumers) {
        consumer.future.ignore();
        consumer.completeError(StateError('Reader preview cache cleared'));
      }
      read.consumers.clear();
      read.pageRequest?.dispose();
    }
  }

  void dispose() {
    if (_closed) return;
    _closed = true;
    clear();
  }
}

class _PreviewRead {
  _PreviewRead(this.page);

  final int page;
  final consumers = <Completer<ui.Image>>{};
  ReaderPageRequest? pageRequest;
  bool started = false;
}

/// Decode directly to the preview's pixel bounds; very tall scans are bounded
/// by height too. The original encoded bytes are released after this returns.
Future<ui.Image> decodeReaderPreview(Uint8List bytes) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
  ui.ImageDescriptor? descriptor;
  ui.Codec? codec;
  try {
    descriptor = await ui.ImageDescriptor.encoded(buffer);
    final scale = math.min(
      1.0,
      math.min(280 / descriptor.width, 360 / descriptor.height),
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
