import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:comicnotes/features/editorial/batch_volume_metadata.dart';
import 'package:comicnotes/features/editorial/batch_volume_metadata_dialog.dart';
import 'package:comicnotes/features/editorial/online_metadata_client.dart';
import 'package:comicnotes/features/editorial/online_metadata_match.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

import 'editorial_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'mock NDL lookup caches the volume and fills only unprotected slots',
    () async {
      final fixture = _BatchLibrary();
      addTearDown(fixture.close);
      final book = fixture.add(1);
      final reviewed = fixture.catalog.editorialState(book.document.id);
      fixture.catalog.saveEditorial(
        book.document.id,
        EditorialContent(
          metadata: {
            EditorialField.japanesePublisher: '日本出版社',
            EditorialField.japaneseIsbn: null,
            EditorialField.publisher: '本机出版社',
          },
          provenance: {
            EditorialField.japanesePublisher: '用户手动编辑',
            EditorialField.japaneseIsbn: '用户手动编辑',
            EditorialField.publisher: '用户手动编辑',
          },
        ),
        actor: 'prior-editor',
        expectedRevision: reviewed.revision,
      );
      final requests = <Uri>[];
      final client = _mockCatalogClient((uri) async {
        requests.add(uri);
        return _MockCatalogResponse(_xml([_item(1)]));
      });
      addTearDown(client.close);
      final service = BatchVolumeMetadata(
        fixture.catalog,
        client,
        EditorialTestNative(),
      );
      final target = service.plan([
        fixture.catalog.summaryForDocument(book.document.id)!,
      ]).single;
      expect(target.scope, OnlineEditionScope.japanese);
      expect(target.missing, {EditorialField.japaneseReleaseDate});
      expect(target.isCleared(EditorialField.japaneseIsbn), isTrue);
      final match = await service.lookup(target);
      await service.lookup(target);
      expect(requests.single.host, 'ndlsearch.ndl.go.jp');
      expect(requests.single.queryParameters['title'], '書庫漫画 1');
      expect(match.additions, {
        EditorialField.japaneseReleaseDate: '2024-09-03',
      });
      expect(
        fixture.catalog
            .editorialContent(book.document.id)!
            .metadata
            .containsKey(EditorialField.japaneseReleaseDate),
        isFalse,
      );
      await service.save(match);
      final result = fixture.catalog.editorialContent(book.document.id)!;
      expect(result.metadata, {
        EditorialField.japanesePublisher: '日本出版社',
        EditorialField.japaneseIsbn: null,
        EditorialField.publisher: '本机出版社',
        EditorialField.japaneseReleaseDate: '2024-09-03',
      });
      expect(result.provenance[EditorialField.japaneseIsbn], '用户手动编辑');
      expect(result.provenance[EditorialField.japanesePublisher], '用户手动编辑');
      expect(
        result.provenance[EditorialField.japaneseReleaseDate],
        contains('online:ndl'),
      );
    },
  );

  test(
    'Taiwan catalogue fills Taiwan volumes without spilling into Hong Kong',
    () async {
      final fixture = _BatchLibrary();
      addTearDown(fixture.close);
      final taiwan = fixture.add(1, edition: '台版');
      final hongKong = fixture.add(2, edition: '港版');
      final forms = <Map<String, String>>[];
      final client = _mockCatalogClient((uri) async {
        expect(uri.host, 'isbn.ncl.edu.tw');
        return _MockCatalogResponse(switch (uri.path) {
          '/NEW_ISBNNet/' =>
            '<form id="F1"><input name="csrftoken" value="fixture"></form>',
          '/NEW_ISBNNet/H30_SearchBooks.php' ||
          '/NEW_ISBNNet/main_DisplayResults.php' =>
            '''
          <div id="ResultBox"><table class="table-searchbooks">
            <tr><td data-th="書名"><a href="main_DisplayRecord.php?Pact=init&amp;Pstart=1">書庫漫畫</a></td></tr>
          </table></div>
        ''',
          '/NEW_ISBNNet/main_DisplayRecord.php' =>
            '''
          <table class="table-bookinforight">
            <tr><td aria-label="書名">書名</td><td>書庫漫畫</td></tr>
            <tr><td aria-label="出版機構">出版機構</td><td>測試出版社</td></tr>
          </table>
          <table class="table-bookinfo">
            <tr>
              <td data-th="ISBN(裝訂方式)">9789575392581 (第1冊：平裝)</td>
              <td data-th="出版年月">113/09/03</td>
            </tr>
            <tr>
              <td data-th="ISBN(裝訂方式)">9789575393144 (第2冊：平裝)</td>
              <td data-th="出版年月">113/10/03</td>
            </tr>
          </table>
        ''',
          _ => throw StateError('Unexpected mock HTTP request: $uri'),
        });
      }, forms: forms);
      addTearDown(client.close);
      final service = BatchVolumeMetadata(
        fixture.catalog,
        client,
        EditorialTestNative(),
      );
      final targets = service.plan([taiwan, hongKong]);
      expect(targets.map((target) => target.scope).toSet(), {
        OnlineEditionScope.current,
      });
      final first = await service.lookup(targets.first);
      expect(forms.first['FO_SearchValue0'], '書庫漫画');
      expect(first.additions, {
        EditorialField.publisher: '測試出版社',
        EditorialField.isbn: '9789575392581',
        EditorialField.releaseDate: '2024-09-03',
      });
      await service.save(first);
      expect(
        fixture.catalog.editorialContent(taiwan.document.id)?.metadata,
        first.additions,
      );
      final blocked = await service.lookup(targets.last);
      expect(blocked.canSave, isFalse);
      expect(blocked.match?.warnings, contains(contains('当前港版')));
      expect(fixture.catalog.editorialContent(hongKong.document.id), isNull);
    },
  );

  test(
    'new manual drafts and revised metadata block a previously reviewed save',
    () async {
      final fixture = _BatchLibrary();
      addTearDown(fixture.close);
      final book = fixture.add(1);
      final client = _mockCatalogClient(
        (_) async => _MockCatalogResponse(_xml([_item(1)])),
      );
      addTearDown(client.close);
      final native = EditorialTestNative();
      final service = BatchVolumeMetadata(fixture.catalog, client, native);
      final target = service.plan([book]).single;
      final review = await service.lookup(target);
      final draft = EditorialContent(
        metadata: {EditorialField.japaneseIsbn: null},
      );
      native.onIdentity = () async {
        fixture.catalog.saveEditorialDraft(
          book.document.id,
          draft,
          fingerprint: book.document.fingerprint!,
          baseRevision: target.revision!,
        );
      };
      await expectLater(service.save(review), throwsStateError);
      expect(
        fixture.catalog.editorialDraft(book.document.id)?.content.metadata,
        draft.metadata,
      );
      fixture.catalog.discardEditorialDraft(book.document.id);
      native.onIdentity = null;
      fixture.catalog.saveEditorial(
        book.document.id,
        EditorialContent(
          metadata: {EditorialField.japaneseReleaseDate: '2023-01-08'},
        ),
        actor: 'manual-editor',
        expectedRevision: target.revision!,
      );
      await expectLater(service.save(review), throwsStateError);
      expect(fixture.catalog.editorialContent(book.document.id)?.metadata, {
        EditorialField.japaneseReleaseDate: '2023-01-08',
      });
    },
  );

  testWidgets(
    'bulk select ignores uncertain matches and isolates HTTP failure',
    (tester) async {
      final fixture = _BatchLibrary();
      addTearDown(fixture.close);
      final first = fixture.add(1);
      final second = fixture.add(2);
      final third = fixture.add(3);
      final requested = <String?>[];
      final client = _mockCatalogClient((uri) async {
        final query = uri.queryParameters['title'];
        requested.add(query);
        return switch (query) {
          '書庫漫画 1' => _MockCatalogResponse(_xml([_item(1)])),
          '書庫漫画 2' => _MockCatalogResponse('', statusCode: 403),
          '書庫漫画 3' => _MockCatalogResponse(
            _xml([_item(3), _item(3, isbn: '9784091233714', id: 'alternate')]),
          ),
          _ => throw StateError('unexpected query $query'),
        };
      });
      addTearDown(client.close);
      var refreshes = 0;
      await _open(
        tester,
        fixture,
        [third, second, first],
        client,
        () => refreshes++,
      );
      await tester.tap(find.text('检索缺项'));
      await tester.pumpAndSettle();
      expect(requested, ['書庫漫画 1', '書庫漫画 2', '書庫漫画 3']);
      expect(find.text('已检索 3/3 卷，1 卷检索失败'), findsOneWidget);
      expect(find.textContaining('资料不同的多个候选'), findsOneWidget);
      expect(find.text('ISBN 9780306406157'), findsOneWidget);
      expect(fixture.catalog.editorialContent(first.document.id), isNull);
      await tester.tap(find.text('勾选全部无冲突项'));
      await tester.pumpAndSettle();
      CheckboxListTile row(LibraryEntry entry) => tester.widget(
        find.byKey(
          ValueKey('batch-volume-metadata:${entry.document.id.value}'),
        ),
      );
      expect(row(first).value, isTrue);
      expect(row(second).value, isFalse);
      expect(row(third).value, isFalse);
      await tester.tap(find.text('保存到书库'));
      await tester.pumpAndSettle();
      expect(refreshes, 1);
      expect(find.text('已保存 1 卷'), findsOneWidget);
      expect(fixture.catalog.editorialContent(first.document.id)?.metadata, {
        EditorialField.japanesePublisher: '日本出版社',
        EditorialField.japaneseIsbn: '9780306406157',
        EditorialField.japaneseReleaseDate: '2024-09-03',
      });
      expect(fixture.catalog.editorialContent(second.document.id), isNull);
      expect(fixture.catalog.editorialContent(third.document.id), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'cancel stops additional volume requests and ignores a late result',
    (tester) async {
      final fixture = _BatchLibrary();
      addTearDown(fixture.close);
      final first = fixture.add(1);
      final second = fixture.add(2);
      final response = Completer<HttpClientResponse>();
      final requested = <String?>[];
      final client = _mockCatalogClient((uri) {
        requested.add(uri.queryParameters['title']);
        return response.future;
      });
      addTearDown(client.close);
      await _open(tester, fixture, [first, second], client, () {});
      await tester.tap(find.text('检索缺项'));
      await tester.pump();
      expect(find.text('检索 0/2 卷'), findsOneWidget);
      await tester.tap(find.text('取消检索'));
      await tester.pumpAndSettle();
      response.complete(_MockCatalogResponse(_xml([_item(1)])));
      await tester.pumpAndSettle();
      expect(requested, ['書庫漫画 1']);
      expect(find.text('已停止检索，保留 0 卷的结果'), findsOneWidget);
      expect(fixture.catalog.editorialContent(first.document.id), isNull);
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, '保存到书库'))
            .onPressed,
        isNull,
      );
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}

