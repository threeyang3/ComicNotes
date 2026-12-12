import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:comicnotes_catalogs/comicnotes_catalogs.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart'
    show ComicDocument, ComicPageReadAccess, ComicReadShutdownAccess;
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:test/test.dart';

final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aGd8AAAAASUVORK5CYII=',
);

Future<({HttpServer server, CatalogHttpClient http, Uri root})> _fixture(
  FutureOr<void> Function(HttpRequest) handler,
) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  addTearDown(() => server.close(force: true));
  server.listen((request) async {
    try {
      await handler(request);
    } on HttpException {
      // A cancelled client intentionally closes an in-flight response.
    } on SocketException {
      // Same cancellation path on a different host platform.
    }
  });
  final root = Uri.parse('http://127.0.0.1:${server.port}/catalog/');
  final http = CatalogHttpClient(
    connection: CatalogConnection(
      id: 'connection-a',
      name: 'Fixture',
      uri: root,
      accountScope: 'account-a',
      allowInsecureHttp: true,
    ),
  );
  addTearDown(http.dispose);
  return (server: server, http: http, root: root);
}

RemotePagesDocument _document(
  CatalogHttpClient http,
  Uri root, {
  int pages = 3,
  int width = 2048,
  int cacheBytes = 8 * 1024 * 1024,
  String version = 'observation-a',
  List<DocumentPage> pageMap = const [],
  int? expectedPageCount,
}) => RemotePagesDocument.open(
  id: const DocumentId('document-a'),
  resourceId: 'resource-a',
  contentVersion: version,
  http: http,
  ownsHttpClient: false,
  maxWidth: width,
  maxCachedBytes: cacheBytes,
  pageMap: pageMap,
  expectedPageCount: expectedPageCount,
  stream: CatalogPseLink(
    template: '${root}image/{pageNumber}?width={maxWidth}',
    count: pages,
    mediaType: 'image/png',
    lastRead: pages,
  ),
);

Future<void> _sendPng(HttpRequest request) async {
  request.response.headers.contentType = ContentType('image', 'png');
  request.response.contentLength = _png.length;
  request.response.add(_png);
  await request.response.close();
}

final _cancelled = throwsA(
  isA<SourceException>().having(
    (error) => error.kind,
    'kind',
    SourceErrorKind.cancelled,
  ),
);

