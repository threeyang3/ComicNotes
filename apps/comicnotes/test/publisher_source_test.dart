import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:comicnotes/features/web_comics/web_comic_document.dart';
import 'package:comicnotes/features/web_comics/web_comic_http.dart';
import 'package:comicnotes/features/web_comics/web_source_catalog.dart';
import 'package:comicnotes/features/web_comics/web_source_session.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart'
    show
        CancellationController,
        CancellationToken,
        SourceException,
        SourceErrorKind;
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

class _Pages extends Fake implements WebComicHttp {
  _Pages(this.host, this.pages);
  final String host;
  final Map<String, String> pages;
  final requests = <String>[];
  final images = <String, Uint8List>{};
  Future<void> Function(CancellationToken)? beforeReply;
  var closes = 0;

  @override
  Future<({Uint8List bytes, int status, Map<String, String> headers})> read(
    String address, {
    required int limit,
    String method = 'GET',
    Map headers = const {},
    Object? data,
    CancellationToken? cancellation,
    bool firstImageAttempt = false,
  }) async {
    final uri = Uri.parse(address);
    expect(uri.origin, 'https://$host');
    final pixels = images[uri.path];
    expect(firstImageAttempt, pixels != null);
    expect(limit, lessThanOrEqualTo((pixels == null ? 4 : 16) * 1024 * 1024));
    expect(headers, isEmpty);
    expect(method, 'GET');
    requests.add(uri.path);
    if (beforeReply case final wait?) await wait(cancellation!);
    final content = pages[uri.path];
    return (
      status: content == null && pixels == null ? 404 : 200,
      bytes: pixels ?? utf8.encode(content ?? ''),
      headers: <String, String>{},
    );
  }

  @override
  void close() => closes++;
}

