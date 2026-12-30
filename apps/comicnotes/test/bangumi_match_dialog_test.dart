import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:comicnotes/features/discovery/bangumi_match_dialog.dart';
import 'package:comicnotes/features/discovery/comic_discovery.dart';
import 'package:comicnotes/features/discovery/discovery_store.dart';
import 'package:comicnotes/features/discovery/series_metadata.dart';
import 'package:comicnotes/features/discovery/series_metadata_panel.dart';
import 'package:comicnotes/features/library/series_cover.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

import 'fixtures/bangumi_subjects.dart';

void main() {
  test(
    'mock Bangumi HTTP response yields a searchable work and cached cover',
    () async {
      final directory = await Directory.systemTemp.createTemp('bangumi-http-');
      addTearDown(() => directory.delete(recursive: true));
      final db = sqlite3.openInMemory();
      addTearDown(db.dispose);
      SqliteLibraryCatalog(db);
      final store = DiscoveryStore(db);
      const image = 'https://lain.bgm.tv/pic/cover/m/fictional.jpg';
      final coverBytes = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
      );
      final requests = <Uri>[];
      final mock = _MockBangumiHttpClient((method, uri, body) {
        requests.add(uri);
        if (uri.host == 'api.bgm.tv') {
          expect(method, 'POST');
          expect(uri.path, '/v0/search/subjects');
          expect((jsonDecode(body) as Map)['keyword'], '再见绘梨');
          return utf8.encode(
            jsonEncode({
              'data': [
                {
                  ...bangumiGoodbyeEri,
                  'images': {'common': image},
                },
              ],
            }),
          );
        }
        expect(method, 'GET');
        expect(uri, Uri.parse(image));
        return coverBytes;
      });
      final provider = HttpOverrides.runZoned(
        () => BangumiMetadataProvider(store, directory.path),
        createHttpClient: (_) => mock,
      );
      addTearDown(provider.dispose);
      final result = (await provider.search(' 再见绘梨 ')).single;
      expect(result.matches('Goodbye, Eri'), isTrue);
      expect(result.originalTitle, 'さよなら絵梨');
      final withCover = await provider.artwork(result);
      final cover = File.fromUri(
        Uri.parse(withCover.data['coverLocal'] as String),
      );
      expect(cover.readAsBytesSync(), coverBytes);
      await provider.artwork(result);
      expect(requests, hasLength(2));
    },
  );

  testWidgets('a standalone manga can be selected without a series label', (
    tester,
  ) async {
    SeriesMetadata? applied;
    final queries = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                applied = await showBangumiMatchDialog(
                  context,
                  title: '再见绘梨',
                  search: (query) async {
                    queries.add(query);
                    return [SeriesMetadata.parse(bangumiGoodbyeEri)];
                  },
                );
              },
              child: const Text('打开匹配'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开匹配'));
    await tester.pumpAndSettle();
    expect(queries, ['再见绘梨']);
    expect(find.text('漫画单行本'), findsOneWidget);
    expect(find.text('漫画系列'), findsNothing);
    expect(find.text('连载已完结'), findsNothing);
    await tester.tap(find.byType(BangumiCandidateRow));
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, '匹配此作品'));
    await tester.pumpAndSettle();
    expect(applied?.id, 377599);
    expect(tester.takeException(), isNull);
  });

  testWidgets('changing a search cannot apply a stale Bangumi candidate', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(440, 420);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final initial = Completer<List<SeriesMetadata>>();
    const originalTitle = '架空原題がとても長い漫画シリーズの名前で、別の作品と比較したいときの長い原題';
    final current = SeriesMetadata.parse({
      'id': 31,
      'type': 1,
      'series': true,
      'platform': '漫画',
      'name': originalTitle,
      'name_cn': '新候选',
      'infobox': [
        {'key': '出版社', 'value': '示例出版'},
      ],
    });
    final stale = SeriesMetadata({'id': 30, 'name': '过期候选'});
    final queries = <String>[];
    var retries = 0;
    SeriesMetadata? applied;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                applied = await showBangumiMatchDialog(
                  context,
                  title: '初始系列名',
                  search: (query) {
                    queries.add(query);
                    return switch (query) {
                      '初始系列名' => initial.future,
                      '无结果' => Future.value([]),
                      _ when retries++ == 0 => Future.error(
                        const FormatException('请选择漫画系列条目。'),
                      ),
                      _ => Future.value([current]),
                    };
                  },
                );
              },
              child: const Text('打开匹配'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开匹配'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(queries, ['初始系列名']);
    expect(find.text('正在搜索 Bangumi'), findsOneWidget);

    final search = find.byKey(const ValueKey('bangumi-match-search'));
    await tester.enterText(search, '无结果');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(find.text('未找到漫画条目'), findsOneWidget);
    expect(find.text('无结果'), findsOneWidget);

    await tester.enterText(search, '修正后的标题');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(find.text('请选择漫画系列条目。'), findsOneWidget);
    expect(find.text('修正后的标题'), findsOneWidget);
    await tester.tap(find.widgetWithText(OutlinedButton, '搜索'));
    await tester.pumpAndSettle();
    expect(queries, ['初始系列名', '无结果', '修正后的标题', '修正后的标题']);
    expect(find.text('新候选'), findsOneWidget);
    final original = tester.widget<Text>(find.text(originalTitle));
    expect(original.maxLines, 1);
    expect(original.overflow, TextOverflow.ellipsis);
    expect(find.text('漫画系列'), findsOneWidget);
    expect(find.text('示例出版'), findsOneWidget);
    final confirm = find.widgetWithText(FilledButton, '匹配此作品');
    expect(tester.widget<FilledButton>(confirm).onPressed, isNull);

    await tester.tap(find.text('新候选'));
    initial.complete([stale]);
    await tester.pumpAndSettle();
    expect(find.text('过期候选'), findsNothing);
    expect(applied, isNull);
    await tester.tap(confirm);
    await tester.pumpAndSettle();
    expect(applied?.id, current.id);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'switching language replaces pending results and allows an ISBN cover',
    (tester) async {
      final original = AppLocale.current;
      addTearDown(() => AppLocale.current = original);
      AppLocale.current = AppLanguage.zh;
      final pending = Completer<List<SeriesMetadata>>();
      BangumiMatchSelection? applied;
      final languages = <AppLanguage>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  applied = await showBangumiMatchSelection(
                    context,
                    title: 'テスト',
                    confirmLabel: 'OK',
                    adoptCoverByDefault: true,
                    search: (_) {
                      languages.add(AppLocale.current);
                      if (!AppLocale.isJapanese) return pending.future;
                      return Future.value([
                        SeriesMetadata({
                          'provider': 'ja_wikipedia',
                          'id': 7,
                          'name': '新候補',
                          'isbn': '9784088829999',
                        }),
                      ]);
                    },
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pump();
      AppLocale.current = AppLanguage.ja;
      pending.complete([
        SeriesMetadata({'id': 7, 'name': '旧候補'}),
      ]);
      await tester.pumpAndSettle();
      expect(languages, [AppLanguage.zh, AppLanguage.ja]);
      expect(find.text('旧候補'), findsNothing);
      await tester.tap(find.byType(BangumiCandidateRow));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(applied?.metadata.provider, 'ja_wikipedia');
      expect(applied?.adoptCover, isTrue);
    },
  );

  for (final manualCover in [false, true]) {
    testWidgets('matches and adopts the cover with manual cover=$manualCover', (
      tester,
    ) async {
      final directory = await tester.runAsync(() async {
        final directory = await Directory.systemTemp.createTemp(
          'bangumi-match-',
        );
        addTearDown(() => directory.delete(recursive: true));
        return directory;
      });
      final cover = directory!.uri.resolve('bangumi-cover.jpg');
      final db = sqlite3.openInMemory();
      addTearDown(db.dispose);
      final catalog = SqliteLibraryCatalog(db);
      final series = Series(id: const SeriesId('eri'), title: '再见绘梨');
      const document = DocumentId('local-volume');
      catalog.add(
        LibraryEntry(
          series: series,
          publication: Publication(
            id: const PublicationId('one'),
            seriesId: series.id,
            title: series.title,
          ),
          document: Document(
            id: document,
            format: DocumentFormat.cbz,
            pageCount: 8,
          ),
        ),
      );
      if (manualCover) {
        saveSeriesCover(catalog, series.id, seriesCoverUri(document.value));
      }
      final store = DiscoveryStore(db);
      final fixture = _CoverProvider(cover);
      final model = ComicDiscovery(
        store: store,
        registry: SourceRegistry([]),
        catalog: catalog,
        importer: AddRemotePublication(
          catalog: catalog,
          validateFirstPage: (_) async {},
        ),
        metadata: fixture,
      );
      addTearDown(model.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => SeriesMetadataAction.match.run(
                  context,
                  model: model,
                  seriesId: series.id.value,
                  title: series.title,
                ),
                child: const Text('匹配在线资料'),
              ),
            ),
          ),
        ),
      );

      Future<Finder> selectWork() async {
        await tester.tap(find.text('匹配在线资料'));
        await tester.pumpAndSettle();
        await tester.tap(find.byType(BangumiCandidateRow));
        await tester.pumpAndSettle();
        final option = find.byKey(const ValueKey('bangumi-adopt-cover'));
        expect(tester.widget<CheckboxListTile>(option).value, !manualCover);
        return option;
      }

      Future<void> confirm() async {
        await tester.tap(find.widgetWithText(FilledButton, '匹配此作品'));
        await tester.pumpAndSettle();
      }

      await selectWork();
      await confirm();
      expect(store.metadata(series.id.value)?['id'], 377599);
      expect(catalog.findSeries(series.id)?.originalTitle, 'さよなら絵梨');
      expect(
        catalog.findSeries(series.id)?.coverUri,
        manualCover ? seriesCoverUri(document.value) : cover,
      );
      expect(fixture.artworkRequests, manualCover ? 0 : 1);
      if (manualCover) {
        await tester.tap(await selectWork());
        await tester.pumpAndSettle();
        await confirm();
        expect(catalog.findSeries(series.id)?.coverUri, cover);
        expect(fixture.artworkRequests, 1);
      }
      expect(fixture.queries, [series.title, if (manualCover) 'さよなら絵梨']);
      expect(tester.takeException(), isNull);
    });
  }
}