Future<void> _open(
  WidgetTester tester,
  _BatchLibrary fixture,
  List<LibraryEntry> entries,
  OnlineMetadataSearcher searcher,
  VoidCallback onSaved,
) async {
  tester.view.physicalSize = const Size(960, 850);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => showBatchVolumeMetadataDialog(
              context,
              catalog: fixture.catalog,
              entries: entries,
              native: EditorialTestNative(),
              searcher: searcher,
              onSaved: onSaved,
            ),
            child: const Text('打开批量补全'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('打开批量补全'));
  await tester.pumpAndSettle();
}

class _BatchLibrary {
  _BatchLibrary() {
    catalog = SqliteLibraryCatalog(database);
  }
  final database = sqlite3.openInMemory();
  late final SqliteLibraryCatalog catalog;

  LibraryEntry add(int volume, {String edition = '日版'}) {
    const seriesId = SeriesId('batch-volume-series');
    final entry = LibraryEntry(
      series: Series(id: seriesId, title: '书库漫画', originalTitle: '書庫漫画'),
      publication: Publication(
        id: PublicationId('batch-publication-$volume'),
        seriesId: seriesId,
        title: '第 $volume 卷',
        number: volume,
      ),
      document: Document(
        id: DocumentId('batch-document-$volume'),
        format: DocumentFormat.cbz,
        pageCount: 4,
        fingerprint: volume.toRadixString(16).padLeft(64, '0'),
      ),
      edition: edition,
    );
    catalog.add(entry);
    return catalog.summaryForDocument(entry.document.id)!;
  }

