import 'dart:async';
import 'dart:convert';

import 'package:comicnotes/features/discovery/moegirl_publication_client.dart';
import 'package:comicnotes/features/discovery/publication_search_candidate.dart';
import 'package:comicnotes/features/discovery/wikipedia_publication.dart';
import 'package:comicnotes/features/discovery/wikipedia_publication_client.dart';
import 'package:comicnotes/features/discovery/wikipedia_publication_service.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

const _link = 'https://zh.wikipedia.org/wiki/測試作品';
const _identity = WikipediaPageIdentity(pageId: 42, title: '測試作品');
const _moegirlLink = 'https://zh.moegirl.org.cn/測試作品';

WikipediaPage _page({
  int revision = 100,
  String publisher = '日本 測試出版社',
  String date = '2026年6月2日',
  int secondNumber = 2,
  WikipediaPageIdentity identity = _identity,
}) => WikipediaPage(
  identity: identity,
  revision: revision,
  html:
      '''
    <h2 id="出版書籍">出版書籍</h2>
    <table class="wikitable">
      <tr><th rowspan="2">卷數</th><th colspan="2">$publisher</th></tr>
      <tr><th>發售日期</th><th>ISBN</th></tr>
      <tr><th>1</th><td>2026年1月1日</td><td></td></tr>
      <tr><th>$secondNumber</th><td>$date</td><td></td></tr>
    </table>''',
);

