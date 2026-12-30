import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:comicnotes/features/sync/organization_cover_assets.dart';
import 'package:comicnotes/features/discovery/discovery_store.dart';
import 'package:comicnotes/features/discovery/japanese_metadata_provider.dart';
import 'package:comicnotes/features/discovery/moegirl_publication_client.dart';
import 'package:comicnotes/features/discovery/publication_search_candidate.dart';
import 'package:comicnotes/features/discovery/series_metadata.dart';
import 'package:comicnotes/features/discovery/wikipedia_publication.dart';
import 'package:comicnotes/features/discovery/wikipedia_publication_client.dart';
import 'package:comicnotes/features/discovery/wikipedia_publication_service.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  tearDown(() {
    AppLocale.current = AppLanguage.zh;
  });

  test(
    'unavailable article details never become a cached miss or a unique match',
    () async {
      final db = sqlite3.openInMemory();
      addTearDown(db.dispose);
      SqliteCatalogStore(db);
      final pages = <int, WikipediaPage>{};
      WikipediaPage page(int id, String title) => WikipediaPage(
        identity: WikipediaPageIdentity(
          pageId: id,
          title: title,
          source: PublicationSource.japaneseWikipedia,
        ),
        revision: 1,
        html:
            '<table class="infobox"><tr><th colspan="2">漫画</th></tr><tr><th>作者</th><td>テスト</td></tr></table>',
      );
      final client = _StubWikipediaClient(
        source: PublicationSource.japaneseWikipedia,
        pages: pages,
        searches: {
          'テスト': [
            for (final title in ['甲', '乙'])
              PublicationSearchCandidate(
                source: PublicationSource.japaneseWikipedia,
                title: title,
                uri: Uri.https('ja.wikipedia.org', '/wiki/$title'),
              ),
          ],
        },
      );
      final provider = JapaneseWikipediaMetadataProvider(
        DiscoveryStore(db),
        '',
        client: client,
      );
      await expectLater(
        provider.search('テスト'),
        throwsA(isA<WikipediaPublicationException>()),
      );
      pages[1] = page(1, '甲');
      final partial = await provider.search('テスト');
      expect(partial, isA<PartialMetadataResults>());
      expect(partial.single.title, '甲');
      pages[2] = page(2, '乙');
      expect(await provider.search('テスト'), hasLength(2));
      expect(await provider.search('テスト'), hasLength(2));
      expect(client.searchCalls, 3);
      expect(await provider.search('別作品'), isEmpty);
      expect(await provider.search('別作品'), isEmpty);
      expect(client.searchCalls, 4);
    },
  );

  test(
    'ISBN-only NDL cache is adoptable, sync-safe and respects a chosen cover',
    () async {
      final root = Directory.systemTemp.createTempSync('manjian-ja-cover-');
      addTearDown(() => root.deleteSync(recursive: true));
      final db = sqlite3.openInMemory();
      addTearDown(db.dispose);
      SqliteCatalogStore(db);
      final store = DiscoveryStore(db);
      final dir = Directory('${root.path}/metadata-covers')..createSync();
      const isbn = '9784088829999';
      const url = 'https://ndlsearch.ndl.go.jp/thumbnail/$isbn.jpg';
      final file = File('${dir.path}/${sha256.convert(utf8.encode(url))}.img')
        ..writeAsBytesSync(
          base64Decode(
            'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
          ),
        );
      final provider = JapaneseWikipediaMetadataProvider(
        store,
        dir.path,
        createHttpClient: () => fail('Unexpected network'),
      );
      final metadata = SeriesMetadata({
        'provider': 'ja_wikipedia',
        'id': 42,
        'name': 'テスト',
        'isbn': isbn,
      });
      expect(metadata.canAdoptCover, isTrue);
      db.execute(
        "INSERT INTO series (id,title,created_at,updated_at) VALUES ('work','テスト','2026-12-01','2026-12-01')",
      );
      expect(
        store
            .seriesMetadataPreview(
              'work',
              metadata.data,
            )[SeriesMetadataField.cover]
            ?.selectedByDefault,
        isTrue,
      );
      final result = await provider.artwork(metadata);
      expect(result.data['coverLocal'], file.uri.toString());
      expect(result.data.containsKey('localImage'), isFalse);
      expect(
        store.applyMetadata('work', result.data, freshSeries: true),
        isTrue,
      );
      String? cover() =>
          db
                  .select("SELECT cover_uri FROM series WHERE id='work'")
                  .single['cover_uri']
              as String?;
      expect(cover(), file.uri.toString());
      db.execute("UPDATE series SET cover_uri=NULL WHERE id='work'");
      db.execute("UPDATE series_metadata SET data=? WHERE series_id='work'", [
        jsonEncode({...metadata.data, 'localImage': '/old-volume/legacy.png'}),
      ]);
      expect(store.applyMetadata('work', result.data), isTrue);
      expect(cover(), file.uri.toString());
      expect(store.metadata('work'), isNot(contains('localImage')));
      final assets = OrganizationCoverAssets(root);
      final snapshot = SqliteLibraryOrganization(db).capture(
        '22222222-2222-4222-8222-222222222222',
        encodeCover: assets.encode,
      );
      expect(snapshot.encodeJson(), isNot(contains(root.path)));
      expect(snapshot.encodeJson(), isNot(contains('file:')));
      expect(
        snapshot.coverDigests.toSet().single,
        sha256.convert(file.readAsBytesSync()).toString(),
      );
      db.execute(
        "UPDATE series SET cover_uri='file:///user-picked.png' WHERE id='work'",
      );
      store.applyMetadata('work', result.data, adoptCover: true);
      expect(cover(), 'file:///user-picked.png');
      file.deleteSync();
      final offline = JapaneseWikipediaMetadataProvider(
        store,
        dir.path,
        createHttpClient: () => _OfflineClient(),
      );
      final failed = await offline.artwork(metadata);
      expect(failed.data['coverLocal'], isNull);
      store.applyMetadata('work', failed.data, adoptCover: true);
      expect(cover(), 'file:///user-picked.png');
    },
  );

  test(
    'ordered offsets and item numbering are respected and ambiguous counts stay pending',
    () {
      WikipediaPublicationParse parse(
        String items,
      ) => WikipediaPublicationParser.parse(
        '<table class="infobox"><tr><th colspan="2">漫画</th></tr><tr><th>巻数</th><td>全7巻</td></tr></table><h2>書誌情報</h2>$items',
        today: DateTime.utc(2026, 12, 1),
        japaneseWikipedia: true,
      );
      const book = '2020年6月4日発売、ISBN 978-4-08-882999-9';
      for (final listing in [
        '<ol start="7"><li>$book</li></ol>',
        '<ol><li value="7">$book</li></ol>',
        '<ol><li>第７巻、$book</li></ol>',
      ]) {
        final parsed = parse(listing);
        expect(parsed.ranges.single.records.single.volume, 7);
        expect(parsed.ranges.single.japaneseVolumeCount, isNull);
        expect(parsed.japaneseFirstVolumeIsbn, isNull);
        expect(parsed.reasons, isNotEmpty);
      }
      final conflict = parse('<ol><li>$book</li></ol>');
      expect(conflict.ranges, isEmpty);
      expect(conflict.reasons, isNotEmpty);
      expect(conflict.japaneseFirstVolumeIsbn, isNull);
      for (final mismatched in [
        '<ol start="7"><li>第1巻、$book</li></ol>',
        '<ol><li value="7">第1巻、$book</li></ol>',
      ]) {
        final parsed = parse(mismatched);
        expect(parsed.ranges, isEmpty);
        expect(parsed.reasons, isNotEmpty);
        expect(parsed.japaneseFirstVolumeIsbn, isNull);
      }
      for (final other in ['文庫版', '完全版', '新装版']) {
        final parsed = parse('<ol><li>$other $book</li></ol>');
        expect(parsed.ranges.single.reportedCount?.count, 7);
        expect(parsed.japaneseFirstVolumeIsbn, isNull);
      }
    },
  );

  test(
    'cover ISBN comes from ordinary first volume only, including tabular bibliographies',
    () {
      const book = '2020年6月4日発売、ISBN 978-4-08-882999-9';
      for (final listing in [
        '<ol><li>$book</li></ol>',
        '<table><tr><th>巻</th><th>発売日</th><th>ISBN</th></tr><tr><td>1</td><td>2020年6月4日</td><td>978-4-08-882999-9</td></tr></table>',
      ]) {
        final page = WikipediaPage(
          identity: const WikipediaPageIdentity(
            pageId: 1,
            title: 'テスト',
            source: PublicationSource.japaneseWikipedia,
          ),
          revision: 1,
          html:
              '<table class="infobox"><tr><th colspan="2">漫画</th></tr></table>'
              '<p>参考 ISBN 978-4-08-882001-9</p><h2>書誌情報</h2>'
              '<ol><li>文庫版 2020年6月4日発売、ISBN 978-4-08-882002-6</li></ol>$listing',
        );
        final meta = parseJapaneseWikipediaPage(
          page,
          today: DateTime.utc(2026, 12, 1),
        )!;
        expect(meta.data['isbn'], '9784088829999');
      }
    },
  );

  test('parses Japanese Wikipedia 書誌情報 ordered list and ignores 文庫版', () {
    const html = '''
      <table class="infobox">
        <tr><th colspan="2">漫画</th></tr>
        <tr><th>作者</th><td>テスト作者</td></tr>
        <tr><th>掲載誌</th><td>週刊テスト</td></tr>
        <tr><th>発表期間</th><td>2020年1月 - 連載中</td></tr>
        <tr><th>巻数</th><td>既刊2巻（2026年1月現在）</td></tr>
      </table>
      <h2><span class="mw-headline" id="書誌情報">書誌情報</span></h2>
      <p>テスト作者『テスト作品』テスト社〈テストコミックス〉、既刊2巻</p>
      <ol>
        <li>2020年6月4日発売、ISBN 978-4-08-882001-1</li>
        <li>2021年1月4日発売、ISBN 978-4-08-882002-8</li>
        <li>2026年12月25日発売予定、ISBN 978-4-08-882003-5</li>
      </ol>
      <p>文庫版</p>
      <ol>
        <li>2024年1月10日発売、ISBN 978-4-08-619001-1</li>
      </ol>
    ''';

    final parsed = WikipediaPublicationParser.parse(
      html,
      today: DateTime.utc(2026, 6, 1),
      japaneseWikipedia: true,
    );
    expect(parsed.serialization?.status, PublicationStatus.ongoing);
    expect(parsed.ranges, hasLength(1));
    final range = parsed.ranges.single;
    expect(range.isJapaneseOriginal, isTrue);
    expect(range.japaneseVolumeCount, 2);
    expect(range.records, hasLength(3));
    expect(range.records[2].status, WikipediaVolumeStatus.scheduled);
  });

  test('falls back to Japanese Wikipedia infobox 巻数 when no list exists', () {
    const html = '''
      <table class="infobox">
        <tr><th colspan="2">漫画</th></tr>
        <tr><th>作者</th><td>テスト作者</td></tr>
        <tr><th>発表期間</th><td>2018年1月 - 2022年12月</td></tr>
        <tr><th>巻数</th><td>全12巻</td></tr>
      </table>
    ''';

    final parsed = WikipediaPublicationParser.parse(
      html,
      today: DateTime.utc(2026, 6, 1),
      japaneseWikipedia: true,
    );
    expect(parsed.serialization?.status, PublicationStatus.completed);
    expect(parsed.ranges, hasLength(1));
    expect(parsed.ranges.single.japaneseVolumeCount, 12);
  });

  test('detects ja.wikipedia.org and zh.wikipedia.org links cleanly', () {
    expect(
      WikipediaPublicationClient.sourceForLink(
        'https://ja.wikipedia.org/wiki/ONE_PIECE',
      ),
      PublicationSource.japaneseWikipedia,
    );
    expect(
      WikipediaPublicationClient.sourceForLink(
        'https://zh.wikipedia.org/wiki/ONE_PIECE',
      ),
      PublicationSource.wikipedia,
    );
    expect(
      WikipediaPublicationClient.articleUri(
        'https://ja.m.wikipedia.org/wiki/%E3%83%86%E3%82%B9%E3%83%88',
        source: PublicationSource.japaneseWikipedia,
      ),
      Uri.https('ja.wikipedia.org', '/wiki/テスト'),
    );
  });

  test(
    'switches search source with UI language without replacing existing saved metadata',
    () async {
      final db = sqlite3.openInMemory();
      addTearDown(db.dispose);
      db.execute('''
        CREATE TABLE series_wikipedia_publication (
          series_id TEXT PRIMARY KEY,
          data TEXT NOT NULL
        );
        CREATE TABLE series_field_locks (
          series_id TEXT NOT NULL,
          field TEXT NOT NULL,
          PRIMARY KEY (series_id, field)
        );
        CREATE TABLE series (
          id TEXT PRIMARY KEY,
          publication_status TEXT
        );
        CREATE TABLE series_metadata (
          series_id TEXT PRIMARY KEY,
          data TEXT NOT NULL
        );
      ''');

      final zhClient = _StubWikipediaClient(
        source: PublicationSource.wikipedia,
        pages: {
          101: const WikipediaPage(
            identity: WikipediaPageIdentity(
              pageId: 101,
              title: '测试作品',
              source: PublicationSource.wikipedia,
            ),
            revision: 10,
            html: '''
              <table class="infobox">
                <tr><th colspan="2">漫畫</th></tr>
                <tr><th>出版社</th><td>日本 集英社</td></tr>
                <tr><th>卷數</th><td>全10卷</td></tr>
              </table>
            ''',
          ),
        },
        searches: {
          'テスト作品': [
            PublicationSearchCandidate(
              source: PublicationSource.wikipedia,
              title: '测试作品',
              uri: Uri.https('zh.wikipedia.org', '/wiki/测试作品'),
            ),
          ],
        },
      );
      final jaClient = _StubWikipediaClient(
        source: PublicationSource.japaneseWikipedia,
        pages: {
          202: const WikipediaPage(
            identity: WikipediaPageIdentity(
              pageId: 202,
              title: 'テスト作品',
              source: PublicationSource.japaneseWikipedia,
            ),
            revision: 20,
            html: '''
              <table class="infobox">
                <tr><th colspan="2">漫画</th></tr>
                <tr><th>巻数</th><td>全12巻</td></tr>
              </table>
            ''',
          ),
        },
        searches: {
          'テスト作品': [
            PublicationSearchCandidate(
              source: PublicationSource.japaneseWikipedia,
              title: 'テスト作品',
              uri: Uri.https('ja.wikipedia.org', '/wiki/テスト作品'),
            ),
          ],
        },
      );
      final moegirlClient = _StubMoegirlClient();

      final service = WikipediaPublicationService(
        db,
        client: zhClient,
        japaneseClient: jaClient,
        moegirlClient: moegirlClient,
        now: () => DateTime.utc(2026, 6, 1),
      );

      // 1. In Chinese mode, save a Chinese Wikipedia reference for series-1.
      AppLocale.current = AppLanguage.zh;
      final zhSearch = await service.searchCandidates(['テスト作品']);
      expect(zhSearch.candidates.map((c) => c.source), [
        PublicationSource.wikipedia,
      ]);
      expect(jaClient.searchCalls, 0);

      final zhPreview = await service.preview(
        'https://zh.wikipedia.org/wiki/测试作品',
      );
      service.save(
        'series-1',
        zhPreview,
        range: zhPreview.result.ranges.single,
      );
      expect(
        service.reference('series-1')!.page.source,
        PublicationSource.wikipedia,
      );
      expect(service.publicationVolumeCount('series-1'), 10);

      // 2. Switch UI language to Japanese.
      AppLocale.current = AppLanguage.ja;

      // Existing series-1 keeps its saved Chinese Wikipedia source even on refresh.
      expect(
        service.reference('series-1')!.page.source,
        PublicationSource.wikipedia,
      );
      await service.refresh('series-1');
      expect(
        service.reference('series-1')!.page.source,
        PublicationSource.wikipedia,
      );
      expect(service.publicationVolumeCount('series-1'), 10);
      expect(jaClient.fetchCalls, 0);

      // New search in Japanese mode queries Japanese Wikipedia first and ranks it first.
      final jaSearch = await service.searchCandidates(['テスト作品']);
      expect(jaClient.searchCalls, 1);
      expect(
        jaSearch.candidates.first.source,
        PublicationSource.japaneseWikipedia,
      );

      // Adding new metadata for series-2 saves Japanese Wikipedia reference.
      final jaPreview = await service.preview(
        'https://ja.wikipedia.org/wiki/テスト作品',
      );
      service.save(
        'series-2',
        jaPreview,
        range: jaPreview.result.ranges.single,
      );
      expect(
        service.reference('series-2')!.page.source,
        PublicationSource.japaneseWikipedia,
      );
      expect(service.publicationVolumeCount('series-2'), 12);
    },
  );

  test('parses native Japanese SeriesMetadata from Japanese Wikipedia page', () {
    const page = WikipediaPage(
      identity: WikipediaPageIdentity(
        pageId: 555,
        title: 'テスト冒険譚 (漫画)',
        source: PublicationSource.japaneseWikipedia,
      ),
      revision: 99,
      html: '''
          <table class="infobox">
            <tr><th colspan="2">漫画</th></tr>
            <tr><th>原作</th><td>原作太郎</td></tr>
            <tr><th>作画</th><td>作画花子</td></tr>
            <tr><th>出版社</th><td>テスト社</td></tr>
            <tr><th>掲載誌</th><td>週刊テスト</td></tr>
            <tr><th>ジャンル</th><td>冒険、ファンタジー</td></tr>
            <tr><th>発表期間</th><td>2021年4月 - 連載中</td></tr>
            <tr><th>巻数</th><td>既刊1巻（2026年1月現在）</td></tr>
          </table>
          <p>『テスト冒険譚』は日本の漫画作品。</p>
          <h2><span class="mw-headline" id="あらすじ">あらすじ</span></h2>
          <p>異世界を旅する少年少女の物語。</p>
          <h2><span class="mw-headline" id="書誌情報">書誌情報</span></h2>
          <ol>
            <li>2021年10月4日発売、ISBN 978-4-08-882999-9</li>
          </ol>
        ''',
    );

    final meta = parseJapaneseWikipediaPage(
      page,
      today: DateTime.utc(2026, 6, 1),
    )!;
    expect(meta.isJapaneseWikipedia, isTrue);
    expect(meta.title, 'テスト冒険譚');
    expect(meta.originalTitle, 'テスト冒険譚');
    expect(meta.author, '原作太郎 / 作画花子');
    expect(meta.publisher, 'テスト社');
    expect(meta.releaseDate, '2021-04');
    expect(meta.data['summary'], '異世界を旅する少年少女の物語。');
    expect(meta.data['tags'], ['冒険', 'ファンタジー']);
    expect(meta.data['publicationStatus'], 'ongoing');
    expect(meta.data['volumeCount'], 1);
    expect(meta.data['isbn'], '9784088829999');
    expect(
      meta.url,
      'https://ja.wikipedia.org/wiki/%E3%83%86%E3%82%B9%E3%83%88%E5%86%92%E9%99%BA%E8%AD%9A_(%E6%BC%AB%E7%94%BB)',
    );
  });

  test(
    'LocaleAwareMetadataProvider routes searches by UI language and preserves existing source on subject refresh',
    () async {
      final db = sqlite3.openInMemory();
      addTearDown(db.dispose);
      SqliteCatalogStore(db);
      final store = DiscoveryStore(db);
      final bangumi = _StubBangumiProvider(store);
      final jaClient = _StubWikipediaClient(
        source: PublicationSource.japaneseWikipedia,
        pages: {
          777: const WikipediaPage(
            identity: WikipediaPageIdentity(
              pageId: 777,
              title: 'テスト作品',
              source: PublicationSource.japaneseWikipedia,
            ),
            revision: 1,
            html: '''
              <table class="infobox">
                <tr><th colspan="2">漫画</th></tr>
                <tr><th>作者</th><td>テスト作者</td></tr>
                <tr><th>巻数</th><td>全3巻</td></tr>
              </table>
              <p>日本語のあらすじテスト説明文です。</p>
            ''',
          ),
        },
        searches: {
          'テスト作品': [
            PublicationSearchCandidate(
              source: PublicationSource.japaneseWikipedia,
              title: 'テスト作品',
              uri: Uri.https('ja.wikipedia.org', '/wiki/テスト作品'),
            ),
          ],
        },
      );
      final japanese = JapaneseWikipediaMetadataProvider(
        store,
        '',
        client: jaClient,
        now: () => DateTime.utc(2026, 6, 1),
      );
      final router = LocaleAwareMetadataProvider(
        bangumi: bangumi,
        japanese: japanese,
      );
      addTearDown(router.dispose);

      // Chinese UI -> searches Bangumi.
      AppLocale.current = AppLanguage.zh;
      final zhResults = await router.search('テスト作品', refresh: true);
      expect(zhResults.single.provider, 'bangumi');
      expect(bangumi.searchCalls, 1);
      expect(jaClient.searchCalls, 0);

      // Japanese UI -> searches Japanese Wikipedia.
      AppLocale.current = AppLanguage.ja;
      final jaResults = await router.search('テスト作品', refresh: true);
      expect(jaResults.single.isJapaneseWikipedia, isTrue);
      expect(jaResults.single.title, 'テスト作品');
      expect(jaClient.searchCalls, 1);
      expect(bangumi.searchCalls, 1);

      // Refreshing an existing Bangumi record while in Japanese UI still hits Bangumi.
      final refreshedBangumi = await router.subject(
        'https://bgm.tv/subject/101',
        refresh: true,
      );
      expect(refreshedBangumi.provider, 'bangumi');
      expect(bangumi.subjectCalls, 1);
      expect(
        (await router.refreshStored(zhResults.single)).provider,
        'bangumi',
      );
      expect(bangumi.subjectCalls, 2);

      // Refreshing an existing Japanese Wikipedia record while in Chinese UI still hits ja.wikipedia.
      AppLocale.current = AppLanguage.zh;
      final refreshedJa = await router.subject(
        'https://ja.wikipedia.org/wiki/テスト作品',
        refresh: true,
      );
      expect(refreshedJa.isJapaneseWikipedia, isTrue);
      final oldArticle = SeriesMetadata({
        ...jaResults.single.data,
        'url': 'https://ja.wikipedia.org/wiki/旧記事名',
      });
      expect(
        (await router.refreshStored(oldArticle)).identity,
        oldArticle.identity,
      );
    },
  );
}

