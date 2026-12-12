import 'dart:convert';
import 'dart:typed_data';

import 'package:comicnotes/features/web_comics/web_comic_http.dart';
import 'package:comicnotes/features/web_comics/web_source_catalog.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart'
    show CancellationToken;
import 'package:flutter_test/flutter_test.dart';

class _Pages extends Fake implements WebComicHttp {
  _Pages(this.host, this.pages);
  final String host;
  final Map<String, String> pages;
  final requests = <String>[];
  var closes = 0;

  @override
  Future<({Uint8List bytes, int status, Map<String, String> headers})> read(
    String address, {
    required int limit,
    String method = 'GET',
    Map headers = const {},
    Object? data,
    CancellationToken? cancellation,
  }) async {
    final uri = Uri.parse(address);
    expect(uri.origin, 'https://$host');
    expect(limit, lessThanOrEqualTo(4 * 1024 * 1024));
    expect(method, 'GET');
    requests.add(uri.path);
    final content = pages[uri.path];
    return (
      status: content == null ? 404 : 200,
      bytes: utf8.encode(content ?? ''),
      headers: <String, String>{},
    );
  }

  @override
  void close() => closes++;
}

void main() {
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
