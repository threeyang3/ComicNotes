import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes/features/discovery/discovery_store.dart';
import 'package:comicnotes/features/discovery/series_metadata.dart';

void main() {
  test('serialization labels do not turn edition counts into releases', () {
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

    expect(parse().publicationLabel, isNull);
    expect(parse().data['volumeCount'], 27);
    expect(parse(metaTags: ['连载中']).publicationLabel, '连载中');
    expect(
      parse(
        infobox: [
          {'key': '连载结束', 'value': '2024-01-06 (2024年2月号)'},
        ],
      ).publicationLabel,
      '连载已完结',
    );
    expect(parse(metaTags: ['已完结']).publicationLabel, '连载已完结');
    expect(
      parse(
        infobox: [
          {'key': '结束', 'value': '2099年11月4日'},
        ],
        metaTags: ['已完结'],
      ).publicationLabel,
      isNull,
    );
    final existing = parse(
      infobox: [
        {'key': '册数', 'value': '4册既刊'},
      ],
    );
    expect(existing.publicationLabel, isNull);
    expect(existing.data['volumeCount'], 4);
    expect(
      parse(
        infobox: [
          {'key': '结束', 'value': '2024-01-06'},
          {'key': '册数', 'value': '4册既刊'},
        ],
      ).publicationLabel,
      '连载已完结',
    );
    expect(
      parse(
        infobox: [
          {'key': '结束', 'value': '2024-02-31'},
        ],
      ).publicationLabel,
      isNull,
    );
    expect(
      SeriesMetadata({
        ...parse(metaTags: ['连载中']).data,
        'latestVerifiedVolume': 28,
      }).publicationLabel,
      '连载中',
    );
  });

  test('live-shaped subjects distinguish dates, editions and episodes', () {
    // Selected fields from GET https://api.bgm.tv/v0/subjects/355555
    // and /400602, checked on 2026-11-04.
    final series = SeriesMetadata.parse({
      'id': 355555,
      'type': 1,
      'series': true,
      'platform': '漫画',
      'name': '薫る花は凛と咲く',
      'date': '2022-03-09',
      'volumes': 0,
      'eps': 0,
      'total_episodes': 0,
      'meta_tags': ['日本', '漫画', '原创', '系列', '连载中'],
      'infobox': [
        {'key': '出版社', 'value': '講談社'},
        {
          'key': '版本:东立版',
          'value': [
            {'k': '出版社', 'v': '東立出版社'},
            {'k': '册数', 'v': '12卷既刊'},
          ],
        },
      ],
    });
    expect(series.publicationLabel, '连载中');
    expect(series.releaseDate, '2022-03-09');
    expect(series.data['volumeCount'], isNull);
    expect(
      () => SeriesMetadata.parse({
        'id': 400602,
        'type': 2,
        'series': false,
        'platform': 'TV',
        'name': '葬送のフリーレン',
        'volumes': 0,
        'eps': 28,
        'total_episodes': 36,
      }),
      throwsFormatException,
    );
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
