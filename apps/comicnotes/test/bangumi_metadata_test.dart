import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes/features/discovery/discovery_store.dart';
import 'package:comicnotes/features/discovery/series_metadata.dart';

void main() {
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
                'name_cn': '',
                'infobox': [],
              },
            ],
          }),
        );
        await request.response.close();
      });
      final first = await provider.search('Series');
      expect(first.single.id, 2);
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
