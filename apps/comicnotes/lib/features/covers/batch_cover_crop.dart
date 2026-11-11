import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:crypto/crypto.dart';

import '../sync/organization_cover_assets.dart';
import 'cover_cache.dart';
import 'cover_crop.dart';

class BatchCoverCropFailure {
  const BatchCoverCropFailure(this.entry, this.message);

  final LibraryEntry entry;
  final String message;
}

class BatchCoverCropResult {
  const BatchCoverCropResult({
    required this.saved,
    required this.failures,
    required this.remaining,
  });

  final int saved;
  final List<BatchCoverCropFailure> failures;
  final int remaining;
  int get failed => failures.length;
  bool get stopped => remaining > 0;
}

bool _hasLocalCoverSource(
  LibraryEntry entry,
  Set<DocumentId> availableLocalDocuments,
) =>
    availableLocalDocuments.contains(entry.document.id) ||
    (entry.replica != null &&
        entry.replica!.kind != DocumentReplicaKind.remote &&
        entry.replica!.availability == DocumentAvailability.available);

/// A cover belongs to a publication, including all of its file editions. Keep
/// the selected order and prefer an available local source within each group.
List<LibraryEntry> batchCoverEntries(
  Iterable<LibraryEntry> entries, {
  Set<DocumentId> availableLocalDocuments = const {},
}) {
  final unique = <PublicationId, LibraryEntry>{};
  for (final entry in entries) {
    final previous = unique[entry.publication.id];
    if (previous == null ||
        (!_hasLocalCoverSource(previous, availableLocalDocuments) &&
            _hasLocalCoverSource(entry, availableLocalDocuments))) {
      unique[entry.publication.id] = entry;
    }
  }
  return unique.values.toList();
}

Future<Uint8List> readBatchCoverCropSource(
  CoverCache covers,
  LibraryEntry entry, {
  Set<DocumentId> availableLocalDocuments = const {},
  bool useCurrentCover = false,
  bool preferCachedThumbnail = true,
}) {
  if (useCurrentCover && entry.publication.coverUri?.scheme == 'file') {
    return readCoverCropSource(
      covers,
      entry.document.id,
      coverUri: entry.publication.coverUri,
    );
  }
  if (preferCachedThumbnail) {
    return _readCachedBatchCover(
      covers,
      entry,
      availableLocalDocuments: availableLocalDocuments,
    );
  }
  // MOBI and legacy PDF validation can read/cache an entire remote file. A
  // batch cover action must not turn into an implicit full-book download.
  if ((entry.document.format == DocumentFormat.pdf ||
          entry.document.format == DocumentFormat.mobi) &&
      entry.replica?.kind == DocumentReplicaKind.remote &&
      !_hasLocalCoverSource(entry, availableLocalDocuments)) {
    throw const FormatException('请先下载此卷，再批量裁剪原漫画封面。');
  }
  return readCoverCropSource(covers, entry.document.id);
}

const batchCoverPreviewMaxEdge = 880;

Future<Uint8List> _readCachedBatchCover(
  CoverCache covers,
  LibraryEntry entry, {
  required Set<DocumentId> availableLocalDocuments,
}) async {
  // Batch presets export at no more than 440 x 660, so the original document
  // thumbnail already has enough pixels while avoiding an archive reopen.
  final cached = await covers.load(
    entry.document,
    cachedOnly: true,
    priority: CoverPriority.foreground,
  );
  if (cached != null) return cached.readAsBytes();
  // MOBI and legacy PDF validation can read/cache an entire remote file. A
  // cache miss must not turn a batch cover action into a full-book download.
  if ((entry.document.format == DocumentFormat.pdf ||
          entry.document.format == DocumentFormat.mobi) &&
      entry.replica?.kind == DocumentReplicaKind.remote &&
      !_hasLocalCoverSource(entry, availableLocalDocuments)) {
    throw const FormatException('请先下载此卷，再批量裁剪原漫画封面。');
  }
  return readCoverCropSource(covers, entry.document.id);
}

