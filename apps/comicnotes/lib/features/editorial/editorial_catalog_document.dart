import 'dart:typed_data';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:comicnotes_library/comicnotes_library.dart';

/// A catalog-only view for metadata editing. Creating it performs no file or
/// network IO and never updates the live file's chapter cache.
ComicDocument editorialCatalogSnapshot(
  SqliteLibraryCatalog catalog,
  DocumentId id,
) {
  final document = catalog.browseDocument(id)?.document;
  if (document == null ||
      document.fingerprint == null ||
      document.fingerprint!.isEmpty ||
      document.pageCount < 1) {
    throw StateError(tr('请先打开一次此卷，建立稳定的文档与页面记录后再匹配资料。'));
  }
  return _CatalogEditorialDocument(
    document,
    catalog.pagesForDocument(id),
    catalog
            .chapterCache(id, offline: true)
            ?.chapters
            .map(
              (chapter) => ComicChapter(
                title: chapter.title,
                pageIndex: chapter.pageIndex,
              ),
            )
            .toList() ??
        const [],
  );
}

class _CatalogEditorialDocument implements ComicDocument, ComicInfoDocument {
  _CatalogEditorialDocument(
    Document document,
    List<DocumentPage> pages,
    List<ComicChapter> chapters,
  ) : id = document.id,
      fingerprint = document.fingerprint!,
      pageCount = document.pageCount,
      documentPages = List.unmodifiable(pages),
      embeddedComicInfo = ComicInfo(chapters: chapters);

  @override
  final DocumentId id;
  @override
  final String fingerprint;
  @override
  final int pageCount;
  @override
  final List<DocumentPage> documentPages;
  @override
  final ComicInfo embeddedComicInfo;
  @override
  List<ComicPage> get pages => [
    for (var i = 0; i < documentPages.length; i++) pageAt(i),
  ];
  @override
  ComicPage pageAt(int index) {
    final page = documentPages[index];
    return ComicPage(
      id: page.id,
      index: page.pageIndex,
      locator: page.locator,
      sourceName: page.sourceName,
      // An online page has no ZIP metadata. This read-only snapshot can still
      // represent its stable identity without inventing an archive byte size.
      size: page.locator.isArchive ? page.locator.uncompressedSize : 0,
    );
  }

  @override
  Future<Uint8List> readPage(int index) =>
      Future.error(StateError(tr('此会话仅编辑书库资料，没有打开漫画文件。')));
  @override
  void close() {}
}
