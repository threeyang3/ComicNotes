import 'dart:typed_data';

import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:crypto/crypto.dart';

import 'content_search_store.dart';

final class ContentSearchTargetUnavailable extends ComicDocumentException {
  const ContentSearchTargetUnavailable()
    : super('这条正文结果的原文件或页面已变化，请重新打开原文收录后再搜索。');

  @override
  String get message => tr(super.message);
}

/// Verify only the explicitly selected result. OCR reads its one original page
/// and hands those bytes to the reader's prepared-page cache. EPUB navigation
/// validates the original spine entry; its resource digest is checked as the
/// WebView asks for that already-required chapter, without a duplicate read.
Future<Uint8List?> verifyContentSearchTarget(
  ComicDocument document,
  ContentSearchHit target, {
  required void Function() checkActive,
}) async {
  checkActive();
  if (document.id.value != target.documentId ||
      document.fingerprint != target.fingerprint ||
      target.pageIndex < 0 ||
      target.pageIndex >= document.pageCount) {
    throw ContentSearchTargetUnavailable();
  }
  if (target.kind == ContentSearchKind.epub) {
    final publication = document.epubPublication;
    if (publication == null ||
        target.pageIndex >= publication.spine.length ||
        publication.spine[target.pageIndex].path != target.unitKey) {
      throw ContentSearchTargetUnavailable();
    }
    return null;
  }
  final id = target.pageId;
  if (id == null || id.isEmpty || target.unitKey != id) {
    throw ContentSearchTargetUnavailable();
  }
  // CBZ sorting can change without changing the archive fingerprint. Use
  // the original ID just as the reader does, then verify the bytes at its
  // current position. Never fall back to reading the old slot by itself.
  final index = document.pageAt(target.pageIndex).id.value == id
      ? target.pageIndex
      : document.documentPages.indexWhere((page) => page.id.value == id);
  if (index < 0 ||
      index >= document.pageCount ||
      document.pageAt(index).id.value != id) {
    throw ContentSearchTargetUnavailable();
  }
  final bytes = await document.readPage(index);
  checkActive();
  if (sha256.convert(bytes).toString() != target.contentDigest) {
    throw ContentSearchTargetUnavailable();
  }
  return bytes;
}