/// A small bounded pool overlaps source I/O and image encoding without keeping
/// the whole publication batch decoded in memory. Each successful publication
/// is durable immediately; stopping leaves later items untouched.
Future<BatchCoverCropResult> cropPublicationCovers({
  required LibraryCatalog catalog,
  required List<LibraryEntry> entries,
  required CoverCropPreset preset,
  required Directory applicationSupport,
  required Future<Uint8List> Function(LibraryEntry) loadOriginal,
  bool Function()? isCancelled,
  void Function(int processed, int total)? onProgress,
  int parallelism = 2,
}) async {
  if (preset == CoverCropPreset.free) {
    throw ArgumentError.value(preset, 'preset', '批量裁剪需要选择裁剪规则');
  }
  if (parallelism < 1) {
    throw ArgumentError.value(parallelism, 'parallelism');
  }
  final selected = batchCoverEntries(entries);
  final failures = List<BatchCoverCropFailure?>.filled(selected.length, null);
  var saved = 0;
  var processed = 0;
  var next = 0;

  Future<void> worker() async {
    while (isCancelled?.call() != true) {
      final index = next++;
      if (index >= selected.length) return;
      final entry = selected[index];
      ui.Image? image;
      var completed = false;
      try {
        final before = catalog.browseDocument(entry.document.id);
        if (before == null || before.publication.id != entry.publication.id) {
          throw const FormatException('此卷已不在原书库位置。');
        }
        final bytes = await loadOriginal(before);
        if (isCancelled?.call() == true) return;
        image = await decodeCoverCropPreview(
          bytes,
          maxEdge: batchCoverPreviewMaxEdge,
        );
        if (isCancelled?.call() == true) return;
        final crop = coverCropForPreset(
          preset,
          ui.Size(image.width.toDouble(), image.height.toDouble()),
        );
        final output = await encodeCoverCrop(image, crop);
        if (isCancelled?.call() == true) return;
        final current = catalog.browseDocument(entry.document.id);
        if (current == null || current.publication.id != entry.publication.id) {
          throw const FormatException('此卷已不在原书库位置。');
        }
        if (current.publication.coverUri != before.publication.coverUri) {
          throw const FormatException('封面已在其他位置修改，请重新选择后再试。');
        }
        _saveCrop(catalog, current, output, applicationSupport);
        saved++;
        completed = true;
      } catch (error) {
        if (isCancelled?.call() == true) return;
        failures[index] = BatchCoverCropFailure(
          entry,
          error is FormatException
              ? error.message
              : '无法读取原漫画封面或保存裁剪结果，请检查来源和可用空间。',
        );
        completed = true;
      } finally {
        image?.dispose();
      }
      if (completed) {
        processed++;
        onProgress?.call(processed, selected.length);
      }
    }
  }

  await Future.wait([for (var lane = 0; lane < parallelism; lane++) worker()]);
  return BatchCoverCropResult(
    saved: saved,
    failures: List.unmodifiable(failures.nonNulls),
    remaining: selected.length - processed,
  );
}

void _saveCrop(
  LibraryCatalog catalog,
  LibraryEntry entry,
  Uint8List bytes,
  Directory applicationSupport,
) {
  final digest = sha256.convert(bytes).toString();
  final assets = OrganizationCoverAssets(applicationSupport);
  final uri = Uri.parse(assets.decode('manjian-cover:$digest'));
  final file = File.fromUri(uri);
  final existed = file.existsSync();
  try {
    if (!assets.write(digest, bytes)) {
      throw const FileSystemException('无法保存裁剪封面');
    }
    catalog.savePublicationCover(entry.publication.id, uri);
  } catch (_) {
    // Never remove a previously shared asset. If a catalog write fails, discard
    // only a newly created, unreferenced result from this operation.
    if (!existed &&
        !catalog.browseEntries.any(
          (entry) =>
              entry.publication.coverUri == uri || entry.series.coverUri == uri,
        ) &&
        !catalog.seriesSummaries.any(
          (series) => series.series.coverUri == uri,
        )) {
      for (final unused in [file, File('${file.path}.part')]) {
        try {
          if (unused.existsSync()) unused.deleteSync();
        } on FileSystemException {
          // Cleanup failure must not hide the original save failure.
        }
      }
    }
    rethrow;
  }
}
