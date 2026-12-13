import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:comicnotes_core/comicnotes_core.dart';

import 'comic_document.dart';
import 'epub_document.dart' show EpubPageAccess;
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
  // Only a verified v1 metadata patch may replace embedded information.
  // Older fields-only companions remain useful for filling blanks.
  final verified =
      fileSha256 != null && RegExp(r'^[a-f0-9]{64}$').hasMatch(fileSha256);
  final patch = metadata is Map ? metadata : const {};
  String? field(String name, [String? native]) {
    final value = patch[name];
    final record = fields is Map ? fields[name] : null;
    // A legacy metadata-only EPUB may be a title hint with guessed credits.
    // Replace embedded credits only for a matching explicit field record.
    final authored =
        record is Map &&
        record['value'] == value &&
        record['source'] is String &&
        record['source'] != 'file';
    if (verified &&
        value is String &&
        (authored ||
            native == null ||
            const {'title', 'volume', 'series'}.contains(name))) {
      return _nonempty(value);
    }
    final fallback =
        _nonempty(value) ?? (record is Map ? _nonempty(record['value']) : null);
    if (format == 'epub' &&
        const {'title', 'series', 'volume'}.contains(name)) {
      return fallback ?? native;
    }
    return native ?? fallback;
  }

  DateTime? date(String key, DateTime? fallback) => verified && patch[key] == ''
      ? null
      : _date(field(key, fallback?.toIso8601String().split('T').first)) ??
            fallback;
  final nativeChapters = embedded?.chapters ?? const <ComicChapter>[];
  final raw = decoded['chapters'];
  final chapters = document == null
      ? const <ComicChapter>[]
      : _chapters(raw, document.pages);
  final replace = verified && raw is List && raw.length == chapters.length;
  final direction = field('direction');
  return ComicInfo(
    mangaTag: verified ? decoded : null,
    title: field('title', embedded?.title),
    series: field('series', embedded?.series),
    number: field('volume', embedded?.number ?? field('issue')),
    issue: field('issue', embedded?.issue),
    comicInfoVolume: field(
      'comicinfo_series_volume',
      embedded?.comicInfoVolume,
    ),
    genres: field('genres', embedded?.genres),
    tags: field('tags', embedded?.tags),
    readingDirection: switch (direction) {
      'rtl' => 'rightToLeft',
      'ltr' => 'leftToRight',
      _ => embedded?.readingDirection,
    },
    extraMetadata: {
      ...?embedded?.extraMetadata,
      for (final name in const [
        'aliases',
        'localized_title',
        'series_start_year',
        'chapter_range',
        'cover_url',
      ])
        if (field(name) case final String value) name: value,
    },
    publicationFormat: embedded?.publicationFormat,
    writer: field('author', embedded?.writer),
    penciller: field('artist', embedded?.penciller),
    translator: field('translator', embedded?.translator),
    publisher: field('publisher', embedded?.publisher),
    imprint: field('imprint', embedded?.imprint),
    edition: field('edition', embedded?.edition),
    summary: field('description', embedded?.summary),
    gtin: field('isbn', embedded?.gtin),
    web: field('url', embedded?.web),
    languageIso: field('language', embedded?.languageIso),
    originalTitle: field('original_title', embedded?.originalTitle),
    originalLanguageIso: field(
      'original_language',
      embedded?.originalLanguageIso,
    ),
    isManga: embedded?.isManga ?? false,
    releaseDate: date('publication_date', embedded?.releaseDate),
    originalReleaseDate: date(
      'original_publication_date',
      embedded?.originalReleaseDate,
    ),
    chapters: replace || nativeChapters.isEmpty ? chapters : nativeChapters,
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

/// The v1 EPUB position is a spine index and an optional XHTML element ID.
/// Older Manjian files can instead use a page index and a synthetic #image-N
/// resource. Never let a contradictory ID retarget such a legacy chapter.
final class _EpubSidecarPages {
  _EpubSidecarPages(this.pages) {
    for (final (index, page) in pages.indexed) {
      final spine = page.epubSpineIndex!;
      final path = page.epubSpineResource!;
      if (!_first.containsKey(spine)) {
        _first[spine] = index;
        _byPath[path] = _byPath.containsKey(path) ? null : spine;
      }
      if (page.epubImageIndex != null) {
        for (final id in page.epubFragments) {
          _images[(spine, id)] = index;
        }
      }
    }
  }

  final List<ComicPage> pages;
  final _first = <int, int>{};
  final _byPath = <String, int?>{};
  final _images = <(int, String), int>{};

  int? resolve(
    String? resource,
    Object? rawIndex,
    String? fragment,
    int? legacy,
  ) {
    final index = rawIndex is int ? rawIndex : null;
    final asPage = index != null && index >= 0 && index < pages.length
        ? pages[index]
        : null;
    final exact = _first[index];
    if (resource != null && !_byPath.containsKey(resource)) {
      if (legacy == null) return null;
      final page = pages[legacy];
      if (fragment != null &&
          page.epubImageIndex != null &&
          !page.epubFragments.contains(fragment))
        return null;
      return legacy;
    }
    if (resource == null && fragment == null) return legacy;
    final bySpine =
        exact != null &&
        (resource == null || pages[exact].epubSpineResource == resource);
    final spine = bySpine ? index : _byPath[resource];
    final first = _first[spine];
    if (spine == null || first == null) return null;
    // Fast reopens of a single-image spine item deliberately avoid loading
    // XHTML fragments. There is only one possible image in that case.
    if (pages[first].epubImageIndex == null) return first;
    if (fragment != null) {
      final image = _images[(spine, fragment)];
      if (!bySpine && asPage?.epubSpineIndex == spine && image != index)
        return null;
      return image;
    }
    if (!bySpine && asPage?.epubSpineIndex == spine) return index;
    return first;
  }
}

List<ComicChapter> _chapters(Object? chapters, List<ComicPage> pages) {
  if (chapters is! List || chapters.isEmpty || chapters.length > 4096)
    return const [];
  final byResource = <String, int?>{};
  for (var i = 0; i < pages.length; i++) {
    final page = pages[i];
    for (final resource in {page.locator.entryName, ?page.chapterResource}) {
      byResource[resource] = byResource.containsKey(resource) ? null : i;
    }
  }

  final epub = pages.isNotEmpty && pages.first.epubSpineIndex != null
      ? _EpubSidecarPages(pages)
      : null;
  final result = <ComicChapter>[];
  for (final chapter in chapters) {
    if (chapter is! Map || chapter['start'] is! Map) continue;
    final title = _nonempty(chapter['title']);
    if (title == null || title.length > 4096 || title.contains('\u0000'))
      continue;
    final start = chapter['start'] as Map;
    final resource = _nonempty(start['resource']);
    final index = start['index'];
    final validIndex = index is int && index >= 0 && index < pages.length;
    final legacy = resource == null
        ? (validIndex ? index : null)
        : validIndex &&
              (pages[index].locator.entryName == resource ||
                  pages[index].chapterResource == resource)
        ? index
        : byResource[resource];
    final fragment = _nonempty(start['fragment']);
    if (fragment != null &&
        (fragment.length > 512 || fragment.contains('\u0000')))
      continue;
    final target = epub == null
        ? legacy
        : epub.resolve(resource, index, fragment, legacy);
    if (target != null) {
      String? part(Object? value, [int limit = 512]) {
        final text = _nonempty(value);
        return text == null || text.length > limit || text.contains('\u0000')
            ? null
            : text;
      }

      result.add(
        ComicChapter(
          title: title,
          pageIndex: target,
          id: part(chapter['id']),
          parentId: part(chapter['parent_id']),
          number: part(chapter['number'], 64),
          fragment: part(start['fragment']),
        ),
      );
    }
  }
  // Reject broken graphs without allowing a companion to break the editor.
  final parents = <String, String?>{};
  for (final chapter in result) {
    final id = chapter.id;
    if (id == null) {
      if (chapter.parentId != null) return const [];
      continue;
    }
    if (parents.containsKey(id)) return const [];
    parents[id] = chapter.parentId;
  }
  final done = <String>{};
  for (final id in parents.keys) {
    final path = <String>{};
    String? next = id;
    while (next != null && !done.contains(next)) {
      if (!path.add(next) || !parents.containsKey(next)) return const [];
      next = parents[next];
    }
    done.addAll(path);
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
  bool get rightToLeft => switch (embeddedComicInfo.readingDirection) {
    'rightToLeft' => true,
    'leftToRight' => false,
    _ => _inner.prefersRightToLeft,
  };
  @override
  Future<Uint8List> readCover() => _inner.coverBytes();
  @override
  void stopPendingReads() => _inner.stopPendingReads();
  @override
  FutureOr<void> close() => _inner.close();
}
