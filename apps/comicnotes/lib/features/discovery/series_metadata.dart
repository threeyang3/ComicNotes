import 'package:crypto/crypto.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'discovery_store.dart';

String matchName(String text) =>
    text.toLowerCase().replaceAll(RegExp(r'[\s《》「」『』·._\-（）()\[\]]'), '');

String? _text(Object? value) =>
    value is String && value.trim().isNotEmpty ? value.trim() : null;

String? _cover(Object? value) {
  final url = _text(value);
  final uri = url == null ? null : Uri.tryParse(url);
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.host != 'lain.bgm.tv' ||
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
      .replaceAll('年', '-')
      .replaceAll('月', '-')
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
  final tags = raw['meta_tags'];
  return raw['type'] == 1 &&
      (raw['platform'] == '漫画' || (tags is List && tags.contains('漫画')));
}

int? _volumeNumber(Object? name, String seriesName) {
  final title = _text(name);
  if (title == null) return null;
  final suffix = RegExp(
    r'(?:[（(]\s*(\d+)\s*[）)]|第?\s*(\d+)\s*[卷巻册冊])$',
  ).firstMatch(title);
  if (suffix == null ||
      matchName(title.substring(0, suffix.start)) != matchName(seriesName)) {
    return null;
  }
  return _positiveInt(int.tryParse(suffix[1] ?? suffix[2]!));
}

class SeriesMetadata {
  SeriesMetadata(this.data);
  final Map<String, dynamic> data;
  int get id => data['id'] as int;
  String get originalTitle => _text(data['name']) ?? '';
  String get title => _text(data['name_cn']) ?? originalTitle;
  String get author => _text(data['author']) ?? '';
  String get category => '漫画系列';
  String? get publisher => _text(data['publisher']);
  String? get releaseDate => _text(data['releaseDate']);
  String get url => 'https://bgm.tv/subject/$id';
  String? get image => _cover(data['image']);
  String? get thumbnail => _cover(data['thumbnail']) ?? image;
  String? get publicationLabel {
    final count = _positiveInt(data['volumeCount']);
    final latest = _positiveInt(data['latestVerifiedVolume']);
    final published = data['volumeCountIsPublished'] == true;
    return switch (data['publicationStatus']) {
      'completed' =>
        count == null
            ? '已完结'
            : published
            ? '已完结 · 已出版 $count 卷'
            : '已完结 · 共 $count 卷',
      'ongoing' =>
        latest != null
            ? '连载中 · 更新至 $latest 卷'
            : count == null
            ? '连载中'
            : published
            ? '连载中 · 更新至 $count 卷'
            : '连载中 · 已记录 $count 卷',
      _ => count == null ? null : '已记录 $count 卷',
    };
  }

  bool matches(String query) => [
    data['name'],
    data['name_cn'],
    if (data['aliases'] case final List aliases) ...aliases,
  ].whereType<String>().any((s) => matchName(s) == matchName(query));

