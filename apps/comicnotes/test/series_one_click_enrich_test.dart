import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:comicnotes/features/discovery/comic_discovery.dart';
import 'package:comicnotes/features/discovery/discovery_store.dart';
import 'package:comicnotes/features/discovery/moegirl_publication_client.dart';
import 'package:comicnotes/features/discovery/series_metadata.dart';
import 'package:comicnotes/features/discovery/series_one_click_enrich_dialog.dart';
import 'package:comicnotes/features/discovery/series_one_click_enrichment.dart';
import 'package:comicnotes/features/discovery/wikipedia_publication_client.dart';
import 'package:comicnotes/features/discovery/wikipedia_publication_service.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

const _id = SeriesId('enrich');
const _articleUri = 'https://zh.wikipedia.org/wiki/测试漫画';

void main() {
  testWidgets(
    'same numeric ID on another source cannot preselect replacement',
    (tester) async {
      tester.view.physicalSize = const Size(900, 840);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final fixture = _Fixture();
      fixture.store.applyMetadata(_id.value, {
        'id': 42,
        'name': '测试漫画',
        'publicationStatus': 'ongoing',
      });
      fixture.metadata.response = Future.value([
        SeriesMetadata({'provider': 'ja_wikipedia', 'id': 42, 'name': '测试漫画'}),
      ]);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SeriesOneClickEnrichButton(
              series: fixture.series,
              model: fixture.model,
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('series-one-click-enrich')));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<CheckboxListTile>(
              find.byKey(const ValueKey('enrich-bangumi')),
            )
            .value,
        isFalse,
      );
      expect(fixture.store.metadata(_id.value)?['provider'], isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      fixture.store.applyMetadata(_id.value, {
        'provider': 'ja_wikipedia',
        'id': 42,
        'name': '测试漫画',
      }, fields: {});
      expect(fixture.store.metadata(_id.value)?['publicationStatus'], isNull);
    },
  );

  testWidgets(
    'opens parallel lookups, previews locked fields and adopts both sources with one save',
    (tester) async {
      tester.view.physicalSize = const Size(900, 840);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final fixture = _Fixture();
      final pending = Completer<List<SeriesMetadata>>();
      fixture.metadata.response = pending.future;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SeriesOneClickEnrichButton(
                series: fixture.series,
                model: fixture.model,
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('series-one-click-enrich')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(fixture.metadata.queries, ['测试漫画']);
      expect(
        fixture.requests.map((uri) => uri.host),
        containsAll(['zh.wikipedia.org', 'mzh.moegirl.org.cn']),
      );
      pending.complete([_metadata]);
      await tester.pumpAndSettle();
      expect(
        fixture.requests.any((uri) => uri.queryParameters['action'] == 'parse'),
        isTrue,
      );
      expect(fixture.store.metadata(_id.value), isNull);
      final author = tester.widget<CheckboxListTile>(
        find.byKey(const ValueKey('enrich-field-author')),
      );
      final description = tester.widget<CheckboxListTile>(
        find.byKey(const ValueKey('enrich-field-description')),
      );
      final original = tester.widget<CheckboxListTile>(
        find.byKey(const ValueKey('enrich-field-originalTitle')),
      );
      final publication = tester.widget<CheckboxListTile>(
        find.byKey(const ValueKey('enrich-publication')),
      );
      expect(author.value, isFalse);
      expect(description.value, isFalse);
      expect(original.value, isTrue);
      expect(publication.value, isTrue);
      expect(find.textContaining('已出版 12 卷'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('enrich-save')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('enrich-save')), findsNothing);
      expect(fixture.series.author, '手工作者');
      expect(fixture.series.description, isNull);
      expect(fixture.series.originalTitle, 'テスト漫画');
      expect(fixture.store.metadata(_id.value)?['tags'], ['冒险']);
      expect(fixture.store.metadata(_id.value)?['id'], 42);
      expect(fixture.wikipedia.publicationVolumeCount(_id.value), 12);
      expect(fixture.series.publicationStatus, PublicationStatus.ongoing);
      expect(fixture.notifications, 1);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  test(
    'an older publication revision rolls back Bangumi and local fields',
    () async {
      final fixture = _Fixture()..revision = 30;
      final previous = await fixture.wikipedia.preview(_articleUri);
      fixture.wikipedia.save(
        _id.value,
        previous,
        range: previous.result.ranges.single,
      );
      fixture.revision = 20;
      final enrichment = SeriesOneClickEnrichment(
        fixture.model,
        fixture.series,
      );
      final results = await enrichment.search(CancellationController().token);
      expect(results.article?.revision, 20);
      final notifications = fixture.notifications;
      await expectLater(
        enrichment.save(
          expected: enrichment.snapshot(),
          bangumi: results.bangumiDefault,
          fields: {SeriesMetadataField.originalTitle},
          publication: results.article,
        ),
        throwsA(isA<WikipediaPublicationException>()),
      );
      expect(fixture.store.metadata(_id.value), isNull);
      expect(fixture.series.originalTitle, isNull);
      expect(fixture.wikipedia.reference(_id.value)?.revision, 30);
      expect(fixture.notifications, notifications);
    },
  );

  test('a concurrent manual edit invalidates a prepared review', () async {
    final fixture = _Fixture();
    final enrichment = SeriesOneClickEnrichment(fixture.model, fixture.series);
    final before = enrichment.snapshot();
    fixture.db.execute(
      "UPDATE series SET original_title = '手工原名' WHERE id = ?",
      [_id.value],
    );
    await expectLater(
      enrichment.save(
        expected: before,
        bangumi: _metadata,
        fields: {SeriesMetadataField.originalTitle},
      ),
      throwsA(isA<SeriesEnrichmentException>()),
    );
    expect(fixture.series.originalTitle, '手工原名');
    expect(fixture.store.metadata(_id.value), isNull);
  });
}

final _metadata = SeriesMetadata.parse({
  'id': 42,
  'type': 1,
  'platform': '漫画',
  'name': 'テスト漫画',
  'name_cn': '测试漫画',
  'summary': '线上简介',
  'infobox': [
    {'key': '作者', 'value': '线上作者'},
  ],
  'tags': [
    {'name': '冒险'},
  ],
});

class _Fixture {
  _Fixture() {
    addTearDown(db.dispose);
    catalog = SqliteLibraryCatalog(db);
    db.execute(
      "INSERT INTO series (id,title,author,created_at,updated_at) "
      "VALUES (?, '测试漫画', '手工作者', '2026-12-01', '2026-12-01')",
      [_id.value],
    );
    db.execute(
      "INSERT OR IGNORE INTO series_field_locks (series_id,field) VALUES (?, 'author'), (?, 'description')",
      [_id.value, _id.value],
    );
    final store = this.store = DiscoveryStore(
      db,
      onOrganizationChanged: changed,
    );
    wikipedia = WikipediaPublicationService(
      db,
      client: WikipediaPublicationClient(createHttpClient: _client),
      moegirlClient: MoegirlPublicationClient(createHttpClient: _client),
      onOrganizationChanged: changed,
    );
    model = ComicDiscovery(
      store: store,
      registry: SourceRegistry([]),
      catalog: catalog,
      importer: AddRemotePublication(
        catalog: catalog,
        validateFirstPage: (_) async {},
      ),
      metadata: metadata,
      wikipedia: wikipedia,
    );
    addTearDown(model.dispose);
  }

  final db = sqlite3.openInMemory();
  late final SqliteLibraryCatalog catalog;
  final metadata = _Metadata();
  late final DiscoveryStore store;
  late final WikipediaPublicationService wikipedia;
  late final ComicDiscovery model;
  final requests = <Uri>[];
  int revision = 10;
  int notifications = 0;
  Series get series => catalog.findSeries(_id)!;
  void changed() => notifications++;

  HttpClient _client() => _MockClient((uri) {
    requests.add(uri);
    if (uri.host == 'mzh.moegirl.org.cn') {
      return jsonEncode(['测试漫画', [], [], []]);
    }
    if (uri.queryParameters['action'] == 'query') {
      return jsonEncode({
        'query': {
          'search': [
            {'ns': 0, 'pageid': 15, 'title': '测试漫画'},
            {'ns': 0, 'pageid': 16, 'title': '测试漫画动画版'},
          ],
        },
      });
    }
    return jsonEncode({
      'parse': {
        'pageid': 15,
        'title': '测试漫画',
        'revid': revision,
        'text': '''
<table class="infobox"><tr><th colspan="2">漫畫</th></tr>
<tr><th>連載狀態</th><td>連載中</td></tr>
<tr><th>冊數</th><td>日本：12卷</td></tr></table>''',
      },
    });
  });
}

class _Metadata implements SeriesMetadataProvider {
  final queries = <String>[];
  Future<List<SeriesMetadata>>? response;

  @override
  Future<List<SeriesMetadata>> search(
    String query, {
    bool refresh = false,
  }) async {
    queries.add(query);
    return response ?? [_metadata];
  }

  @override
  Future<SeriesMetadata> subject(String link, {bool refresh = false}) async =>
      throw StateError('unexpected subject request');

  @override
  Future<SeriesMetadata> artwork(SeriesMetadata value) async =>
      throw StateError('unexpected artwork request');
}

class _MockClient extends Fake implements HttpClient {
  _MockClient(this.respond);
  final String Function(Uri) respond;
  @override
  Duration? connectionTimeout;
  @override
  Future<HttpClientRequest> getUrl(Uri url) async => _MockRequest(respond(url));
  @override
  void close({bool force = false}) {}
}

class _Headers extends Fake implements HttpHeaders {
  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {}
  @override
  List<String>? operator [](String name) => null;
}

class _MockRequest extends Fake implements HttpClientRequest {
  _MockRequest(this.body);
  final String body;
  @override
  final HttpHeaders headers = _Headers();
  @override
  bool followRedirects = false;
  @override
  Future<HttpClientResponse> close() async => _MockResponse(utf8.encode(body));
}

class _MockResponse extends StreamView<List<int>>
    implements HttpClientResponse {
  _MockResponse(List<int> bytes)
    : contentLength = bytes.length,
      super(Stream.value(bytes));
  @override
  final int contentLength;
  @override
  final HttpHeaders headers = _Headers();
  @override
  int get statusCode => 200;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
