import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes/features/discovery/discovery_store.dart';
import 'package:comicnotes/features/discovery/series_metadata.dart';

void main() {
  test('publication labels use wiki status or dates, not community tags', () {
    final entry = {
      'id': 31426,
      'type': 1,
      'series': true,
      'platform': '漫画',
      'name': 'ノラガミ',
      'volumes': 27,
      'tags': [
        {'name': '已完结', 'count': 100},
      ],
    };
    SeriesMetadata parse({
      List<Map<String, String>> infobox = const [],
      List<String> metaTags = const [],
    }) => SeriesMetadata.parse({
      ...entry,
      'infobox': infobox,
      'meta_tags': metaTags,
    });

    expect(parse().publicationLabel, '已记录 27 卷');
    expect(parse(metaTags: ['连载中']).publicationLabel, '连载中 · 已记录 27 卷');
    expect(
      parse(
        infobox: [
          {'key': '连载结束', 'value': '2024-01-06 (2024年2月号)'},
        ],
      ).publicationLabel,
      '已完结 · 共 27 卷',
    );
    expect(parse(metaTags: ['已完结']).publicationLabel, '已完结 · 共 27 卷');
    expect(
      parse(
        infobox: [
          {'key': '结束', 'value': '2099年11月4日'},
        ],
        metaTags: ['已完结'],
      ).publicationLabel,
      '已记录 27 卷',
    );
    expect(
      parse(
        infobox: [
          {'key': '册数', 'value': '4册既刊'},
        ],
      ).publicationLabel,
      '连载中 · 更新至 4 卷',
    );
    expect(
      parse(
        infobox: [
          {'key': '结束', 'value': '2024-01-06'},
          {'key': '册数', 'value': '4册既刊'},
        ],
      ).publicationLabel,
      '已完结 · 已出版 4 卷',
    );
    expect(
      parse(
        infobox: [
          {'key': '结束', 'value': '2024-02-31'},
        ],
      ).publicationLabel,
      '已记录 27 卷',
    );
  });

  test('related volumes only count matching releases and are cached', () async {
    final db = sqlite3.openInMemory();
    SqliteLibraryCatalog(db);
    addTearDown(db.dispose);
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final provider = BangumiMetadataProvider(
      DiscoveryStore(db),
      '/tmp/unused',
      apiBase: Uri.parse('http://127.0.0.1:${server.port}'),
    );
    addTearDown(provider.dispose);
    final paths = <String>[];
    server.listen((request) async {
      final path = request.uri.path;
      paths.add(path);
      final response = switch (path) {
        '/v0/subjects/279379/subjects' => [
          {'id': 20, 'type': 2, 'relation': '动画', 'name': 'SPY×FAMILY (20)'},
          {
            'id': 19,
            'type': 1,
            'relation': '单行本',
            'name': 'SPY×FAMILY 外传 (19)',
          },
          {'id': 17, 'type': 1, 'relation': '单行本', 'name': 'SPY×FAMILY (17)'},
          {'id': 18, 'type': 1, 'relation': '单行本', 'name': 'SPY×FAMILY (18)'},
        ],
        '/v0/subjects/18' || '/v0/subjects/17' => {
          'id': int.parse(request.uri.pathSegments.last),
          'type': 1,
          'series': false,
          'platform': '漫画',
          'name': 'SPY×FAMILY (${request.uri.pathSegments.last})',
          'date': path.endsWith('/18') ? '2099-11-04' : '2026-04-03',
          'infobox': [
            {'key': '出版社', 'value': '集英社'},
          ],
        },
        _ => null,
      };
      request.response.statusCode = response == null ? 404 : 200;
      request.response.write(jsonEncode(response));
      await request.response.close();
    });
    final series = SeriesMetadata.parse({
      'id': 279379,
      'type': 1,
      'series': true,
      'platform': '漫画',
      'name': 'SPY×FAMILY',
      'meta_tags': ['连载中'],
      'infobox': [
        {'key': '出版社', 'value': '集英社'},
      ],
    });
    expect(series.publicationLabel, '连载中');
    expect(
      (await provider.publication(series)).publicationLabel,
      '连载中 · 更新至 17 卷',
    );
    expect(
      (await provider.publication(series)).publicationLabel,
      '连载中 · 更新至 17 卷',
    );
    expect(paths, [
      '/v0/subjects/279379/subjects',
      '/v0/subjects/18',
      '/v0/subjects/17',
    ]);
  });

  test(
    'public requests identify app, serialize, cache, filter and expose rate limits',
    () async {
      final db = sqlite3.openInMemory();
      SqliteLibraryCatalog(db);
      addTearDown(db.dispose);
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final provider = BangumiMetadataProvider(
        DiscoveryStore(db),
        '/tmp/unused',
        apiBase: Uri.parse('http://127.0.0.1:${server.port}'),
      );
      addTearDown(provider.dispose);
      final times = <DateTime>[];
      bool limited = false;
      server.listen((request) async {
        times.add(DateTime.now());
        expect(
          request.headers.value('user-agent'),
          contains('threeyang3/Manjian/'),
        );
        expect(request.headers.value('authorization'), isNull);
        final body = jsonDecode(await utf8.decoder.bind(request).join()) as Map;
        expect(body['keyword'], 'Series');
        expect(body['filter'], {
          'type': [1],
        });
        request.response.statusCode = limited ? 429 : 200;
        request.response.write(
          jsonEncode({
            'data': [
              {'id': 1, 'type': 2, 'series': true, 'platform': '动画'},
              {
                'id': 2,
                'type': 1,
                'series': true,
                'platform': '漫画',
                'name': 'Series',
                'name_cn': '测试系列',
                'date': '2019-07-04',
                'images': {
                  'common': 'https://lain.bgm.tv/common.jpg',
                  'small': 'https://lain.bgm.tv/small.jpg',
                },
                'infobox': [
                  {'key': '出版社', 'value': '原版出版社'},
                  {
                    'key': '版本:台版',
                    'value': [
                      {'k': '出版社', 'v': '台版出版社'},
                    ],
                  },
                ],
              },
            ],
          }),
        );
        await request.response.close();
      });
      final first = await provider.search('Series');
      expect(first.single.id, 2);
      expect(first.single.title, '测试系列');
      expect(first.single.originalTitle, 'Series');
      expect(first.single.category, '漫画系列');
      expect(first.single.publisher, '原版出版社');
      expect(first.single.releaseDate, '2019-07-04');
      expect(first.single.thumbnail, 'https://lain.bgm.tv/small.jpg');
      await provider.search('Series');
      expect(times.length, 1);
      await provider.search('Series', refresh: true);
      expect(times.length, 2);
      expect(
        times[1].difference(times[0]).inMilliseconds,
        greaterThanOrEqualTo(900),
      );
      limited = true;
      await expectLater(
        provider.search('Series', refresh: true),
        throwsA(isA<HttpException>()),
      );
      expect((await provider.search('Series')).single.id, 2);
      await expectLater(
        provider.subject('https://evil.test/subject/2'),
        throwsFormatException,
      );
    },
  );
}