  void close() {
    catalog.close();
    database.dispose();
  }
}

OnlineMetadataClient _mockCatalogClient(
  Future<HttpClientResponse> Function(Uri) response, {
  List<Map<String, String>>? forms,
}) {
  var clock = DateTime.utc(2026);
  return OnlineMetadataClient(
    clientFactory: () => _MockClient(response, forms),
    clock: () => clock = clock.add(const Duration(seconds: 2)),
  );
}

String _xml(List<String> items) =>
    '''
<rss xmlns:dc="http://purl.org/dc/elements/1.1/"
     xmlns:dcterms="http://purl.org/dc/terms/"
     xmlns:dcndl="http://ndl.go.jp/dcndl/terms/"
     xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">
  <channel>${items.join()}</channel>
</rss>
''';

String _item(int volume, {String isbn = '9780306406157', String id = 'main'}) =>
    '''
<item>
  <title>書庫漫画. $volume</title>
  <link>https://ndlsearch.ndl.go.jp/books/$id-$volume</link>
  <dcndl:volume>$volume巻</dcndl:volume>
  <dc:publisher>日本出版社</dc:publisher>
  <dc:language>jpn</dc:language>
  <dc:identifier xsi:type="dcndl:ISBN">$isbn</dc:identifier>
  <dcterms:issued>2024-09-03</dcterms:issued>
</item>
''';

