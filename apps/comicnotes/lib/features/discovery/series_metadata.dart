import 'package:crypto/crypto.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'discovery_store.dart';

String matchName(String text) =>
    text.toLowerCase().replaceAll(RegExp(r'[\s《》「」『』·._\-（）()\[\]]'), '');

class SeriesMetadata {
  SeriesMetadata(this.data);
  final Map<String, dynamic> data;
  int get id => data['id'] as int;
  String get title => (data['name_cn'] as String?)?.isNotEmpty == true
      ? data['name_cn'] as String
      : data['name'] as String;
  String get author => data['author'] as String? ?? '';
  String get url => 'https://bgm.tv/subject/$id';
  String? get image => data['image'] as String?;
  bool matches(String query) => [
    data['name'],
    data['name_cn'],
    ...data['aliases'] as List,
  ].whereType<String>().any((s) => matchName(s) == matchName(query));
  static SeriesMetadata parse(Map<String, dynamic> raw) {
    if (raw['type'] != 1 ||
        raw['series'] != true ||
        !(raw['platform'] == '漫画' ||
            (raw['meta_tags'] as List? ?? []).contains('漫画'))) {
      throw const FormatException('请选择漫画系列条目，而非动画、小说或单行本。');
    }
    final aliases = <String>{};
    String author = '';
    for (final field in raw['infobox'] as List? ?? []) {
      final key = field['key'];
      final value = field['value'];
      if (['作者', '作画', '原作'].contains(key) && value is String) {
        author = author.isEmpty ? value : '$author / $value';
      }
      if (key == '别名' && value is String) aliases.add(value);
      if (value is List && (key == '别名' || key.toString().startsWith('版本:'))) {
        for (final item in value) {
          if (item is Map &&
              item['v'] is String &&
              (key == '别名' || ['别名', '版本名'].contains(item['k']))) {
            aliases.add(item['v'] as String);
          }
        }
      }
    }
    return SeriesMetadata({
      'id': raw['id'],
      'name': raw['name'] ?? '',
      'name_cn': raw['name_cn'] ?? '',
      'aliases': aliases.toList(),
      'author': author,
      'summary': raw['summary'] ?? '',
      'image': raw['images']?['common'] ?? raw['image'],
      'tags': [for (final tag in raw['tags'] as List? ?? []) tag['name']],
      'score': raw['rating']?['score'],
      'votes': raw['rating']?['total'],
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
        final key = 'search:${query.trim()}';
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
          try {
            result.add(
              SeriesMetadata.parse(Map<String, dynamic>.from(item as Map)),
            );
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
        final key = 'subject:$id';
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
