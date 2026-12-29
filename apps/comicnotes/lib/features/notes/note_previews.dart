import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show SynchronousFuture;
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart'
    show encodeReaderSpreadCapture;

import 'note_attachments.dart';
import 'note_export_service.dart';

class NoteGalleryItem {
  const NoteGalleryItem(this.entry, this.note, {this.sourceAvailable = true});
  final LibraryEntry entry;
  final Annotation note;
  final bool sourceAvailable;
  String get source => '${entry.series.title} · ${entry.publication.title}';
}

int notePageIndex(ComicDocument document, Annotation note) =>
    _sourcePageIndex(document, note.pageId, note.pageIndex);

int _sourcePageIndex(ComicDocument document, PageId id, int? legacy) {
  final stable = document.documentPages.indexWhere((p) => p.id == id);
  if (stable >= 0) return stable;
  if (legacy != null &&
      legacy >= 0 &&
      legacy < document.pageCount &&
      id.value == 'legacy-$legacy') {
    return legacy;
  }
  throw StateError(tr('笔记对应页面已不可用'));
}

Future<ResolvedAnnotationImage> readNoteSourceImage(
  ComicDocument document,
  Annotation note, {
  required bool fromPdf,
  Uint8List? spreadImage,
  Map<String, Object?> provenance = const {},
}) async {
  final page = notePageIndex(document, note);
  final spread = note.spread;
  Uint8List bytes;
  if (spread == null) {
    bytes = await document.readPage(page);
  } else {
    if (spreadImage != null) {
      bytes = spreadImage;
    } else {
      final left = _sourcePageIndex(
        document,
        spread.left.pageId,
        spread.left.pageIndex,
      );
      final right = _sourcePageIndex(
        document,
        spread.right.pageId,
        spread.right.pageIndex,
      );
      bytes = await encodeReaderSpreadCapture([
        await document.readPage(left),
        await document.readPage(right),
      ], spread);
    }
  }
  return ResolvedAnnotationImage(
    bytes: bytes,
    alreadyCropped: spread != null,
    quality: fromPdf
        ? AnnotationImageQuality.displayCache
        : AnnotationImageQuality.original,
    warning: fromPdf ? tr('图片来自 PDF 页面渲染') : null,
    provenance: {
      ...provenance,
      'documentId': document.id.value,
      'fingerprint': document.fingerprint,
      'pageId': note.pageId.value,
      'pageIndex': page,
    },
  );
}

bool _hasSpreadPages(ComicDocument document, AnnotationSpreadCapture? spread) =>
    spread == null ||
    [spread.left, spread.right].every(
      (side) => document.documentPages.any((page) => page.id == side.pageId),
    );

Future<ResolvedAnnotationImage> resolveNoteExportImage(
  Annotation note, {
  required NoteAttachments? attachments,
  required LibraryEntry? Function(DocumentId) lookup,
  required Future<ComicDocument> Function(DocumentId) openDocument,
}) async {
  final saved = await attachments?.read(note);
  if (saved != null) return saved;
  final entry = lookup(note.documentId);
  if (entry == null) {
    throw StateError(tr('原作不可用，且没有可读取的持久摘录图片'));
  }
  final document = await openDocument(note.documentId);
  try {
    final captured = note.source?.fingerprint;
    if (captured != null && captured != document.fingerprint) {
      throw StateError(tr('当前文件与收藏时的版本不一致，未重新生成摘录'));
    }
    final resolved = await readNoteSourceImage(
      document,
      note,
      fromPdf: entry.document.format == DocumentFormat.pdf,
    );
    return attachments == null
        ? resolved
        : await attachments.save(note, resolved);
  } finally {
    await document.close();
  }
}

enum NoteSourceState {
  notChecked,
  verified,
  unavailable,
  versionMismatch,
  pageMissing,
  unverified,
}

class NoteSourceHealth {
  const NoteSourceHealth({
    required this.attachment,
    required this.sourceState,
    this.currentFingerprint,
    this.allowRepair = true,
    String? capturedFingerprint,
  }) : _capturedFingerprint = capturedFingerprint;

