import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:path/path.dart' as p;

import '../settings/local_storage_service.dart';

/// Derived thumbnails only: never changes document/page identity or progress.
/// Uses the normal source opener, so remote reads retain its bounded cache and
/// offline replicas retain the same usage lease as reading.
class CoverCache {
  CoverCache({
    required this.directory,
    required this.openDocument,
    this.cacheActivity,
  });
  final String directory;
  final Future<ComicDocument> Function(DocumentId) openDocument;
  final DiskCacheActivity? cacheActivity;
  final _pending = <String, Future<File?>>{};
  final _cachedReads = <String, Future<File?>>{};
  static const _thumbnailWidth = 440;
  static const _thumbnailHeight = 660;
  int _generation = 0;
  Future<void> _queue = Future<void>.value();
  Completer<void>? _visibleAgain;
  bool _disposed = false;

  void setWindowHidden(bool hidden) {
    if (_disposed) return;
    if (hidden) {
      _visibleAgain ??= Completer<void>();
    } else {
      final waiting = _visibleAgain;
      _visibleAgain = null;
      waiting?.complete();
    }
  }

  Future<void> _waitForWindow() async {
    while (_visibleAgain != null) {
      await _visibleAgain!.future;
    }
  }

  Future<File?> load(Document document, {bool cachedOnly = false}) {
    if (_disposed || document.needsPreparation) return Future.value(null);
    final generation = cacheActivity?.generation ?? 0;
    if (_generation != generation) {
      _generation = generation;
      _pending.clear();
    }
    final identity = base64Url.encode(utf8.encode(document.id.value));
    // Fingerprints are part of the cache key, so a new edition cannot silently
    // reuse the previous cover. Encoding also keeps opaque IDs out of paths.
    final revision = base64Url.encode(
      utf8.encode(document.fingerprint ?? 'v1'),
    );
    final key = 'cover-v2-$identity-$revision';
    final target = File(p.join(directory, '$key.png'));
    if (cachedOnly) return _loadCached(target);
    return _pending.putIfAbsent(key, () {
      final result = _queue.then((_) => _load(document, target, generation));
      unawaited(
        result.then((file) {
          if (file == null && identical(_pending[key], result)) {
            _pending.remove(key);
          }
        }),
      );
      _queue = result.then<void>((_) {});
      return result;
    });
  }

  Future<File?> _readCached(File target) {
    return _cachedReads.putIfAbsent(target.path, () {
      final result = _readCachedFile(target);
      unawaited(
        result.then((_) {
          if (identical(_cachedReads[target.path], result)) {
            _cachedReads.remove(target.path);
          }
        }),
      );
      return result;
    });
  }

  Future<File?> _readCachedFile(File target) async {
    try {
      if (await target.exists()) {
        // Validate cached bytes rather than leaving a permanently broken image.
        // Older caches only bounded width. Resize tall strips from these local
        // bytes, including cache-only requests, without reopening the source.
        return await _writeThumbnail(
          await target.readAsBytes(),
          target,
          reuseIfSized: true,
        );
      }
    } catch (_) {
      // A damaged cache is replaceable; source data is never modified.
    }
    return null;
  }

  Future<File?> _loadCached(File target) async {
    final activity = cacheActivity;
    final release = activity == null ? null : await activity.acquire();
    try {
      return _disposed ? null : await _readCached(target);
    } finally {
      release?.call();
    }
  }

  Future<File?> _load(Document document, File target, int generation) async {
    final activity = cacheActivity;
    bool stillNeeded() =>
        !_disposed && generation == (activity?.generation ?? 0);
    while (stillNeeded()) {
      if (_visibleAgain != null) await _waitForWindow();
      if (!stillNeeded()) break;
      final release = activity == null ? null : await activity.acquire();
      try {
        if (!stillNeeded()) break;
        if (_visibleAgain != null) continue;
        final cached = await _readCached(target);
        if (cached != null || _disposed) return cached;
        if (_visibleAgain != null) continue;
        return await _createCover(document, target);
      } finally {
        release?.call();
      }
    }
    return null;
  }

  Future<File?> _createCover(Document document, File target) async {
    ComicDocument? opened;
    try {
      opened = await openDocument(document.id);
      if (opened.pageCount == 0) return null;
      return await _writeThumbnail(await opened.coverBytes(), target);
    } catch (_) {
      // Cover failure must not block the library or change source availability.
      return null;
    } finally {
      try {
        await opened?.close();
      } catch (_) {}
    }
  }

  Future<File?> _writeThumbnail(
    Uint8List bytes,
    File target, {
    bool reuseIfSized = false,
  }) async {
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    ui.ImageDescriptor? descriptor;
    ui.Codec? codec;
    ui.Image? image;
    try {
      descriptor = await ui.ImageDescriptor.encoded(buffer);
      // Bound both dimensions before decoding. A narrow, long comic page must
      // not turn into a huge thumbnail just to reach the usual cover width.
      final scale = math.min(
        1.0,
        math.min(
          _thumbnailWidth / descriptor.width,
          _thumbnailHeight / descriptor.height,
        ),
      );
      final width = math.max(1, (descriptor.width * scale).round());
      final height = math.max(1, (descriptor.height * scale).round());
      codec = await descriptor.instantiateCodec(
        targetWidth: width,
        targetHeight: height,
      );
      if (reuseIfSized &&
          width == descriptor.width &&
          height == descriptor.height) {
        return _disposed ? null : target;
      }
      image = (await codec.getNextFrame()).image;
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      if (png == null || _disposed) return null;
      await target.parent.create(recursive: true);
      final temporary = File('${target.path}.part');
      try {
        await temporary.writeAsBytes(png.buffer.asUint8List(), flush: true);
        await temporary.rename(target.path);
      } finally {
        if (await temporary.exists()) await temporary.delete();
      }
      return target;
    } finally {
      image?.dispose();
      codec?.dispose();
      descriptor?.dispose();
      buffer.dispose();
    }
  }

  void dispose() {
    setWindowHidden(false);
    _disposed = true;
  }
}
