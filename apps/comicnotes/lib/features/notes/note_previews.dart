import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';

import 'note_attachments.dart';
import 'note_export_service.dart';

class NoteGalleryItem {
  const NoteGalleryItem(this.entry, this.note);
  final LibraryEntry entry;
  final Annotation note;
  String get source => '${entry.series.title} · ${entry.publication.title}';
}

int notePageIndex(ComicDocument document, Annotation note) {
  final stable = document.documentPages.indexWhere((p) => p.id == note.pageId);
  if (stable >= 0) return stable;
  final legacy = note.pageIndex;
  if (legacy != null &&
      legacy >= 0 &&
      legacy < document.pageCount &&
      note.pageId.value == 'legacy-$legacy') {
    return legacy;
  }
  throw StateError('笔记对应页面已不可用');
}

/// Serial image work with a byte-bounded LRU of small, encoded thumbnails.
/// Durable attachments retain their original crop and never enter this cache.
class NoteThumbnails {
  NoteThumbnails(
    this.openDocument, {
    this.attachments,
    this.maxCacheBytes = 12 * 1024 * 1024,
  }) : assert(maxCacheBytes >= 0);

  final NoteAttachments? attachments;
  final Future<ComicDocument> Function(DocumentId) openDocument;
  final int maxCacheBytes;
  final _cache = <String, Uint8List>{};
  final _pending = <String, Future<Uint8List?>>{};
  final _fullPending = <String, Future<Uint8List?>>{};
  int _cacheBytes = 0;
  Future<void> _queue = Future.value();
  bool _closed = false;

  String _key(NoteGalleryItem item) => jsonEncode([
    item.note.id.value,
    item.note.documentId.value,
    item.note.pageId.value,
    item.note.region?.toJson(),
    item.note.coordinateSpaceVersion,
    item.entry.document.fingerprint,
  ]);

  /// At most 400 × 800 pixels, preserving aspect ratio without upscaling.
  Future<Uint8List?> load(NoteGalleryItem item) {
    if (_closed || item.note.kind == AnnotationKind.bookmark) {
      return Future.value();
    }
    final key = _key(item);
    final cached = _cache.remove(key);
    if (cached != null) {
      _cache[key] = cached;
      return Future.value(cached);
    }
    return _pending.putIfAbsent(key, () {
      return _schedule(() async {
        final full = await _readCrop(item);
        if (_closed || full == null) return null;
        final thumbnail = await _thumbnail(full);
        if (_closed) return null;
        _remember(key, thumbnail);
        return thumbnail;
      }).then((bytes) {
        _pending.remove(key);
        return bytes;
      });
    });
  }

  /// Only the selected detail requests the original crop; no full-image cache.
  Future<Uint8List?> loadFull(NoteGalleryItem item) {
    if (_closed || item.note.kind == AnnotationKind.bookmark) {
      return Future.value();
    }
    final key = _key(item);
    return _fullPending.putIfAbsent(key, () {
      return _schedule(() => _readCrop(item)).then((bytes) {
        _fullPending.remove(key);
        return bytes;
      });
    });
  }

  Future<Uint8List?> _schedule(Future<Uint8List?> Function() work) {
    final task = _queue.then((_) async {
      if (_closed) return null;
      try {
        final bytes = await work();
        return _closed ? null : bytes;
      } catch (_) {
        // A missing source must not hide the note's text or block later cards.
        return null;
      }
    });
    _queue = task.then<void>((_) {});
    return task;
  }

  void _remember(String key, Uint8List bytes) {
    if (bytes.lengthInBytes > maxCacheBytes) return;
    while (_cache.isNotEmpty &&
        (_cache.length >= 60 ||
            _cacheBytes + bytes.lengthInBytes > maxCacheBytes)) {
      _cacheBytes -= _cache.remove(_cache.keys.first)!.lengthInBytes;
    }
    _cache[key] = bytes;
    _cacheBytes += bytes.lengthInBytes;
  }

  Future<Uint8List?> _readCrop(NoteGalleryItem item) async {
    ComicDocument? document;
    try {
      final saved = await attachments?.read(item.note);
      if (_closed) return null;
      if (saved != null) return saved.bytes;
      document = await openDocument(item.note.documentId);
      if (_closed) return null;
      final page = notePageIndex(document, item.note);
      final bytes = await document.readPage(page);
      if (_closed) return null;
      final resolved = ResolvedAnnotationImage(
        bytes: bytes,
        quality: item.entry.document.format == DocumentFormat.pdf
            ? AnnotationImageQuality.displayCache
            : AnnotationImageQuality.original,
        provenance: {
          'seriesTitle': item.entry.series.title,
          'publicationTitle': item.entry.publication.title,
          'fingerprint': document.fingerprint,
          'pageIndex': page,
        },
      );
      if (attachments != null) {
        return (await attachments!.save(item.note, resolved)).bytes;
      }
      return cropAnnotationImage(item.note, resolved);
    } finally {
      try {
        await document?.close();
      } catch (_) {}
    }
  }

  Future<Uint8List> _thumbnail(Uint8List bytes) async {
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    try {
      final descriptor = await ui.ImageDescriptor.encoded(buffer);
      try {
        if (descriptor.width <= 400 && descriptor.height <= 800) return bytes;
        final scale = math.min(400 / descriptor.width, 800 / descriptor.height);
        final codec = await descriptor.instantiateCodec(
          targetWidth: math.max(1, (descriptor.width * scale).floor()),
          targetHeight: math.max(1, (descriptor.height * scale).floor()),
        );
        try {
          final frame = await codec.getNextFrame();
          try {
            final data = await frame.image.toByteData(
              format: ui.ImageByteFormat.png,
            );
            if (data == null) throw StateError('无法生成笔记缩略图');
            return data.buffer.asUint8List(
              data.offsetInBytes,
              data.lengthInBytes,
            );
          } finally {
            frame.image.dispose();
          }
        } finally {
          codec.dispose();
        }
      } finally {
        descriptor.dispose();
      }
    } finally {
      buffer.dispose();
    }
  }

  void dispose() {
    _closed = true;
    _cache.clear();
    _pending.clear();
    _fullPending.clear();
    _cacheBytes = 0;
  }
}
