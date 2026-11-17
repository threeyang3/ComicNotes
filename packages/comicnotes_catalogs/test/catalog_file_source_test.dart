import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:comicnotes_catalogs/comicnotes_catalogs.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:test/test.dart';

final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aGd8AAAAASUVORK5CYII=',
);

class _Fixture {
  _Fixture(this.server, this.uri);
  final HttpServer server;
  final Uri uri;
  CatalogHttpClient client() => CatalogHttpClient(
    connection: CatalogConnection(
      id: 'fixture',
      name: 'Fixture',
      uri: uri,
      accountScope: 'account-a',
      allowInsecureHttp: true,
    ),
  );
}

Future<_Fixture> _serve(FutureOr<void> Function(HttpRequest) handler) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  addTearDown(() => server.close(force: true));
  server.listen((request) async {
    try {
      await handler(request);
    } on HttpException {
      /* Expected when a client aborts before a body. */
    } on SocketException {
      /* Expected on cancelled sockets. */
    }
  });
  return _Fixture(
    server,
    Uri.parse(
      'http://127.0.0.1:${server.port}/catalog/book?temporary=redacted',
    ),
  );
}

Future<void> _rangeResponse(
  HttpRequest request,
  Uint8List data, {
  String? etag = '"revision-a"',
}) async {
  request.response.headers.contentType = ContentType(
    'application',
    'octet-stream',
  );
  if (etag != null) request.response.headers.set('etag', etag);
  final range = request.headers.value('range');
  if (request.method == 'HEAD' || range == null) {
    request.response.contentLength = data.length;
    if (request.method != 'HEAD') request.response.add(data);
  } else {
    final match = RegExp(r'^bytes=(\d+)-(\d+)$').firstMatch(range)!;
    final first = int.parse(match[1]!), last = int.parse(match[2]!);
    request.response.statusCode = 206;
    request.response.headers.set(
      'content-range',
      'bytes $first-$last/${data.length}',
    );
    request.response.contentLength = last - first + 1;
    request.response.add(data.sublist(first, last + 1));
  }
  await request.response.close();
}

Matcher _sourceError(SourceErrorKind kind) =>
    isA<SourceException>().having((e) => e.kind, 'kind', kind);