  static SeriesMetadata parse(Map<String, dynamic> raw) {
    if (!_isManga(raw) || raw['series'] != true) {
      throw const FormatException('请选择漫画系列条目，而非动画、小说或单行本。');
    }
    if (_positiveInt(raw['id']) == null ||
        (_text(raw['name']) == null && _text(raw['name_cn']) == null)) {
      throw const FormatException('Bangumi 条目缺少名称或 ID。');
    }
    final infobox = _infobox(raw);
    final aliases = <String>{};
    aliases.addAll(_fieldValues(infobox['别名']));
    for (final entry in infobox.entries) {
      final value = entry.value;
      if (entry.key.startsWith('版本:') && value is List) {
        for (final item in value) {
          if (item case {
            'k': '别名' || '版本名',
            'v': final String alias,
          } when alias.trim().isNotEmpty) {
            aliases.add(alias.trim());
          }
        }
      }
    }
    final authors = {
      for (final key in ['作者', '作画', '原作']) ..._fieldValues(infobox[key]),
    };
    final metaTags = raw['meta_tags'] is List ? raw['meta_tags'] as List : [];
    final volumeText = _text(infobox['册数']) ?? _text(infobox['卷数']) ?? '';
    final volumeMatch = RegExp(
      r'^(?:既刊\s*)?(\d+)\s*(?:[卷巻册冊])?\s*(?:既刊)?$',
    ).firstMatch(volumeText);
    final volumeCount = volumeText.isEmpty
        ? _positiveInt(raw['volumes'])
        : _positiveInt(int.tryParse(volumeMatch?[1] ?? ''));
    final hasExistingVolumes = volumeMatch != null && volumeText.contains('既刊');
    final ongoing =
        hasExistingVolumes || metaTags.any(const ['连载中', '連載中'].contains);
    final completed = metaTags.any(const ['已完结', '完结', '完結'].contains);
    final endDate = _wikiDate(infobox['连载结束']) ?? _wikiDate(infobox['结束']);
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
      'aliases': aliases.toList(),
      'author': authors.join(' / '),
      'publisher': _publisher(infobox),
      'releaseDate': _text(raw['date']) ?? _text(infobox['发售日']),
      'publicationStatus': status,
      'volumeCount': volumeCount,
      'volumeCountIsPublished': hasExistingVolumes,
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
      'threeyang3/Manjian/0.1.0 (https://github.com/threeyang3/ComicNotes)',
    );
    if (body != null) {
      request.headers.contentType = ContentType.json;
      request.write(jsonEncode(body));
    }
    final response = await request.close().timeout(const Duration(seconds: 20));
    if (response.statusCode != 200) {
      await response.drain<void>();
      throw HttpException(
        response.statusCode == 429
            ? 'Bangumi 请求过于频繁，请稍后重试。'
            : 'Bangumi 暂不可用（${response.statusCode}）',
      );
    }
    final bytes = <int>[];
    await for (final chunk in response.timeout(const Duration(seconds: 20))) {
      if (bytes.length + chunk.length > maxBytes) {
        throw const FormatException('在线资料超过大小限制。');
      }
      bytes.addAll(chunk);
    }
    return bytes;
  }

  @override
  Future<List<SeriesMetadata>> search(String query, {bool refresh = false}) =>
      _serial(() async {
        final key = 'search:v2:${query.trim()}';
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
          if (result.length == 5) break;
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
                    ['bgm.tv', 'bangumi.tv', 'chii.in'].contains(uri.host) &&
                    RegExp(r'^/subject/\d+/?$').hasMatch(uri.path)
                ? int.tryParse(uri.pathSegments[1])
                : null);
        if (id == null || id <= 0) {
          throw const FormatException('请输入 Bangumi 漫画系列链接或条目 ID。');
        }
        final key = 'subject:v2:$id';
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

  /// Resolve an original-edition volume if the series has no listed count.
  /// Only called for an explicit match or refresh, not for search candidates.
  Future<SeriesMetadata> publication(
    SeriesMetadata value, {
    bool refresh = false,
  }) async {
    if (value.data['publicationStatus'] != 'ongoing' ||
        value.data['volumeCount'] != null ||
        value.publisher == null ||
        value.originalTitle.isEmpty) {
      return value;
    }
    return _serial(() async {
      final key = 'publication:${value.id}';
      int? latest = refresh ? null : _positiveInt(store.cached(key));
      if (latest == null) {
        try {
          latest = await _latestPublishedVolume(value);
          if (latest != null) store.cache(key, latest);
        } on Exception {
          // The series fields are still useful when optional relations fail.
        }
      }
      return latest == null
          ? value
          : SeriesMetadata({...value.data, 'latestVerifiedVolume': latest});
    });
  }

  Future<int?> _latestPublishedVolume(SeriesMetadata series) async {
    final basePath = '/v0/subjects/${series.id}';
    final relations = jsonDecode(
      utf8.decode(await _request(apiBase.resolve('$basePath/subjects'))),
    );
    if (relations is! List) return null;
    final byId = <int, int>{};
    for (final relation in relations) {
      if (relation is! Map ||
          relation['type'] != 1 ||
          relation['relation'] != '单行本') {
        continue;
      }
      final id = _positiveInt(relation['id']);
      final number = _volumeNumber(relation['name'], series.originalTitle);
      if (id != null && id != series.id && number != null) byId[id] = number;
    }
    final candidates = byId.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    for (final candidate in candidates.take(2)) {
      final detail = jsonDecode(
        utf8.decode(
          await _request(apiBase.resolve('/v0/subjects/${candidate.key}')),
        ),
      );
      if (detail is! Map ||
          detail['id'] != candidate.key ||
          !_isManga(detail) ||
          detail['series'] != false ||
          _volumeNumber(detail['name'], series.originalTitle) !=
              candidate.value) {
        continue;
      }
      final infobox = _infobox(detail);
      final publisher = _publisher(infobox);
      final released = _wikiDate(infobox['发售日']) ?? _wikiDate(detail['date']);
      if (publisher != null &&
          matchName(publisher) == matchName(series.publisher!) &&
          released != null &&
          !released.isAfter(DateTime.now())) {
        return candidate.value;
      }
    }
    return null;
  }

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