void main() {
  test(
    'PSE opens without network and only requests chosen zero-based pages',
    () async {
      final requests = <String>[];
      final fixture = await _fixture((request) {
        requests.add(request.uri.toString());
        return _sendPng(request);
      });
      final document = _document(fixture.http, fixture.root);
      addTearDown(document.close);
      expect(requests, isEmpty);
      expect(document.pageCount, 3);
      expect(document.stream.lastReadIndex, 2);
      expect(document.pages.first.locator.isArchive, isFalse);
      expect(document.documentPages.first.locator.renditionMaxWidth, 2048);
      expect(document.fingerprint, startsWith('opds-observation-v1:'));
      expect(await document.readPage(0), _png);
      expect(await document.readPage(2), _png);
      expect(requests, [
        '/catalog/image/0?width=2048',
        '/catalog/image/2?width=2048',
      ]);
      expect(document.imageInfoAt(0)?.width, 1);
      expect(document.imageInfoAt(0)?.height, 1);
      expect(document.imageInfoAt(0)?.originalResolutionGuaranteed, isFalse);
      expect(document.sourceReadRequests, 2);
      expect(document.sourceReadBytes, _png.length * 2);
      expect(await document.readPage(0), _png);
      expect(requests, hasLength(2));
      expect(document.cacheHits, 1);
      await expectLater(document.readPage(3), throwsRangeError);
      expect(requests, hasLength(2));
    },
  );

  test('observed page identity survives URL and rendition changes', () async {
    final fixture = await _fixture(_sendPng);
    final a = _document(fixture.http, fixture.root);
    final b = _document(
      fixture.http,
      fixture.root.resolve('new-path/'),
      width: 1024,
    );
    final c = _document(
      fixture.http,
      fixture.root,
      pageMap: a.documentPages,
      width: 4096,
    );
    final newer = _document(
      fixture.http,
      fixture.root,
      version: 'observation-b',
    );
    for (final doc in [a, b, c, newer]) addTearDown(doc.close);
    expect(a.documentPages.map((p) => p.id), b.documentPages.map((p) => p.id));
    expect(c.documentPages.map((p) => p.id), a.documentPages.map((p) => p.id));
    expect(c.documentPages.first.locator.renditionMaxWidth, 4096);
    expect(newer.documentPages.first.id, isNot(a.documentPages.first.id));
    expect(newer.fingerprint, isNot(a.fingerprint));
    expect(
      () => _document(
        fixture.http,
        fixture.root,
        pages: 4,
        pageMap: a.documentPages,
      ),
      throwsA(isA<CatalogContentChangedException>()),
    );
    expect(
      () => _document(fixture.http, fixture.root, expectedPageCount: 2),
      throwsA(isA<CatalogContentChangedException>()),
    );
    expect(
      () => _document(
        fixture.http,
        fixture.root,
        version: 'other',
        pageMap: a.documentPages,
      ),
      throwsA(isA<CatalogContentChangedException>()),
    );
  });

  test(
    'same page requests share work and one cancelled waiter leaves the other',
    () async {
      var count = 0;
      final arrived = Completer<void>();
      final release = Completer<void>();
      final fixture = await _fixture((request) async {
        count++;
        if (!arrived.isCompleted) arrived.complete();
        await release.future;
        await _sendPng(request);
      });
      final document = _document(fixture.http, fixture.root);
      addTearDown(document.close);
      final cancel = CancellationController();
      final ComicDocument reader = document;
      expect(reader.cancellablePageRead, isNotNull);
      final first = reader.cancellablePageRead!(1, cancel.token);
      final second = document.readPage(1);
      final firstCheck = expectLater(first, _cancelled);
      await arrived.future;
      cancel.cancel();
      await firstCheck;
      release.complete();
      expect(await second, _png);
      expect(count, 1);
    },
  );

  test(
    'abandoned queued pages never start and free their queue capacity',
    () async {
      final requested = <int>[];
      final active = Completer<void>();
      final release = Completer<void>();
      final fixture = await _fixture((request) async {
        requested.add(int.parse(request.uri.pathSegments.last));
        if (requested.length == 2) active.complete();
        await release.future;
        await _sendPng(request);
      });
      final document = _document(fixture.http, fixture.root, pages: 9);
      addTearDown(document.close);
      final first = document.readPage(0);
      final second = document.readPage(1);
      await active.future;
      final cancel = CancellationController();
      final queued = [
        for (var i = 2; i < 8; i++)
          expectLater(
            document.readPageCancellable(i, cancellation: cancel.token),
            _cancelled,
          ),
      ];
      await expectLater(
        document.readPage(8),
        throwsA(
          isA<SourceException>().having(
            (error) => error.kind,
            'kind',
            SourceErrorKind.unavailable,
          ),
        ),
      );
      cancel.cancel();
      await Future.wait(queued);
      final visible = document.readPage(8);
      release.complete();
      await Future.wait([first, second, visible]);
      expect(requested, unorderedEquals([0, 1, 8]));
      expect(document.sourceReadRequests, 3);
      expect(document.cachedBytes, _png.length * 3);
    },
  );

  test(
    'last consumer leaving frees a slot for a fresh read of the same page',
    () async {
      final stalled = Completer<void>();
      final release = Completer<void>();
      var count = 0;
      final fixture = await _fixture((request) async {
        if (++count <= 2) {
          if (count == 2) stalled.complete();
          await release.future;
        }
        await _sendPng(request);
      });
      final document = _document(fixture.http, fixture.root);
      addTearDown(document.close);
      final cancel = CancellationController();
      final first = expectLater(
        document.readPageCancellable(0, cancellation: cancel.token),
        _cancelled,
      );
      final other = document.readPage(1);
      await stalled.future;
      cancel.cancel();
      await first;
      try {
        expect(
          await document.readPage(0).timeout(const Duration(seconds: 2)),
          _png,
        );
      } finally {
        release.complete();
      }
      expect(await other, _png);
      expect(count, 3);
      expect(document.cachedBytes, _png.length * 2);
      expect(document.sourceReadBytes, _png.length * 2);
    },
  );

  test('PSE requests use at most two simultaneous HTTP transfers', () async {
    var active = 0, peak = 0, arrived = 0;
    final two = Completer<void>();
    final release = Completer<void>();
    final fixture = await _fixture((request) async {
      active++;
      if (active > peak) peak = active;
      arrived++;
      if (arrived == 2) two.complete();
      await release.future;
      await _sendPng(request);
      active--;
    });
    final document = _document(fixture.http, fixture.root, pages: 5);
    addTearDown(document.close);
    final work = Future.wait([
      for (var i = 0; i < 5; i++) document.readPage(i),
    ]);
    await two.future;
    expect(arrived, 2);
    release.complete();
    expect(await work, hasLength(5));
    expect(peak, lessThanOrEqualTo(2));
  });

  test(
    'encoded LRU is byte bounded and closed handles release cached images',
    () async {
      var count = 0;
      final fixture = await _fixture((request) {
        count++;
        return _sendPng(request);
      });
      final document = _document(
        fixture.http,
        fixture.root,
        cacheBytes: _png.length,
      );
      addTearDown(document.close);
      await document.readPage(0);
      await document.readPage(1);
      expect(document.cachedBytes, _png.length);
      await document.readPage(0);
      expect(count, 3);
      await document.close();
      expect(document.cachedBytes, 0);
      expect(document.imageInfoAt(0), isNull);
      await expectLater(document.readPage(1), throwsA(isA<SourceException>()));
    },
  );

  test('closing cancels a hanging transfer and rejects late results', () async {
    final arrived = Completer<void>();
    final release = Completer<void>();
    final fixture = await _fixture((request) async {
      request.response.headers.contentType = ContentType('image', 'png');
      request.response.contentLength = _png.length;
      request.response.add(_png.sublist(0, 8));
      await request.response.flush();
      arrived.complete();
      await release.future;
      request.response.add(_png.sublist(8));
      await request.response.close();
    });
    final document = _document(fixture.http, fixture.root);
    final result = document.readPage(0);
    final resultCheck = expectLater(
      result,
      throwsA(anyOf(isA<CatalogException>(), isA<SourceException>())),
    );
    await arrived.future;
    await document.close().timeout(const Duration(seconds: 2));
    release.complete();
    await resultCheck;
    expect(document.cachedBytes, 0);
    expect(document.imageInfoAt(0), isNull);
  });

  test(
    'reader shutdown drains active and queued requests before closing',
    () async {
      final active = Completer<void>();
      final release = Completer<void>();
      var count = 0;
      final fixture = await _fixture((request) async {
        if (++count == 2) active.complete();
        await release.future;
        await _sendPng(request);
      });
      final document = _document(fixture.http, fixture.root, pages: 5);
      addTearDown(document.close);
      final ComicDocument reader = document;
      final checks = Future.wait([
        for (var i = 0; i < 5; i++)
          expectLater(
            reader.readPage(i),
            throwsA(anyOf(isA<CatalogException>(), isA<SourceException>())),
          ),
      ]);
      await active.future;
      try {
        reader.stopPendingReads();
        await checks.timeout(const Duration(seconds: 2));
        await expectLater(reader.readPage(0), _cancelled);
        final close = document.close();
        expect(document.close(), same(close));
        await close.timeout(const Duration(seconds: 2));
      } finally {
        release.complete();
      }
      expect(count, 2);
      expect(document.cachedBytes, 0);
    },
  );

  test(
    'PSE rejects HTML, inconsistent image types and unreasonable dimensions',
    () async {
      final fixture = await _fixture((request) async {
        request.response.headers.contentType = ContentType.html;
        request.response.write('<html>login</html>');
        await request.response.close();
      });
      final document = _document(fixture.http, fixture.root);
      addTearDown(document.close);
      await expectLater(document.readPage(0), throwsA(isA<CatalogException>()));
      expect(document.cachedBytes, 0);
      expect(
        () => inspectCatalogImage(_png, mediaType: 'image/jpeg'),
        throwsA(isA<CatalogException>()),
      );
      final oversized = Uint8List.fromList(_png);
      ByteData.sublistView(oversized).setUint32(16, 30000);
      ByteData.sublistView(oversized).setUint32(20, 30000);
      expect(
        () => inspectCatalogImage(oversized, mediaType: 'image/png'),
        throwsA(isA<CatalogException>()),
      );
      final gif = base64Decode(
        'R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAAALAAAAAABAAEAAAIBRAA7',
      );
      expect(inspectCatalogImage(gif, mediaType: 'image/gif').width, 1);
      final secondFrame = gif.sublist(27, gif.length - 1);
      final animated = Uint8List.fromList([
        ...gif.sublist(0, gif.length - 1),
        ...secondFrame,
        0x3b,
      ]);
      expect(
        () => inspectCatalogImage(animated),
        throwsA(isA<CatalogException>()),
      );
    },
  );
}