void main() {
  late Database db;
  late _Client client;
  late _MoegirlClient moegirl;
  late DateTime now;
  late WikipediaPublicationService service;

  setUp(() {
    db = sqlite3.openInMemory();
    SqliteLibraryCatalog(db);
    db.execute(
      "INSERT INTO series (id, title, created_at, updated_at) VALUES ('work', '人工标题', '', '')",
    );
    db.execute(
      "INSERT INTO series_metadata (series_id, data, updated_at) VALUES ('work', '{}', '')",
    );
    client = _Client();
    moegirl = _MoegirlClient();
    now = DateTime.utc(2026, 6, 1);
    service = WikipediaPublicationService(
      db,
      client: client,
      moegirlClient: moegirl,
      now: () => now,
    );
  });

  tearDown(() => db.dispose());

  Future<void> associate() async {
    final preview = await service.preview(_link);
    service.save('work', preview, range: preview.result.ranges.single);
  }

  test(
    'searches all distinct names on both sources before any extraction',
    () async {
      final wiki = PublicationSearchCandidate(
        source: PublicationSource.wikipedia,
        title: '作品別名',
        uri: Uri.parse('https://zh.wikipedia.org/wiki/作品別名'),
      );
      final moe = PublicationSearchCandidate(
        source: PublicationSource.moegirl,
        title: '原作名',
        uri: Uri.parse('https://mzh.moegirl.org.cn/原作名'),
      );
      final related = PublicationSearchCandidate(
        source: PublicationSource.wikipedia,
        title: '原作名 (动画)',
        uri: Uri.parse('https://zh.wikipedia.org/wiki/原作名_(动画)'),
      );
      client.searchResponse = (query) async => switch (query) {
        'Work' => [related],
        '作品別名' || '原作名' => [wiki],
        _ => [],
      };
      moegirl.searchResponse = (query) async => query == '原作名' ? [moe] : [];

      final result = await service.searchCandidates([
        ' Work ',
        '',
        '原作名',
        'work',
        '作品別名',
      ]);

      expect(client.searches, ['Work', '原作名', '作品別名']);
      expect(moegirl.searches, client.searches);
      expect(result.candidates, [wiki, moe, related]);
      expect(result.unavailableSources, isEmpty);
      expect(client.requests, isEmpty);
      expect(moegirl.requests, isEmpty);
      expect(service.reference('work'), isNull);
    },
  );

  test('keeps other candidates when a source fails mid-search', () async {
    final wiki = PublicationSearchCandidate(
      source: PublicationSource.wikipedia,
      title: '作品名',
      uri: Uri.parse('https://zh.wikipedia.org/wiki/作品名'),
    );
    final moe = PublicationSearchCandidate(
      source: PublicationSource.moegirl,
      title: '原作名',
      uri: Uri.parse('https://mzh.moegirl.org.cn/原作名'),
    );
    client.searchResponse = (query) async => query == '作品名'
        ? [wiki]
        : throw const WikipediaPublicationException('维基百科请求受限');
    moegirl.searchResponse = (query) async => query == '原作名' ? [moe] : [];

    final result = await service.searchCandidates(['作品名', '原作名', '別名']);

    expect(result.candidates, [wiki, moe]);
    expect(result.unavailableSources, {PublicationSource.wikipedia});
    expect(client.searches, ['作品名', '原作名']);
    expect(moegirl.searches, ['作品名', '原作名', '別名']);
  });

  test(
    'publishes completed source candidates while another is pending',
    () async {
      final article = PublicationSearchCandidate(
        source: PublicationSource.wikipedia,
        title: '作品名',
        uri: Uri.parse('https://zh.wikipedia.org/wiki/作品名'),
      );
      final delayed = Completer<List<PublicationSearchCandidate>>();
      final first = Completer<PublicationSearchResult>();
      client.searchResponse = (_) async => [article];
      moegirl.searchResponse = (_) => delayed.future;

      final pending = service.searchCandidates(
        ['作品名'],
        onProgress: (result) {
          if (!first.isCompleted) first.complete(result);
        },
      );
      expect((await first.future).candidates, [article]);
      expect(delayed.isCompleted, isFalse);
      delayed.completeError(const WikipediaPublicationException('连接失败'));

      final result = await pending;
      expect(result.candidates, [article]);
      expect(result.unavailableSources, {PublicationSource.moegirl});
    },
  );

  test(
    'cancelling candidate lookup stops further aliases immediately',
    () async {
      final response = Completer<List<PublicationSearchCandidate>>();
      client.searchResponse = (_) => response.future;
      moegirl.searchResponse = (_) => response.future;
      final cancellation = CancellationController();
      final search = service.searchCandidates([
        '作品名',
        '別名',
      ], cancellation: cancellation.token);

      cancellation.cancel();
      await expectLater(
        search,
        throwsA(
          isA<SourceException>().having(
            (error) => error.kind,
            'kind',
            SourceErrorKind.cancelled,
          ),
        ),
      );
      response.complete([]);
      expect(client.searches, ['作品名']);
      expect(moegirl.searches, ['作品名']);
    },
  );

  test(
    'persists snapshots independently and keeps elapsed dates scheduled',
    () async {
      expect(service.reference('work'), isNull);
      expect(client.requests, isEmpty);
      await associate();
      now = DateTime.utc(2026, 6, 5);
      final reopened = WikipediaPublicationService(
        db,
        client: client,
        now: () => now,
      );
      final saved = reopened.reference('work')!;
      expect(Uri.decodeComponent(saved.sourceUri.fragment), '出版書籍');
      expect(saved.range!.highestReleasedVolume, 1);
      expect(reopened.publicationVolumeCount('work'), 1);
      expect(saved.range!.records.last.status, WikipediaVolumeStatus.scheduled);
      expect(client.requests, [_link]);

      client.response = () async => _page(revision: 101);
      final preview = await reopened.reconfirm(saved);
      expect(
        preview.result.ranges.single.records.last.status,
        WikipediaVolumeStatus.scheduled,
      );
      await reopened.refresh('work');
      final refreshed = reopened.reference('work')!;
      expect(client.requests, [_link, 42, 42]);
      expect(refreshed.revision, 101);
      expect(refreshed.fetchedAt, now.toUtc());
      expect(
        refreshed.range!.records.last.status,
        WikipediaVolumeStatus.scheduled,
      );

      client.response = () async => _page(revision: 102, date: '2026年6月3日');
      await reopened.refresh('work');
      final changed = reopened.reference('work')!.range!;
      expect(changed.highestReleasedVolume, 2);
      expect(changed.releasedCount, 2);
      expect(reopened.publicationVolumeCount('work'), 2);
      reopened.remove('work');
      expect(reopened.reference('work'), isNull);
      expect(db.select('SELECT title FROM series').single['title'], '人工标题');
      expect(
        db.select('SELECT data FROM series_metadata').single['data'],
        '{}',
      );
      expect(db.select('SELECT id FROM publications'), isEmpty);
      expect(db.select('SELECT id FROM documents'), isEmpty);
    },
  );

  test(
    'failed refresh and changed scope keep the last successful result',
    () async {
      await associate();
      final saved = service.reference('work')!;
      now = DateTime.utc(2026, 6, 5);
      client.response = () async =>
          throw const WikipediaPublicationException('网络失败');
      await expectLater(
        service.refresh('work'),
        throwsA(isA<WikipediaPublicationException>()),
      );
      client.response = () async =>
          _page(publisher: '日本 另一家出版社', revision: 101);
      await expectLater(
        service.refresh('work'),
        throwsA(
          isA<WikipediaPublicationException>().having(
            (error) => error.toString(),
            'message',
            contains('重新确认'),
          ),
        ),
      );
      expect(service.reference('work')!.fetchedAt, saved.fetchedAt);
      expect(service.reference('work')!.revision, saved.revision);
      expect(service.reference('work')!.range!.key, saved.range!.key);

      client.response = () async => _page(revision: 102, secondNumber: 3);
      await expectLater(
        service.refresh('work'),
        throwsA(isA<WikipediaPublicationException>()),
      );
      expect(service.publicationVolumeCount('work'), 1);
      expect(service.reference('work')!.fetchedAt, saved.fetchedAt);
      expect(service.reference('work')!.revision, saved.revision);

      client.response = () async => const WikipediaPage(
        identity: WikipediaPageIdentity(pageId: 43, title: '其他作品'),
        revision: 105,
        html: '<p>共 3 卷。</p>',
      );
      final unsupported = await service.preview(_link);
      expect(
        () => service.save('work', unsupported),
        throwsA(isA<WikipediaPublicationException>()),
      );
      expect(service.reference('work')!.page.pageId, 42);
    },
  );

  test('older body revisions cannot replace an active snapshot', () async {
    now = DateTime.utc(2026, 6, 5);
    await associate();
    final saved = service.reference('work')!;
    client.response = () async => _page(revision: 99, date: '2026年6月20日');
    final older = throwsA(
      isA<WikipediaPublicationException>().having(
        (error) => error.toString(),
        'message',
        contains('正文修订较旧'),
      ),
    );
    now = DateTime.utc(2026, 6, 6);
    await expectLater(service.refresh('work'), older);
    final preview = await service.preview(_link);
    expect(
      () => service.save('work', preview, range: preview.result.ranges.single),
      older,
    );
    expect(service.publicationVolumeCount('work'), 2);
    expect(service.reference('work')!.revision, 100);
    expect(service.reference('work')!.fetchedAt, saved.fetchedAt);
    expect(service.pendingCorrection('work'), isNull);
  });

  test('lower and same-revision changes wait for explicit review', () async {
    now = DateTime.utc(2026, 6, 5);
    await associate();
    final saved = service.reference('work')!;
    now = DateTime.utc(2026, 6, 6);
    client.response = () async => _page(revision: 101, date: '2026年6月20日');
    await service.refresh('work');
    final reopened = WikipediaPublicationService(
      db,
      client: client,
      now: () => now,
    );
    final pending = reopened.pendingCorrection('work')!;
    expect(reopened.publicationVolumeCount('work'), 2);
    expect(reopened.reference('work')!.fetchedAt, saved.fetchedAt);
    expect(pending.range!.japaneseVolumeCount, 1);
    expect(pending.fetchedAt, now);

    now = DateTime.utc(2026, 6, 7);
    reopened.acceptCorrection('work', pending);
    expect(reopened.publicationVolumeCount('work'), 1);
    expect(reopened.reference('work')!.fetchedAt, pending.fetchedAt);
    expect(reopened.reference('work')!.adoptedAt, now);
    expect(reopened.pendingCorrection('work'), isNull);

    client.response = () async => _page(revision: 101, date: '2026年6月21日');
    await reopened.refresh('work');
    final sameRevision = reopened.pendingCorrection('work')!;
    expect(sameRevision.revision, 101);
    expect(sameRevision.range!.japaneseVolumeCount, 1);
    expect(sameRevision.range!.records.last.date, '2026-06-21');
    expect(reopened.reference('work')!.range!.records.last.date, '2026-06-20');
    reopened.discardCorrection('work', sameRevision);
    expect(reopened.pendingCorrection('work'), isNull);
    expect(
      () => reopened.acceptCorrection('work', sameRevision),
      throwsA(isA<WikipediaPublicationException>()),
    );
  });

  test(
    'equal page IDs across sources keep independent revision and schedule',
    () async {
      await associate();
      final oldResponse = Completer<WikipediaPage>();
      client.response = () => oldResponse.future;
      final oldRefresh = service.refresh('work');
      now = DateTime.utc(2026, 6, 5);
      moegirl.response = () async => _page(
        revision: 4,
        identity: WikipediaPageIdentity(
          pageId: 42,
          title: '測試作品',
          uri: Uri.parse(_moegirlLink),
          source: PublicationSource.moegirl,
        ),
      );
      final preview = await service.preview(_moegirlLink);
      expect(
        service.reference('work')!.page.source,
        PublicationSource.wikipedia,
      );
      expect(service.publicationVolumeCount('work'), 1);
      service.save('work', preview, range: preview.result.ranges.single);
      oldResponse.complete(_page(revision: 101));
      await oldRefresh;

      final reopened = WikipediaPublicationService(
        db,
        client: client,
        moegirlClient: moegirl,
      );
      final saved = reopened.reference('work')!;
      expect(saved.page.source, PublicationSource.moegirl);
      expect(saved.revision, 4);
      expect(reopened.publicationVolumeCount('work'), 2);
      moegirl.response = () async =>
          throw const WikipediaPublicationException('网络失败');
      await expectLater(
        reopened.refresh('work'),
        throwsA(isA<WikipediaPublicationException>()),
      );
      expect(reopened.reference('work')!.fetchedAt, saved.fetchedAt);
      expect(
        reopened.reference('work')!.page.source,
        PublicationSource.moegirl,
      );
      expect(client.requests, [_link, 42]);
      expect(moegirl.requests, [Uri.parse(_moegirlLink).toString(), 42]);
    },
  );

  test(
    'cancellation, changing scope and removal discard late responses',
    () async {
      await associate();
      final pending = Completer<WikipediaPage>();
      client.response = () => pending.future;
      final cancellation = CancellationController();
      final cancelled = service.refresh(
        'work',
        cancellation: cancellation.token,
      );
      cancellation.cancel();
      pending.complete(_page(revision: 101));
      await expectLater(cancelled, throwsA(isA<SourceException>()));
      expect(service.reference('work')!.revision, 100);

      final old = Completer<WikipediaPage>();
      client.response = () => old.future;
      final changing = service.refresh('work');
      client.response = () async => _page(
        revision: 103,
        publisher: '日本 另一家出版社',
        identity: const WikipediaPageIdentity(pageId: 43, title: '新條目'),
      );
      await associate();
      old.complete(_page(revision: 102));
      await changing;
      expect(service.reference('work')!.revision, 103);
      expect(service.reference('work')!.page.pageId, 43);

      final late = Completer<WikipediaPage>();
      client.response = () => late.future;
      final refreshing = service.refresh('work');
      service.remove('work');
      late.complete(_page(revision: 102));
      await refreshing;
      expect(service.reference('work'), isNull);
    },
  );

  test(
    'archived non-Japanese evidence and original link survive changes',
    () async {
      final taiwan = WikipediaPublicationParser.parse(
        _page(publisher: '臺灣 東立出版社').html,
        today: now,
      ).ranges.single;
      db.execute(
        'INSERT INTO series_wikipedia_publication (series_id, data) VALUES (?, ?)',
        [
          'work',
          jsonEncode({
            'pageId': 42,
            'title': '測試作品',
            'revision': 99,
            'fetchedAt': '2026-05-01T00:00:00.000Z',
            'range': taiwan.toJson(),
            'userLabel': '台版历史',
          }),
        ],
      );
      final moegirl = Uri.parse('https://zh.moegirl.org.cn/測試作品');
      service.setMoegirlLink('work', moegirl);
      expect(service.publicationVolumeCount('work'), isNull);
      await expectLater(
        service.refresh('work'),
        throwsA(isA<WikipediaPublicationException>()),
      );
      expect(client.requests, isEmpty);
      await associate();
      expect(service.publicationVolumeCount('work'), 1);
      final archived = service.legacyReference('work')!;
      expect(archived.range!.headers, taiwan.headers);
      expect(archived.revision, 99);
      expect(archived.userLabel, '台版历史');

      final reopened = WikipediaPublicationService(db, client: client);
      expect(reopened.moegirlLink('work'), moegirl);
      expect(reopened.legacyReference('work')!.revision, 99);
      reopened.remove('work');
      expect(reopened.reference('work'), isNull);
      expect(reopened.publicationVolumeCount('work'), isNull);
      expect(reopened.moegirlLink('work'), moegirl);
      expect(reopened.legacyReference('work')!.revision, 99);
      reopened.setMoegirlLink('work', null);
      expect(reopened.moegirlLink('work'), isNull);
      expect(reopened.legacyReference('work')!.revision, 99);
    },
  );

  test(
    'unsupported pages can keep an article link without volume counts',
    () async {
      client.response = () async => const WikipediaPage(
        identity: _identity,
        revision: 104,
        html: '<p>共 3 卷。</p>',
      );
      final preview = await service.preview(_link);
      service.save('work', preview);
      final stored = service.reference('work')!;
      expect(stored.sourceUri, _identity.uri);
      expect(stored.range, isNull);
      expect(stored.unsupportedReason, isNotEmpty);
    },
  );

  test(
    'refresh enriches an already linked article with its reported count',
    () async {
      client.response = () async => const WikipediaPage(
        identity: _identity,
        revision: 104,
        html: '<p>舊版不能辨識的資訊。</p>',
      );
      service.save('work', await service.preview(_link));
      expect(service.publicationVolumeCount('work'), isNull);

      WikipediaPage reported(int count, {int revision = 104}) => WikipediaPage(
        identity: _identity,
        revision: revision,
        html: '''
<table class="infobox"><tr><th colspan="2">漫畫</th></tr>
<tr><th>冊數</th><td>日本：$count 卷</td></tr></table>''',
      );
      client.response = () async => reported(4);
      await service.refresh('work');

      final reopened = WikipediaPublicationService(db, client: client);
      expect(reopened.publicationVolumeCount('work'), 4);
      expect(reopened.reference('work')!.range!.reportedCount!.value, '日本：4 卷');
      expect(reopened.reference('work')!.range!.records, isEmpty);
      expect(reopened.pendingCorrection('work'), isNull);

      client.response = () async => reported(3, revision: 105);
      await reopened.refresh('work');
      expect(reopened.publicationVolumeCount('work'), 4);
      expect(reopened.pendingCorrection('work')!.range!.japaneseVolumeCount, 3);
    },
  );
}

