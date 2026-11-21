import 'dart:typed_data';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';

/// Guard outside CBZ and its block cache: even cache hits cannot bypass revoke.
class SessionDocument
    implements
        ComicDocument,
        ComicPresentation,
        ComicInfoDocument,
        DeferredComicInfoDocument,
        ComicReadShutdown,
        CancellableComicPageReads,
        EpubResourceDocument {
  SessionDocument(this.inner, this.session);
  final ComicDocument inner;
  final SourceSession session;
  @override
  EpubPublication? get epubPublication => inner.epubPublication;
  @override
  Future<EpubResource> readEpubResource(String path) =>
      session.protect(() => inner.readEpubResource(path));
  @override
  ComicInfo? get embeddedComicInfo => inner.embeddedComicInfo;
  @override
  Future<ComicInfo?> loadComicInfo() => session.protect(inner.loadComicInfo);
  @override
  Future<ComicInfoLoadResult> loadComicInfoResult({bool retry = false}) async {
    try {
      return await session.protect(
        () => inner.loadComicInfoResult(retry: retry),
      );
    } on SourceException catch (error) {
      if (error.kind != SourceErrorKind.cancelled) rethrow;
      return (info: embeddedComicInfo, status: ComicInfoLoadStatus.cancelled);
    }
  }

  @override
  bool get hasDeferredComicInfo => inner.hasDeferredComicInfo;
  @override
  CancellableComicPageRead? get cancellablePageRead {
    final read = inner.cancellablePageRead;
    return read == null
        ? null
        : (index, cancellation) =>
              session.protect(() => read(index, cancellation));
  }

  @override
  bool get rightToLeft => inner.prefersRightToLeft;
  @override
  Future<Uint8List> readCover() => session.protect(() => inner.coverBytes());
  @override
  DocumentId get id => inner.id;
  @override
  String get fingerprint => inner.fingerprint;
  @override
  int get pageCount => inner.pageCount;
  @override
  List<ComicPage> get pages => inner.pages;
  @override
  ComicPage pageAt(int index) => inner.pageAt(index);
  @override
  List<DocumentPage> get documentPages => inner.documentPages;
  @override
  Future<Uint8List> readPage(int index) =>
      session.protect(() => inner.readPage(index));
  @override
  void stopPendingReads() => inner.stopPendingReads();
  @override
  Future<void> close() async => await inner.close();
}
