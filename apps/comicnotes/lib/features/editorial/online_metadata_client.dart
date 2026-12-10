import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:html/parser.dart' as html;
import 'package:xml/xml.dart';

import 'online_metadata_match.dart';
import 'taiwan_isbn_catalog.dart';

abstract interface class OnlineMetadataSearcher {
  Future<List<OnlineMetadataCandidate>> search(
    OnlineMetadataSource source,
    String query, {
    bool refresh = false,
    int? volume,
  });
  void close();
}

abstract interface class OnlinePublisherLookup {
  bool supportsPublisher(OnlineMetadataCandidate candidate);
  Future<PublisherVolumeMetadata?> supplementPublisher(
    OnlineMetadataCandidate candidate,
  );
}

/// Fixed catalogue APIs and one ISBN-addressed official publisher page.
/// Network access is explicit, serial and bounded to protect reader latency.
class OnlineMetadataClient
    implements OnlineMetadataSearcher, OnlinePublisherLookup {
  OnlineMetadataClient({
    HttpClient Function()? clientFactory,
    DateTime Function()? clock,
  }) : _clientFactory = clientFactory ?? HttpClient.new,
       _now = clock ?? DateTime.now;

  final HttpClient Function() _clientFactory;
  final DateTime Function() _now;
  final _active = <HttpClient>{};
  final _cache = <String, (DateTime, List<OnlineMetadataCandidate>)>{};
  final _backoff = <String, DateTime>{};
  final _publisherBooks = <String, PublisherVolumeMetadata>{};
  Future<void> _queue = Future<void>.value();
  DateTime? _lastRequest;
  bool _closed = false;

  @override
  Future<List<OnlineMetadataCandidate>> search(
    OnlineMetadataSource source,
    String query, {
    bool refresh = false,
    int? volume,
  }) {
    final trimmed = query.trim();
    if (trimmed.isEmpty || trimmed.length > 160 || trimmed.contains('\u0000')) {
      throw FormatException(tr('请输入不超过 160 字的书名或 ISBN。'));
    }
    if (_closed) throw StateError(tr('检索已取消。'));
    final targetVolume = source == OnlineMetadataSource.taiwanIsbn
        ? volume
        : null;
    final key = '${source.name}:$targetVolume:$trimmed';
    final prior = _cache[key];
    if (!refresh && prior != null && _now().isBefore(prior.$1)) {
      return Future.value(prior.$2);
    }
    final task = _queue.then((_) async {
      if (_closed) throw StateError(tr('检索已取消。'));
      final last = _lastRequest;
      if (last != null) {
        final interval = _now().difference(last);
        if (interval < const Duration(milliseconds: 1250)) {
          await Future<void>.delayed(
            const Duration(milliseconds: 1250) - interval,
          );
        }
      }
      if (_closed) throw StateError(tr('检索已取消。'));
      _lastRequest = _now();
      final results = List<OnlineMetadataCandidate>.unmodifiable(
        await _load(source, trimmed, volume: targetVolume),
      );
      if (_closed) throw StateError(tr('检索已取消。'));
      _cache.removeWhere((_, entry) => !_now().isBefore(entry.$1));
      if (_cache.length >= 32) _cache.remove(_cache.keys.first);
      _cache[key] = (_now().add(const Duration(minutes: 15)), results);
      return results;
    });
    _queue = task.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return task;
  }

  @override
  void close() {
    _closed = true;
    for (final client in _active.toList()) {
      client.close(force: true);
    }
    _active.clear();
  }

  @override
  bool supportsPublisher(OnlineMetadataCandidate candidate) {
    if (candidate.source != OnlineMetadataSource.ndl) return false;
    final isbn = normalizeOnlineIsbn(candidate.isbn);
    return isbn != null &&
        (isShogakukanPublisher(candidate.publisher) ||
            (candidate.publisher.trim().isEmpty && isbn.startsWith('978409')));
  }

  @override
  Future<PublisherVolumeMetadata?> supplementPublisher(
    OnlineMetadataCandidate candidate,
  ) async {
    if (_closed || !supportsPublisher(candidate)) return null;
    final isbn = normalizeOnlineIsbn(candidate.isbn)!;
    final cached = _publisherBooks[isbn];
    if (cached != null) return cached;
    final uri = _shogakukanVolumeUri(isbn);
    final source = await _fetch(null, uri).timeout(const Duration(seconds: 12));
    final book = parseShogakukanVolume(source, isbn: isbn);
    if (book != null) {
      if (_publisherBooks.length >= 32) {
        _publisherBooks.remove(_publisherBooks.keys.first);
      }
      _publisherBooks[isbn] = book;
    }
    return book;
  }

  Future<String> _fetch(
    OnlineMetadataSource? source,
    Uri uri, {
    Map<String, Object?>? post,
    String? taiwanForm,
    Map<String, Cookie>? taiwanSession,
  }) async {
    final label = source?.label ?? '小学館'; // l10n-ignore
    final retry = _backoff[uri.host];
    if (retry != null && _now().isBefore(retry)) {
      throw StateError(trf('{label} 请求受到限流，请稍后再试。', {'label': label}));
    }
    final attempts = source == null ? 1 : 2;
    final timeout = Duration(seconds: source == null ? 8 : 20);
    for (var attempt = 0; attempt < attempts; attempt++) {
      if (_closed) throw StateError(tr('检索已取消。'));
      final client = _clientFactory()
        ..connectionTimeout = Duration(seconds: source == null ? 6 : 12);
      _active.add(client);
      try {
        final response = await _openResponse(
          client,
          uri,
          source,
          timeout,
          post: post,
          taiwanForm: taiwanForm,
          taiwanSession: taiwanSession,
        );
        if (response.statusCode == 429) {
          final header = response.headers.value(HttpHeaders.retryAfterHeader);
          final seconds = int.tryParse(header ?? '') ?? 60;
          _backoff[uri.host] = _now().add(
            Duration(seconds: seconds.clamp(30, 3600).toInt()),
          );
          throw StateError(trf('{label} 请求过于频繁，已暂停继续访问。', {'label': label}));
        }
        if (response.statusCode >= 500 && attempt + 1 < attempts) {
          await response.drain<void>().timeout(timeout);
          continue;
        }
        if (response.statusCode != 200) {
          await response.drain<void>().timeout(timeout);
          throw HttpException(
            trf('{label} 请求失败（HTTP {status}）', {
              'label': label,
              'status': response.statusCode,
            }),
          );
        }
        const limit = 2 * 1024 * 1024;
        if (response.contentLength > limit) {
          throw FormatException(tr('在线书目超出 2 MiB 大小限制。'));
        }
        final bytes = BytesBuilder(copy: false);
        await for (final chunk in response.timeout(timeout)) {
          if (_closed) throw StateError(tr('检索已取消。'));
          if (chunk.length > limit - bytes.length) {
            throw FormatException(tr('在线书目超出 2 MiB 大小限制。'));
          }
          bytes.add(chunk);
        }
        return utf8.decode(bytes.takeBytes());
      } on SocketException {
        if (attempt + 1 == attempts) rethrow;
      } on TimeoutException {
        if (attempt + 1 == attempts) rethrow;
      } finally {
        _active.remove(client);
        client.close(force: true);
      }
      await Future<void>.delayed(const Duration(milliseconds: 600));
    }
    throw StateError(trf('{label} 暂不可用。', {'label': label}));
  }

  Future<HttpClientResponse> _openResponse(
    HttpClient client,
    Uri uri,
    OnlineMetadataSource? source,
    Duration timeout, {
    Map<String, Object?>? post,
    String? taiwanForm,
    Map<String, Cookie>? taiwanSession,
  }) async {
    var current = uri;
    var form = taiwanForm;
    for (var redirects = 0; ; redirects++) {
      if (taiwanSession != null && !isTaiwanIsbnSearchUri(current)) {
        throw FormatException(tr('台湾 ISBN 站返回了非书目查询地址。'));
      }
      final request =
          await (post == null && form == null
                  ? client.getUrl(current)
                  : client.postUrl(current))
              .timeout(source == null ? timeout : const Duration(seconds: 15));
      request.followRedirects = false;
      request.headers.set(
        HttpHeaders.userAgentHeader,
        'Manjian/1.0.0 (https://github.com/threeyang3/ComicNotes) OnlineMetadata/1.0',
      );
      request.headers.set(HttpHeaders.acceptHeader, switch (source) {
        null || OnlineMetadataSource.taiwanIsbn => 'text/html',
        OnlineMetadataSource.ndl => 'application/xml, application/rss+xml',
        _ => 'application/json',
      });
      if (taiwanSession != null) {
        request.cookies.addAll(taiwanSession.values);
      }
      if (form != null) {
        request.headers.set(
          HttpHeaders.refererHeader,
          taiwanIsbnHome.toString(),
        );
        request.headers.contentType = ContentType(
          'application',
          'x-www-form-urlencoded',
        );
        request.add(utf8.encode(form));
      } else if (post != null) {
        request.headers.contentType = ContentType.json;
        request.add(utf8.encode(jsonEncode(post)));
      }
      final response = await request.close().timeout(timeout);
      if (taiwanSession == null) return response;
      for (final cookie in response.cookies) {
        taiwanSession[cookie.name] = cookie;
      }
      if (!const {301, 302, 303}.contains(response.statusCode)) {
        return response;
      }
      final location = response.headers.value(HttpHeaders.locationHeader);
      await response.drain<void>().timeout(timeout);
      if (location == null || redirects == 2) {
        throw FormatException(tr('台湾 ISBN 站未能进入书目结果。'));
      }
      current = current.resolve(location);
      form = null; // The public search form redirects to a GET results page.
    }
  }

  Future<List<OnlineMetadataCandidate>> _load(
    OnlineMetadataSource source,
    String text, {
    int? volume,
  }) async {
    switch (source) {
      case OnlineMetadataSource.ndl:
        final isbn = normalizeOnlineIsbn(text);
        final uri = Uri.https('ndlsearch.ndl.go.jp', '/api/opensearch', {
          'dpid': 'iss-ndl-opac-national',
          if (isbn == null) 'title': text else 'isbn': isbn,
          'cnt': '15',
        });
        return parseNdlCandidates(await _fetch(source, uri));
      case OnlineMetadataSource.taiwanIsbn:
        final session = <String, Cookie>{};
        return searchTaiwanIsbn(
          text,
          (uri, {form}) =>
              _fetch(source, uri, taiwanForm: form, taiwanSession: session),
          volume: volume,
        );
      case OnlineMetadataSource.mangaBaka:
        final uri = Uri.https('api.mangabaka.org', '/v2/series/search', {
          'q': text,
          'limit': '8',
        });
        return parseMangaBakaCandidates(jsonDecode(await _fetch(source, uri)));
      case OnlineMetadataSource.aniList:
        const gql = r'''query ($query: String!) {
          Page(page: 1, perPage: 8) {
            media(type: MANGA, search: $query, isAdult: false) {
              id siteUrl title { native romaji english } synonyms
              countryOfOrigin description(asHtml: false)
              staff(page: 1, perPage: 10) {
                edges { role node { name { full native } } }
              }
            }
          }
        }''';
        final raw = jsonDecode(
          await _fetch(
            source,
            Uri.https('graphql.anilist.co', '/'),
            post: {
              'query': gql,
              'variables': {'query': text},
            },
          ),
        );
        return parseAniListCandidates(raw);
      case OnlineMetadataSource.mangaDex:
        final uri = Uri.https('api.mangadex.org', '/manga', {
          'title': text,
          'limit': '8',
          'includes[]': ['author', 'artist'],
          'contentRating[]': ['safe', 'suggestive'],
        });
        return parseMangaDexCandidates(jsonDecode(await _fetch(source, uri)));
    }
  }
}

