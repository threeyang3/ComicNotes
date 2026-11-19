import 'dart:typed_data';

import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:crypto/crypto.dart';

import 'content_search_store.dart';

final class ContentSearchTargetUnavailable extends ComicDocumentException {
  const ContentSearchTargetUnavailable()
    : super('这条正文结果的原文件或页面已变化，请重新打开原文收录后再搜索。');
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
    throw const ContentSearchTargetUnavailable();
  }
  if (target.kind == ContentSearchKind.epub) {
    final publication = document.epubPublication;
    if (publication == null ||
        target.pageIndex >= publication.spine.length ||
        publication.spine[target.pageIndex].path != target.unitKey) {
      throw const ContentSearchTargetUnavailable();
    }
    return null;
  }
  if (target.pageId == null ||
      document.pageAt(target.pageIndex).id.value != target.pageId ||
      target.unitKey != target.pageId) {
    throw const ContentSearchTargetUnavailable();
  }
  final bytes = await document.readPage(target.pageIndex);
  checkActive();
  if (sha256.convert(bytes).toString() != target.contentDigest) {
    throw const ContentSearchTargetUnavailable();
  }
  return bytes;
}
