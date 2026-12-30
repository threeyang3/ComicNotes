import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:crypto/crypto.dart';
import 'package:html/dom.dart';
import 'package:html/parser.dart' as html_parser;

import 'discovery_store.dart';
import 'metadata_identity.dart';
import 'serialization_status.dart';
import 'series_metadata.dart';
import 'wikipedia_publication.dart';
import 'wikipedia_publication_client.dart';

/// Fetches native Japanese manga metadata from Japanese Wikipedia
/// (`ja.wikipedia.org`), enriching covers via openBD / NDL when a Japanese
/// ISBN is present in `書誌情報`.
class JapaneseWikipediaMetadataProvider implements SeriesMetadataProvider {
  JapaneseWikipediaMetadataProvider(
    this.store,
    this.directory, {
    WikipediaPublicationClient? client,
    HttpClient Function()? createHttpClient,
    DateTime Function()? now,
  }) : _client =
           client ??
           WikipediaPublicationClient(
             source: PublicationSource.japaneseWikipedia,
           ),
       _createHttpClient = createHttpClient ?? HttpClient.new,
       _now = now ?? DateTime.now;

  final DiscoveryStore store;
  final String directory;
  final WikipediaPublicationClient _client;
  final HttpClient Function() _createHttpClient;
  final DateTime Function() _now;

  static const _maxSearchPages = 4;
  static const _maxCoverBytes = 10 * 1024 * 1024;

  @override
  Future<List<SeriesMetadata>> search(
    String query, {
    bool refresh = false,
  }) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const [];
    final key = 'ja-wiki-meta-search:v2:${trimmed.toLowerCase()}';
    if (!refresh) {
      final cached = store.cached(key);
      if (cached is List) {
        return [
          for (final item in cached)
            if (item is Map) SeriesMetadata(Map<String, dynamic>.from(item)),
        ];
      }
    }
    final candidates = await _client.search(trimmed);
    final results = <SeriesMetadata>[];
    Object? failure;
    for (final candidate in candidates.take(_maxSearchPages)) {
      try {
        final page = await _client.fetch(link: candidate.uri.toString());
        final parsed = parseJapaneseWikipediaPage(page, today: _now());
        if (parsed != null) results.add(parsed);
      } on Exception catch (error) {
        failure ??= error;
      }
    }
    if (failure != null) {
      if (results.isEmpty) throw failure;
      return PartialMetadataResults(results);
    }
    store.cache(key, [for (final item in results) item.data]);
    return results;
  }

  @override
  Future<SeriesMetadata> subject(String link, {bool refresh = false}) async {
    final trimmed = link.trim();
    final pageId = int.tryParse(trimmed);
    final cacheKey = 'ja-wiki-meta-subject:v2:$trimmed';
    if (!refresh) {
      final cached = store.cached(cacheKey);
      if (cached is Map) {
        return SeriesMetadata(Map<String, dynamic>.from(cached));
      }
    }
    final page = pageId != null
        ? await _client.fetch(pageId: pageId)
        : await _client.fetch(link: trimmed);
    final parsed = parseJapaneseWikipediaPage(page, today: _now());
    if (parsed == null) {
      throw FormatException(tr('请选择漫画条目（系列、单行本或短篇），不支持动画、小说或画集。'));
    }
    store.cache(cacheKey, parsed.data);
    return parsed;
  }

  @override
  Future<SeriesMetadata> artwork(SeriesMetadata value) async {
    final isbn = japaneseCoverIsbn(value.data);
    final ndl = isbn == null
        ? null
        : 'https://ndlsearch.ndl.go.jp/thumbnail/$isbn.jpg';
    var imageUrl = value.image;
    // An ISBN-only result can reuse the NDL image without contacting openBD.
    if (imageUrl == null && ndl != null && _cachedCover(ndl) != null) {
      imageUrl = ndl;
    }
    if (imageUrl == null && isbn != null) {
      imageUrl = await _lookupOpenBdCover(isbn);
    }
    for (final url in <String>{?imageUrl, ?ndl}) {
      final local = await _downloadCover(url);
      if (local != null) {
        return SeriesMetadata(
          {...value.data, 'image': url, 'coverLocal': local.uri.toString()}
            ..remove('localImage'),
        );
      }
    }
    return SeriesMetadata(
      {...value.data}
        ..remove('localImage')
        ..remove('coverLocal'),
    );
  }

  File _coverFile(String url) =>
      File('$directory/${sha256.convert(utf8.encode(url))}.img');

  File? _cachedCover(String url) {
    final file = _coverFile(url);
    if (FileSystemEntity.typeSync(file.path, followLinks: false) !=
        FileSystemEntityType.file) {
      return null;
    }
    final length = file.lengthSync();
    return length > 0 && length <= _maxCoverBytes ? file : null;
  }

  Future<String?> _lookupOpenBdCover(String isbn) async {
    final client = _createHttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      final uri = Uri.https('api.openbd.jp', '/v1/get', {'isbn': isbn});
      final req = await client.getUrl(uri);
      req.headers.set(HttpHeaders.acceptHeader, 'application/json');
      final res = await req.close().timeout(const Duration(seconds: 10));
      if (res.statusCode != 200) return null;
      final bytes = <int>[];
      await for (final chunk in res.timeout(const Duration(seconds: 10))) {
        if (bytes.length + chunk.length > 1024 * 1024) return null;
        bytes.addAll(chunk);
      }
      final decoded = jsonDecode(utf8.decode(bytes));
      if (decoded is List && decoded.isNotEmpty && decoded.first is Map) {
        final summary = (decoded.first as Map)['summary'];
        if (summary is Map && summary['cover'] is String) {
          final cover = (summary['cover'] as String).trim();
          final parsed = Uri.tryParse(cover);
          if (parsed != null &&
              parsed.scheme == 'https' &&
              parsed.userInfo.isEmpty &&
              !parsed.hasPort &&
              parsed.host == 'cover.openbd.jp') {
            return cover;
          }
        }
      }
    } catch (_) {
      // Best-effort cover lookup.
    } finally {
      client.close(force: true);
    }
    return null;
  }

  Future<File?> _downloadCover(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.hasPort ||
        uri.userInfo.isNotEmpty ||
        !const {'cover.openbd.jp', 'ndlsearch.ndl.go.jp'}.contains(uri.host)) {
      return null;
    }
    if (_cachedCover(url) case final hit?) return hit;
    final file = _coverFile(url);
    final client = _createHttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      final req = await client.getUrl(uri);
      final res = await req.close().timeout(const Duration(seconds: 15));
      if (res.statusCode != 200) return null;
      final contentType = res.headers.contentType?.mimeType ?? '';
      if (!contentType.startsWith('image/')) return null;
      final bytes = <int>[];
      await for (final chunk in res.timeout(const Duration(seconds: 15))) {
        if (bytes.length + chunk.length > _maxCoverBytes) return null;
        bytes.addAll(chunk);
      }
      if (bytes.isEmpty) return null;
      Directory(directory).createSync(recursive: true);
      final tmp = File(
        '${file.path}.$pid.${DateTime.now().microsecondsSinceEpoch}.tmp',
      );
      try {
        tmp.writeAsBytesSync(bytes, flush: true);
        return tmp.renameSync(file.path);
      } finally {
        if (tmp.existsSync()) tmp.deleteSync();
      }
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }
}

