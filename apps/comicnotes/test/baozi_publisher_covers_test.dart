import 'dart:convert';
import 'dart:io';

import 'package:comicnotes/features/web_comics/baozi_publisher_covers.dart';
import 'package:comicnotes/features/web_comics/web_comic_store.dart';
import 'package:comicnotes/features/web_comics/web_cover_image.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/web_chapter_images.dart';

class _Covers extends Fake implements BaoziPublisherCovers {
  final requests = <String>[];

  @override
  Uri? cached(String comic) => null;

  @override
  Future<Uri?> lookup(String comic, String title, String author) async {
    requests.add(comic);
    return null;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const source = 'https://hs1-f2.v3mh.com/image/test/cover.webp';
  Map<String, Object> hit(String name, String author, [String url = source]) =>
      {
        'title': name,
        'user': {'nickname': author},
        'vertical_image_url': url,
      };
  test('one published cover identifies a work across catalog URL aliases', () {
    final page = Uri.https(
      'www.twmanga.com',
      '/comic/yuanzun-weitianchuanmei_q3py2w',
    );
    final search = page.replace(path: '/comic/yuanzun-weitianchuanmei');
    final cover = Uri.https(
      'static-tw.baozimh.com',
      '/cover/yuanzun-weitianchuanmei.jpg',
    );
    final key = BaoziPublisherCovers.workKey(page, cover, '元尊');
    expect(
      BaoziPublisherCovers.workKey(search, cover.replace(query: 'w=285'), '元尊'),
      key,
    );
    expect(BaoziPublisherCovers.workKey(search, cover, '另一部作品'), isNot(key));
    final placeholder = cover.replace(path: '/cover/default_cover.png');
    expect(
      BaoziPublisherCovers.workKey(page, placeholder, '同名'),
      isNot(BaoziPublisherCovers.workKey(search, placeholder, '同名')),
    );
  });
  testWidgets(
    'a fast source avoids publisher lookup and a stalled source releases the fallback',
    (tester) async {
      var lookups = 0;
      Widget loading() => DelayedCoverFallback(
        placeholder: const SizedBox.shrink(),
        buildFallback: () {
          lookups++;
          return const SizedBox.shrink();
        },
      );
      await tester.pumpWidget(loading());
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 2));
      expect(lookups, 0);
      await tester.pumpWidget(loading());
      await tester.pump(const Duration(seconds: 2));
      expect(lookups, 1);
    },
  );
  testWidgets('recycled cards start a fresh cover delay and lookup', (
    tester,
  ) async {
    final covers = _Covers();
    Widget card(String id) => BaoziCoverFallback(
      covers: covers,
      workKey: id,
      title: id,
      author: 'author',
      pixels: 64,
      failed: false,
      placeholder: const SizedBox.shrink(),
    );
    await tester.pumpWidget(card('first'));
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpWidget(card('first'));
    await tester.pumpWidget(card('second'));
    expect(covers.requests, ['first']);
    await tester.pump(const Duration(seconds: 2));
    expect(covers.requests, ['first', 'second']);
  });

  test(
    'only one exact publisher title and credit identifies an alternate',
    () async {
      final correct = hit('死灵法师！我即是天灾', '慢途的猪（原著）+黑鸟社');
      Future<Uri?> match(List hits) =>
          BaoziPublisherCovers.match(hits, '死靈法師！我即是天災', '慢途的豬（原著）+黑鳥社');
      expect(await match([hit('同名外传', '黑鸟社'), correct]), Uri.parse(source));
      expect(await match([hit('死灵法师！我即是天灾', '其他作者')]), isNull);
      expect(await match([correct, correct]), isNull);
      expect(
        await match([
          {...correct, 'vertical_image_url': 'https://other.example/cover'},
        ]),
        isNull,
      );
    },
  );
  test(
    'concurrent work views share the search and a reopened catalog reuses the match',
    () async {
      final dir = await Directory.systemTemp.createTemp(
        'baozi-publisher-cover-',
      );
      addTearDown(() => dir.delete(recursive: true));
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      var requests = 0;
      server.listen((request) async {
        requests++;
        expect(request.uri.queryParameters['q'], '元尊');
        request.response.write(
          jsonEncode({
            'code': 200,
            'data': {
              'topics': {
                'hit': [hit('元尊', '未天传媒')],
              },
            },
          }),
        );
        await request.response.close();
      });
      await HttpOverrides.runWithHttpOverrides(() async {
        final path = '${dir.path}/web.sqlite';
        final store = WebComicStore(path);
        try {
          final covers = store.baoziCovers;
          expect(
            await Future.wait([
              for (var i = 0; i < 2; i++) covers.lookup('work', '元尊', '未天傳媒'),
            ]),
            [Uri.parse(source), Uri.parse(source)],
          );
        } finally {
          store.close();
        }
        final reopened = WebComicStore(path);
        addTearDown(reopened.close);
        expect(reopened.baoziCovers.cached('work'), Uri.parse(source));
        expect(reopened.baoziCovers.cached('another-work'), isNull);
        expect(requests, 1);
      }, ChapterImageFixture(server.port, host: 'www.kuaikanmanhua.com'));
    },
  );
  test(
    'Twi4 shares one bounded decode from the list through the work page',
    () {
      final cover = Uri.https(
        'sai-zen-sen.jp',
        '/comics/twi4/sample/res/images/cover.png',
      );
      final widths = [
        54.0,
        156.0,
        128.0,
      ].map((w) => webCoverDecodeWidth(cover, w, 2)).toSet();
      expect(widths, {288});
      expect(
        webCoverDecodeWidth(Uri.https('example.org', '/cover.jpg'), 54, 2),
        128,
      );
    },
  );
}