class _Client implements WikipediaPublicationClient {
  final requests = <Object>[];
  Future<WikipediaPage> Function() response = () async => _page();
  final searches = <String>[];
  Future<List<PublicationSearchCandidate>> Function(String) searchResponse =
      (_) async => [];

  @override
  Future<List<PublicationSearchCandidate>> search(
    String query, {
    CancellationToken? cancellation,
  }) {
    searches.add(query);
    return searchResponse(query);
  }

  @override
  Future<WikipediaPage> fetch({
    String? link,
    int? pageId,
    CancellationToken? cancellation,
  }) {
    requests.add(pageId ?? link!);
    return response();
  }
}

class _MoegirlClient implements MoegirlPublicationClient {
  final requests = <Object>[];
  late Future<WikipediaPage> Function() response;
  final searches = <String>[];
  Future<List<PublicationSearchCandidate>> Function(String) searchResponse =
      (_) async => [];

  @override
  Future<List<PublicationSearchCandidate>> search(
    String query, {
    CancellationToken? cancellation,
  }) {
    searches.add(query);
    return searchResponse(query);
  }

  @override
  Future<WikipediaPage> fetch({
    String? link,
    WikipediaPageIdentity? previous,
    CancellationToken? cancellation,
  }) {
    requests.add(previous?.pageId ?? link!);
    return response();
  }
}