/// Parses a Japanese Wikipedia manga page into native Japanese [SeriesMetadata].
/// Returns `null` if the page does not have a primary manga infobox.
SeriesMetadata? parseJapaneseWikipediaPage(
  WikipediaPage page, {
  required DateTime today,
}) {
  final document = html_parser.parseFragment(page.html);
  final fields = wikiMangaInfoboxFields(document, primaryWikipediaOnly: true);
  if (fields == null) return null;

  final title = _cleanJapaneseTitle(page.identity.title);
  final authors = <String>{};
  final publishers = <String>{};
  final tags = <String>[];
  final seenTags = <String>{};
  String? releaseDate;

  for (final (key, cell) in fields) {
    final lines = _cellLines(cell);
    if (const {'作者', '原作', '作画', '漫画'}.contains(key)) {
      // l10n-ignore
      authors.addAll(lines);
    } else if (key == '出版社') {
      // l10n-ignore
      publishers.addAll(lines);
    } else if (key == 'ジャンル') {
      // l10n-ignore
      for (final line in lines) {
        for (final part in line.split(RegExp(r'[、・,/／]'))) {
          final tag = part.trim();
          if (tag.isNotEmpty && seenTags.add(tag)) tags.add(tag);
        }
      }
    } else if (releaseDate == null &&
        // l10n-ignore
        const {'発表期間', '連載期間', '出版期間'}.contains(key)) {
      // l10n-ignore
      // l10n-ignore
      final m =
          RegExp(r'(\d{4})年(\d{1,2})月(?:(\d{1,2})日)?') // l10n-ignore
              .firstMatch(lines.join(' '));
      if (m != null) {
        final y = m[1]!;
        final mo = m[2]!.padLeft(2, '0');
        final d = m[3]?.padLeft(2, '0');
        releaseDate = d == null ? '$y-$mo' : '$y-$mo-$d';
      }
    }
  }

  final pub = WikipediaPublicationParser.parse(
    page.html,
    today: today,
    japaneseWikipedia: true,
  );
  final volumeCount = pub.ranges
      .map((r) => r.japaneseVolumeCount)
      .nonNulls
      .singleOrNull;
  final status = pub.serialization?.status.name;
  final summary = _extractJapaneseSummary(document);
  final firstIsbn = pub.japaneseFirstVolumeIsbn;

  return SeriesMetadata({
    'provider': 'ja_wikipedia',
    'id': page.identity.pageId,
    'url': page.identity.uri.toString(),
    'name': title,
    'name_cn': '',
    'series': true,
    'aliases': const <String>[],
    'author': authors.join(' / '),
    'publisher': publishers.isEmpty ? null : publishers.join('、'),
    'releaseDate': releaseDate,
    'publicationStatus': status == 'unknown' ? null : status,
    'volumeCount': volumeCount,
    'summary': summary,
    'tags': tags,
    'isbn': ?firstIsbn,
  });
}