void main() {
  test(
    'a Twi4 query takes over the ongoing index and refresh reloads it',
    () async {
      const path = '/comics/twi4/';
      final gate = Completer<void>();
      final http = _Pages('sai-zen-sen.jp', {
        path:
            '<figure><a href="/comics/twi4/river/" title="River"></a></figure>',
      });
      late CancellationToken upstream;
      http.beforeReply = (token) {
        upstream = token;
        return gate.future;
      };
      final session =
          BuiltInWebSource.twi4.open(http: http)
              as CancellableWebCatalogSession;
      addTearDown(session.close);
      final home = CancellationController();
      final initial = expectLater(
        session.searchWorks('', 1, cancellation: home.token),
        throwsA(isA<SourceException>()),
      );
      final search = session.searchWorks('River', 1);
      home.cancel();
      await initial;
      expect(upstream.isCancelled, isFalse);
      gate.complete();
      expect((await search)['comics'].single['title'], 'River');
      expect(http.requests, [path]);
      http.pages[path] = '<p>unavailable</p>';
      await expectLater(
        session.searchWorks('', 1, refresh: true),
        throwsFormatException,
      );
      http.pages[path] =
          '<figure><a href="/comics/twi4/sun/" title="Sun"></a></figure>';
      expect(
        (await session.searchWorks(
          '',
          1,
          refresh: true,
        ))['comics'].single['title'],
        'Sun',
      );
      expect(
        (await session.searchWorks('', 1))['comics'].single['title'],
        'Sun',
      );
      expect(http.requests, [path, path, path]);
    },
  );

  test('unused publisher searches and directories release transport', () async {
    final http = _Pages('www.comic-essay.com', {});
    final active = <CancellationToken>[];
    final gate = Completer<void>();
    http.beforeReply = (token) {
      active.add(token);
      return gate.future;
    };
    final session =
        BuiltInWebSource.comicEssay.open(http: http)
            as CancellableWebCatalogSession;
    addTearDown(session.close);
    final reader = CancellationController();
    final attempts =
        [
              session.searchWorks('', 1, cancellation: reader.token),
              session.workDetails('work', cancellation: reader.token),
            ]
            .map((item) => expectLater(item, throwsA(isA<SourceException>())))
            .toList();
    expect(active, hasLength(2));
    reader.cancel();
    await Future.wait(attempts);
    expect(active.every((t) => t.isCancelled), isTrue);
    gate.complete();
    await Future<void>.delayed(Duration.zero);
  });

  test(
    'Twi4 caches a local index and keeps leading zeros and chapter order',
    () async {
      final http = _Pages('sai-zen-sen.jp', {
        '/comics/twi4/': '''
        <figure><a href="/comics/twi4/river/" title="River">
          <img src="/comics/twi4/a.png"></a></figure>
        <figure><a href="/comics/twi4/river/" title="River"></a></figure>
        <figure><a href="https://else.invalid/comics/twi4/river/" title="Other"></a></figure>''',
        '/comics/twi4/river/': '''
        <meta property="og:title" content="River">
        <ul id="backnumbers">
          <li><a href="./0002.html">Two</a></li>
          <li><a href="/comics/twi4/river/0001.html">One</a></li>
          <li><a href="/comics/twi4/other/0003.html">Other</a></li>
        </ul>''',
        '/comics/twi4/river/0001.html': '''
        <article class="comic"><div class="section-body">
          <img src="/comics/twi4/p1.jpg"><img src="javascript:bad">
          <img src="//else.invalid/comics/twi4/p2.jpg"></div></article>''',
      });
      final source = BuiltInWebSource.twi4.open(http: http);
      addTearDown(source.close);
      expect(source.metadata['key'], 'seikaisha_twi4');
      await source.call('settings', [const {}]);
      await source.call('init');
      expect(http.requests, isEmpty);
      final searches = await Future.wait([
        source.call('search', ['', 1]),
        source.call('search', ['x', 1]),
      ]);
      final catalog = (searches.first as Map)['comics'] as List;
      expect(
        catalog.single['cover'],
        'https://sai-zen-sen.jp/comics/twi4/a.png',
      );
      expect((searches.last as Map)['comics'], isEmpty);
      expect(
        (await source.call('search', ['River', 1]) as Map)['comics'],
        hasLength(1),
      );
      expect(http.requests, hasLength(1));
      final details = await source.call('details', ['river']) as Map;
      expect((details['chapters'] as List).map((c) => c['id']), [
        '0001',
        '0002',
      ]);
      expect(await source.call('chapter', ['river', '0001']), [
        'https://sai-zen-sen.jp/comics/twi4/p1.jpg',
      ]);
      source.close();
      await expectLater(source.call('search', ['', 1]), throwsStateError);
      expect(http.closes, 1);
    },
  );

  test(
    'Twi4 releases failed and empty index requests for a subsequent retry',
    () async {
      final http = _Pages('sai-zen-sen.jp', {});
      final source = BuiltInWebSource.twi4.open(http: http);
      addTearDown(source.close);
      await expectLater(source.call('search', ['', 1]), throwsFormatException);
      http.pages['/comics/twi4/'] = '<p>maintenance</p>';
      await expectLater(source.call('search', ['', 1]), throwsFormatException);
      http.pages['/comics/twi4/'] =
          '<figure><a href="/comics/twi4/river/" title="River"></a></figure>';
      final result = await source.call('search', ['', 1]) as Map;
      expect(result['comics'].single['id'], 'river');
      expect(http.requests, hasLength(3));
    },
  );

  test(
    'overlapping searches, directories and chapters share one fetch and parse',
    () async {
      const chapter = '/read/6/1.html';
      final http = _Pages('www.comic-essay.com', {
        '/comics/':
            '<a class="thum-list__link" href="/episode/6/"><img alt="Stream"></a>',
        '/episode/6/': '<h1 class="episode-info__title">Stream</h1>',
        chapter:
            '<div class="episode-comic__image"><img src="/archives/old.png"></div>',
      });
      final source = BuiltInWebSource.comicEssay.open(http: http);
      addTearDown(source.close);
      for (final (method, args) in [
        ('search', ['', 1]),
        ('details', ['6']),
        ('chapter', ['6', '1']),
      ]) {
        final both = await Future.wait([
          source.call(method, args),
          source.call(method, args),
        ]);
        expect(both.first, same(both.last));
      }
      expect(http.requests, ['/comics/', '/episode/6/', chapter]);
      http.pages.remove(chapter);
      await Future.wait([
        for (var i = 0; i < 2; i++)
          expectLater(
            source.call('chapter', ['6', '1']),
            throwsFormatException,
          ),
      ]);
      http.pages[chapter] =
          '<div class="episode-comic__image"><img src="/archives/new.png"></div>';
      expect(await source.call('chapter', ['6', '1']), [
        'https://www.comic-essay.com/archives/new.png',
      ]);
      expect(http.requests.where((p) => p == chapter), hasLength(3));
    },
  );

  group('cancellable publisher chapter manifests', () {
    const page = '/read/6/a.html';
    final cancelled = throwsA(
      isA<SourceException>().having(
        (error) => error.kind,
        'kind',
        SourceErrorKind.cancelled,
      ),
    );
    late _Pages http;
    final operations = <CancellationToken>[];
    final replies = <Completer<void>>[];
    setUp(() {
      operations.clear();
      replies.clear();
      http =
          _Pages('www.comic-essay.com', {
              page:
                  '<div class="episode-comic__image"><img src="/archives/a.png"></div>',
            })
            ..beforeReply = (token) {
              operations.add(token);
              final reply = Completer<void>();
              replies.add(reply);
              return reply.future;
            };
      addTearDown(() {
        for (final reply in replies) {
          if (!reply.isCompleted) reply.complete();
        }
      });
    });

    test(
      'only the last cancellation aborts HTTP and retry can start immediately',
      () async {
        final source = BuiltInWebSource.comicEssay.open(http: http);
        addTearDown(source.close);
        Future<WebComicDocument> open(CancellationController owner) =>
            WebComicDocument.openSourceChapter(
              source,
              '6',
              'a',
              token: owner.token,
            );
        await expectLater(open(CancellationController()..cancel()), cancelled);
        expect(http.requests, isEmpty);
        final first = CancellationController(),
            second = CancellationController();
        final left = expectLater(open(first), cancelled);
        final right = expectLater(open(second), cancelled);
        expect(http.requests, [page]);
        first.cancel();
        await left;
        expect(operations.single.isCancelled, isFalse);
        second.cancel();
        await right;
        expect(operations.single.isCancelled, isTrue);

        // The transport can still deliver an old response while retrying.
        final retry = open(CancellationController());
        expect(http.requests, [page, page]);
        replies.first.complete();
        await Future<void>.delayed(Duration.zero);
        final joined = source.call('chapter', ['6', 'a']);
        expect(http.requests, [page, page]);
        replies.last.complete();
        final doc = await retry;
        addTearDown(doc.close);
        expect(await joined, doc.images);
      },
    );

    test('a direct chapter call keeps a cancelled warm-up alive', () async {
      final source = BuiltInWebSource.comicEssay.open(http: http);
      addTearDown(source.close);
      final token = CancellationController();
      final warming = expectLater(
        WebComicDocument.openSourceChapter(
          source,
          '6',
          'a',
          token: token.token,
        ),
        cancelled,
      );
      final other = source.call('chapter', ['6', 'a']);
      token.cancel();
      await warming;
      expect(operations.single.isCancelled, isFalse);
      replies.single.complete();
      expect(await other, ['https://www.comic-essay.com/archives/a.png']);
      expect(http.requests, [page]);
    });

    test('closing a session stops a pending direct chapter request', () async {
      final source = BuiltInWebSource.comicEssay.open(http: http);
      addTearDown(source.close);
      final pending = expectLater(
        source.call('chapter', ['6', 'a']),
        cancelled,
      );
      source.close();
      expect(operations.single.isCancelled, isTrue);
      replies.single.complete();
      await pending;
      expect(http.closes, 1);
    });
  });

  test('publisher images use the session client across chapter closes', () async {
    final http = _Pages('www.comic-essay.com', {
      for (final chapter in ['a', 'b'])
        '/read/6/$chapter.html':
            '<div class="episode-comic__image"><img src="/archives/$chapter.png"></div>',
    });
    final source = BuiltInWebSource.comicEssay.open(http: http);
    addTearDown(source.close);
    for (final chapter in ['a', 'b']) {
      final pixels = img.encodePng(img.Image(width: 12, height: 16));
      http.images['/archives/$chapter.png'] = pixels;
      final document = await WebComicDocument.openSourceChapter(
        source,
        '6',
        chapter,
      );
      try {
        expect(await document.readPage(0), pixels);
      } finally {
        document.close();
      }
      expect(http.closes, 0);
    }
    expect(http.requests, [
      '/read/6/a.html',
      '/archives/a.png',
      '/read/6/b.html',
      '/archives/b.png',
    ]);
    source.close();
    source.close();
    expect(http.closes, 1);
  });

  test(
    'a shared publisher connection only accepts validated same-origin images',
    () async {
      final http = _Pages('sai-zen-sen.jp', {});
      final source = BuiltInWebSource.twi4.open(http: http);
      addTearDown(source.close);
      const valid = 'https://sai-zen-sen.jp/comics/twi4/rain/a.png';
      expect(await source.call('image', [valid]), {
        'url': valid,
        'headers': isEmpty,
      });
      for (final url in [
        'https://www.comic-essay.com/archives/a.png',
        'https://sai-zen-sen.jp/banner.png',
        'https://sai-zen-sen.jp/comics/twi4/../../banner.png',
        'https://user@sai-zen-sen.jp/comics/twi4/rain/a.png',
        'https://sai-zen-sen.jp:9000/comics/twi4/rain/a.png',
        'http://sai-zen-sen.jp/comics/twi4/rain/a.png',
      ]) {
        await expectLater(source.call('image', [url]), throwsFormatException);
      }
      expect(http.requests, isEmpty);
    },
  );

  test(
    'malformed arguments and literal dot searches never access other publisher routes',
    () async {
      final http = _Pages('www.comic-essay.com', {});
      final source = BuiltInWebSource.comicEssay.open(http: http);
      addTearDown(source.close);
      await expectLater(
        source.call('search', ['River', 0]),
        throwsFormatException,
      );
      await expectLater(source.call('chapter', ['6']), throwsFormatException);
      await expectLater(source.call('details', []), throwsFormatException);
      for (final text in ['.', ' .. ']) {
        final result = await source.call('search', [text, 1]) as Map;
        expect(result['comics'], isEmpty);
        expect(result['more'], isFalse);
      }
      expect(http.requests, isEmpty);
    },
  );

  test(
    'KADOKAWA search encodes a path segment and ignores unrelated images',
    () async {
      final http = _Pages('www.comic-essay.com', {
        '/search/keyword/A%2FB/page/2/': '''
        <a class="search-list__link" href="/episode/6/">
          <span class="search-list__title">Stream</span><img src="/archives/cover.jpg">
          <div class="thum-list__label--title">New</div>
          <div class="thum-list__body--head__date">Today</div>
        </a><span class="pager-btn__item _next"><a href="/next">Next</a></span>''',
        '/episode/6/': '''
        <h1 class="episode-info__title">Stream</h1>
        <a class="episode-list__item--link" href="/read/6/a-1.html">
          <span class="episode-list__item--title">Page</span></a>''',
        '/read/6/a-1.html': '''
        <div class="episode-comic__image"><img src="/archives/1.png">
        <img src="https://www.comic-essay.com/archives/2.png">
        <img src="/banner.jpg"></div>''',
        '/read/6/missing.html': '<img src="/archives/not-a-page.png">',
      });
      final source = BuiltInWebSource.comicEssay.open(http: http);
      addTearDown(source.close);
      expect(source.metadata['key'], 'kadokawa_comic_essay');
      final found = await source.call('search', ['A/B', 2]) as Map;
      expect(found['more'], isTrue);
      expect(found['comics'].single['catalogNote'], 'New · Today');
      expect(
        found['comics'].single['cover'],
        'https://www.comic-essay.com/archives/cover.jpg',
      );
      final details = await source.call('details', ['6']) as Map;
      expect(details['originalLanguage'], 'ja');
      expect(details['chapters'].single['id'], 'a-1');
      expect(await source.call('chapter', ['6', 'a-1']), [
        'https://www.comic-essay.com/archives/1.png',
        'https://www.comic-essay.com/archives/2.png',
      ]);
      await expectLater(
        source.call('chapter', ['6', 'missing']),
        throwsFormatException,
      );
      await expectLater(
        source.call('details', ['unknown']),
        throwsFormatException,
      );
      final count = http.requests.length;
      await expectLater(
        source.call('chapter', ['6', '../other']),
        throwsFormatException,
      );
      expect(http.requests, hasLength(count));
    },
  );
}
