import 'package:crypto/crypto.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:collection';
import 'dart:io';
import 'discovery_store.dart';
import 'metadata_identity.dart';
import 'wikipedia_publication_client.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

String matchName(String text) =>
    text.toLowerCase().replaceAll(RegExp(r'[\s《》「」『』·._\-（）()\[\]]'), '');

String? _text(Object? value) =>
    value is String && value.trim().isNotEmpty ? value.trim() : null;

String? _cover(Object? value) {
  final url = _text(value);
  final uri = url == null ? null : Uri.tryParse(url);
  if (uri == null ||
      uri.scheme != 'https' ||
      !const {
        'lain.bgm.tv',
        'cover.openbd.jp',
        'ndlsearch.ndl.go.jp',
      }.contains(uri.host) ||
      uri.userInfo.isNotEmpty ||
      uri.path.endsWith('/no_icon_subject.png')) {
    return null;
  }
  return url;
}

Map<String, dynamic> _infobox(Map raw) => {
  if (raw['infobox'] case final List fields)
    for (final field in fields)
      if (field case {'key': final String key, 'value': final value})
        key.trim(): value,
};

Iterable<String> _fieldValues(Object? value) sync* {
  if (_text(value) case final String text) yield text;
  if (value is List) {
    for (final entry in value) {
      if (entry case {'v': final String text} when text.trim().isNotEmpty) {
        yield text.trim();
      }
    }
  }
}

String? _publisher(Map<String, dynamic> infobox) {
  final values = _fieldValues(infobox['出版社']).toSet();
  return values.isEmpty ? null : values.join('、');
}

// Wiki dates may end with a magazine issue, for example "2024-01-06 (2月号)".
DateTime? _wikiDate(Object? value) {
  final text = _text(value);
  if (text == null) return null;
  final normalized = text
      .replaceAll('年', '-') // l10n-ignore
      .replaceAll('月', '-') // l10n-ignore
      .replaceAll('日', ' ');
  final match = RegExp(
    r'^(\d{4})-(\d{1,2})-(\d{1,2})(?=$|\s|[（(])',
  ).firstMatch(normalized);
  if (match == null) return null;
  final year = int.parse(match[1]!);
  final month = int.parse(match[2]!);
  final day = int.parse(match[3]!);
  final date = DateTime(year, month, day);
  return date.year == year && date.month == month && date.day == day
      ? date
      : null;
}

int? _positiveInt(Object? value) => value is int && value > 0 ? value : null;

bool _isManga(Map raw) {
  if (raw['type'] != 1) return false;
  final platform = _text(raw['platform']);
  if (platform != null) return platform == '漫画';
  final tags = raw['meta_tags'];
  return tags is List && tags.contains('漫画');
}

class SeriesMetadata {
  SeriesMetadata(this.data);
  final Map<String, dynamic> data;
  int get id => data['id'] as int;
  String get provider => metadataProvider(data);
  MetadataIdentity get identity => (provider: provider, id: id);
  bool matchesStored(Map<String, dynamic>? previous) =>
      identity == metadataIdentity(previous);
  bool get isJapaneseWikipedia => provider == 'ja_wikipedia';
  String get providerLabel => isJapaneseWikipedia ? tr('日文维基百科') : 'Bangumi';
  String get originalTitle => _text(data['name']) ?? '';
  String get title => _text(data['name_cn']) ?? originalTitle;
  String get author => _text(data['author']) ?? '';
  String get category => switch (data['series']) {
    true => tr('漫画系列'),
    false => tr('漫画单行本'),
    _ => tr('漫画'),
  };
  String? get publisher => _text(data['publisher']);
  String? get releaseDate => _text(data['releaseDate']);
  Uri? get articleUri {
    final identity = metadataIdentity(data);
    if (identity == null) return null;
    if (identity.provider == 'bangumi') {
      return Uri.https('bgm.tv', '/subject/${identity.id}');
    }
    final link = _text(data['url']);
    if (!isJapaneseWikipedia || link == null) return null;
    try {
      return WikipediaPublicationClient.articleUri(
        link,
        source: PublicationSource.japaneseWikipedia,
      );
    } on WikipediaPublicationException {
      return null;
    }
  }

  String get url => articleUri?.toString() ?? '';
  String? get image => _cover(data['image']);
  bool get canAdoptCover =>
      image != null ||
      japaneseCoverIsbn(data) != null ||
      Uri.tryParse(_text(data['coverLocal']) ?? '')?.scheme == 'file';
  String? get thumbnail => _cover(data['thumbnail']) ?? image;
  String? get publicationLabel => switch (data['publicationStatus']) {
    'completed' => tr('连载已完结'),
    'ongoing' => tr('连载中'),
    _ => null,
  };

  Iterable<String> get names => [
    data['name_cn'],
    data['name'],
    if (data['aliases'] case final List aliases) ...aliases,
  ].map(_text).nonNulls;

  bool matches(String query) =>
      names.any((name) => matchName(name) == matchName(query));