class _MockBangumiHttpClient extends Fake implements HttpClient {
  _MockBangumiHttpClient(this.respond);

  final List<int> Function(String method, Uri uri, String body) respond;

  @override
  Duration? connectionTimeout;

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async =>
      _MockBangumiRequest((body) => respond(method, url, body));

  @override
  void close({bool force = false}) {}
}

class _MockBangumiRequest extends Fake implements HttpClientRequest {
  _MockBangumiRequest(this.respond);

  final List<int> Function(String body) respond;
  final _written = StringBuffer();

  @override
  final HttpHeaders headers = _MockBangumiHeaders();

  @override
  void write(Object? value) => _written.write(value);

  @override
  Future<HttpClientResponse> close() async =>
      _MockBangumiResponse(respond(_written.toString()));
}

class _MockBangumiHeaders extends Fake implements HttpHeaders {
  @override
  ContentType? contentType;

  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {}
}

class _MockBangumiResponse extends StreamView<List<int>>
    implements HttpClientResponse {
  _MockBangumiResponse(List<int> bytes) : super(Stream.value(bytes));

  @override
  int get statusCode => HttpStatus.ok;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _CoverProvider implements SeriesMetadataProvider {
  _CoverProvider(this.cover);

  final Uri cover;
  final queries = <String>[];
  int artworkRequests = 0;

  SeriesMetadata get candidate => SeriesMetadata({
    ...SeriesMetadata.parse(bangumiGoodbyeEri).data,
    'coverLocal': cover.toString(),
  });

  @override
  Future<List<SeriesMetadata>> search(
    String query, {
    bool refresh = false,
  }) async {
    queries.add(query);
    return [candidate];
  }

  @override
  Future<SeriesMetadata> subject(String link, {bool refresh = false}) async =>
      candidate;

  @override
  Future<SeriesMetadata> artwork(SeriesMetadata value) async {
    artworkRequests++;
    return value;
  }
}
