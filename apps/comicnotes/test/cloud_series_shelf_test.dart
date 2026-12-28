import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:comicnotes/features/catalogs/online_catalog_screen.dart';
import 'package:comicnotes/features/catalogs/online_catalog_service.dart';
import 'package:comicnotes/features/catalogs/online_catalog_controller.dart';
import 'package:comicnotes_catalogs/comicnotes_catalogs.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'online_catalog_test_fixture.dart';
import 'support/cloud_opds_fixture.dart';
import 'support/web_chapter_images.dart';

final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aGd8AAAAASUVORK5CYII=',
);
const _scope = OnlineCatalogService.builtinCloudConnectionId;

class _RealHttp extends HttpOverrides {}

// Only the test transport uses a loopback endpoint. Production still requires
// the account-confirmed origin, HTTPS and a live session token.
class _Official extends Fake implements OnlineCatalogService {
  _Official(this.fixture, this.server);
  final CatalogTestFixture fixture;
  final HttpServer server;
  @override
  SqliteLibraryCatalog get catalog => fixture.catalog;
  @override
  SqliteCatalogStore get store => fixture.catalog.onlineCatalogs;
  @override
  List<CatalogReadChoice> choices(CatalogEntry entry) =>
      fixture.service.choices(entry);
  @override
  CatalogBrowserSession browser(CatalogConnection connection) =>
      CatalogBrowserSession(
        connection,
        CatalogHttpClient(connection: connection),
        () {},
      );
}

String _book(int n, {bool art = true}) =>
    '<entry><id>urn:book:$n</id><title>镇魂街 第$n话.epub</title>'
    '${art ? '<link rel="http://opds-spec.org/image/thumbnail" href="/art" type="image/png"/>' : ''}'
    '<link rel="http://opds-spec.org/acquisition" type="application/epub+zip" href="/v1/opds/file?path=$n.epub"/>'
    '</entry>';

const _folder =
    '<entry><id>series</id><title>镇魂街</title>'
    '<author><name>样本作者</name></author><summary>保存的系列简介</summary>'
    '<link rel="subsection" type="application/atom+xml" href="/v1/opds/browse?path=series"/>'
    '</entry>';

String _feed(String items) =>
    '<feed xmlns="$atomNamespace"><id>test-feed</id><title>书库</title>$items</feed>';

class _Host {
  _Host(this.fixture, this.server);
  final CatalogTestFixture fixture;
  final HttpServer server;
  late final official = _Official(fixture, server);
  late final connection = CatalogConnection(
    id: _scope,
    name: 'sample',
    uri: Uri.parse('http://127.0.0.1:${server.port}/v1/opds/catalog'),
    accountScope: 'anonymous',
    allowInsecureHttp: true,
  );
  String root = _folder;
  String items = List.generate(63, (i) => _book(i + 1)).join();
  final requests = <String>[];
  final revalidations = <String>[];
  final browseStarted = Completer<void>();
  Completer<void>? holdBrowse;
  List<int>? archive;

  static Future<_Host> create({bool signedIn = false}) async {
    final host = _Host(
      await CatalogTestFixture.create(),
      await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
    );
    if (signedIn) {
      host.fixture.service.dispose();
      host.fixture.service =
          host.fixture.newService(readManjianBearerToken: () => 'test-token')
            ..attach()
            ..syncBuiltinCloudConnection(
              signedIn: true,
              origin: 'https://cloud.invalid',
            );
    } else {
      host.official.store.saveConnection(host.connection);
    }
    host.server.listen(host.respond);
    return host;
  }

  Future<void> close() async {
    if (holdBrowse?.isCompleted == false) holdBrowse!.complete();
    await server.close(force: true);
    await fixture.close();
  }