Map<String, dynamic> _map(Object? value) =>
    value is Map ? Map<String, dynamic>.from(value) : <String, dynamic>{};
List<dynamic> _list(Object? value) => value is List ? value : const [];
String _str(Object? value) => value is String ? value.trim() : '';
String _asText(Object? value) => value == null
    ? ''
    : value is String
    ? value.trim()
    : value.toString();
List<String> _strings(Object? value) => [
  for (final entry in _list(value))
    if (_str(entry).isNotEmpty) _str(entry),
];

String _plain(String input) => input
    .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
    .replaceAll(RegExp(r'<[^>]*>'), '')
    .trim();

List<OnlineMetadataCandidate> parseAniListCandidates(Object? raw) {
  final root = _map(raw);
  if (_list(root['errors']).isNotEmpty) {
    throw FormatException(tr('AniList 返回了查询错误。'));
  }
  final media = _list(_map(_map(root['data'])['Page'])['media']);
  return [
    for (final value in media)
      if (_map(value).isNotEmpty) _parseAniListItem(_map(value)),
  ].where((item) => item.title.isNotEmpty).toList();
}

OnlineMetadataCandidate _parseAniListItem(Map<String, dynamic> value) {
  final titles = _map(value['title']);
  final native = _str(titles['native']);
  final romaji = _str(titles['romaji']);
  final english = _str(titles['english']);
  final aliases = <String>{
    native,
    romaji,
    english,
    ..._strings(value['synonyms']),
  }..removeWhere((title) => title.isEmpty);
  final authors = <String>{}, artists = <String>{};
  for (final entry in _list(_map(value['staff'])['edges'])) {
    final edge = _map(entry);
    final role = _str(edge['role']).toLowerCase();
    final person = _map(_map(edge['node'])['name']);
    final name = _str(person['native']).isNotEmpty
        ? _str(person['native'])
        : _str(person['full']);
    if (name.isEmpty) continue;
    if (role == 'story' || role == 'story & art' || role == 'original story') {
      authors.add(name);
    }
    if (role == 'art' || role == 'story & art') artists.add(name);
  }
  return OnlineMetadataCandidate(
    source: OnlineMetadataSource.aniList,
    id: _asText(value['id']),
    title: native.isNotEmpty ? native : (romaji.isNotEmpty ? romaji : english),
    originalTitle: native,
    aliases: aliases.toList(),
    url: _str(value['siteUrl']),
    author: authors.join('、'),
    artist: artists.join('、'),
    description: _plain(_str(value['description'])),
    originalLanguage: _str(value['countryOfOrigin']) == 'JP' ? 'ja' : '',
  );
}

