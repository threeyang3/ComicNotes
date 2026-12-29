import 'dart:math';

import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_source_quark/comicnotes_source_quark.dart';
import 'package:flutter/foundation.dart' show debugPrint;

import 'pdf_comic_document.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

final class QuarkReaderPreviewDocument extends LeasedDocument {
  QuarkReaderPreviewDocument(
    ComicDocument document,
    this.format,
    SourceSession session,
    SourceLocator locator,
    void Function() release,
    this._transfer,
  ) : super(
        SessionDocument(document, session),
        release,
        replicaKind: DocumentReplicaKind.remote,
        replicaLocator: locator,
      );

  final DocumentFormat format;
  final ({int size, int bytes, int requests}) Function() _transfer;
  ({int size, int bytes, int requests}) get transfer => _transfer();
}

SourceException get _originalChanged => SourceException(
  kind: SourceErrorKind.integrity,
  message: tr('夸克原文件与书库登记的版本不同。'),
  retryable: false,
);

/// Opens a transient foreground reader for a registered Quark document.
Future<QuarkReaderPreviewDocument?> openLibraryQuarkPreview(
  OpenDocumentUseCase opener,
  DocumentId id, {
  CancellationToken? cancellation,
  bool readMobiByPage = false,
}) async {
  final document = opener.documents.documentById(id);
  if (document == null ||
      opener.offline?.latest(id)?.phase == OfflinePhase.cleanupRequired) {
    return null;
  }
  final format = document.format;
  if (readMobiByPage
      ? format != DocumentFormat.mobi
      : format != DocumentFormat.pdf || !document.needsPreparation) {
    return null;
  }
  final candidates = opener.replicas
      .replicasForDocument(id)
      .where(
        (replica) => replica.availability == DocumentAvailability.available,
      );
  if (candidates.isEmpty) return null;
  final replica = opener.resolver.resolve(candidates);
  if (replica.kind != DocumentReplicaKind.remote ||
      !opener.sources.contains(replica.sourceId)) {
    return null;
  }
  final source = opener.sources.require(replica.sourceId);
  if (source is! QuarkStorageSource) return null;
  final binding = SourceBinding(opener.sources, source);
  final release = opener.usage?.acquire(replica.id) ?? () {};
  RandomAccessDataSource? input;
  ComicDocument? opened;
  try {
    binding.check(cancellation);
    final before = await source.stat(
      replica.locator,
      cancellation: cancellation,
    );
    final expectedSize = document.expectedRemoteSize;
    final expectedRevision = document.expectedRemoteRevision;
    if (before.kind != SourceEntryKind.file ||
        (expectedSize != null && before.size != expectedSize) ||
        (expectedRevision != null && before.revision != expectedRevision)) {
      throw _originalChanged;
    }
    binding.check(cancellation);
    var bytes = 0;
    var requests = 0;
    void observe(QuarkReadSample sample) {
      bytes += sample.bytes;
      requests += sample.contentRequests;
      if (format == DocumentFormat.mobi) {
        debugPrint(
          'Quark MOBI range size=${sample.totalBytes} offset=${sample.offset} '
          'bytes=${sample.bytes} requests=${sample.contentRequests}',
        );
      }
    }

    final int total;
    if (format == DocumentFormat.mobi) {
      final raw = await source.openRandomAccess(
        replica.locator,
        cancellation: cancellation,
        onReadSample: observe,
      );
      input = CachedRandomAccessDataSource(
        raw,
        blockSize: 64 * 1024,
        maxCachedBytes: 8 * 1024 * 1024,
      );
      total = await input.length();
      opened = await MobiComicDocument.openSparseSource(
        input,
        id: id,
        cancellation: cancellation,
      );
      final pageMap = opener.pageMaps.pagesForDocument(id);
      if ((!document.needsPreparation &&
              opened.pageCount != document.pageCount) ||
          !_matchesMobiPageMap(opened, pageMap)) {
        throw _originalChanged;
      }
    } else {
      final preview = await source.openPdfPreview(
        replica.locator,
        cancellation: cancellation,
        onReadSample: observe,
      );
      final pdfSource = input = preview.source;
      total = await pdfSource.length();
      input = null; // openRemote now owns the PDF source, including preflight.
      opened = await PdfComicDocument.openRemote(
        pdfSource,
        id: id,
        preflight: (
          cancellation: cancellation,
          validate: (cached) async {
            final header = await cached.readExact(0, min(1024, total));
            if (!String.fromCharCodes(header).contains('%PDF-')) {
              throw ComicDocumentException(tr('夸克未返回可阅读的 PDF 预览。'));
            }
            binding.check(cancellation);
          },
        ),
      );
      if (opened.pageCount == 0 ||
          (preview.pageCount != null &&
              opened.pageCount != preview.pageCount)) {
        throw ComicDocumentException(tr('夸克 PDF 预览的页数无法核对。'));
      }
    }
    final after = await source.stat(
      replica.locator,
      cancellation: cancellation,
    );
    binding.check(cancellation);
    if (after.kind != SourceEntryKind.file ||
        after.size != before.size ||
        after.revision != before.revision) {
      throw _originalChanged;
    }
    return QuarkReaderPreviewDocument(
      opened,
      format,
      source.session,
      replica.locator,
      release,
      () => (size: total, bytes: bytes, requests: requests),
    );
  } catch (_) {
    try {
      if (opened != null) {
        await opened.close();
      } else {
        await input?.close();
      }
    } catch (_) {
      // Closing a rejected preview cannot replace the original open error.
    } finally {
      release();
    }
    rethrow;
  }
}

bool _matchesMobiPageMap(ComicDocument preview, List<DocumentPage> saved) {
  if (saved.isEmpty) return true;
  if (saved.length != preview.pageCount) return false;
  for (final page in saved) {
    if (page.pageIndex < 0 || page.pageIndex >= preview.pageCount) return false;
    final current = preview.pageAt(page.pageIndex);
    if (page.id != current.id ||
        page.locator.archiveOrder != current.locator.archiveOrder ||
        page.locator.uncompressedSize != current.locator.uncompressedSize) {
      return false;
    }
  }
  return true;
}