class _StubBangumiProvider extends BangumiMetadataProvider {
  _StubBangumiProvider(DiscoveryStore store) : super(store, '');
  int searchCalls = 0;
  int subjectCalls = 0;

  @override
  Future<List<SeriesMetadata>> search(
    String query, {
    bool refresh = false,
  }) async {
    searchCalls++;
    return [
      SeriesMetadata({'id': 101, 'name': 'テスト作品', 'name_cn': '测试作品'}),
    ];
  }

  @override
  Future<SeriesMetadata> subject(String link, {bool refresh = false}) async {
    subjectCalls++;
    return SeriesMetadata({'id': 101, 'name': 'テスト作品', 'name_cn': '测试作品'});
  }
}

class _StubWikipediaClient extends WikipediaPublicationClient {
  _StubWikipediaClient({
    required super.source,
    required this.pages,
    required this.searches,
  }) : _stubSource = source;

  final PublicationSource _stubSource;
  final Map<int, WikipediaPage> pages;
  final Map<String, List<PublicationSearchCandidate>> searches;
  int searchCalls = 0;
  int fetchCalls = 0;

  @override
  Future<List<PublicationSearchCandidate>> search(
    String query, {
    CancellationToken? cancellation,
  }) async {
    searchCalls++;
    return searches[query] ?? const [];
  }

  @override
  Future<WikipediaPage> fetch({
    String? link,
    int? pageId,
    CancellationToken? cancellation,
  }) async {
    fetchCalls++;
    if (pageId != null && pages.containsKey(pageId)) return pages[pageId]!;
    if (link != null) {
      final uri = WikipediaPublicationClient.articleUri(
        link,
        source: _stubSource,
      );
      for (final page in pages.values) {
        if (page.identity.uri == uri) return page;
      }
    }
    throw const WikipediaPublicationException('not found');
  }
}

class _StubMoegirlClient extends MoegirlPublicationClient {
  @override
  Future<List<PublicationSearchCandidate>> search(
    String query, {
    CancellationToken? cancellation,
  }) async => const [];
}

class _OfflineClient extends Fake implements HttpClient {
  @override
  Duration? connectionTimeout;
  @override
  Future<HttpClientRequest> getUrl(Uri url) async =>
      throw const SocketException('Offline');
  @override
  void close({bool force = false}) {}
}