  Future<void> respond(HttpRequest request) async {
    final path = request.uri.path;
    requests.add(path);
    if (request.headers.value('cache-control') == 'no-cache') {
      revalidations.add(path);
    }
    final reply = request.response;
    try {
      if (path == '/v1/opds/browse') {
        if (!browseStarted.isCompleted) browseStarted.complete();
        await holdBrowse?.future;
      }
      if (path == '/art') {
        reply.headers.contentType = ContentType('image', 'png');
        reply.add(_png);
      } else if (path == '/v1/opds/file') {
        final range = request.headers.value('range') ?? '';
        final match = RegExp(r'^bytes=(\d+)-(\d+)$').firstMatch(range);
        if (archive == null || match == null) {
          reply.statusCode = 400;
        } else {
          final first = int.parse(match[1]!), last = int.parse(match[2]!);
          reply.statusCode = 206;
          reply.headers.contentType = ContentType.binary;
          reply.headers.set(
            'Content-Range',
            'bytes $first-$last/${archive!.length}',
          );
          reply.headers.set('ETag', '"archive"');
          reply.contentLength = last - first + 1;
          reply.add(archive!.sublist(first, last + 1));
        }
      } else {
        reply.headers.contentType = ContentType(
          'application',
          'atom+xml',
          charset: 'utf-8',
        );
        reply.write(_feed(path == '/v1/opds/catalog' ? root : items));
      }
      await reply.close();
    } on SocketException {
      // Offscreen artwork is cancelled.
    } on HttpException {
      // Leaving the screen cancels the request.
    }
  }
}

Future<void> _pumpUntil(WidgetTester tester, Finder finder) async {
  for (var n = 0; n < 70 && finder.evaluate().isEmpty; n++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
  }
  expect(finder, findsWidgets);
}