String _cleanJapaneseTitle(String raw) =>
    raw.replaceFirst(RegExp(r'\s*\((?:漫画|マンガ)\)$'), '').trim(); // l10n-ignore

List<String> _cellLines(Element cell) {
  final copy = cell.clone(true);
  for (final n in copy.querySelectorAll(
    'sup.reference,.mw-editsection,[hidden],script,style,template',
  )) {
    n.remove();
  }
  const marker = '\u241e';
  for (final br in copy.querySelectorAll('br')) {
    br.replaceWith(Text(marker));
  }
  for (final item in copy.querySelectorAll('li,dd')) {
    item.append(Text(marker));
  }
  return copy.text
      .split(marker)
      .map((s) => s.replaceAll(RegExp(r'\s+'), ' ').trim())
      .where((s) => s.isNotEmpty)
      .toList();
}

String _extractJapaneseSummary(DocumentFragment document) {
  // Prefer the explicit あらすじ section when available; otherwise use the lead paragraph.
  final elements = document.querySelectorAll('h2,h3,p');
  var inSynopsis = false;
  final synopsis = <String>[];
  String? lead;
  for (final el in elements) {
    if (_inTable(el)) continue;
    if (el.localName == 'h2' || el.localName == 'h3') {
      final heading = _cleanText(el);
      if (inSynopsis) break;
      if (heading == 'あらすじ' || heading == 'ストーリー') {
        // l10n-ignore
        inSynopsis = true;
      }
      continue;
    }
    final text = _cleanText(el);
    if (text.isEmpty) continue;
    if (inSynopsis) {
      synopsis.add(text);
      if (synopsis.length >= 2) break;
    } else if (lead == null && text.length >= 20) {
      lead = text;
    }
  }
  if (synopsis.isNotEmpty) return synopsis.join('\n\n');
  return lead ?? '';
}

String _cleanText(Element element) {
  final copy = element.clone(true);
  for (final n in copy.querySelectorAll(
    'sup.reference,.mw-editsection,[hidden],script,style,template',
  )) {
    n.remove();
  }
  return copy.text.replaceAll(RegExp(r'\s+'), ' ').trim();
}

bool _inTable(Element el) {
  for (var p = el.parent; p != null; p = p.parent) {
    if (p.localName == 'table') return true;
  }
  return false;
}

/// Routes new metadata lookups to Bangumi (Chinese UI) or Japanese Wikipedia
/// (Japanese UI) while preserving the original source of existing saved records.
class LocaleAwareMetadataProvider implements SeriesMetadataProvider {
  LocaleAwareMetadataProvider({required this.bangumi, required this.japanese});

  final BangumiMetadataProvider bangumi;
  final JapaneseWikipediaMetadataProvider japanese;

  @override
  Future<List<SeriesMetadata>> search(String query, {bool refresh = false}) =>
      AppLocale.isJapanese
      ? japanese.search(query, refresh: refresh)
      : bangumi.search(query, refresh: refresh);

  @override
  Future<SeriesMetadata> subject(String link, {bool refresh = false}) {
    final trimmed = link.trim();
    if (WikipediaPublicationClient.sourceForLink(trimmed) ==
        PublicationSource.japaneseWikipedia) {
      return japanese.subject(trimmed, refresh: refresh);
    }
    final uri = Uri.tryParse(trimmed);
    if (uri != null &&
        const {'bgm.tv', 'bangumi.tv', 'chii.in'}.contains(uri.host)) {
      return bangumi.subject(trimmed, refresh: refresh);
    }
    return AppLocale.isJapanese
        ? japanese.subject(trimmed, refresh: refresh)
        : bangumi.subject(trimmed, refresh: refresh);
  }

  /// Refresh the bound identity even if the article title or UI language changed.
  Future<SeriesMetadata> refreshStored(SeriesMetadata value) =>
      switch (value.provider) {
        'ja_wikipedia' => japanese.subject('${value.id}', refresh: true),
        'bangumi' => bangumi.subject('${value.id}', refresh: true),
        _ => throw const FormatException('Unknown metadata provider'),
      };

  @override
  Future<SeriesMetadata> artwork(SeriesMetadata value) =>
      value.isJapaneseWikipedia
      ? japanese.artwork(value)
      : bangumi.artwork(value);

  void dispose() {
    bangumi.dispose();
  }
}
