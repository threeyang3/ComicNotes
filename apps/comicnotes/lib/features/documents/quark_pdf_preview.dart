import 'dart:math';

import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_source_quark/comicnotes_source_quark.dart';

import 'local_document_factory.dart';

final class QuarkPdfPreviewDocument extends LeasedDocument {
  QuarkPdfPreviewDocument(
    ComicDocument document,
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

  final ({int size, int bytes, int requests}) Function() _transfer;
  ({int size, int bytes, int requests}) get transfer => _transfer();
}

const _originalChanged = SourceException(
  kind: SourceErrorKind.integrity,
  message: '夸克原文件与书库登记的版本不同。',
  retryable: false,
);

/// A foreground reader representation of a registered Quark PDF.
Future<QuarkPdfPreviewDocument?> openLibraryQuarkPdfPreview(
  OpenDocumentUseCase opener,
  DocumentId id, {
  CancellationToken? cancellation,
}) async {
  final document = opener.documents.documentById(id);
  if (document == null ||
      document.format != DocumentFormat.pdf ||
      !document.needsPreparation ||
      opener.offline?.latest(id)?.phase == OfflinePhase.cleanupRequired) {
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
  PdfComicDocument? pdf;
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
    final preview = await source.openPdfPreview(
      replica.locator,
      cancellation: cancellation,
      onReadSample: (sample) {
        bytes += sample.bytes;
        requests += sample.contentRequests;
      },
    );
    input = preview.source;
    final total = await input.length();
    final header = await input.readExact(
      0,
      min(1024, total),
      cancellation: cancellation,
    );
    if (!String.fromCharCodes(header).contains('%PDF-')) {
      throw const ComicDocumentException('夸克未返回可阅读的 PDF 预览。');
    }
    binding.check(cancellation);
    pdf = await PdfComicDocument.openRemote(input, id: id);
    if (pdf.pageCount == 0 ||
        (preview.pageCount != null && pdf.pageCount != preview.pageCount)) {
      throw const ComicDocumentException('夸克 PDF 预览的页数无法核对。');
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
    return QuarkPdfPreviewDocument(
      pdf,
      source.session,
      replica.locator,
      release,
      () => (size: total, bytes: bytes, requests: requests),
    );
  } catch (_) {
    try {
      if (pdf != null) {
        await pdf.close();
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
