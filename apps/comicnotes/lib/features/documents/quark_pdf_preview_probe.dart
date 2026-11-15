import 'dart:async';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_source_quark/comicnotes_source_quark.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:flutter/foundation.dart';

import '../../app/app_dependencies.dart';
import 'pdf_comic_document.dart';

/// Opt-in macOS acceptance for one already registered PDF in the test library.
Future<void> runQuarkPdfPreviewProbe(
  AppDependencies dependencies,
  int originalBytes,
) async {
  final cancellation = CancellationController();
  final timer = Timer(const Duration(minutes: 2), cancellation.cancel);
  RandomAccessDataSource? input;
  PdfComicDocument? pdf;
  var phase = 'selection';
  var bytes = 0;
  var requests = 0;
  try {
    final rows = dependencies.database.select(
      '''
      SELECT d.id, r.source_id, r.location
      FROM documents d
      JOIN document_replicas r ON r.document_id = d.id
      JOIN source_accounts s ON s.id = r.source_id
      WHERE d.format = 'pdf' AND d.expected_remote_size = ?
        AND r.kind = 'remote' AND s.provider = 'quark' AND s.enabled = 1
      LIMIT 2
    ''',
      [originalBytes],
    );
    if (rows.length != 1) {
      debugPrint(
        'Quark PDF probe result=selectionMismatch count=${rows.length}',
      );
      return;
    }
    final row = rows.single;
    final sourceId = SourceId(row['source_id'] as String);
    final registry = dependencies.openDocument.sources;
    phase = 'account';
    if (!registry.contains(sourceId)) {
      await registry.changes
          .timeout(const Duration(seconds: 12))
          .firstWhere((_) => registry.contains(sourceId));
    }
    final source = registry.require(sourceId);
    if (source is! QuarkStorageSource) {
      debugPrint('Quark PDF probe result=sourceMismatch');
      return;
    }

    phase = 'preview';
    final preview = await source.openPdfPreview(
      SourceLocator(row['location'] as String),
      cancellation: cancellation.token,
      onReadSample: (sample) {
        bytes += sample.bytes;
        requests += sample.contentRequests;
      },
    );
    input = preview.source;
    final total = await input.length();
    final bounded = _PreviewBudget(input, total, cancellation.token);
    phase = 'header';
    input = null; // openRemote owns the bounded source from this point.
    pdf = await PdfComicDocument.openRemote(
      bounded,
      id: DocumentId(row['id'] as String),
      preflight: (
        cancellation: cancellation.token,
        validate: (cached) async {
          final header = await cached.readExact(0, min(1024, total));
          if (!String.fromCharCodes(header).contains('%PDF-')) {
            throw const _PreviewNotPdf();
          }
          phase = 'open';
        },
      ),
    );
    final count = pdf.pageCount;
    if (count < 3 ||
        (preview.pageCount != null && preview.pageCount != count)) {
      debugPrint(
        'Quark PDF probe result=pageCountMismatch parsed=$count '
        'reported=${preview.pageCount ?? 0}',
      );
      return;
    }
    phase = 'render';
    for (final page in [1, (count + 1) ~/ 2, count]) {
      final raster = await pdf.readPage(page - 1);
      final codec = await ui.instantiateImageCodec(raster);
      try {
        final image = (await codec.getNextFrame()).image;
        try {
          debugPrint(
            'Quark PDF probe page=$page count=$count width=${image.width} '
            'height=${image.height} bytes=$bytes requests=$requests',
          );
        } finally {
          image.dispose();
        }
      } finally {
        codec.dispose();
      }
    }
    debugPrint(
      'Quark PDF probe result=success size=$total bytes=$bytes requests=$requests',
    );
  } on _PreviewNotPdf {
    debugPrint('Quark PDF probe result=notPdf bytes=$bytes requests=$requests');
  } on SourceException catch (error) {
    debugPrint(
      'Quark PDF probe result=${error.kind.name} phase=$phase '
      'bytes=$bytes requests=$requests',
    );
  } on _PreviewBudgetExceeded {
    debugPrint(
      'Quark PDF probe result=budget phase=$phase bytes=$bytes requests=$requests',
    );
  } catch (_) {
    debugPrint(
      'Quark PDF probe result=failed phase=$phase bytes=$bytes requests=$requests',
    );
  } finally {
    timer.cancel();
    if (pdf != null) {
      await pdf.close();
    } else {
      await input?.close();
    }
  }
}

final class _PreviewNotPdf implements Exception {
  const _PreviewNotPdf();
}

final class _PreviewBudget implements RandomAccessDataSource {
  _PreviewBudget(this._input, this._size, this._cancellation);

  final RandomAccessDataSource _input;
  final int _size;
  final CancellationToken _cancellation;
  var _requested = 0;

  @override
  String get identifier => _input.identifier;

  @override
  bool get supportsRandomAccess => true;

  @override
  Future<int> length() => _input.length();

  @override
  Future<Uint8List> read(int offset, int maxLength) {
    _cancellation.throwIfCancelled();
    RangeError.checkValueInInterval(offset, 0, _size);
    RangeError.checkNotNegative(maxLength);
    final count = min(maxLength, _size - offset);
    if (_requested + count >= _size) throw const _PreviewBudgetExceeded();
    _requested += count;
    return switch (_input) {
      final CancellableRandomAccessDataSource source => source.readCancellable(
        offset,
        count,
        cancellation: _cancellation,
      ),
      _ => _cancellation.wait(_input.read(offset, count)),
    };
  }

  @override
  Future<void> close() => _input.close();
}

final class _PreviewBudgetExceeded implements Exception {
  const _PreviewBudgetExceeded();
}