void main() {
  test(
    'tapping while the index is loading shares the request and the poster',
    () async {
      await HttpOverrides.runWithHttpOverrides(() async {
        final host = await _Host.create();
        final model = OnlineCatalogController(
          host.official,
          connectionScope: _scope,
        );
        try {
          host.root = _folder.replaceFirst(
            '</entry>',
            '<link rel="http://opds-spec.org/image/thumbnail" href="/art" type="image/png"/></entry>',
          );
          host.holdBrowse = Completer<void>();
          await model.select(host.connection);
          final series = model.entries.single;
          final poster = model.requestCover(series);
          expect(
            await poster.future.timeout(const Duration(seconds: 3)),
            orderedEquals(_png),
          );
          await host.browseStarted.future.timeout(const Duration(seconds: 3));
          final open = model.navigate(
            series.navigationUri!,
            intoSeries: series,
          );
          poster.dispose();
          host.holdBrowse!.complete();
          await open;
          expect(model.entries, hasLength(63));
          final hero = model.requestCover(series);
          expect(await hero.future, orderedEquals(_png));
          hero.dispose();
          expect(host.requests, [
            '/v1/opds/catalog',
            '/art',
            '/v1/opds/browse',
          ]);
        } finally {
          model.dispose();
          await host.close();
        }
      }, _RealHttp());
    },
  );

  testWidgets(
    'one tap collects all sibling books, then opens the native series and admits only new volumes',
    (tester) async {
      final host = (await tester.runAsync(() => _Host.create(signedIn: true)))!;
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await host.close();
      });
      final opened = <DocumentId>[];
      const subdirectory =
          '<entry><id>subseries</id><title>透明度分离修版 · CBZ</title>'
          '<link rel="subsection" type="application/atom+xml" href="/v1/opds/browse?path=other"/></entry>';
      host.items = subdirectory + host.items;
      await HttpOverrides.runWithHttpOverrides(() async {
        await tester.pumpWidget(
          MaterialApp(
            home: OnlineCatalogScreen(
              service: host.fixture.service,
              builtinCloudOnly: true,
              onRead: (_) async => fail('Adding a series must not open a book'),
              onOpenCollection: (id) async => opened.add(id),
            ),
          ),
        );
        await _pumpUntil(tester, find.textContaining('63 册'));
        await tester.tap(find.byType(CNPosterCard));
        await _pumpUntil(tester, find.text('加入我的书库'));
        await tester.enterText(find.byType(TextField), '第13话');
        await tester.pump();
        await tester.tap(find.text('加入我的书库'));
        await tester.pumpAndSettle();
        final books = host.fixture.catalog.entries;
        expect(books, hasLength(63));
        expect(books.map((e) => e.series.title).toSet(), {'镇魂街'});
        expect(books.every((e) => e.document.needsPreparation), isTrue);
        expect(host.requests, isNot(contains('/v1/opds/file')));
        await tester.tap(find.text('在书库中打开'));
        await tester.pumpAndSettle();
        expect(
          opened.single,
          books.singleWhere((e) => e.publication.sortOrder == 0).document.id,
        );
        host.items += _book(64);
        await tester.tap(find.byTooltip('刷新当前目录'));
        await _pumpUntil(tester, find.text('补齐新册'));
        await tester.tap(find.text('补齐新册'));
        await tester.pumpAndSettle();
        expect(host.fixture.catalog.entries, hasLength(64));
        expect(host.requests, isNot(contains('/v1/opds/file')));
        expect(tester.takeException(), isNull);
      }, ChapterImageFixture(host.server.port, host: 'cloud.invalid'));
    },
  );

  for (final flat in [false, true]) {
    testWidgets(
      'official shelf to series to the last reading version and back (flat=$flat)',
      (tester) async {
        await HttpOverrides.runWithHttpOverrides(() async {
          final host = (await tester.runAsync(_Host.create))!;
          addTearDown(() async {
            await tester.pumpWidget(const SizedBox.shrink());
            await host.close();
          });
          if (flat) host.root = host.items;
          final reading = addOpdsEdition(
            host.official.catalog,
            connectionId: _scope,
            existing: host.connection,
            entryId: 'urn:book:2',
            readAt: DateTime.utc(2026),
          );
          final opened = <CatalogReadRequest>[];
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = flat
              ? const Size(375, 730)
              : const Size(1330, 860);
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          await tester.pumpWidget(
            MaterialApp(
              theme: flat ? CNTheme.dark() : CNTheme.light(),
              home: OnlineCatalogScreen(
                service: host.official,
                builtinCloudOnly: true,
                onRead: (request) async => opened.add(request),
              ),
            ),
          );
          await _pumpUntil(tester, find.textContaining('63 册'));
          await _pumpUntil(tester, find.byType(Image));
          expect(find.byType(CNPosterCard), findsOneWidget);
          expect(find.text('镇魂街'), findsOneWidget);
          expect(find.textContaining('第1话'), findsNothing);
          expect(find.text('筛选当前目录'), findsNothing);
          await tester.enterText(find.byType(TextField), '镇魂');
          await tester.pumpAndSettle();
          await tester.tap(find.byType(CNPosterCard));
          await tester.pumpAndSettle();
          expect(
            find.byKey(const ValueKey('cloud-series-home')),
            findsOneWidget,
          );
          if (!flat) {
            expect(find.textContaining('样本作者'), findsOneWidget);
            expect(find.text('保存的系列简介'), findsOneWidget);
          }
          expect(find.text('第1话'), findsWidgets);
          expect(find.text('继续阅读'), findsOneWidget);
          expect(find.textContaining('第2话 · 第 2 页'), findsOneWidget);
          await tester.tap(find.byKey(const ValueKey('cloud-series-read')));
          await tester.pumpAndSettle();
          expect(opened.single.documentId, reading.documentId);
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
          expect(find.byType(CNPosterCard), findsOneWidget);
          expect(
            tester.widget<TextField>(find.byType(TextField)).controller!.text,
            '镇魂',
          );
          expect(
            host.requests.where((e) => e == '/v1/opds/catalog'),
            hasLength(1),
          );
          expect(
            host.requests.where((e) => e == '/v1/opds/browse'),
            hasLength(flat ? 0 : 1),
          );
          expect(host.requests, isNot(contains('/v1/opds/file')));
          expect(host.official.store.savedEntries(), hasLength(1));
          expect(host.official.catalog.entries, isEmpty);
          expect(tester.takeException(), isNull);
        }, _RealHttp());
      },
    );
  }

  test(
    'opening a preview reuses its index, explicit refresh bypasses cached feeds',
    () async {
      await HttpOverrides.runWithHttpOverrides(() async {
        final host = await _Host.create();
        final model = OnlineCatalogController(
          host.official,
          connectionScope: _scope,
        );
        try {
          await model.select(host.connection);
          final series = model.entries.single;
          final cover = model.requestCover(series);
          expect(await cover.future, orderedEquals(_png));
          cover.dispose();
          await model.navigate(series.navigationUri!, intoSeries: series);
          expect(model.entries, hasLength(63));
          expect(
            host.requests.where((path) => path == '/v1/opds/browse'),
            hasLength(1),
          );
          expect(host.revalidations, isEmpty);
          host.items = _book(1);
          await model.refresh();
          expect(model.entries, hasLength(1));
          await model.back();
          expect(model.previewOf(series)!.entries, hasLength(1));
          host.root = _folder.replaceAll('镇魂街', '新标题');
          await model.refresh();
          expect(model.entries.single.title, '新标题');
          expect(model.previewOf(series), isNull);
          expect(host.revalidations, ['/v1/opds/browse', '/v1/opds/catalog']);
        } finally {
          model.dispose();
          await host.close();
        }
      }, _RealHttp());
    },
  );

  test(
    'legacy CBZ preview honors FrontCover and never creates a reading record',
    () async {
      await HttpOverrides.runWithHttpOverrides(() async {
        final host = await _Host.create();
        final model = OnlineCatalogController(
          host.official,
          connectionScope: _scope,
        );
        try {
          host.items = _book(1, art: false)
              .replaceAll(
                'application/epub+zip',
                'application/vnd.comicbook+zip',
              )
              .replaceAll('.epub', '.cbz');
          host.archive = ZipEncoder().encode(
            Archive()
              ..addFile(
                ArchiveFile.string(
                  'ComicInfo.xml',
                  '<ComicInfo><Pages><Page Image="1" Type="FrontCover"/></Pages></ComicInfo>',
                ),
              )
              ..addFile(ArchiveFile.bytes('001.png', Uint8List(8192)))
              ..addFile(ArchiveFile.bytes('002.png', _png)),
          );
          await model.select(host.connection);
          final preview = model.requestCover(model.entries.single);
          expect(await preview.future, orderedEquals(_png));
          preview.dispose();
          expect(host.official.store.savedEntries(), isEmpty);
          expect(host.official.catalog.entries, isEmpty);
          expect(host.fixture.secretWrites, isEmpty);
        } finally {
          model.dispose();
          await host.close();
        }
      }, _RealHttp());
    },
  );

  test('legacy feed uses a bounded EPUB preview, never registering a book', () async {
    await HttpOverrides.runWithHttpOverrides(() async {
      final host = await _Host.create();
      final model = OnlineCatalogController(
        host.official,
        connectionScope: _scope,
      );
      try {
        host.items = _book(1, art: false);
        final archive = Archive()
          ..addFile(
            ArchiveFile.string(
              'META-INF/container.xml',
              '<container><rootfiles><rootfile full-path="content.opf"/></rootfiles></container>',
            ),
          )
          ..addFile(
            ArchiveFile.string(
              'content.opf',
              '<package><manifest>'
                  '<item id="c" media-type="image/png" href="cover.png" properties="cover-image"/>'
                  '<item id="p" media-type="image/png" href="page.png"/></manifest>'
                  '<spine><itemref idref="p"/></spine></package>',
            ),
          )
          ..addFile(ArchiveFile.bytes('cover.png', _png))
          ..addFile(ArchiveFile.bytes('page.png', Uint8List(8192)));
        host.archive = ZipEncoder().encode(archive);
        await model.select(host.connection);
        final entry = model.entries.single;
        final preview = model.requestCover(entry);
        expect(await preview.future, orderedEquals(_png));
        preview.dispose();
        expect(host.requests, contains('/v1/opds/file'));
        expect(host.official.store.savedEntries(), isEmpty);
        expect(host.official.catalog.entries, isEmpty);
        expect(host.fixture.secretWrites, isEmpty);
      } finally {
        model.dispose();
        await host.close();
      }
    }, _RealHttp());
  });
}