  static SeriesMetadata parse(Map<String, dynamic> raw) {
    // Bangumi's `series` identifies a book series' main entry, not manga.
    // Standalone works such as Goodbye, Eri legitimately have series: false.
    if (!_isManga(raw)) {
      throw FormatException(tr('请选择漫画条目（系列、单行本或短篇），不支持动画、小说或画集。'));
    }
    if (_positiveInt(raw['id']) == null ||
        (_text(raw['name']) == null && _text(raw['name_cn']) == null)) {
      throw FormatException(tr('Bangumi 条目缺少名称或 ID。'));
    }
    final infobox = _infobox(raw);
    final aliases = <String>{};
    aliases.addAll(_fieldValues(infobox['别名'])); // l10n-ignore
    for (final entry in infobox.entries) {
      final value = entry.value;
      // l10n-ignore
      if (entry.key.startsWith('版本:') && value is List) {
        // l10n-ignore
        // l10n-ignore
        for (final item in value) {
          if (item case {
            'k': '别名' || '版本名', // l10n-ignore
            'v': final String alias,
          } when alias.trim().isNotEmpty) {
            aliases.add(alias.trim());
          }
        }
      }
    }
    final authors = {
      for (final key in const ['作者', '作画', '原作'])
        ..._fieldValues(infobox[key]), // l10n-ignore
    };
    final metaTags = raw['meta_tags'] is List ? raw['meta_tags'] as List : [];
    final series = switch (raw['series']) {
      final bool value => value,
      // l10n-ignore
      _ => switch ((metaTags.contains('系列'), metaTags.contains('单行本'))) {
        // l10n-ignore
        // l10n-ignore
        (true, false) => true,
        (false, true) => false,
        _ => null,
      },
    };
    final volumeText =
        _text(infobox['册数']) ?? _text(infobox['卷数']) ?? ''; // l10n-ignore
    final volumeMatch = RegExp(
      r'^(?:既刊\s*)?(\d+)\s*(?:[卷巻册冊])?\s*(?:既刊)?$', // l10n-ignore
    ).firstMatch(volumeText);
    final volumeCount = volumeText.isEmpty
        ? _positiveInt(raw['volumes'])
        : _positiveInt(int.tryParse(volumeMatch?[1] ?? ''));
    final ongoing = metaTags.any(const ['连载中', '連載中'].contains); // l10n-ignore
    final completed = metaTags.any(
      const ['已完结', '完结', '完結'].contains,
    ); // l10n-ignore
    final endDate =
        _wikiDate(infobox['连载结束']) ?? _wikiDate(infobox['结束']); // l10n-ignore
    final status = switch (endDate) {
      final DateTime date when !date.isAfter(DateTime.now()) => 'completed',
      _ when ongoing && !completed => 'ongoing',
      null when completed && !ongoing => 'completed',
      _ => null,
    };
    final images = raw['images'] is Map ? raw['images'] as Map : const {};
    final rating = raw['rating'] is Map ? raw['rating'] as Map : const {};
    final tags = raw['tags'] is List ? raw['tags'] as List : const [];
    return SeriesMetadata({
      'id': raw['id'],
      'name': raw['name'] ?? '',
      'name_cn': raw['name_cn'] ?? '',
      'series': series,
      'aliases': aliases.toList(),
      'author': authors.join(' / '),
      'publisher': _publisher(infobox),
      'releaseDate': _text(raw['date']) ?? _text(infobox['发售日']), // l10n-ignore
      'publicationStatus': status,
      'volumeCount': volumeCount,
      'summary': raw['summary'] ?? '',
      'image': _cover(images['common']) ?? _cover(raw['image']),
      'thumbnail': _cover(images['small']) ?? _cover(images['grid']),
      'tags': [
        for (final tag in tags)
          if (tag case {'name': final String name}) name,
      ],
      'score': rating['score'],
      'votes': rating['total'],
    });
  }
}

/// Some article details could not be read. Offer these results for manual
/// selection, but do not cache them or infer an unambiguous match from them.
final class PartialMetadataResults
    extends UnmodifiableListView<SeriesMetadata> {
  PartialMetadataResults(super.source);
}

abstract interface class SeriesMetadataProvider {
  Future<List<SeriesMetadata>> search(String query, {bool refresh = false});
  Future<SeriesMetadata> subject(String link, {bool refresh = false});
  Future<SeriesMetadata> artwork(SeriesMetadata value);
}