List<OnlineMetadataCandidate> parseMangaBakaCandidates(Object? raw) {
  final entries = _list(_map(raw)['data']);
  final result = <OnlineMetadataCandidate>[];
  for (final entry in entries) {
    final item = _map(entry);
    if (!const {
      'manga',
      'manhua',
      'manhwa',
      'oel',
    }.contains(_str(item['type']))) {
      continue;
    }
    final titles = _list(item['titles']).map(_map).toList();
    final language = _str(item['original_language']);
    String native = '';
    for (final t in titles) {
      if (t['is_primary'] != true) continue;
      if (_str(t['language']) == language) native = _str(t['title']);
    }
    final aliases = <String>{
      for (final title in titles)
        if (_str(title['title']).isNotEmpty) _str(title['title']),
    };
    final mainTitle = native.isNotEmpty
        ? native
        : (aliases.isEmpty ? '' : aliases.first);
    if (mainTitle.isEmpty) continue;
    result.add(
      OnlineMetadataCandidate(
        source: OnlineMetadataSource.mangaBaka,
        id: _asText(item['id']),
        title: mainTitle,
        originalTitle: native,
        aliases: aliases.toList(),
        url: _str(item['canonical_url']),
        author: _strings(item['authors']).join('、'),
        artist: _strings(item['artists']).join('、'),
        originalLanguage: language,
      ),
    );
  }
  return result;
}

