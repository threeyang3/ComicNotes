import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:comicnotes_core/comicnotes_core.dart';

import 'comic_document.dart';
import 'epub_publication.dart';

const mangaTagSidecarSuffix = '.mangatag.json';
const mangaTagSidecarMaxBytes = 1024 * 1024;

/// Attaches metadata without changing the document's identity or page order.
ComicDocument withMangaTagSidecar(
  ComicDocument document,
  String json, {
  required String format,
  String? fileSha256,
}) {
  final info = parseMangaTagSidecar(
    json,
    document,
    format: format,
    fileSha256: fileSha256,
  );
  return info == null ? document : _MangaTagDocument(document, info);
}

/// Reads MangaTag metadata alongside the file's embedded fields.
ComicInfo? parseMangaTagSidecar(
  String json,
  ComicDocument document, {
  required String format,
  String? fileSha256,
}) => _parseMangaTag(
  json,
  format: format,
  fileSha256: fileSha256,
  document: document,
);

/// Read bibliographic metadata without opening or indexing the comic.
ComicInfo? parseMangaTagMetadata(
  String json, {
  required String format,
  String? fileSha256,
}) => _parseMangaTag(json, format: format, fileSha256: fileSha256);

ComicInfo? _parseMangaTag(
  String json, {
  required String format,
  String? fileSha256,
  ComicDocument? document,
}) {
  final Object? decoded;
  try {
    decoded = jsonDecode(json);
  } on FormatException {
    return null;
  }
  if (decoded is! Map<String, dynamic> ||
      decoded['version'] != 1 ||
      decoded['format'] != format ||
      (fileSha256 != null && decoded['sha256'] != fileSha256)) {
    return null;
  }

  final embedded = document?.embeddedComicInfo;
  final metadata = decoded['metadata'];
  final fields = decoded['fields'];
  if (metadata is! Map && fields is! Map && decoded['chapters'] is! List) {
    return null;
  }
  String? field(String name) {
    final value = metadata is Map ? _nonempty(metadata[name]) : null;
    final record = fields is Map ? fields[name] : null;
    return value ?? (record is Map ? _nonempty(record['value']) : null);
  }

  // Manjian writes edited EPUB titles and series to the sidecar.
  String? titleField(String? native, String? edited) =>
      format == 'epub' ? edited ?? native : native ?? edited;
  return ComicInfo(
    title: titleField(embedded?.title, field('title')),
    series: titleField(embedded?.series, field('series')),
    number: titleField(embedded?.number, field('volume') ?? field('issue')),
    publicationFormat: embedded?.publicationFormat,
    writer: embedded?.writer ?? field('author'),
    penciller: embedded?.penciller ?? field('artist'),
    translator: embedded?.translator ?? field('translator'),
    publisher: embedded?.publisher ?? field('publisher'),
    imprint: embedded?.imprint ?? field('imprint'),
    edition: embedded?.edition ?? field('edition'),
    summary: embedded?.summary ?? field('description'),
    gtin: embedded?.gtin ?? field('isbn'),
    web: embedded?.web ?? field('url'),
    languageIso: embedded?.languageIso ?? field('language'),
    originalTitle: embedded?.originalTitle ?? field('original_title'),
    originalLanguageIso:
        embedded?.originalLanguageIso ?? field('original_language'),
    isManga: embedded?.isManga ?? false,
    releaseDate: embedded?.releaseDate ?? _date(field('publication_date')),
    originalReleaseDate:
        embedded?.originalReleaseDate ??
        _date(field('original_publication_date')),
    chapters: embedded != null && embedded.chapters.isNotEmpty
        ? embedded.chapters
        : document == null
        ? const []
        : _chapters(decoded['chapters'], document.pages),
  );
}

String? _nonempty(Object? value) {
  if (value is! String) return null;
  final trimmed = value.trim();
  return trimmed.isEmpty ? null : trimmed;
}

DateTime? _date(String? text) {
  if (text == null) return null;
  final date = DateTime.tryParse('${text}T00:00:00Z');
  return date != null && date.toIso8601String().split('T').first == text
      ? date
      : null;
}

List<ComicChapter> _chapters(Object? chapters, List<ComicPage> pages) {
  if (chapters is! List || chapters.isEmpty) return const [];
  final byResource = <String, int?>{};
  for (var i = 0; i < pages.length; i++) {
    final page = pages[i];
    for (final resource in {page.locator.entryName, ?page.chapterResource}) {
      byResource[resource] = byResource.containsKey(resource) ? null : i;
    }
  }

  final result = <ComicChapter>[];
  for (final chapter in chapters) {
    if (chapter is! Map || chapter['start'] is! Map) continue;
    final title = _nonempty(chapter['title']);
    if (title == null) continue;
    final start = chapter['start'] as Map;
    final resource = _nonempty(start['resource']);
    final index = start['index'];
    final validIndex = index is int && index >= 0 && index < pages.length;
    final target = resource == null
        ? (validIndex ? index : null)
        : validIndex &&
              (pages[index].locator.entryName == resource ||
                  pages[index].chapterResource == resource)
        ? index
        : byResource[resource];
    if (target != null) {
      result.add(ComicChapter(title: title, pageIndex: target));
    }
  }
  return List.unmodifiable(result);
}

class _MangaTagDocument extends ComicDocument
    implements
        ComicPresentation,
        ComicInfoDocument,
        EpubResourceDocument,
        ComicReadShutdown,
        CancellableComicPageReads {
  _MangaTagDocument(this._inner, this.embeddedComicInfo);

  final ComicDocument _inner;
  @override
  EpubPublication? get epubPublication => _inner.epubPublication;
  @override
  Future<EpubResource> readEpubResource(String path) =>
      _inner.readEpubResource(path);
  @override
  final ComicInfo embeddedComicInfo;
  @override
  DocumentId get id => _inner.id;
  @override
  String get fingerprint => _inner.fingerprint;
  @override
  List<ComicPage> get pages => _inner.pages;
  @override
  List<DocumentPage> get documentPages => _inner.documentPages;
  @override
  Future<Uint8List> readPage(int index) => _inner.readPage(index);
  @override
  CancellableComicPageRead? get cancellablePageRead =>
      _inner.cancellablePageRead;
  @override
  bool get rightToLeft => _inner.prefersRightToLeft;
  @override
  Future<Uint8List> readCover() => _inner.coverBytes();
  @override
  void stopPendingReads() => _inner.stopPendingReads();
  @override
  FutureOr<void> close() => _inner.close();
}