class BangumiMetadataProvider implements SeriesMetadataProvider {
  BangumiMetadataProvider(this.store, this.directory, {Uri? apiBase})
    : apiBase = apiBase ?? Uri.https('api.bgm.tv');
  final Uri apiBase;
  final DiscoveryStore store;
  final String directory;
  final HttpClient _client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 15);
  Future<void> _queue = Future.value();
  DateTime _last = DateTime.fromMillisecondsSinceEpoch(0);
  Future<T> _serial<T>(Future<T> Function() task) {
    final next = _queue.then((_) => task());
    _queue = next.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return next;
  }

  Future<List<int>> _request(
    Uri uri, {
    Object? body,
    int maxBytes = 2 * 1024 * 1024,
  }) async {
    final delay = const Duration(seconds: 1) - DateTime.now().difference(_last);
    if (delay > Duration.zero) await Future<void>.delayed(delay);
    _last = DateTime.now();
    final request = await _client
        .openUrl(body == null ? 'GET' : 'POST', uri)
        .timeout(const Duration(seconds: 15));
    request.headers.set(
      'User-Agent',
      'threeyang3/Manjian/1.0.0 (https://github.com/threeyang3/ComicNotes)',
    );
    if (body != null) {
      request.headers.contentType = ContentType.json;
      request.write(jsonEncode(body));
    }
    final response = await request.close().timeout(const Duration(seconds: 20));
    if (response.statusCode != 200) {
      await response.drain<void>();
      throw HttpException(switch (response.statusCode) {
        429 => tr('Bangumi 请求过于频繁，请稍后重试。'),
        404 when uri.path.startsWith('/v0/subjects/') => tr(
          '未找到该 Bangumi 条目，请检查链接或 ID；条目也可能尚未公开。',
        ),
        final code => trf('Bangumi 暂不可用（{code}）', {'code': code}),
      });
    }
    final bytes = <int>[];
    await for (final chunk in response.timeout(const Duration(seconds: 20))) {
      if (bytes.length + chunk.length > maxBytes) {
        throw FormatException(tr('在线资料超过大小限制。'));
      }
      bytes.addAll(chunk);
    }
    return bytes;
  }

  @override
  Future<List<SeriesMetadata>> search(String query, {bool refresh = false}) =>
      _serial(() async {
        final key = 'search:v4:${query.trim()}';
        final cached = refresh ? null : store.cached(key);
        if (cached is List) {
          return cached
              .map((d) => SeriesMetadata(Map<String, dynamic>.from(d as Map)))
              .toList();
        }
        final raw =
            jsonDecode(
                  utf8.decode(
                    await _request(
                      apiBase
                          .resolve('/v0/search/subjects')
                          .replace(queryParameters: {'limit': '20'}),
                      body: {
                        'keyword': query.trim(),
                        'sort': 'match',
                        'filter': {
                          'type': [1],
                        },
                      },
                    ),
                  ),
                )
                as Map;
        final result = <SeriesMetadata>[];
        for (final item in raw['data'] as List? ?? []) {
          if (item is! Map) continue;
          try {
            result.add(SeriesMetadata.parse(Map<String, dynamic>.from(item)));
          } on FormatException {
            continue;
          }
        }
        store.cache(key, result.map((v) => v.data).toList());
        return result;
      });
  @override
  Future<SeriesMetadata> subject(String link, {bool refresh = false}) =>
      _serial(() async {
        final uri = Uri.tryParse(link.trim());
        final id =
            int.tryParse(link.trim()) ??
            (uri != null &&
                    const ['http', 'https'].contains(uri.scheme) &&
                    uri.userInfo.isEmpty &&
                    ['bgm.tv', 'bangumi.tv', 'chii.in'].contains(uri.host) &&
                    RegExp(r'^/subject/\d+/?$').hasMatch(uri.path)
                ? int.tryParse(uri.pathSegments[1])
                : null);
        if (id == null || id <= 0) {
          throw FormatException(tr('请输入有效的 Bangumi 漫画条目链接或正整数 ID。'));
        }
        final key = 'subject:v3:$id';
        final cached = refresh ? null : store.cached(key);
        if (cached is Map) {
          return SeriesMetadata(Map<String, dynamic>.from(cached));
        }
        final result = SeriesMetadata.parse(
          Map<String, dynamic>.from(
            jsonDecode(
                  utf8.decode(
                    await _request(apiBase.resolve('/v0/subjects/$id')),
                  ),
                )
                as Map,
          ),
        );
        store.cache(key, result.data);
        return result;
      });

  @override
  Future<SeriesMetadata> artwork(SeriesMetadata value) => _serial(() async {
    final uri = Uri.tryParse(value.image ?? '');
    if (uri == null || uri.scheme != 'https' || uri.host != 'lain.bgm.tv') {
      return value;
    }
    final dir = await Directory(directory).create(recursive: true);
    final stamp = sha256
        .convert(utf8.encode(uri.toString()))
        .toString()
        .substring(0, 16);
    final file = File('${dir.path}/${value.id}-$stamp.jpg');
    if (!await file.exists()) {
      final bytes = await _request(uri, maxBytes: 5 * 1024 * 1024);
      final staged = File('${file.path}.part');
      await staged.writeAsBytes(bytes, flush: true);
      await staged.rename(file.path);
    }
    return SeriesMetadata({...value.data, 'coverLocal': file.uri.toString()});
  });
  void dispose() => _client.close(force: true);
}
