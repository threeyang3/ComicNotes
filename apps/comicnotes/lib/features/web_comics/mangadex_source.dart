import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:math' show max, min;

import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart'
    show CancellationToken;

import 'web_comic_http.dart';
import 'web_source_session.dart';

typedef _WorkKey = (String, String?, String);

/// Anonymous client for https://api.mangadex.org/docs/static/api.yaml.
/// Work and chapter UUIDs go directly into the existing local reading records.
/// Delivery URLs belong to one chapter request and never identify a book.
final class MangaDexSource
    implements
        WebChapterImageSession,
        CancellableWebCatalogSession,
        CancellableWebChapterSession {
  MangaDexSource({WebComicHttp? http}) : _http = http ?? WebComicHttp();

  static const _languages = {
    'zh': '简体中文', // l10n-ignore: language names in their own script
    'zh-hk': '繁體中文', // l10n-ignore
    'ja': '日本語', // l10n-ignore
    'en': 'English',
    'ko': '한국어',
    'es': 'Español',
    'es-la': 'Español (Latinoamérica)',
    'fr': 'Français',
    'de': 'Deutsch',
    'it': 'Italiano',
    'pt': 'Português',
    'pt-br': 'Português (Brasil)',
    'ru': 'Русский',
    'id': 'Bahasa Indonesia',
    'vi': 'Tiếng Việt',
    'th': 'ไทย',
  };
  static const _searchLimit = 20;
  static const _feedLimit = 500;
  static const _maxResults = 10000;
  static const _maxBytes = 4 * 1024 * 1024;
  static final _uuid = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
    caseSensitive: false,
  );
  static final _filename = RegExp(r'^[a-zA-Z0-9_-][a-zA-Z0-9._-]*$');
  final WebComicHttp _http;
  WebComicHttp? _chapterHttp;
  bool _closed = false;
  String? _language;
  bool _compressed = false;

  @override
  Object? get catalogSettings => _language;

  // MangaDex@Home commonly sends consecutive chapters to the same host.
  // Keep its sockets separate from the metadata API and scoped to this route.
  @override
  WebComicHttp get chapterHttp {
    _ensureOpen();
    return _chapterHttp ??= WebComicHttp(imageOnly: true);
  }

  @override
  Map<String, Object> get metadata => {
    'key': 'manga_dex',
    'name': 'MangaDex',
    'settings': [
      {
        'key': 'language',
        'title': tr('译本语言'),
        'defaultValue': 'all',
        'options': [
          {'value': 'all', 'label': tr('全部语言')},
          for (final item in _languages.entries)
            {'value': item.key, 'label': item.value},
        ],
      },
      {
        'key': 'image_quality',
        'title': tr('图片质量'),
        'defaultValue': 'Original',
        'options': [
          {'value': 'Original', 'label': tr('原图')},
          {'value': 'Compressed', 'label': tr('节省流量')},
        ],
      },
    ],
  };

  @override
  Future<Object?> call(String method, [List args = const []]) async {
    _ensureOpen();
    switch ((method, args)) {
      case ('describe', _):
        return metadata;
      case ('init', _):
        return null;
      case ('settings', [Map choices]):
        final lang = choices['language'];
        _language = _languages.containsKey(lang) ? lang : null;
        // Keep the exact saved values so page filenames and resume hashes
        // don't change for users who previously selected smaller images.
        _compressed = choices['image_quality'] == 'Compressed';
        return null;
      case ('search', [String query, int page, ...]) when page > 0:
        return searchWorks(query, page, cursor: args.elementAtOrNull(2));
      case ('details', [String id]) when _uuid.hasMatch(id):
        return workDetails(id);
      case ('chapter', [String id, String chapter])
          when _uuid.hasMatch(chapter):
        return chapterPages(id, chapter);
      case ('image', [String url, ...]):
        return {'url': url, 'headers': const <String, String>{}};
      default:
        throw FormatException(tr('不支持此网页操作。'));
    }
  }

  @override
  void close() {
    if (_closed) return;
    _closed = true;
    _inFlight.cancelAll();
    _directories.cancelAll();
    _summaries.clear();
    _chapterHttp?.close();
    _http.close();
  }

  void _ensureOpen() {
    if (_closed) throw StateError(tr('书源会话已结束。'));
  }

  // Space API calls within the per-IP budget, including consecutive pages
  // of a long feed. MangaDex@Home has a separate 40 requests/minute limit.
  final _clock = Stopwatch()..start();
  int _nextRequest = 0, _nextManifest = 0;
  final _inFlight = WebSourceRequests<Uri, Map>();
  final _directories = WebSourceRequests<_WorkKey, Map>();
  final _summaries = <_WorkKey, ({int at, Map<String, String> fields})>{};

  // Share simultaneous requests only. In particular a later reopen must get
  // fresh delivery URLs even if we have already read this chapter.
  Future<Map> _get(
    String path,
    CancellationToken? cancellation, [
    Map<String, dynamic>? query,
  ]) {
    final uri = Uri.https('api.mangadex.org', path, query);
    return _inFlight.run(
      uri,
      (token) => _fetch(uri, token),
      cancellation: cancellation,
    );
  }

  Future<Map> _fetch(Uri uri, CancellationToken token) async {
    final manifest = uri.path.startsWith('/at-home/');
    // Reserve a slot only on dispatch. A queued manifest must not hold up
    // an unrelated search, or cause a burst after a suspended app resumes.
    while (true) {
      _ensureOpen();
      token.throwIfCancelled();
      final now = _clock.elapsedMilliseconds;
      final slot = manifest ? max(_nextRequest, _nextManifest) : _nextRequest;
      if (now >= slot) {
        _nextRequest = now + 210;
        if (manifest) _nextManifest = now + 1510;
        break;
      }
      final wait = Completer<void>();
      final timer = Timer(Duration(milliseconds: slot - now), wait.complete);
      final unregister = token.onCancel(() {
        if (!wait.isCompleted) wait.complete();
      });
      try {
        await wait.future;
      } finally {
        unregister();
        timer.cancel();
      }
    }
    final response = await _http.read(
      uri.toString(),
      limit: _maxBytes,
      cancellation: token,
    );
    _ensureOpen();
    token.throwIfCancelled();
    if (response.status != 200) {
      throw FormatException(
        trf('网站返回 HTTP {statusCode}。', {'statusCode': response.status}),
      );
    }
    try {
      final json = await _decode(response.bytes);
      _ensureOpen();
      token.throwIfCancelled();
      if (json is Map && json['result'] == 'ok') return json;
    } on FormatException {
      // Keep malformed responses and temporary delivery tokens out of the UI.
    }
    throw FormatException(tr('书源未能完成请求，请检查网络或更新书源后重试。'));
  }

  // Expanded feeds can include hundreds of group profiles. Keep the closure
  // in a static method to avoid sending the session and its timers to Isolate.
  static FutureOr<Object?> _decode(List<int> payload) {
    Object? decode() => jsonDecode(utf8.decode(payload));
    return payload.length > 128 * 1024 ? Isolate.run(decode) : decode();
  }

  // The server may shorten a page. Advance by the raw count, including
  // filtered entries, and reject responses that cannot advance the cursor.
  ({List rows, int? next}) _page(
    Map result,
    int offset,
    int limit, {
    bool feed = false,
  }) {
    if (result case {'data': List rows, 'total': int total}
        when total >= 0 &&
            rows.length <= limit &&
            (!result.containsKey('offset') || result['offset'] == offset) &&
            (rows.isNotEmpty || offset >= total)) {
      if (feed && total > _maxResults) {
        throw FormatException(tr('书源返回的数据太大。'));
      }
      final next = offset + rows.length;
      return (rows: rows, next: next < min(total, _maxResults) ? next : null);
    }
    throw FormatException(feed ? tr('无法读取当前作品目录，请重新打开后重试。') : tr('网站搜索响应无效。'));
  }

  @override
  Future<Map> searchWorks(
    String query,
    int pageNumber, {
    Object? cursor,
    CancellationToken? cancellation,
    bool refresh = false,
  }) async {
    _ensureOpen();
    final offset = cursor ?? (pageNumber - 1) * _searchLimit;
    if (pageNumber < 1 ||
        offset is! int ||
        offset < 0 ||
        offset >= _maxResults) {
      throw FormatException(tr('网站搜索响应无效。'));
    }
    final language = _language;
    final limit = min(_searchLimit, _maxResults - offset);
    final browse = query.trim().isEmpty;
    final result = await _get('/manga', cancellation, {
      if (browse) ...{
        'order[followedCount]': 'desc',
        'hasAvailableChapters': 'true',
        'contentRating[]': 'safe',
      } else
        'title': query,
      'limit': '$limit',
      'offset': '$offset',
      'includes[]': ['author', 'cover_art'],
      'availableTranslatedLanguage[]': ?language,
    });
    cancellation?.throwIfCancelled();
    final page = _page(result, offset, limit);
    final comics = <Map>[];
    for (final work in page.rows) {
      if (work case {'id': String id, 'attributes': Map attrs}) {
        // Only explicitly safe results belong on an automatic home screen.
        if (browse && attrs['contentRating'] != 'safe') continue;
        final title = _localized(attrs['title'], language);
        if (!_uuid.hasMatch(id) || title.isEmpty) continue;
        _rememberSummary(id, language, attrs, title);
        final cover = _references(work, 'cover_art', 'fileName').firstOrNull;
        comics.add({
          'id': id,
          'title': title,
          'subtitle': _references(work, 'author', 'name').join(' · '),
          if (cover != null && _filename.hasMatch(cover))
            'cover': 'https://uploads.mangadex.org/covers/$id/$cover.256.jpg',
        });
      }
    }
    return {'comics': comics, 'more': page.next != null, 'next': ?page.next};
  }

  // A search row can already contain all three fields used by the directory.
  // Hand them off once, without retaining a raw response or caching the feed.
  void _rememberSummary(String id, String? language, Map attrs, String title) {
    final key = (id, language, AppLocale.current.code);
    _summaries.remove(key);
    final originalLanguage = _text(attrs['originalLanguage']);
    if (originalLanguage.isEmpty || attrs['description'] is! Map) return;
    final description = _localized(attrs['description'], language);
    if (title.length + description.length + originalLanguage.length > 16384) {
      return;
    }
    // A reader can clear a search and return to the first catalog page.
    if (_summaries.length >= 2 * _searchLimit) {
      _summaries.remove(_summaries.keys.first);
    }
    _summaries[key] = (
      at: _clock.elapsedMilliseconds,
      fields: {
        'title': title,
        'description': description,
        'originalLanguage': originalLanguage,
      },
    );
  }

  @override
  Future<Map> workDetails(
    String id, {
    CancellationToken? cancellation,
    bool resuming = false,
  }) {
    _ensureOpen();
    if (!_uuid.hasMatch(id)) throw FormatException(tr('不支持此网页操作。'));
    final key = (id, _language, AppLocale.current.code);
    // A second opener can arrive after page one finished. Join the entire
    // paginated operation rather than starting another trip from offset zero.
    return _directories.run(
      key,
      (token) => _loadDirectory(key, token, resuming: resuming),
      cancellation: cancellation,
    );
  }

  Future<Map<String, String>> _metadata(
    String id,
    String? language,
    CancellationToken cancellation,
  ) async {
    final book = (await _get('/manga/$id', cancellation))['data'];
    if (book is! Map || book['id'] != id || book['attributes'] is! Map) {
      throw FormatException(tr('网站返回了其他作品。'));
    }
    final attrs = book['attributes'] as Map;
    return {
      'title': _localized(attrs['title'], language),
      'description': _localized(attrs['description'], language),
      'originalLanguage': _text(attrs['originalLanguage']),
    };
  }

  Future<Map> _loadDirectory(
    _WorkKey key,
    CancellationToken token, {
    required bool resuming,
  }) async {
    final (id, language, _) = key;
    Future<Map> feedAt(int offset) => _get('/manga/$id/feed', token, {
      'limit': '${min(_feedLimit, _maxResults - offset)}',
      'offset': '$offset',
      'includes[]': 'scanlation_group',
      'order[volume]': 'asc',
      'order[chapter]': 'asc',
      'includeExternalUrl': '0',
      'includeFuturePublishAt': '0',
      'includeEmptyPages': '0',
      'translatedLanguage[]': ?language,
    });
    final summary = _summaries[key];
    final Map fields;
    Map? first;
    if (summary != null &&
        _clock.elapsedMilliseconds - summary.at <
            Duration.millisecondsPerMinute) {
      fields = summary.fields;
    } else if (resuming || _clock.elapsedMilliseconds < _nextRequest) {
      // A cold resume also needs a rate-limited chapter manifest. Reuse
      // the first API connection instead of competing for three slots.
      fields = await _metadata(id, language, token);
    } else {
      // A favorite entry needs both metadata and the first feed
      // page. The API limiter can dispatch page one while metadata is slow.
      // Later pages still require a valid work and a validated cursor.
      final initial = await Future.wait<Map>([
        _metadata(id, language, token),
        feedAt(0),
      ], eagerError: true);
      fields = initial.first;
      first = initial.last;
    }
    final groups = <String, List<Map<String, String>>>{};
    final seen = <String>{};
    final pages = <String>{};
    int offset = 0;
    while (true) {
      final limit = min(_feedLimit, _maxResults - offset);
      final feed = first ?? await feedAt(offset);
      first = null;
      _ensureOpen();
      token.throwIfCancelled();
      final page = _page(feed, offset, limit, feed: true);
      // Detect repeated pages even when offset is absent or echoed back.
      // Only UUIDs enter the fingerprint so its size stays bounded.
      final ids = StringBuffer();
      for (final row in page.rows.whereType<Map>()) {
        final chapterId = row['id'];
        if (chapterId is! String || !_uuid.hasMatch(chapterId)) continue;
        ids.write(chapterId);
        if (seen.contains(chapterId)) continue;
        final chapter = _chapter(row, chapterId, language);
        if (chapter != null) {
          seen.add(chapterId);
          (groups[chapter['group']!] ??= []).add(chapter);
        }
      }
      if (page.rows.isNotEmpty && (ids.isEmpty || !pages.add(ids.toString()))) {
        throw FormatException(tr('无法读取当前作品目录，请重新打开后重试。'));
      }
      if (page.next == null) break;
      offset = page.next!;
    }
    if (identical(_summaries[key], summary)) _summaries.remove(key);
    return {
      ...fields,
      'chapters': groups.values.expand((rows) => rows).toList(),
    };
  }

  Map<String, String>? _chapter(Map row, String id, String? language) {
    final attrs = row['attributes'];
    if (attrs is! Map) return null;
    final lang = _text(attrs['translatedLanguage']);
    if (attrs['externalUrl'] != null ||
        attrs['isUnavailable'] == true ||
        attrs['pages'] == 0 ||
        (language != null && lang != language)) {
      return null;
    }
    final volume = _text(attrs['volume']);
    final number = _text(attrs['chapter']);
    final label = [
      if (volume.isNotEmpty) trf('第 {number} 卷', {'number': volume}),
      if (number.isNotEmpty) trf('第 {number} 话', {'number': number}),
      _text(attrs['title']),
    ].where((s) => s.isNotEmpty).join(' · ');
    return {
      'id': id,
      'title': label.isEmpty ? tr('章节') : label,
      'group': _languages[lang] ?? lang,
      'credit': _references(row, 'scanlation_group', 'name').join(' · '),
    };
  }

  @override
  Future<List<String>> chapterPages(
    String comic,
    String? chapter, {
    CancellationToken? cancellation,
  }) async {
    _ensureOpen();
    if (chapter == null || !_uuid.hasMatch(chapter)) {
      throw FormatException(tr('不支持此网页操作。'));
    }
    final compressed = _compressed;
    final result = await _get('/at-home/server/$chapter', cancellation, {
      'forcePort443': 'true',
    });
    cancellation?.throwIfCancelled();
    if (result case {'baseUrl': String base, 'chapter': Map data}) {
      final uri = Uri.tryParse(base);
      final hash = _text(data['hash']);
      final files = data[compressed ? 'dataSaver' : 'data'];
      final mode = compressed ? 'data-saver' : 'data';
      if (uri != null &&
          uri.scheme == 'https' &&
          uri.host.isNotEmpty &&
          uri.userInfo.isEmpty &&
          !uri.hasQuery &&
          !uri.hasFragment &&
          _filename.hasMatch(hash) &&
          files is List &&
          files.isNotEmpty &&
          files.length <= 20000 &&
          files.every((f) => f is String && _filename.hasMatch(f))) {
        // Preserve the full base, including its temporary access path.
        final separator = base.endsWith('/') ? '' : '/';
        final prefix = '$base$separator$mode/$hash/';
        var length = prefix.length * files.length;
        for (final name in files.cast<String>()) {
          length += name.length;
          if (length > _maxBytes || prefix.length + name.length > 8192) {
            throw FormatException(tr('书源返回的数据太大。'));
          }
        }
        return [for (final file in files) '$prefix$file'];
      }
    }
    throw FormatException(tr('未能取得本章节的完整页图。可以重试或返回作品目录。'));
  }

  String _localized(Object? values, String? language) {
    if (values is! Map) return '';
    for (final candidate in [
      values[language],
      values[AppLocale.current.code],
      values['en'],
      ...values.values,
    ]) {
      if (_text(candidate).isNotEmpty) return _text(candidate);
    }
    return '';
  }
}

String _text(Object? value) => value is String ? value.trim() : '';

Set<String> _references(Map entry, String type, String field) {
  final links = entry['relationships'];
  if (links is! List) return {};
  return {
    for (final item in links.whereType<Map>())
      if (item['type'] == type && item['attributes'] is Map)
        _text(item['attributes'][field]),
  }..remove('');
}