void main() {
  test(
    'cancelled random-access open stops waiting for a legacy resolver',
    () async {
      final resolving = Completer<void>();
      final resolved = Completer<CatalogFileResource>();
      var createdClients = 0;
      final source = CatalogFileStorageSource(
        id: const SourceId('cancelled-open'),
        displayName: 'Cancelled open',
        createClient: () {
          createdClients++;
          throw StateError('A cancelled lookup must not create a client');
        },
        resolve: (_) {
          resolving.complete();
          return resolved.future;
        },
      );
      final cancellation = CancellationController();
      Object? outcome;
      final pending = source
          .openRandomAccess(
            SourceLocator('saved-resource'),
            cancellation: cancellation.token,
          )
          .then<void>(
            (_) {},
            onError: (Object error) {
              outcome = error;
            },
          );
      try {
        await resolving.future;
        cancellation.cancel();
        await Future<void>.delayed(Duration.zero);
        expect(outcome, _sourceError(SourceErrorKind.cancelled));
        expect(createdClients, 0);
      } finally {
        resolved.complete(
          CatalogFileResource(
            uri: Uri.parse('https://catalog.test/book.cbz'),
            name: 'book.cbz',
          ),
        );
        await pending;
        source.dispose();
      }
    },
  );

  test(
    'all file entrypoints forward caller and session cancellation to lookup',
    () async {
      for (final method in ['stat', 'download', 'randomAccess']) {
        for (final disconnect in [false, true]) {
          final started = Completer<CancellationToken>();
          final resolved = Completer<CatalogFileResource>();
          var createdClients = 0;
          final source = CatalogFileStorageSource(
            id: const SourceId('lookup-cancellation'),
            displayName: 'Lookup cancellation',
            createClient: () {
              createdClients++;
              throw StateError('Cancelled lookup must not create HTTP');
            },
            resolve: (_) => throw StateError('Prefer cancellable resolution'),
            resolveCancellable: (_, cancellation) {
              started.complete(cancellation);
              return cancellation.wait(resolved.future);
            },
          );
          final cancellation = CancellationController();
          final locator = SourceLocator('saved-resource');
          final Future<Object?> pending = switch (method) {
            'stat' => source.stat(locator, cancellation: cancellation.token),
            'download' =>
              source
                  .openDownload(locator, cancellation: cancellation.token)
                  .drain<Object?>(),
            _ => source.openRandomAccess(
              locator,
              cancellation: cancellation.token,
            ),
          };
          final observed = pending.then<Object?>(
            (value) => value,
            onError: (Object error) => error,
          );
          try {
            final forwarded = await started.future;
            if (disconnect) {
              source.dispose();
            } else {
              cancellation.cancel();
            }
            expect(
              await observed.timeout(const Duration(seconds: 1)),
              _sourceError(SourceErrorKind.cancelled),
              reason: '$method / disconnect=$disconnect',
            );
            expect(forwarded.isCancelled, isTrue);
            expect(createdClients, 0);
          } finally {
            resolved.complete(
              CatalogFileResource(
                uri: Uri.parse('https://catalog.test/book.cbz'),
                name: 'book.cbz',
              ),
            );
            await observed;
            source.dispose();
          }
        }
      }
    },
  );

  test(
    'range transport opens a real CBZ through the existing block cache',
    () async {
      final archive = Archive()
        ..addFile(ArchiveFile.bytes('1.png', _png))
        ..addFile(ArchiveFile.bytes('2.png', _png));
      final bytes = Uint8List.fromList(ZipEncoder().encode(archive));
      final ranges = <String>[];
      final matches = <String?>[];
      final fixture = await _serve((request) {
        ranges.add(request.headers.value('range') ?? 'whole');
        matches.add(request.headers.value('if-match'));
        return _rangeResponse(request, bytes);
      });
      final raw = await CatalogFileDataSource.open(
        fixture.client(),
        fixture.uri,
        identity: 'connection-a:account-a:resource-a',
      );
      expect(raw.identifier, 'connection-a:account-a:resource-a');
      expect(raw.identifier, isNot(contains('temporary')));
      expect(await raw.initialContentRevision(), '"revision-a"');
      final cached = CachedRandomAccessDataSource(
        raw,
        blockSize: 64,
        maxCachedBytes: 1024,
      );
      final document = await CbzDocument.openSource(
        cached,
        id: const DocumentId('book-a'),
      );
      addTearDown(document.close);
      expect(document.pageCount, 2);
      expect(document.pages.first.locator.isArchive, isTrue);
      expect(await document.readPage(0), _png);
      expect(await document.readPage(1), _png);
      expect(ranges.first, 'bytes=0-0');
      expect(ranges, isNot(contains('whole')));
      expect(matches.skip(1), everyElement('"revision-a"'));
      await expectLater(raw.read(-1, 2), throwsRangeError);
      expect(await raw.read(bytes.length, 3), isEmpty);
    },
  );

  test(
    'ignored Range 200 is rejected before consuming a whole response',
    () async {
      var produced = 0;
      final release = Completer<void>();
      final fixture = await _serve((request) async {
        request.response.headers.contentType = ContentType(
          'application',
          'zip',
        );
        request.response.contentLength = 8 * 1024 * 1024;
        request.response.add(Uint8List(64));
        produced += 64;
        await request.response.flush();
        // The client must reject headers without waiting for the remainder.
        await release.future;
        await request.response.close();
      });
      await expectLater(
        CatalogFileDataSource.open(
          fixture.client(),
          fixture.uri,
          identity: 'opaque',
        ).timeout(const Duration(seconds: 2)),
        throwsA(_sourceError(SourceErrorKind.rangeUnsupported)),
      );
      expect(produced, lessThan(8 * 1024 * 1024));
      release.complete();
    },
  );

  test(
    'weak or missing revision does not enable range or persistent reuse',
    () async {
      for (final etag in <String?>[null, 'W/"weak"', 'unquoted']) {
        final fixture = await _serve(
          (request) => _rangeResponse(request, Uint8List(20), etag: etag),
        );
        await expectLater(
          CatalogFileDataSource.open(
            fixture.client(),
            fixture.uri,
            identity: 'opaque',
          ),
          throwsA(_sourceError(SourceErrorKind.rangeUnsupported)),
        );
      }
    },
  );

  test(
    'bad initial Content-Range is rejected without pretending to read',
    () async {
      final fixture = await _serve((request) async {
        request.response.statusCode = 206;
        request.response.headers.contentType = ContentType(
          'application',
          'zip',
        );
        request.response.headers.set('etag', '"v1"');
        request.response.headers.set('content-range', 'bytes 1-1/20');
        request.response.contentLength = 1;
        request.response.add([7]);
        await request.response.close();
      });
      await expectLater(
        CatalogFileDataSource.open(
          fixture.client(),
          fixture.uri,
          identity: 'opaque',
        ),
        throwsA(_sourceError(SourceErrorKind.rangeUnsupported)),
      );
    },
  );

  test(
    'replacement ETag and changed range length fail with integrity',
    () async {
      for (final mode in ['etag', 'range', 'precondition']) {
        var count = 0;
        final fixture = await _serve((request) async {
          if (count++ == 0) return _rangeResponse(request, Uint8List(20));
          if (mode == 'precondition') {
            request.response.statusCode = 412;
          } else {
            request.response.statusCode = 206;
            request.response.headers.contentType = ContentType(
              'application',
              'zip',
            );
            request.response.headers.set(
              'etag',
              mode == 'etag' ? '"replacement"' : '"revision-a"',
            );
            request.response.headers.set(
              'content-range',
              mode == 'range' ? 'bytes 1-3/21' : 'bytes 1-3/20',
            );
            request.response.contentLength = 3;
            request.response.add([1, 2, 3]);
          }
          await request.response.close();
        });
        final source = await CatalogFileDataSource.open(
          fixture.client(),
          fixture.uri,
          identity: 'opaque',
        );
        addTearDown(source.close);
        await expectLater(
          source.read(1, 3),
          throwsA(_sourceError(SourceErrorKind.integrity)),
        );
      }
    },
  );

  test(
    'file adapter stat uses HEAD and preserves opaque stable locators',
    () async {
      final methods = <String>[];
      final fixture = await _serve((request) {
        methods.add(request.method);
        return _rangeResponse(request, Uint8List(20));
      });
      final source = CatalogFileStorageSource(
        id: const SourceId('catalog:connection-account'),
        displayName: 'Fixture',
        createClient: fixture.client,
        resolve: (_) => CatalogFileResource(
          uri: fixture.uri,
          name: 'Comic.cbz',
          mediaType: 'application/vnd.comicbook+zip',
        ),
      );
      addTearDown(source.dispose);
      final locator = SourceLocator('resource-a');
      final stat = await source.stat(locator);
      expect(methods, ['HEAD']);
      expect(stat.size, 20);
      expect(stat.revision, '"revision-a"');
      expect(stat.path, isNull);
      expect(stat.locator, locator);
      expect(source.capabilities.browse, isFalse);
      final handle = await source.openRandomAccess(locator);
      addTearDown(handle.close);
      expect(
        handle.identifier,
        'opds-file:catalog:connection-account:resource-a',
      );
      source.dispose();
      await expectLater(
        handle.length(),
        throwsA(_sourceError(SourceErrorKind.cancelled)),
      );
    },
  );

  test(
    'explicit download works without range and does not send range probes',
    () async {
      final archive = Archive()..addFile(ArchiveFile.bytes('page.png', _png));
      final bytes = Uint8List.fromList(ZipEncoder().encode(archive));
      final methods = <String>[];
      final headers = <String?>[];
      final fixture = await _serve((request) {
        methods.add(request.method);
        headers.add(request.headers.value('range'));
        return _rangeResponse(request, bytes, etag: null);
      });
      final source = CatalogFileStorageSource(
        id: const SourceId('catalog-a'),
        displayName: 'Fixture',
        createClient: fixture.client,
        resolve: (_) => CatalogFileResource(
          uri: fixture.uri,
          name: 'a.cbz',
          mediaType: 'application/vnd.comicbook+zip',
        ),
      );
      addTearDown(source.dispose);
      final output = BytesBuilder();
      await for (final chunk in source.openDownload(
        SourceLocator('resource-a'),
      )) {
        output.add(chunk);
      }
      expect(output.takeBytes(), bytes);
      expect(methods, ['HEAD', 'GET']);
      expect(headers, [null, null]);
    },
  );

  test(
    'download rejects HTML signature even when server labels it binary',
    () async {
      final bytes = Uint8List.fromList(utf8.encode('<html>sign in</html>'));
      final fixture = await _serve((request) => _rangeResponse(request, bytes));
      final source = CatalogFileStorageSource(
        id: const SourceId('catalog-a'),
        displayName: 'Fixture',
        createClient: fixture.client,
        resolve: (_) => CatalogFileResource(uri: fixture.uri, name: 'a.cbz'),
      );
      addTearDown(source.dispose);
      var received = 0;
      await expectLater(
        source
            .openDownload(SourceLocator('resource-a'))
            .forEach((chunk) => received += chunk.length),
        throwsA(_sourceError(SourceErrorKind.protocol)),
      );
      expect(received, 0);
    },
  );

  test(
    'CBZ downloads reject PDF before forwarding the first body chunk',
    () async {
      for (final mime in const [
        'application/zip',
        'application/x-cbz',
        'application/vnd.comicbook+zip',
      ]) {
        final release = Completer<void>();
        final fixture = await _serve((request) async {
          request.response.bufferOutput = false;
          request.response.headers.contentType = ContentType(
            'application',
            'octet-stream',
          );
          request.response.contentLength = 1024;
          if (request.method == 'HEAD') {
            await request.response.close();
            return;
          }
          request.response.add(utf8.encode('%PDF-1.7'));
          await request.response.flush();
          await release.future;
          request.response.add(Uint8List(1016));
          await request.response.close();
        });
        final source = CatalogFileStorageSource(
          id: const SourceId('wrong-cbz-signature'),
          displayName: 'Wrong CBZ signature',
          createClient: fixture.client,
          resolve: (_) => CatalogFileResource(
            uri: fixture.uri,
            name: 'book.cbz',
            mediaType: mime,
          ),
        );
        final forwarded = Completer<Object>();
        var received = 0;
        final done = source
            .openDownload(SourceLocator('saved-resource'))
            .forEach((chunk) {
              received += chunk.length;
              if (!forwarded.isCompleted) forwarded.complete('forwarded');
            })
            .then<Object?>(
              (_) => 'completed',
              onError: (Object error) => error,
            );
        try {
          final first = await Future.any([
            done,
            forwarded.future,
          ]).timeout(const Duration(seconds: 2));
          expect(first, _sourceError(SourceErrorKind.protocol), reason: mime);
          expect(received, 0);
        } finally {
          release.complete();
          await done;
          source.dispose();
        }
      }
    },
  );

  test(
    'unknown HEAD length blocks download without requesting the body',
    () async {
      var gets = 0;
      final fixture = await _serve((request) async {
        if (request.method == 'GET') gets++;
        request.response.headers.contentType = ContentType(
          'application',
          'zip',
        );
        request.response.headers.chunkedTransferEncoding = true;
        await request.response.close();
      });
      final source = CatalogFileStorageSource(
        id: const SourceId('catalog-a'),
        displayName: 'Fixture',
        createClient: fixture.client,
        resolve: (_) => CatalogFileResource(uri: fixture.uri, name: 'a.cbz'),
      );
      addTearDown(source.dispose);
      await expectLater(
        source.openDownload(SourceLocator('resource-a')).drain<void>(),
        throwsA(_sourceError(SourceErrorKind.protocol)),
      );
      expect(gets, 0);
    },
  );

  test(
    'download pins strong revision and cancellation closes the stream',
    () async {
      final arrived = Completer<void>();
      final release = Completer<void>();
      String? match;
      final fixture = await _serve((request) async {
        request.response.headers.contentType = ContentType(
          'application',
          'zip',
        );
        request.response.headers.set('etag', '"revision-a"');
        request.response.contentLength = 1024;
        if (request.method == 'HEAD') {
          await request.response.close();
          return;
        }
        match = request.headers.value('if-match');
        request.response.add([0x50, 0x4b, 3, 4, 0, 0, 0, 0]);
        await request.response.flush();
        arrived.complete();
        await release.future;
        request.response.add(Uint8List(1016));
        await request.response.close();
      });
      final source = CatalogFileStorageSource(
        id: const SourceId('catalog-a'),
        displayName: 'Fixture',
        createClient: fixture.client,
        resolve: (_) => CatalogFileResource(uri: fixture.uri, name: 'a.cbz'),
      );
      addTearDown(source.dispose);
      final cancel = CancellationController();
      final result = source
          .openDownload(SourceLocator('resource-a'), cancellation: cancel.token)
          .drain<void>();
      final check = expectLater(
        result,
        throwsA(_sourceError(SourceErrorKind.cancelled)),
      );
      await arrived.future;
      cancel.cancel();
      await check.timeout(const Duration(seconds: 2));
      release.complete();
      expect(match, '"revision-a"');
    },
  );
}