List<OnlineMetadataCandidate> parseMangaDexCandidates(Object? raw) {
  final result = <OnlineMetadataCandidate>[];
  for (final entry in _list(_map(raw)['data'])) {
    final item = _map(entry);
    final attrs = _map(item['attributes']);
    final titles = _map(attrs['title']);
    final all = <String>{
      for (final value in titles.values)
        if (_str(value).isNotEmpty) _str(value),
    };
    for (final alias in _list(attrs['altTitles'])) {
      for (final value in _map(alias).values) {
        if (_str(value).isNotEmpty) all.add(_str(value));
      }
    }
    if (all.isEmpty) continue;
    final name = _str(titles['en']).isNotEmpty ? _str(titles['en']) : all.first;
    final authors = <String>{}, artists = <String>{};
    for (final relationship in _list(item['relationships'])) {
      final link = _map(relationship);
      final name = _str(_map(link['attributes'])['name']);
      if (name.isEmpty) continue;
      if (link['type'] == 'author') authors.add(name);
      if (link['type'] == 'artist') artists.add(name);
    }
    final lang = _str(attrs['originalLanguage']);
    final synopsis = _map(attrs['description']);
    result.add(
      OnlineMetadataCandidate(
        source: OnlineMetadataSource.mangaDex,
        id: _str(item['id']),
        title: name,
        originalTitle: _str(titles[lang]),
        aliases: all.toList(),
        url: 'https://mangadex.org/title/${_str(item['id'])}',
        author: authors.join('、'),
        artist: artists.join('、'),
        description: _str(synopsis['zh']).isNotEmpty
            ? _str(synopsis['zh'])
            : _str(synopsis['en']),
        originalLanguage: lang,
      ),
    );
  }
  return result;
}

/// Dates remain at their original precision. YYYY-MM is not a specific day.
String _catalogDate(String raw) {
  final match = RegExp(
    r'^(\d{4})(?:[.\-](\d{1,2})(?:[.\-](\d{1,2}))?)?$',
  ).firstMatch(raw.trim());
  if (match == null) return '';
  final year = int.parse(match[1]!);
  final month = int.tryParse(match[2] ?? '') ?? 1;
  final day = int.tryParse(match[3] ?? '') ?? 1;
  if (year < 1 || month < 1 || month > 12 || day < 1 || day > 31) return '';
  final parsed = DateTime.utc(year, month, day);
  if (parsed.year != year || parsed.month != month || parsed.day != day) {
    return '';
  }
  final result =
      match[1]! +
      (match[2] == null ? '' : '-${month.toString().padLeft(2, '0')}') +
      (match[3] == null ? '' : '-${day.toString().padLeft(2, '0')}');
  return result;
}

