import 'dart:convert';

import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:crypto/crypto.dart';

const mangaTagFields = {
  EditorialField.title: 'title',
  EditorialField.seriesTitle: 'series',
  EditorialField.originalTitle: 'original_title',
  EditorialField.localizedTitle: 'localized_title',
  EditorialField.seriesStartYear: 'series_start_year',
  EditorialField.aliases: 'aliases',
  EditorialField.writer: 'author',
  EditorialField.penciller: 'artist',
  EditorialField.translator: 'translator',
  EditorialField.issue: 'issue',
  EditorialField.comicInfoVolume: 'comicinfo_series_volume',
  EditorialField.number: 'volume',
  EditorialField.edition: 'edition',
  EditorialField.publisher: 'publisher',
  EditorialField.imprint: 'imprint',
  EditorialField.releaseDate: 'publication_date',
  EditorialField.japaneseReleaseDate: 'original_publication_date',
  EditorialField.isbn: 'isbn',
  EditorialField.summary: 'description',
  EditorialField.language: 'language',
  EditorialField.originalLanguage: 'original_language',
  EditorialField.sourceLinks: 'url',
  EditorialField.readingDirection: 'direction',
  EditorialField.genres: 'genres',
  EditorialField.tags: 'tags',
  EditorialField.chapterRange: 'chapter_range',
  EditorialField.coverUrl: 'cover_url',
};

// UUID v5 under the URL namespace, compatible with MangaTag's file-local IDs.
String _entityId(String digest, String kind) {
  final hex = sha1.convert([
    0x6b,
    0xa7,
    0xb8,
    0x11,
    0x9d,
    0xad,
    0x11,
    0xd1,
    0x80,
    0xb4,
    0x00,
    0xc0,
    0x4f,
    0xd4,
    0x30,
    0xc8,
    ...utf8.encode('mangatag:$digest:$kind'),
  ]).toString();
  final variant = (int.parse(hex[16], radix: 16) & 3 | 8).toRadixString(16);
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-5${hex.substring(13, 16)}-'
      '$variant${hex.substring(17, 20)}-${hex.substring(20, 32)}';
}

String encodeMangaTag({
  required ComicDocument document,
  required String format,
  required String digest,
  required EditorialContent content,
  required Map<EditorialField, String?> displayed,
  required List<EditorialChapter> chapters,
  List<EpubChapterAnchor>? anchors,
}) {
  final prior = document.embeddedComicInfo?.mangaTag;
  final ids = prior?['ids'];
  final oldFields = prior?['fields'];
  final oldHistory = prior?['history'];
  final priorValues = prior?['metadata'];
  final fields = <String, Object>{};
  final metadata = <String, String>{};
  final history = <String, List<Object?>>{};
  for (final item in mangaTagFields.entries) {
    final key = item.value;
    final explicit = content.metadata.containsKey(item.key);
    final previous = oldFields is Map ? oldFields[key] : null;
    final saved = priorValues is Map ? priorValues[key] : null;
    final value = displayed[item.key];
    if (!explicit && saved == null && value == null) continue;
    final encoded = switch (value) {
      'rightToLeft' when item.key == EditorialField.readingDirection => 'rtl',
      'leftToRight' when item.key == EditorialField.readingDirection => 'ltr',
      _ => value ?? '',
    };
    // A file's unchanged data retains its precision, e.g. a year-only date.
    final current = !explicit && saved is String ? saved : encoded;
    metadata[key] = current;
    final records = oldHistory is Map ? oldHistory[key] : null;
    if (records is List) {
      history[key] = <Object?>[...records.whereType<Map>()];
    }
    if (previous is Map && previous['value'] == current) {
      fields[key] = previous;
    } else {
      if (previous is Map && previous['value'] is String) {
        (history[key] ??= []).add(previous);
      }
      fields[key] = {
        'value': current,
        'source': content.provenance[item.key] ?? 'manjian',
      };
    }
  }
  final oldChapters = prior?['chapters'];
  final byId = {
    if (oldChapters is List)
      for (final c in oldChapters.whereType<Map>())
        if (c['id'] is String) c['id']: c,
  };
  Map<String, Object?> chapterData(int i, EditorialChapter chapter) {
    final old = byId[chapter.id];
    final start = old?['start'];
    final page = document.pageAt(chapter.pageIndex);
    final anchor = anchors != null && anchors.isNotEmpty ? anchors[i] : null;
    final resource =
        anchor?.resource ??
        page.epubSpineResource ??
        (format == 'pdf' ? '' : page.chapterResource ?? page.locator.entryName);
    final index = page.epubSpineIndex ?? chapter.pageIndex;
    final needsFragment = (page.epubImageIndex ?? 0) > 0;
    final fragment =
        anchor?.fragment ??
        chapter.fragment ??
        (needsFragment ? page.epubFragments.firstOrNull : null);
    if (needsFragment && fragment == null) {
      throw FormatException(tr('同一 EPUB 阅读页有多张图片，请导出新 EPUB 与侧车以创建页内锚点。'));
    }
    if (anchor == null &&
        page.epubImageIndex != null &&
        fragment != null &&
        !page.epubFragments.contains(fragment)) {
      throw FormatException(tr('页面锚点失效，请重新指定起始页。'));
    }
    final same =
        start is Map &&
        start['index'] == index &&
        (start['resource'] ?? '') == resource &&
        (start['fragment'] ?? '') == (fragment ?? '');
    return {
      'id': chapter.id,
      'title': chapter.title,
      'number': chapter.number ?? '',
      'parent_id': chapter.parentId,
      'source': old?['source'] is String ? old!['source'] : chapter.source,
      'edited': content.overridesChapters || old?['edited'] == true,
      if (same && old?['confidence'] is num) 'confidence': old!['confidence'],
      if (same && old?['end'] is Map) 'end': old!['end'],
      'start': {
        'index': index,
        'resource': resource,
        'fragment': ?fragment,
        if (same && start['destination'] is List)
          'destination': start['destination'],
      },
    };
  }

  final text = jsonEncode({
    'version': 1,
    'format': format,
    'sha256': digest,
    'metadata': metadata,
    'ids': {
      for (final kind in ['series', 'edition', 'volume'])
        kind: ids is Map && ids[kind] is String
            ? ids[kind]
            : _entityId(prior?['sha256'] as String? ?? digest, kind),
    },
    'fields': fields,
    'history': history,
    // Omission leaves native navigation alone. An explicit [] means delete.
    if (!content.overridesChapters &&
        oldChapters is List &&
        document.epubPublication != null &&
        oldChapters.length == document.embeddedComicInfo?.chapters.length)
      'chapters': oldChapters
    else if (content.overridesChapters ||
        (oldChapters is List && chapters.isNotEmpty))
      'chapters': [
        for (final (i, chapter) in chapters.indexed) chapterData(i, chapter),
      ]
    else if (oldChapters is List && oldChapters.isEmpty)
      'chapters': <Object>[],
  });
  if (utf8.encode(text).length > mangaTagSidecarMaxBytes) {
    throw FormatException(tr('兼容侧车超过 1 MiB，请使用完整章节 JSON。'));
  }
  return text;
}
