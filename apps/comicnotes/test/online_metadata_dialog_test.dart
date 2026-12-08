import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:comicnotes/features/editorial/editorial_session.dart';
import 'package:comicnotes/features/editorial/online_metadata_client.dart';
import 'package:comicnotes/features/editorial/online_metadata_dialog.dart';
import 'package:comicnotes/features/editorial/online_metadata_match.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'editorial_fixture.dart';

class _StubSearcher implements OnlineMetadataSearcher {
  int calls = 0;
  @override
  Future<List<OnlineMetadataCandidate>> search(
    OnlineMetadataSource source,
    String query, {
    bool refresh = false,
    int? volume,
  }) async {
    calls++;
    expect(source, OnlineMetadataSource.ndl);
    expect(query.trim(), isNotEmpty);
    return const [
      OnlineMetadataCandidate(
        source: OnlineMetadataSource.ndl,
        id: 'test-record',
        title: 'テスト漫画 第1巻',
        volume: '1',
        language: 'ja',
        author: '来源作者',
        publisher: '日本出版社',
        publicationDate: '2024-09-03',
        isbn: '9780306406157',
        url: 'https://ndlsearch.ndl.go.jp/books/test',
      ),
    ];
  }

  @override
  void close() {}
}

void main() {
  for (final size in [const Size(1000, 850), const Size(390, 844)]) {
    testWidgets(
      'automatic NDL review can stay in a draft at ${size.width.toInt()}px',
      (tester) async {
        await tester.binding.setSurfaceSize(size);
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final fixture = EditorialFixture();
        addTearDown(fixture.close);
        final session = EditorialSession(
          catalog: fixture.catalog,
          document: fixture.document,
          native: EditorialTestNative(),
          localPath: null,
        );
        // A deliberate user clear is not an empty unprotected field.
        session.setField(EditorialField.japanesePublisher, null);
        final stub = _StubSearcher();
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => FilledButton(
                  onPressed: () => showDialog<OnlineMetadataReviewResult>(
                    context: context,
                    builder: (context) => OnlineMetadataReviewDialog(
                      session: session,
                      searcher: stub,
                    ),
                  ),
                  child: const Text('打开在线整理'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('打开在线整理'));
        await tester.pumpAndSettle();
        expect(find.text('在线匹配单本资料'), findsOneWidget);
        expect(tester.takeException(), isNull);

        expect(stub.calls, 1);
        final candidate = find.widgetWithText(ListTile, 'テスト漫画 第1巻');
        expect(candidate, findsOneWidget);
        await tester.ensureVisible(candidate);
        await tester.tap(candidate);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await tester.scrollUntilVisible(
          find.text('日版出版社'),
          200,
          scrollable: find
              .descendant(
                of: find.byKey(const ValueKey('online-metadata-review')),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        expect(find.textContaining('已人工编辑或明确清空'), findsWidgets);
        final draft = find.text('采用到草稿继续编辑');
        expect(draft, findsOneWidget);

        await tester.ensureVisible(draft);
        await tester.tap(draft);
        await tester.pumpAndSettle();
        expect(
          session.history.current.metadata[EditorialField.japaneseIsbn],
          '9780306406157',
        );
        expect(
          session.history.current.metadata[EditorialField.japaneseReleaseDate],
          '2024-09-03',
        );
        expect(
          session.history.current.metadata.containsKey(
            EditorialField.japanesePublisher,
          ),
          isTrue,
        );
        expect(
          session.history.current.metadata[EditorialField.japanesePublisher],
          isNull,
        );
        expect(session.displayedFields[EditorialField.writer], '手工作者');
        expect(fixture.catalog.editorialContent(editorialBook), isNull);
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final edition in ['台版', '港版']) {
    testWidgets(
      '$edition automatically looks up current edition ISBN evidence',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(1000, 850));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final fixture = EditorialFixture();
        addTearDown(fixture.close);
        fixture.catalog.saveDocumentEdition(editorialBook, edition);
        final session = EditorialSession(
          catalog: fixture.catalog,
          document: fixture.document,
          native: EditorialTestNative(),
          localPath: null,
        )..setField(EditorialField.publisher, null);
        final requests = <Uri>[];
        final client = OnlineMetadataClient(
          clientFactory: () => _FixtureHttpClient((uri, body) {
            requests.add(uri);
            expect(uri.host, 'isbn.ncl.edu.tw');
            return switch (uri.path) {
              '/NEW_ISBNNet/' =>
                '<form id="F1"><input name="csrftoken" value="fixture"></form>',
              '/NEW_ISBNNet/H30_SearchBooks.php' ||
              '/NEW_ISBNNet/main_DisplayResults.php' => _taiwanSearch(body),
              '/NEW_ISBNNet/main_DisplayRecord.php' => _taiwanVolumePage,
              _ => throw StateError('Unexpected request: $uri'),
            };
          }),
        );
        addTearDown(client.close);
        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () => showDialog<OnlineMetadataReviewResult>(
                    context: context,
                    builder: (_) => OnlineMetadataReviewDialog(
                      session: session,
                      searcher: client,
                    ),
                  ),
                  child: const Text('打开匹配'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('打开匹配'));
        await tester.pumpAndSettle();
        expect(requests, hasLength(4));
        expect(
          tester
              .widget<CNDropdownButtonFormField<OnlineMetadataSource>>(
                find.byKey(const ValueKey('online-source')),
              )
              .initialValue,
          OnlineMetadataSource.taiwanIsbn,
        );
        expect(
          tester
              .widget<CNDropdownButtonFormField<OnlineEditionScope>>(
                find.byKey(const ValueKey('online-scope')),
              )
              .initialValue,
          OnlineEditionScope.current,
        );
        await tester.tap(find.widgetWithText(ListTile, '测试系列'));
        await tester.pumpAndSettle();
        final save = find.widgetWithText(FilledButton, '采用并保存到书库');
        if (edition == '港版') {
          expect(tester.widget<FilledButton>(save).onPressed, isNull);
          expect(find.textContaining('缺少与当前港版相符的 ISBN'), findsOneWidget);
          expect(fixture.catalog.editorialContent(editorialBook), isNull);
        } else {
          await tester.tap(save);
          await tester.pumpAndSettle();
          final saved = fixture.catalog.editorialContent(editorialBook)!;
          expect(saved.metadata[EditorialField.isbn], '9789575392581');
          expect(saved.metadata[EditorialField.releaseDate], '1995-06-05');
          expect(saved.metadata, containsPair(EditorialField.publisher, null));
          expect(saved.metadata, isNot(contains(EditorialField.japaneseIsbn)));
          expect(find.byType(OnlineMetadataReviewDialog), findsNothing);
        }
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }
}

String _taiwanSearch(String body) {
  expect(Uri.splitQueryString(body), containsPair('FO_SearchValue0', '测试系列'));
  return '''
<div id="ResultBox"><table class="table-searchbooks">
  <tr><td data-th="書名"><a href="main_DisplayRecord.php?Pact=init&amp;Pstart=1">测试系列</a></td></tr>
</table></div>
''';
}

const _taiwanVolumePage = '''
<table class="table-bookinforight">
  <tr><td aria-label="書名">書名</td><td>测试系列</td></tr>
  <tr><td aria-label="出版機構">出版機構</td><td>青文</td></tr>
</table>
<table class="table-bookinfo"><tr>
  <td data-th="ISBN(裝訂方式)">9789575392581 (第1冊：平裝)</td>
  <td data-th="出版年月">84/06/05</td>
</tr></table>
''';

class _FixtureHttpClient extends Fake implements HttpClient {
  _FixtureHttpClient(this.respond);
  final String Function(Uri, String) respond;

  @override
  Duration? connectionTimeout;
  @override
  Future<HttpClientRequest> getUrl(Uri url) async =>
      _FixtureRequest(url, respond);
  @override
  Future<HttpClientRequest> postUrl(Uri url) async =>
      _FixtureRequest(url, respond);
  @override
  void close({bool force = false}) {}
}

class _FixtureRequest extends Fake implements HttpClientRequest {
  _FixtureRequest(this.uri, this.respond);
  @override
  final Uri uri;
  final String Function(Uri, String) respond;
  final _body = <int>[];

  @override
  bool followRedirects = false;
  @override
  final HttpHeaders headers = _FixtureHeaders();
  @override
  final cookies = <Cookie>[];
  @override
  void add(List<int> data) => _body.addAll(data);
  @override
  Future<HttpClientResponse> close() async =>
      _FixtureResponse(utf8.encode(respond(uri, utf8.decode(_body))));
}

class _FixtureHeaders extends Fake implements HttpHeaders {
  @override
  ContentType? contentType;
  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {}
}

class _FixtureResponse extends Fake implements HttpClientResponse {
  _FixtureResponse(this.body);
  final List<int> body;
  @override
  int get statusCode => HttpStatus.ok;
  @override
  int get contentLength => body.length;
  @override
  List<Cookie> get cookies => const [];

  @override
  Stream<List<int>> timeout(
    Duration timeLimit, {
    void Function(EventSink<List<int>>)? onTimeout,
  }) => Stream.value(body);
}