Uri _shogakukanVolumeUri(String isbn) =>
    Uri.https('shogakukan-comic.jp', '/book', {'isbn': isbn});

/// Read only the two labelled tables for this book, never a date from a
/// recommendation or a page whose printed ISBN differs from the request.
PublisherVolumeMetadata? parseShogakukanVolume(
  String text, {
  required String isbn,
}) {
  final expected = normalizeOnlineIsbn(isbn);
  if (expected == null) return null;
  final page = html.parse(text);
  String field(String section, String label) {
    final rows = page.querySelectorAll('.volume_detail_table .$section tr');
    for (final row in rows) {
      if (row.querySelector('th')?.text.trim() == label) {
        return row.querySelector('td')?.text.trim() ?? '';
      }
    }
    return '';
  }

  if (normalizeOnlineIsbn(field('detail_paper', 'ISBN')) != expected) {
    return null;
  }
  final title = page.querySelector('#title_box h1')?.text.trim() ?? '';
  if (title.isEmpty) return null;
  String preciseDate(String raw) {
    final date = _catalogDate(raw.replaceAll('/', '-'));
    return isCompleteOnlineDate(date) ? date : '';
  }

  return PublisherVolumeMetadata(
    isbn: expected,
    title: title,
    url: _shogakukanVolumeUri(expected).toString(),
    paperReleaseDate: preciseDate(field('detail_paper', '発売日')), // l10n-ignore
    ebookReleaseDate: preciseDate(
      field('detail_digital', '配信日'), // l10n-ignore
    ), // l10n-ignore
  );
}

List<OnlineMetadataCandidate> parseNdlCandidates(String xmlText) {
  final document = XmlDocument.parse(xmlText);
  final result = <OnlineMetadataCandidate>[];
  for (final item in document.findAllElements('item')) {
    final elements = item.children.whereType<XmlElement>().toList();
    String field(String tag) {
      for (final element in elements) {
        if (element.name.qualified == tag) return element.innerText.trim();
      }
      return '';
    }

    final title = field('title');
    if (title.isEmpty) continue;
    var volume = field('dcndl:volume');
    if (volume.isEmpty) {
      final match = RegExp(
        r'(?:\s|第)(\d+(?:\.\d+)?)\s*[巻卷]?$', // l10n-ignore
      ).firstMatch(title);
      if (match != null) volume = match[1]!;
    } else {
      final match = RegExp(
        r'^(?:第\s*)?(\d+(?:\.\d+)?)\s*[巻卷]?$', // l10n-ignore
      ).firstMatch(volume);
      volume = match?[1] ?? '';
    }
    String isbn = '';
    for (final element in elements) {
      if (element.name.qualified != 'dc:identifier') continue;
      final typed = element.attributes.any(
        (attr) => attr.value.toUpperCase().contains('ISBN'),
      );
      final text = element.innerText.trim();
      if (!typed && !text.toUpperCase().startsWith('ISBN')) continue;
      final normalized = normalizeOnlineIsbn(text);
      if (normalized != null) {
        isbn = normalized;
        break;
      }
    }
    final rawLanguage = field('dc:language').isNotEmpty
        ? field('dc:language')
        : field('dcterms:language');
    final dateText = field('dcterms:issued').isNotEmpty
        ? field('dcterms:issued')
        : field('dc:date').isNotEmpty
        ? field('dc:date')
        : field('dcterms:date');
    final link = field('link');
    result.add(
      OnlineMetadataCandidate(
        source: OnlineMetadataSource.ndl,
        id: link.isNotEmpty ? link : (isbn.isNotEmpty ? isbn : title),
        title: title,
        aliases: [field('dc:title')].where((v) => v.isNotEmpty).toList(),
        url: link,
        author: field('dc:creator').isNotEmpty
            ? field('dc:creator')
            : field('author'),
        volume: volume,
        isbn: isbn,
        publisher: field('dc:publisher'),
        language: normalizeOnlineLanguage(rawLanguage),
        publicationDate: _catalogDate(dateText),
        catalogEdition: field('dcndl:edition'),
      ),
    );
  }
  return result;
}