class _MockClient extends Fake implements HttpClient {
  _MockClient(this.response, this.forms);
  final Future<HttpClientResponse> Function(Uri) response;
  final List<Map<String, String>>? forms;

  @override
  Duration? connectionTimeout;

  @override
  Future<HttpClientRequest> getUrl(Uri url) async =>
      _MockRequest(() => response(url));

  @override
  Future<HttpClientRequest> postUrl(Uri url) async =>
      _MockRequest(() => response(url), forms);

  @override
  void close({bool force = false}) {}
}

class _MockRequest extends Fake implements HttpClientRequest {
  _MockRequest(this.respond, [this.forms]);
  final Future<HttpClientResponse> Function() respond;
  final List<Map<String, String>>? forms;

  @override
  final headers = _MockHeaders();
  @override
  bool followRedirects = false;
  @override
  final cookies = <Cookie>[];

  @override
  void add(List<int> data) =>
      forms?.add(Uri.splitQueryString(utf8.decode(data)));

  @override
  Future<HttpClientResponse> close() => respond();
}

class _MockHeaders extends Fake implements HttpHeaders {
  @override
  ContentType? contentType;

  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {}
}

class _MockCatalogResponse extends Fake implements HttpClientResponse {
  _MockCatalogResponse(String xml, {this.statusCode = 200})
    : bytes = utf8.encode(xml);

  final List<int> bytes;
  @override
  final int statusCode;
  @override
  int get contentLength => bytes.length;
  @override
  List<Cookie> get cookies => const [];

  @override
  Stream<List<int>> timeout(
    Duration timeLimit, {
    void Function(EventSink<List<int>>)? onTimeout,
  }) => Stream.value(bytes);

  @override
  Future<E> drain<E>([E? futureValue]) =>
      Stream.value(bytes).drain(futureValue);
}