  final NoteAttachmentInspection attachment;
  final NoteSourceState sourceState;
  final String? currentFingerprint;
  final bool allowRepair;
  final String? _capturedFingerprint;
  String? get capturedFingerprint =>
      attachment.fingerprint ?? _capturedFingerprint;
  bool get canRepair =>
      allowRepair &&
      sourceState == NoteSourceState.verified &&
      capturedFingerprint != null &&
      capturedFingerprint!.isNotEmpty &&
      (attachment.state == NoteAttachmentState.missing ||
          attachment.state == NoteAttachmentState.corrupt);

  String get sourceLabel => switch (sourceState) {
    NoteSourceState.notChecked => tr('尚未检查当前原作版本与页面'),
    NoteSourceState.verified => tr('原始版本与页面已验证'),
    NoteSourceState.unavailable =>
      attachment.state == NoteAttachmentState.healthy
          ? tr('原作暂不可用，已保存的摘录仍可查看和导出')
          : tr('原作暂不可用'),
    NoteSourceState.versionMismatch => tr('当前原作与收藏时版本不一致'),
    NoteSourceState.pageMissing => tr('原始页面无法精确定位'),
    NoteSourceState.unverified => tr('缺少收藏时的版本指纹，无法验证当前出处'),
  };

  String get attachmentLabel => switch (attachment.state) {
    NoteAttachmentState.healthy => tr('附件校验通过'),
    NoteAttachmentState.missing => tr('附件缺失'),
    NoteAttachmentState.corrupt => tr('附件校验失败'),
    NoteAttachmentState.anchorMismatch => tr('附件出处不匹配'),
    NoteAttachmentState.notRequired => tr('页面书签无需图片附件'),
  };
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
    item.note.spread?.toJson(),
    item.note.point,
    item.note.coordinateSpaceVersion,
    item.entry.document.fingerprint,
  ]);

  /// At most 400 × 800 pixels, preserving aspect ratio without upscaling.
  Future<Uint8List?> load(NoteGalleryItem item) {
    if (_closed || item.note.kind == AnnotationKind.bookmark) {
      return SynchronousFuture(null);
    }
    final key = _key(item);
    final cached = _cache.remove(key);
    if (cached != null) {
      _cache[key] = cached;
      return SynchronousFuture(cached);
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
  Future<Uint8List?> loadFull(
    NoteGalleryItem item, {
    CancellationToken? cancellation,
  }) {
    if (_closed || item.note.kind == AnnotationKind.bookmark) {
      return Future.value();
    }
    if (cancellation != null) {
      return _schedule(() => _readCrop(item, cancellation: cancellation));
    }
    final key = _key(item);
    return _fullPending.putIfAbsent(key, () {
      return _schedule(() => _readCrop(item)).then((bytes) {
        _fullPending.remove(key);
        return bytes;
      });
    });
  }

  /// Check stored image and current source independently. Losing the source
  /// never invalidates an otherwise healthy durable crop.
  Future<NoteSourceHealth> inspect(NoteGalleryItem item) async {
    final status =
        await attachments?.inspect(item.note) ??
        NoteAttachmentInspection(
          state: item.note.kind == AnnotationKind.bookmark
              ? NoteAttachmentState.notRequired
              : NoteAttachmentState.missing,
        );
    if (status.conflictsWithSource(item.note)) {
      return NoteSourceHealth(
        attachment: status,
        capturedFingerprint: item.note.source?.fingerprint,
        sourceState: NoteSourceState.versionMismatch,
      );
    }
    if (!item.sourceAvailable) {
      return NoteSourceHealth(
        attachment: status,
        capturedFingerprint: item.note.source?.fingerprint,
        sourceState: NoteSourceState.unavailable,
      );
    }
    ComicDocument? document;
    try {
      final expected = item.entry.document;
      final aliased = expected.id != item.note.documentId;
      document = await openDocument(expected.id);
      final current = document.fingerprint;
      final captured = status.fingerprint ?? item.note.source?.fingerprint;
      final exactPage = aliased
          ? verifiedNotePageByIndex(item.note, document, expected, captured) !=
                null
          : document.documentPages.any((page) => page.id == item.note.pageId);
      return NoteSourceHealth(
        attachment: status,
        capturedFingerprint: item.note.source?.fingerprint,
        currentFingerprint: current,
        allowRepair: !aliased,
        sourceState: captured == null || captured.isEmpty
            ? NoteSourceState.unverified
            : captured != current || document.id != expected.id
            ? NoteSourceState.versionMismatch
            : !exactPage || !_hasSpreadPages(document, item.note.spread)
            ? NoteSourceState.pageMissing
            : NoteSourceState.verified,
      );
    } catch (_) {
      return NoteSourceHealth(
        attachment: status,
        capturedFingerprint: item.note.source?.fingerprint,
        sourceState: NoteSourceState.unavailable,
      );
    } finally {
      try {
        await document?.close();
      } catch (_) {}
    }
  }

  /// Explicit recovery only. Page number alone is never enough to replace an
  /// existing attachment, including legacy annotations without a stable PageId.
  Future<void> repair(NoteGalleryItem item) {
    final task = _queue.then((_) async {
      if (_closed || attachments == null) throw StateError(tr('附件存储不可用'));
      if (!item.sourceAvailable) throw StateError(tr('原作不可用，无法修复附件'));
      final status = await attachments!.inspect(item.note);
      if (status.conflictsWithSource(item.note)) {
        throw StateError(tr('笔记与附件记录的原始版本不一致，未替换附件'));
      }
      final captured = status.fingerprint ?? item.note.source?.fingerprint;
      if (captured == null ||
          captured.isEmpty ||
          (status.state != NoteAttachmentState.missing &&
              status.state != NoteAttachmentState.corrupt)) {
        throw StateError(tr('缺少可靠的原始出处，无法修复附件'));
      }
      ComicDocument? document;
      try {
        document = await openDocument(item.note.documentId);
        if (document.fingerprint != captured ||
            document.id != item.note.documentId) {
          throw StateError(tr('当前原作版本与收藏时不一致，未替换附件'));
        }
        final page = document.documentPages.indexWhere(
          (page) => page.id == item.note.pageId,
        );
        if (page < 0 || !_hasSpreadPages(document, item.note.spread)) {
          throw StateError(tr('原始页面无法精确定位，未替换附件'));
        }
        final image = await readNoteSourceImage(
          document,
          item.note,
          fromPdf: item.entry.document.format == DocumentFormat.pdf,
          provenance: {
            'seriesTitle':
                item.note.source?.seriesTitle ?? item.entry.series.title,
            'publicationTitle':
                item.note.source?.publicationTitle ??
                item.entry.publication.title,
            ...status.provenance,
          },
        );
        await attachments!.repair(
          item.note,
          image,
          expectedFingerprint: captured,
        );
        invalidate(item);
      } finally {
        try {
          await document?.close();
        } catch (_) {}
      }
    });
    _queue = task.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return task;
  }

  void invalidate(NoteGalleryItem item) {
    final key = _key(item);
    _cacheBytes -= _cache.remove(key)?.lengthInBytes ?? 0;
    _pending.remove(key);
    _fullPending.remove(key);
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

  Future<Uint8List?> _readCrop(
    NoteGalleryItem item, {
    CancellationToken? cancellation,
  }) async {
    ComicDocument? document;
    try {
      if (_closed || cancellation?.isCancelled == true) return null;
      final saved = await attachments?.read(item.note);
      if (_closed || cancellation?.isCancelled == true) return null;
      if (saved != null) return saved.bytes;
      final status = await attachments?.inspect(item.note);
      if (_closed || cancellation?.isCancelled == true) return null;
      if ((status?.hasMetadata ?? false) ||
          (attachments != null && item.note.source != null)) {
        throw StateError(tr('已保存附件缺失或出处不匹配，需要显式修复'));
      }
      if (!item.sourceAvailable) return null;
      document = await openDocument(item.note.documentId);
      if (_closed || cancellation?.isCancelled == true) return null;
      final expected =
          item.note.source?.fingerprint ?? item.entry.document.fingerprint;
      if (document.id != item.note.documentId ||
          (expected != null && expected != document.fingerprint)) {
        throw StateError(tr('当前原作版本尚未验证，未生成替代附件'));
      }
      final resolved = await readNoteSourceImage(
        document,
        item.note,
        fromPdf: item.entry.document.format == DocumentFormat.pdf,
        provenance: {
          'seriesTitle': item.entry.series.title,
          'publicationTitle': item.entry.publication.title,
        },
      );
      if (_closed || cancellation?.isCancelled == true) return null;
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
            if (data == null) throw StateError(tr('无法生成笔记缩略图'));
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
