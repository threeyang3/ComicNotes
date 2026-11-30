import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';

typedef SeriesChapterPreview = ({
  DocumentChapterCacheEntry? entry,
  List<ComicChapter>? chapters,
});

class SeriesChapterLoader {
  SeriesChapterLoader({
    required LibraryCatalog catalog,
    this.opener,
    required this.openDocument,
    this.openVolumeDocument,
  }) : cache = catalog is DocumentChapterCacheStore
           ? catalog as DocumentChapterCacheStore
           : null;

  final DocumentChapterCacheStore? cache;
  final OpenDocumentUseCase? opener;
  final Future<ComicDocument> Function(DocumentId) openDocument;
  final Future<ComicDocument> Function(DocumentId, CancellationToken)?
  openVolumeDocument;

  SeriesChapterPreview preview(DocumentId id) {
    final entry = cache?.chapterCache(id);
    return (entry: entry, chapters: _chapters(entry));
  }

  Future<List<ComicChapter>> load(
    DocumentId id,
    CancellationToken token, {
    SeriesChapterPreview? preview,
  }) async {
    token.throwIfCancelled();
    final cached = preview ?? this.preview(id);
    final saved = cached.entry;
    final opener = this.opener;
    if (saved != null) {
      if (opener == null) return cached.chapters!;
      final String? version;
      try {
        version = await opener.chapterSourceVersion(id, cancellation: token);
      } on SourceException {
        // Keep the last known directory when the file cannot be checked.
        token.throwIfCancelled();
        return _chapters(cache?.chapterCache(id, offline: true) ?? saved)!;
      }
      if (version != null &&
          saved.sourceVersion == version &&
          saved.fingerprint != null) {
        return cached.chapters!;
      }
    }

    final snapshot = opener == null
        ? (
            sourceVersion: null,
            fingerprint: null,
            pageCount: null,
            chapters: await loadSeriesVolumeChapters(
              id,
              openDocument: openDocument,
              openVolumeDocument: openVolumeDocument,
              cancellation: token,
            ),
          )
        : await opener.readChapterSnapshot(id, cancellation: token);
    token.throwIfCancelled();
    cache?.saveChapterCache(
      id,
      chapterCacheEntry(
        snapshot.sourceVersion,
        snapshot.chapters,
        fingerprint: snapshot.fingerprint,
        pageCount: snapshot.pageCount,
      ),
    );
    // File refreshes must retain a reviewed library overlay. The catalog
    // projects it onto the existing chapter cache after checking its anchors.
    return _chapters(cache?.chapterCache(id)) ?? snapshot.chapters;
  }

  List<ComicChapter>? _chapters(DocumentChapterCacheEntry? entry) => entry
      ?.chapters
      .map(
        (chapter) =>
            ComicChapter(title: chapter.title, pageIndex: chapter.pageIndex),
      )
      .toList(growable: false);
}

DocumentChapterCacheEntry chapterCacheEntry(
  String? sourceVersion,
  Iterable<ComicChapter> chapters, {
  String? fingerprint,
  int? pageCount,
}) => DocumentChapterCacheEntry(
  sourceVersion: sourceVersion ?? '',
  fingerprint: fingerprint,
  pageCount: pageCount,
  chapters: chapters.map(
    (chapter) => (title: chapter.title, pageIndex: chapter.pageIndex),
  ),
);

/// Read the same directory as the reader without loading any comic pages.
Future<List<ComicChapter>> loadSeriesVolumeChapters(
  DocumentId id, {
  required Future<ComicDocument> Function(DocumentId) openDocument,
  Future<ComicDocument> Function(DocumentId, CancellationToken)?
  openVolumeDocument,
  required CancellationToken cancellation,
}) async {
  cancellation.throwIfCancelled();
  final document = openVolumeDocument == null
      ? await openDocument(id)
      : await openVolumeDocument(id, cancellation);
  try {
    cancellation.throwIfCancelled();
    return List.unmodifiable(document.embeddedComicInfo?.chapters ?? const []);
  } finally {
    await document.close();
  }
}
