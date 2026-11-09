import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes/features/discovery/discovery_store.dart';
import 'package:comicnotes/features/discovery/series_metadata.dart';

import 'fixtures/bangumi_subjects.dart';

void main() {
  test(
    'official manga fixtures include standalone books and single volumes',
    () {
      final series = SeriesMetadata.parse(bangumiNausicaa);
      expect(series.title, '风之谷的娜乌西卡');
      expect(series.category, '漫画系列');
      expect(series.author, '宮崎駿');
      expect(series.publicationLabel, '连载已完结');
      expect(series.data['volumeCount'], 7);

      final volume = SeriesMetadata.parse(bangumiNausicaaVolume);
      expect(volume.title, '风之谷 1');
      expect(volume.category, '漫画单行本');
      expect(volume.data['publicationStatus'], isNull);
      expect(volume.data['volumeCount'], isNull);

      final standalone = SeriesMetadata.parse(bangumiGoodbyeEri);
      expect(standalone.title, '再见绘梨');
      expect(standalone.author, '藤本タツキ');
      expect(standalone.publisher, '集英社');
      expect(standalone.category, '漫画单行本');
      expect(standalone.matches('再見繪梨'), isTrue);
      expect(standalone.matches('Goodbye, Eri'), isTrue);
      // A single volume/episode or past release is not evidence of completion.
      expect(standalone.data['publicationStatus'], isNull);
      expect(standalone.publicationLabel, isNull);
    },
  );

  test(
    'manga classification uses book type and official category evidence',
    () {
      for (final overrides in [
        {'type': 2},
        {
          'platform': '小说',
          'meta_tags': ['漫画'],
        },
        {'platform': '画集'},
        {'platform': '', 'meta_tags': <String>[]},
      ]) {
        expect(
          () => SeriesMetadata.parse({...bangumiNausicaa, ...overrides}),
          throwsFormatException,
        );
      }

      final noSeries = Map<String, dynamic>.from(bangumiGoodbyeEri)
        ..remove('series');
      expect(SeriesMetadata.parse(noSeries).category, '漫画单行本');
      final noCategory = Map<String, dynamic>.from(noSeries)
        ..remove('platform');
      expect(SeriesMetadata.parse(noCategory).id, 377599);
      expect(
        SeriesMetadata.parse({...noSeries, 'meta_tags': <String>[]}).category,
        '漫画',
      );
    },
  );

  test(
    'name and direct subject requests replace old filtered caches',
    () async {
      final dir = await Directory.systemTemp.createTemp('bangumi-metadata-');
      addTearDown(() => dir.delete(recursive: true));
      final db = sqlite3.openInMemory();
      SqliteLibraryCatalog(db);
      addTearDown(db.dispose);
      final store = DiscoveryStore(db)
        ..cache('search:v3:风之谷', [])
        ..cache('search:v3:再见绘梨', [])
        ..cache('subject:v2:377599', {'id': 377599, 'name': '旧缓存'});
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final provider = BangumiMetadataProvider(
        store,
        dir.path,
        apiBase: Uri.parse('http://127.0.0.1:${server.port}'),
      );
      addTearDown(provider.dispose);
      final subjects = {
        for (final subject in [
          bangumiNausicaa,
          bangumiNausicaaVolume,
          bangumiGoodbyeEri,
        ])
          '${subject['id']}': subject,
      };
      final requests = <String>[];
      server.listen((request) async {
        requests.add('${request.method} ${request.uri.path}');
        Object response;
        if (request.method == 'POST') {
          final body =
              jsonDecode(await utf8.decoder.bind(request).join()) as Map;
          expect(body['filter'], {
            'type': [1],
          });
          response = {
            'data': body['keyword'] == '风之谷'
                ? [
                    bangumiNausicaaVolume,
                    bangumiNausicaa,
                    {...bangumiNausicaa, 'id': 99, 'type': 2},
                  ]
                : [bangumiGoodbyeEri],
          };
        } else {
          final subject = subjects[request.uri.pathSegments.last];
          request.response.statusCode = subject == null ? 404 : 200;
          response = subject ?? {'title': 'Not Found'};
        }
        request.response.headers.contentType = ContentType.json;
        request.response.write(jsonEncode(response));
        await request.response.close();
      });

      expect((await provider.search('风之谷')).map((value) => value.id), [
        16606,
        25402,
      ]);
      expect((await provider.search(' 再见绘梨 ')).single.id, 377599);
      expect((await provider.search('再见绘梨')).single.category, '漫画单行本');
      expect(requests.length, 2);

      final standalone = await provider.subject('377599');
      expect(standalone.title, '再见绘梨');
      expect(standalone.category, '漫画单行本');
      for (final host in ['bgm.tv', 'bangumi.tv', 'chii.in']) {
        expect(
          (await provider.subject('https://$host/subject/377599')).category,
          '漫画单行本',
        );
      }
      expect(requests.length, 3);
      expect(
        (await provider.subject('https://bgm.tv/subject/16606/')).id,
        16606,
      );
      expect((await provider.subject('25402')).publicationLabel, '连载已完结');

      for (final invalid in [
        '0',
        'https://evil.test/subject/377599',
        'ftp://bgm.tv/subject/377599',
        'https://bgm.tv/person/377599',
      ]) {
        await expectLater(provider.subject(invalid), throwsFormatException);
      }
      expect(requests.length, 5);
      await expectLater(
        provider.subject('99999999'),
        throwsA(
          isA<HttpException>().having(
            (error) => error.message,
            'message',
            contains('检查链接或 ID'),
          ),
        ),
      );
    },
  );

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
