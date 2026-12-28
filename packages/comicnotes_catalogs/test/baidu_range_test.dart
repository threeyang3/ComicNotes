import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:comicnotes_catalogs/comicnotes_catalogs.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart'
    show EpubDocument;
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:test/test.dart';

const _tag = 'aBcDeF0123456789aBcDeF0123456789';
const _quoted = '"$_tag"';
const _bytes = [0x50, 0x4b, 3, 4, 5, 6, 7, 8];
const _stall = Duration(milliseconds: 100);
const _guard = Duration(seconds: 4);
final _file = Uri.https('account.example', '/v1/opds/file', {
  'path': 'series/第一册.cbz',
});

// Only the socket address changes. The catalog transport still sees each
// production-shaped HTTPS origin and must authorize every hop itself.
final class _Mirror extends HttpOverrides {
  _Mirror(this.port, this.onOpen);
  final int port;
  final void Function(Uri)? onOpen;

  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      _Loopback(super.createHttpClient(context), port, onOpen);
}

final class _Loopback implements HttpClient {
  _Loopback(this.inner, this.port, this.onOpen) {
    inner.findProxy = (uri) {
      expect(uri.host, '127.0.0.1', reason: 'Unexpected external request');
      return 'DIRECT';
    };
  }
  final HttpClient inner;
  final int port;
  final void Function(Uri)? onOpen;

  @override
  set maxConnectionsPerHost(int? value) => inner.maxConnectionsPerHost = value;
  @override
  set connectionTimeout(Duration? value) => inner.connectionTimeout = value;
  @override
  set idleTimeout(Duration value) => inner.idleTimeout = value;
  @override
  void close({bool force = false}) => inner.close(force: force);
  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) {
    expect(url.origin, anyOf(_file.origin, 'https://nd7.baidupcs.com'));
    onOpen?.call(url);
    return inner.openUrl(
      method,
      url.replace(scheme: 'http', host: '127.0.0.1', port: port),
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

CatalogHttpClient _client({
  bool builtin = true,
  Duration stall = _stall,
  Duration interval = const Duration(seconds: 10),
  Duration total = const Duration(seconds: 60),
}) => CatalogHttpClient(
  connection: CatalogConnection(
    id: 'fixture',
    name: 'OPDS',
    accountScope: 'fixture-account',
    uri: _file.replace(path: '/v1/opds/catalog', query: ''),
  ),
  allowTrustedBaiduRedirect: builtin,
  rangeStallDelay: stall,
  rangeBackupInterval: interval,
  totalTimeout: total,
  authorizationProvider: () => 'Bearer fixture',
);

Future<CatalogFileDataSource> _open({
  bool builtin = true,
  CatalogHttpClient? client,
  Uri? uri,
}) async {
  final file = await CatalogFileDataSource.open(
    client ?? _client(builtin: builtin),
    uri ?? _file,
    identity: 'book',
  );
  addTearDown(file.close);
  return file;
}

(CatalogFileStorageSource, SourceLocator) _storage() {
  final source = CatalogFileStorageSource(
    id: const SourceId('fixture'),
    displayName: 'OPDS',
    createClient: _client,
    resolve: (_) => CatalogFileResource(uri: _file, name: 'book.cbz'),
  );
  addTearDown(source.dispose);
  return (source, SourceLocator('book'));
}

Matcher _fails(SourceErrorKind kind) =>
    throwsA(isA<SourceException>().having((error) => error.kind, 'kind', kind));

Future<void> _serve(
  FutureOr<void> Function(HttpRequest) handleFile,
  Future<void> Function() run, {
  String? redirect = 'https://nd7.baidupcs.com/file/book',
  int redirectStatus = 302,
  Uri? fileUri,
  void Function(HttpRequest)? onOrigin,
  FutureOr<void> Function(HttpRequest)? onPage,
  void Function(Uri)? onOpen,
}) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  addTearDown(() => server.close(force: true));
  server.listen((request) async {
    final auth = request.headers.value('authorization');
    if (request.uri.path.startsWith('/v1/opds/')) {
      expect(auth, 'Bearer fixture');
      expect(
        request.uri.queryParameters['path'],
        (fileUri ?? _file).queryParameters['path'],
      );
      if (request.uri.path == '/v1/opds/page') {
        if (onPage == null) fail('Unexpected screen image request');
        await onPage(request);
      } else {
        onOrigin?.call(request);
        if (redirect != null) {
          final fresh = request.uri.queryParameters['refresh'] == '1';
          request.response.statusCode = redirectStatus;
          request.response.headers.set(
            'location',
            '$redirect?sign=${fresh ? "new" : "old"}',
          );
        } else {
          await handleFile(request);
        }
      }
    } else {
      expect(auth, isNull);
      expect(request.headers.value('cookie'), isNull);
      expect(request.headers.value('user-agent'), 'pan.baidu.com');
      await handleFile(request);
    }
    try {
      await request.response.close();
    } on IOException {
      // A cancelled read may close the socket before the server finishes.
    }
  });
  await HttpOverrides.runWithHttpOverrides(run, _Mirror(server.port, onOpen));
}

void _respond(HttpRequest request, {String? tag = _tag, int? total}) {
  final response = request.response;
  response.headers.contentType = ContentType.binary;
  if (tag != null) response.headers.set('etag', tag);
  final range = request.headers.value('range');
  if (range == null) {
    response.contentLength = _bytes.length;
    if (request.method == 'GET') response.add(_bytes);
    return;
  }
  final bounds = range.substring('bytes='.length).split('-').map(int.parse);
  response.statusCode = 206;
  response.headers.set(
    'content-range',
    'bytes ${bounds.first}-${bounds.last}/${total ?? _bytes.length}',
  );
  response.add(_bytes.sublist(bounds.first, bounds.last + 1));
}

// Keep a six-byte response open after delivering the first byte. The client
// has valid headers, but cannot complete the range without the remaining five.
Future<void> _firstByte(HttpRequest request) async {
  final response = request.response;
  response.statusCode = 206;
  response.headers.contentType = ContentType.binary;
  response.headers.set('content-range', 'bytes 1-6/8');
  response.headers.set('etag', _tag);
  response.contentLength = 6;
  response.bufferOutput = false;
  response.add([_bytes[1]]);
  await response.flush();
}

void _stallTests() {
  for (final partial in [false, true]) {
    test(
      'stalled CDN read is rescued before release (partial=$partial)',
      () async {
        final release = Completer<void>();
        var origins = 0;
        final reads = <String?>[];
        await _serve(
          (request) async {
            if (request.headers.value('if-match') == null) {
              _respond(request);
              return;
            }
            expect(request.headers.value('if-match'), _tag);
            reads.add(request.headers.value('range'));
            if (reads.length == 1) {
              if (partial) await _firstByte(request);
              await release.future;
              return;
            }
            _respond(request);
          },
          () async {
            final file = await _open();
            try {
              expect(
                await file.read(1, 6).timeout(_guard),
                _bytes.sublist(1, 7),
              );
            } finally {
              release.complete();
            }
          },
          onOrigin: (_) => origins++,
        );
        expect(origins, 1);
        expect(reads, ['bytes=1-6', 'bytes=1-6']);
      },
    );
  }

  test('two stalled ranges share one spare and a cooldown', () async {
    final release = Completer<void>();
    final spare = Completer<void>();
    final hits = <String?, int>{};
    await _serve(
      (request) async {
        final range = request.headers.value('range');
        hits[range] = (hits[range] ?? 0) + 1;
        if (range == 'bytes=5-6') {
          await Future<void>.delayed(_stall * 2);
        } else if (range != 'bytes=0-0') {
          if (hits[range] == 2 && !spare.isCompleted) spare.complete();
          await release.future;
        }
        _respond(request);
      },
      () async {
        final file = await _open();
        final both = Future.wait([file.read(1, 2), file.read(3, 2)]);
        try {
          await spare.future.timeout(_guard);
          await Future<void>.delayed(_stall * 2);
        } finally {
          release.complete();
        }
        expect(await both.timeout(_guard), [
          _bytes.sublist(1, 3),
          [4, 5],
        ]);
        expect(await file.read(5, 2), [6, 7]);
      },
    );
    expect(hits['bytes=0-0'], 1);
    expect([hits['bytes=1-2'], hits['bytes=3-4']], unorderedEquals([1, 2]));
    expect(hits['bytes=5-6'], 1);
  });

  test('continuous progress resets the stall timer', () async {
    var hits = 0;
    await _serve(
      (request) async {
        if (++hits == 1) {
          _respond(request);
          return;
        }
        await _firstByte(request);
        for (final byte in _bytes.sublist(2, 7)) {
          await Future<void>.delayed(_stall ~/ 4);
          request.response.add([byte]);
          await request.response.flush();
        }
      },
      () async {
        final file = await _open();
        expect(await file.read(1, 6), _bytes.sublist(1, 7));
      },
    );
    expect(hits, 2);
  });

  test('a spare waits for capacity without queuing a fifth socket', () async {
    final occupied = Completer<void>();
    final releaseFirst = Completer<void>();
    final releaseAll = Completer<void>();
    final spare = Completer<void>();
    var dispatched = 0;
    var received = 0;
    await _serve(
      (request) async {
        if (request.headers.value('if-match') != null) {
          received++;
          if (received == 4) occupied.complete();
          if (received == 5) spare.complete();
          await (received == 1 ? releaseFirst : releaseAll).future;
        }
        _respond(request);
      },
      () async {
        final file = await _open();
        dispatched = 0;
        final waiting = Future.wait([
          for (var i = 1; i <= 4; i++) file.read(i, 1),
        ]);
        try {
          await occupied.future.timeout(_guard);
          await Future<void>.delayed(_stall * 2);
          expect(dispatched, 4);
          releaseFirst.complete();
          await spare.future.timeout(_guard);
          expect(dispatched, 5);
        } finally {
          if (!releaseFirst.isCompleted) releaseFirst.complete();
          releaseAll.complete();
        }
        final data = await waiting.timeout(_guard);
        expect(data.expand((part) => part), _bytes.sublist(1, 5));
      },
      onOpen: (_) => dispatched++,
    );
  });

  for (final duringCooldown in [false, true]) {
    test(
      'another silent range gets a later slot (cooldown=$duringCooldown)',
      () async {
        const interval = Duration(milliseconds: 350);
        final release = Completer<void>();
        final hits = <String, int>{};
        final started = <Duration>[];
        final watch = Stopwatch()..start();
        await _serve(
          (request) async {
            final range = request.headers.value('range')!;
            if (range != 'bytes=0-0') {
              expect(request.headers.value('if-match'), _tag);
              hits[range] = (hits[range] ?? 0) + 1;
              if (hits[range] == 1) {
                await release.future;
                return;
              }
              started.add(watch.elapsed);
            }
            _respond(request);
          },
          () async {
            final file = await _open(client: _client(interval: interval));
            try {
              final first = file.read(1, 2).timeout(_guard);
              if (duringCooldown) await first;
              final data = await Future.wait([
                first,
                file.read(3, 2),
              ]).timeout(_guard);
              expect(data, [_bytes.sublist(1, 3), _bytes.sublist(3, 5)]);
            } finally {
              release.complete();
            }
          },
        );
        expect(hits, {'bytes=1-2': 2, 'bytes=3-4': 2});
        expect(started, hasLength(2));
        expect(
          started.last - started.first,
          greaterThanOrEqualTo(interval - const Duration(milliseconds: 50)),
        );
      },
    );
  }

  // Spreading healthy requests across additional CDN sockets slowed down
  // real archive reads. Keep each contiguous cache miss on one connection.
  for (final count in [768 * 1024, 1792 * 1024, 2 * 1024 * 1024]) {
    test('a healthy $count byte range remains one request', () async {
      const start = 17;
      final total = start + count + 29;
      final hits = <String>[];
      await _serve(
        (request) {
          final range = request.headers.value('range')!;
          if (range == 'bytes=0-0') {
            _respond(request, total: total);
            return;
          }
          expect(request.headers.value('if-match'), _tag);
          hits.add(range);
          final response = request.response;
          response.statusCode = 206;
          response.headers.contentType = ContentType.binary;
          response.headers.set('etag', _tag);
          response.headers.set(
            'content-range',
            'bytes $start-${start + count - 1}/$total',
          );
          response.contentLength = count;
          response.add(
            Uint8List(count)
              ..[0] = 1
              ..[count - 1] = 2,
          );
        },
        () async {
          final file = await _open(client: _client(stall: _guard));
          final bytes = await file.read(start, count).timeout(_guard);
          expect(bytes.length, count);
          expect(bytes.first, 1);
          expect(bytes.last, 2);
        },
      );
      expect(hits, ['bytes=$start-${start + count - 1}']);
    });
  }

  test('primary and spare share one total deadline and both close', () async {
    const stall = Duration(milliseconds: 200);
    const total = Duration(milliseconds: 300);
    final sockets = <Socket>[];
    final drained = Completer<void>();
    var closed = 0;
    // This timer would fire only if the spare restarted the total budget.
    Timer? marker;
    await _serve(
      (request) async {
        if (request.headers.value('if-match') == null) {
          _respond(request);
          return;
        }
        final socket = await request.response.detachSocket(writeHeaders: false);
        sockets.add(socket);
        if (sockets.length == 2) marker = Timer(stall, () {});
        try {
          await socket.drain<void>();
        } on SocketException {
          // The client may reset the connection instead of closing normally.
        } finally {
          if (++closed == 2) drained.complete();
        }
      },
      () async {
        final file = await _open(
          client: _client(stall: stall, total: total),
        );
        try {
          await expectLater(
            file.read(1, 2).timeout(_guard),
            _fails(SourceErrorKind.timeout),
          );
          expect(sockets, hasLength(2));
          expect(marker?.isActive, isTrue);
          await drained.future.timeout(_guard);
        } finally {
          marker?.cancel();
          for (final socket in sockets) {
            socket.destroy();
          }
        }
      },
    );
  });

  for (final failure in [
    const SocketException('spare unavailable'),
    const HttpException('Connection closed before full header was received'),
  ]) {
    test(
      'original remains usable after spare ${failure.runtimeType}',
      () async {
        var opens = 0;
        final spare = Completer<void>();
        await _serve(
          (request) async {
            if (request.headers.value('if-match') != null) {
              await spare.future;
              await Future<void>.delayed(Duration.zero);
            }
            _respond(request);
          },
          () async {
            final file = await _open();
            expect(await file.read(1, 2).timeout(_guard), _bytes.sublist(1, 3));
          },
          onOpen: (uri) {
            if (uri.host == 'nd7.baidupcs.com' && ++opens == 3) {
              spare.complete();
              throw failure;
            }
          },
        );
        expect(opens, 3);
      },
    );
  }

  for (final status in [403, 404, 410]) {
    test(
      'spare $status lets only the original refresh the stale URL',
      () async {
        final links = <String?>[];
        final refreshes = <String?>[];
        final spare = Completer<void>();
        await _serve(
          (request) async {
            final sign = request.uri.queryParameters['sign'];
            links.add(sign);
            if (links.length == 1) {
              _respond(request);
              return;
            }
            expect(request.headers.value('if-match'), _tag);
            expect(request.headers.value('range'), 'bytes=1-2');
            if (sign == 'new') {
              _respond(request);
            } else if (links.length == 2) {
              await spare.future;
              request.response.statusCode = status;
            } else {
              request.response.statusCode = status;
              await request.response.close();
              spare.complete();
            }
          },
          () async {
            final file = await _open();
            expect(await file.read(1, 2).timeout(_guard), _bytes.sublist(1, 3));
          },
          onOrigin: (r) => refreshes.add(r.uri.queryParameters['refresh']),
        );
        expect(links, ['old', 'old', 'old', 'new']);
        expect(refreshes, [null, '1']);
      },
    );
  }

  for (final staleSpare in [false, true]) {
    test(
      'a temporary CDN failure preserves the spare (stale=$staleSpare)',
      () async {
        final spare = Completer<void>();
        final primaryClosed = Completer<void>();
        var attempts = 0;
        await _serve(
          (request) async {
            if (request.headers.value('if-match') == null) {
              _respond(request);
              return;
            }
            expect(request.headers.value('if-match'), _tag);
            expect(request.headers.value('range'), 'bytes=1-2');
            if (++attempts == 1) {
              await spare.future;
              request.response.statusCode = 502;
              await request.response.close();
              primaryClosed.complete();
            } else {
              spare.complete();
              await primaryClosed.future;
              await Future<void>.delayed(const Duration(milliseconds: 20));
              if (staleSpare) {
                request.response.statusCode = 403;
              } else {
                _respond(request);
              }
            }
          },
          () async {
            final file = await _open();
            final read = file.read(1, 2).timeout(_guard);
            if (staleSpare) {
              await expectLater(read, _fails(SourceErrorKind.unavailable));
            } else {
              expect(await read, _bytes.sublist(1, 3));
            }
          },
        );
        expect(attempts, 2);
      },
    );
  }

  for (final partial in [false, true]) {
    test(
      'a broken primary does not abort a valid spare (partial=$partial)',
      () async {
        var attempts = 0;
        final spare = Completer<void>();
        final closed = Completer<void>();
        await _serve(
          (request) async {
            if (request.headers.value('if-match') == null) {
              _respond(request);
              return;
            }
            if (++attempts == 1) {
              final socket = await request.response.detachSocket(
                writeHeaders: false,
              );
              try {
                if (partial) {
                  socket.write(
                    'HTTP/1.1 206 Partial Content\r\n'
                    'ETag: $_tag\r\nContent-Range: bytes 1-2/8\r\n'
                    'Content-Length: 2\r\n\r\nx',
                  );
                  await socket.flush();
                }
                await spare.future;
              } finally {
                socket.destroy();
                closed.complete();
              }
            } else {
              spare.complete();
              await closed.future;
              await Future<void>.delayed(const Duration(milliseconds: 20));
              _respond(request);
            }
          },
          () async {
            final file = await _open();
            expect(await file.read(1, 2).timeout(_guard), _bytes.sublist(1, 3));
          },
        );
        expect(attempts, 2);
      },
    );
  }

  for (final (originalFails, status, kind) in [
    (true, 412, SourceErrorKind.integrity),
    (false, 206, SourceErrorKind.integrity),
    (false, 429, SourceErrorKind.unavailable),
    (true, 429, SourceErrorKind.unavailable),
    (true, 401, SourceErrorKind.unauthorized),
  ]) {
    test('$kind ends both requests (original=$originalFails)', () async {
      final release = Completer<void>();
      final spare = Completer<void>();
      var attempts = 0;
      await _serve(
        (request) async {
          if (request.headers.value('if-match') == null) {
            _respond(request);
            return;
          }
          final original = ++attempts == 1;
          if (!original) spare.complete();
          if (original != originalFails) {
            await release.future;
          } else if (status == 206) {
            _respond(request, tag: _tag.toLowerCase());
          } else {
            await spare.future;
            request.response.statusCode = status;
          }
        },
        () async {
          final file = await _open();
          try {
            await expectLater(file.read(1, 2).timeout(_guard), _fails(kind));
          } finally {
            release.complete();
          }
        },
      );
      expect(attempts, 2);
    });
  }

  for (final cancelAfterSpare in [false, true]) {
    test('cancel clears pending work (afterSpare=$cancelAfterSpare)', () async {
      final release = Completer<void>();
      final cancel = CancellationController();
      var attempts = 0;
      final expected = cancelAfterSpare ? 2 : 1;
      await _serve(
        (request) async {
          if (request.headers.value('if-match') == null) {
            _respond(request);
            return;
          }
          if (++attempts == expected) cancel.cancel();
          await release.future;
        },
        () async {
          final file = await _open();
          try {
            await expectLater(
              file
                  .readCancellable(1, 2, cancellation: cancel.token)
                  .timeout(_guard),
              _fails(SourceErrorKind.cancelled),
            );
            await Future<void>.delayed(_stall * 2);
          } finally {
            release.complete();
          }
        },
      );
      expect(attempts, expected);
    });
  }

  test('a range above 2 MiB never doubles its transfer budget', () async {
    const large = 2 * 1024 * 1024 + 1;
    var reads = 0;
    await _serve(
      (request) async {
        final response = request.response;
        if (request.headers.value('range') == 'bytes=0-0') {
          _respond(request, total: large);
          return;
        }
        reads++;
        expect(request.headers.value('range'), 'bytes=0-${large - 1}');
        await Future<void>.delayed(_stall * 2);
        response.statusCode = 412;
      },
      () async {
        final file = await _open();
        await expectLater(
          file.read(0, large),
          _fails(SourceErrorKind.integrity),
        );
      },
    );
    expect(reads, 1);
  });

  test('no spare for a probe, a full download, or ordinary OPDS', () async {
    final cdn = <String>[];
    await _serve(
      (request) async {
        cdn.add('${request.method} ${request.headers.value('range')}');
        await Future<void>.delayed(_stall * 2);
        _respond(request);
      },
      () async {
        await _open();
        final (source, locator) = _storage();
        expect(
          await source.openDownload(locator).expand((b) => b).toList(),
          _bytes,
        );
      },
    );
    expect(cdn, ['GET bytes=0-0', 'HEAD null', 'GET null']);
    var ordinary = 0;
    await _serve(
      (request) async {
        ordinary++;
        await Future<void>.delayed(_stall * 2);
        _respond(request, tag: _quoted);
      },
      () async {
        final file = await _open(builtin: false);
        expect(await file.read(1, 2), _bytes.sublist(1, 3));
      },
      redirect: null,
    );
    expect(ordinary, 2);
  });
}

void main() {
  group('screen entries', _screenTests);
  for (final (tag, builtin, alignment) in [
    (_tag, true, 32 * 1024),
    (_quoted, true, 256 * 1024),
    (_quoted, false, 256 * 1024),
  ]) {
    test('meter and alignment for $tag (CDN=$builtin)', () async {
      const count = 128 * 1024;
      final midway = Completer<void>();
      final release = Completer<void>();
      await _serve(
        (request) async {
          if (request.headers.value('range') == 'bytes=0-0') {
            _respond(request, tag: tag, total: count);
            return;
          }
          expect(request.headers.value('range'), 'bytes=0-${count - 1}');
          expect(request.headers.value('if-match'), tag);
          final response = request.response;
          response.statusCode = 206;
          response.headers.contentType = ContentType.binary;
          response.headers.set('etag', tag);
          response.headers.set('content-range', 'bytes 0-${count - 1}/$count');
          response.contentLength = count;
          response.bufferOutput = false;
          response.add(Uint8List(count ~/ 2));
          await response.flush();
          midway.complete();
          await release.future;
          response.add(Uint8List(count ~/ 2));
        },
        () async {
          final file = await _open(
            client: _client(builtin: builtin, stall: _guard),
          );
          expect(file.preferredBlockSize, alignment);
          expect(file.recentBytesPerSecond, isNull);
          final read = file.read(0, count);
          try {
            await midway.future.timeout(_guard);
            await Future<void>.delayed(const Duration(milliseconds: 550));
            expect(file.recentBytesPerSecond, inInclusiveRange(1, count));
          } finally {
            release.complete();
          }
          expect(await read.timeout(_guard), hasLength(count));
          expect(file.recentBytesPerSecond, isPositive);
          await file.close();
          expect(file.recentBytesPerSecond, isNull);
        },
        redirect: builtin ? 'https://nd7.baidupcs.com/file/book' : null,
      );
    });
  }

  group('slow ranges', _stallTests);
  for (final tag in [_tag, _quoted]) {
    test(
      'CDN receives exact If-Match, only standard tags allow reuse ($tag)',
      () async {
        final reads = <(String?, String?)>[];
        await _serve(
          (request) {
            reads.add((
              request.headers.value('range'),
              request.headers.value('if-match'),
            ));
            _respond(request, tag: tag);
          },
          () async {
            final file = await _open();
            expect(
              await file.initialContentRevision(),
              tag == _tag ? null : tag,
            );
            expect(await file.contentRevision(), tag);
            expect(await file.read(3, 2), [4, 5]);
            expect(await file.read(5, 3), [6, 7, 8]);
          },
        );
        expect(reads, [
          ('bytes=0-0', null),
          ('bytes=3-4', tag),
          ('bytes=5-7', tag),
        ]);
      },
    );

    test('changing only tag quoting invalidates a range read ($tag)', () async {
      var hits = 0;
      await _serve(
        (request) {
          hits++;
          final next = tag == _tag ? _quoted : _tag;
          _respond(request, tag: hits == 1 ? tag : next);
        },
        () async {
          final file = await _open();
          await expectLater(file.read(1, 2), _fails(SourceErrorKind.integrity));
        },
      );
      expect(hits, 2);
    });
  }

  test('bare tags from the account origin never qualify', () async {
    await _serve(_respond, () async {
      for (final builtin in [false, true]) {
        await expectLater(
          _open(builtin: builtin),
          _fails(SourceErrorKind.rangeUnsupported),
        );
      }
    }, redirect: null);
  });

  test(
    'only the opted-in file endpoint can redirect to the trusted CDN',
    () async {
      const cdn = 'https://nd7.baidupcs.com/file/book';
      for (final (builtin, uri, redirect) in [
        (false, _file, cdn),
        (true, _file.replace(path: '/v1/opds/catalog'), cdn),
        (true, _file, 'https://nd7.baidupcs.com.example/file/book'),
        (true, _file, 'http://nd7.baidupcs.com/file/book'),
      ]) {
        await _serve((_) => fail('Unexpected CDN request'), () async {
          final client = _client(builtin: builtin);
          addTearDown(client.dispose);
          await expectLater(
            client.get(uri),
            throwsA(
              isA<CatalogException>().having(
                (error) => error.kind,
                'kind',
                CatalogErrorKind.unsafeUrl,
              ),
            ),
          );
        }, redirect: redirect);
      }
    },
  );

  test('CDN cannot bounce requests back to the authenticated origin', () async {
    var hits = 0;
    await _serve(
      (request) {
        hits++;
        request.response.statusCode = 302;
        request.response.headers.set('location', _file.toString());
      },
      () async {
        await expectLater(_open(), _fails(SourceErrorKind.protocol));
      },
    );
    expect(hits, 1);
  });

  test('fresh URL still forbidden stops after one refresh', () async {
    final links = <String?>[];
    await _serve(
      (request) {
        links.add(request.uri.queryParameters['sign']);
        request.response.statusCode = 403;
      },
      () async {
        await expectLater(_open(), _fails(SourceErrorKind.forbidden));
      },
    );
    expect(links, ['old', 'new']);
  });

  test(
    'missing, weak, malformed or multiple CDN tags cannot start a read',
    () async {
      for (final tag in [
        null,
        'W/"$_tag"',
        '$_tag, $_tag',
        '${_tag}0',
        'x${_tag.substring(1)}',
      ]) {
        await _serve((request) => _respond(request, tag: tag), () async {
          await expectLater(_open(), _fails(SourceErrorKind.rangeUnsupported));
        });
      }
    },
  );

  test('a weak or missing CDN HEAD tag blocks the offline GET', () async {
    for (final tag in [null, 'W/$_quoted']) {
      final methods = <String>[];
      await _serve(
        (request) {
          methods.add(request.method);
          _respond(request, tag: tag);
        },
        () async {
          final (source, locator) = _storage();
          await expectLater(
            source.openDownload(locator).drain<void>(),
            _fails(SourceErrorKind.integrity),
          );
        },
      );
      expect(methods, ['HEAD']);
    }
  });

  test('matching bare tag cannot override the range or size checks', () async {
    for (final (status, range, kind) in [
      (200, null, SourceErrorKind.rangeUnsupported),
      (206, 'bytes 1-2/9', SourceErrorKind.integrity),
      (206, 'bytes 2-3/8', SourceErrorKind.integrity),
      (416, null, SourceErrorKind.integrity),
    ]) {
      var hits = 0;
      await _serve(
        (request) {
          if (++hits == 1) return _respond(request);
          expect(request.headers.value('if-match'), _tag);
          final response = request.response;
          response.statusCode = status;
          response.headers.contentType = ContentType.binary;
          response.headers.set('etag', _tag);
          if (range != null) response.headers.set('content-range', range);
          response.add(status == 200 ? _bytes : _bytes.sublist(1, 3));
        },
        () async {
          final file = await _open();
          await expectLater(file.read(1, 2), _fails(kind));
        },
      );
      expect(hits, 2);
    }
  });

  for (final offline in [false, true]) {
    test(
      'CDN 412 fails without retrying or refreshing (offline=$offline)',
      () async {
        final matches = <String?>[];
        final origin = <String>[];
        await _serve(
          (request) {
            matches.add(request.headers.value('if-match'));
            if (matches.length == 1) return _respond(request);
            request.response.statusCode = 412;
          },
          () async {
            if (offline) {
              final (source, locator) = _storage();
              await expectLater(
                source.openDownload(locator).drain<void>(),
                _fails(SourceErrorKind.integrity),
              );
            } else {
              final file = await _open();
              await expectLater(
                file.read(1, 2),
                _fails(SourceErrorKind.integrity),
              );
            }
          },
          onOrigin: (request) => origin.add(request.method),
        );
        expect(matches, [null, _tag]);
        expect(origin, offline ? ['HEAD', 'GET'] : ['GET']);
      },
    );
  }

  for (final changed in [false, true]) {
    test(
      'expired CDN URL refreshes once and checks version (changed=$changed)',
      () async {
        final links = <String?>[];
        final origin = <(String?, String?, String?)>[];
        await _serve(
          (request) {
            final link = request.uri.queryParameters['sign'];
            links.add(link);
            if (links.length == 1) return _respond(request);
            expect(request.headers.value('if-match'), _tag);
            expect(request.headers.value('range'), 'bytes=1-2');
            if (link == 'old') {
              request.response.statusCode = 403;
              return;
            }
            _respond(request, tag: changed ? _tag.toLowerCase() : _tag);
          },
          () async {
            final file = await _open();
            if (changed) {
              await expectLater(
                file.read(1, 2),
                _fails(SourceErrorKind.integrity),
              );
            } else {
              expect(await file.read(1, 2), [0x4b, 3]);
            }
          },
          onOrigin: (request) => origin.add((
            request.uri.queryParameters['refresh'],
            request.headers.value('range'),
            request.headers.value('if-match'),
          )),
        );
        expect(origin, [
          (null, 'bytes=0-0', null),
          ('1', 'bytes=1-2', _quoted),
        ]);
        expect(links, ['old', 'old', 'new']);
      },
    );
  }

  for (final (headTag, getTag) in [
    (_tag, _tag),
    (_quoted, _quoted),
    (_tag, _tag.toLowerCase()),
    (_tag, null),
    (_tag, 'W/$_quoted'),
    (_tag, _quoted),
    (_quoted, _tag),
  ]) {
    test(
      'offline GET checks the exact HEAD tag ($headTag -> $getTag)',
      () async {
        final methods = <String>[];
        await _serve(
          (request) {
            methods.add(request.method);
            expect(request.headers.value('range'), isNull);
            if (request.method == 'HEAD') {
              return _respond(request, tag: headTag);
            }
            expect(request.headers.value('if-match'), headTag);
            _respond(request, tag: getTag);
          },
          () async {
            final (source, locator) = _storage();
            expect((await source.stat(locator)).revision, headTag);
            final bytes = <int>[];
            final download = source.openDownload(locator).forEach(bytes.addAll);
            if (getTag != headTag) {
              await expectLater(download, _fails(SourceErrorKind.integrity));
              expect(bytes, isEmpty);
            } else {
              await download;
              expect(bytes, _bytes);
            }
          },
          onOrigin: (request) {
            if (request.method == 'GET') {
              expect(request.headers.value('if-match'), _quoted);
            }
          },
        );
        expect(methods, ['HEAD', 'GET']);
      },
    );
  }
}

// One-pixel PNG and grayscale baseline JPEG. The production image header
// parser validates the same bytes as it would receive from the renderer.
final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aGd8AAAAASUVORK5CYII=',
);
final _jpeg = base64Decode(
  '/9j/2wBDAAEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQH/wAALCAABAAEBAREA/8QAJgABAAAAAAAAAAAAAAAAAAAAABABAAAAAAAAAAAAAAAAAAAAAP/aAAgBAQAAPwA//9k=',
);

SourcePageLocator _entry({
  int order = 17,
  int size = 56789,
  int crc = 0xffffffff,
}) => SourcePageLocator(
  entryName: 'private/cover.png',
  entryOccurrence: 2,
  archiveOrder: order,
  uncompressedSize: size,
  crc32: crc,
);

void _advertise(HttpRequest request) =>
    request.response.headers.set('X-Manjian-Page-Widths', '800,1024');

void _image(
  HttpRequest request, {
  String? tag = _tag,
  String type = 'image/png',
  Uint8List? data,
  bool chunked = false,
}) {
  final bytes = data ?? _png;
  final response = request.response;
  if (tag != null) response.headers.set('etag', tag);
  response.headers.set('content-type', type);
  if (!chunked) response.contentLength = bytes.length;
  response.add(bytes);
}

Future<void> _serveScreens(
  FutureOr<void> Function(HttpRequest) onPage,
  Future<void> Function(CatalogFileDataSource) run, {
  String tag = _tag,
}) => _serve(
  (request) {
    // A screen read alone can only visit the CDN to open the file handle.
    expect(request.headers.value('range'), 'bytes=0-0');
    _respond(request, tag: tag, total: 1234567);
  },
  () async {
    final file = await _open();
    expect(file.archiveScreenSource, same(file));
    await run(file);
  },
  onOrigin: _advertise,
  onPage: (request) {
    expect(request.method, 'GET');
    expect(request.headers.value('if-match'), tag);
    expect(request.headers.value('accept-encoding'), 'identity');
    expect(request.headers.value('range'), isNull);
    expect(request.headers.value('cookie'), isNull);
    return onPage(request);
  },
);

void _screenTests() {
  test('image EPUB sends central-directory indices in spine order', () async {
    final uri = _file.replace(queryParameters: {'path': 'series/第一册.EPUB'});
    final archive = Archive()
      ..addFile(ArchiveFile.string('mimetype', 'application/epub+zip'))
      ..addFile(
        ArchiveFile.string(
          'META-INF/container.xml',
          '<container><rootfiles><rootfile full-path="book.opf"/></rootfiles></container>',
        ),
      )
      ..addFile(ArchiveFile.bytes('second.png', _png))
      ..addFile(
        ArchiveFile.string('book.opf', '''
        <package><manifest>
          <item id="p1" href="first.jpg" media-type="image/jpeg"/>
          <item id="p2" href="second.png" media-type="image/png"/>
        </manifest><spine><itemref idref="p1"/><itemref idref="p2"/></spine></package>
      '''),
      )
      ..addFile(ArchiveFile.bytes('first.jpg', _jpeg));
    final bytes = ZipEncoder().encode(archive);
    final pages = <String>[];
    await _serve(
      (request) {
        final range = request.headers.value('range')!;
        final bounds = range
            .substring('bytes='.length)
            .split('-')
            .map(int.parse);
        request.response
          ..statusCode = 206
          ..headers.contentType = ContentType.binary
          ..headers.set('etag', _tag)
          ..headers.set(
            'content-range',
            'bytes ${bounds.first}-${bounds.last}/${bytes.length}',
          )
          ..add(bytes.sublist(bounds.first, bounds.last + 1));
      },
      () async {
        final file = await _open(uri: uri);
        final document = await EpubDocument.openSource(
          CachedRandomAccessDataSource(file),
          id: const DocumentId('image-epub'),
        );
        addTearDown(document.close);
        final first = document.pages.first.locator;
        final second = document.pages.last.locator;
        expect([first.archiveOrder, second.archiveOrder], [4, 2]);
        expect(file.archiveScreenSource, same(file));
        expect(await file.readScreenEntryWithHint(first, 800, second), _png);
        expect(await file.readScreenEntry(second, 800), isNull);
        // Renders are display-only. Both original entries remain available.
        expect(await document.readPage(0), _jpeg);
        expect(await document.readPage(1), _png);
      },
      fileUri: uri,
      onOrigin: _advertise,
      onPage: (request) {
        final params = request.uri.queryParameters;
        pages.add(params['entry']!);
        expect(request.headers.value('if-match'), _tag);
        if (pages.length == 1) {
          expect(params['size'], '${_jpeg.length}');
          expect(params['crc'], '${getCrc32(_jpeg)}');
          expect(
            request.headers.value('x-manjian-next-entry'),
            '2,${_png.length},${getCrc32(_png)}',
          );
          _image(request);
        } else {
          request.response.statusCode = 415;
        }
      },
    );
    expect(pages, ['4', '2']);
  });

  test(
    'a hint uses the next reading locator, not the next ZIP index',
    () async {
      final hints = <String?>[];
      await _serveScreens(
        (request) {
          hints.add(request.headers.value('x-manjian-next-entry'));
          expect(request.uri.queryParameters['entry'], '17');
          expect(request.uri.queryParameters.length, 6);
          _image(request);
        },
        (file) async {
          for (final next in [
            _entry(order: 135, size: 2097152, crc: 0),
            _entry(order: 0, size: 1),
            _entry(),
            _entry(order: 65535),
            _entry(order: 1, size: 0),
            _entry(order: 1, size: 2097153),
            _entry(order: 1, crc: -1),
          ]) {
            expect(
              await file.readScreenEntryWithHint(_entry(), 800, next),
              _png,
            );
          }
          expect(await file.readScreenEntry(_entry(), 800), _png);
        },
      );
      expect(hints, [
        '135,2097152,0',
        '0,1,4294967295',
        ...List.filled(6, null),
      ]);
    },
  );

  test('cancelled hint starts neither a page nor another file range', () async {
    await _serveScreens((_) => fail('unexpected screen request'), (file) async {
      final cancellation = CancellationController()..cancel();
      await expectLater(
        file.readScreenEntryWithHint(
          _entry(),
          1024,
          _entry(order: 18),
          cancellation: cancellation.token,
        ),
        _fails(SourceErrorKind.cancelled),
      );
      expect(file.screenTransferBytesPerSecond, isNull);
    });
  });
  for (final (tag, width, type, data) in [
    (_tag, 800, 'image/png', _png),
    (_quoted, 1024, 'image/jpeg', _jpeg),
  ]) {
    test(
      'requests pinned $type at $width without leaking entry names',
      () async {
        var pages = 0;
        await _serveScreens(
          (request) {
            pages++;
            expect(request.uri.queryParametersAll, {
              'path': ['series/第一册.cbz'],
              'entry': ['17'],
              'width': ['$width'],
              'size': ['56789'],
              'length': ['1234567'],
              'crc': ['4294967295'],
            });
            _image(request, tag: tag, type: type, data: data);
          },
          (file) async {
            expect(await file.readScreenEntry(_entry(), width), data);
            expect(await file.contentRevision(), tag);
          },
          tag: tag,
        );
        expect(pages, 1);
      },
    );
  }

  for (final (name, path, status, widths, builtin) in [
    ('missing advertisement', 'book.cbz', 302, null, true),
    ('partial advertisement', 'book.cbz', 302, '800', true),
    ('unexpected width', 'book.cbz', 302, '800,1024,2048', true),
    ('untrusted redirect status', 'book.cbz', 307, '800,1024', true),
    ('EPUB without renderer', 'book.epub', 302, null, true),
    ('ordinary EPUB', 'book.epub', 206, '800,1024', false),
    ('PDF', 'book.pdf', 302, '800,1024', true),
    ('ordinary source', 'book.cbz', 206, '800,1024', false),
    ('direct origin', 'book.cbz', 206, '800,1024', true),
  ]) {
    test('$name keeps original ranges even with an advertised CDN', () async {
      final uri = _file.replace(queryParameters: {'path': path});
      await _serve(
        (request) {
          // An untrusted file response cannot opt a reader into the protocol.
          _advertise(request);
          _respond(request, tag: _quoted);
        },
        () async {
          final file = await _open(uri: uri, builtin: builtin);
          expect(file.archiveScreenSource, isNull);
          expect(await file.readScreenEntry(_entry(), 800), isNull);
          expect(await file.read(1, 2), _bytes.sublist(1, 3));
        },
        redirect: status == 206 ? null : 'https://nd7.baidupcs.com/file/book',
        redirectStatus: status,
        fileUri: uri,
        onOrigin: (request) {
          if (widths != null) {
            request.response.headers.set('X-Manjian-Page-Widths', widths);
          }
        },
      );
    });
  }

  test('unsupported targets never reach the renderer', () async {
    await _serveScreens((_) => fail('unexpected request'), (file) async {
      const remote = SourcePageLocator.remote(
        resourceId: 'book',
        contentVersion: '1',
        pageIndex: 1,
      );
      for (final locator in [
        remote,
        _entry(order: -1),
        _entry(order: 65535),
        _entry(size: 0),
        _entry(size: 32 * 1024 * 1024 + 1),
        _entry(crc: -1),
        _entry(crc: 0x100000000),
      ]) {
        expect(await file.readScreenEntry(locator, 800), isNull);
      }
      for (final width in [0, 799, 801, 2048]) {
        expect(await file.readScreenEntry(_entry(), width), isNull);
      }
    });
  });

  test(
    'a long encoded path still permits version-pinned original reads',
    () async {
      final uri = _file.replace(queryParameters: {'path': '${'卷' * 900}.cbz'});
      expect(uri.toString().length, lessThanOrEqualTo(8192));
      await _serve(
        (r) => _respond(r),
        () async {
          final file = await _open(uri: uri);
          expect(await file.readScreenEntry(_entry(), 800), isNull);
          expect(await file.read(1, 2), _bytes.sublist(1, 3));
        },
        fileUri: uri,
        onOrigin: _advertise,
      );
    },
  );

  for (final (status, kind) in [
    (401, SourceErrorKind.unauthorized),
    (403, SourceErrorKind.forbidden),
    (404, SourceErrorKind.notFound),
    (412, SourceErrorKind.integrity),
    (429, SourceErrorKind.unavailable),
  ]) {
    test('status $status cannot fall back to the original', () async {
      var hits = 0;
      await _serveScreens(
        (request) {
          hits++;
          request.response.statusCode = status;
        },
        (file) async {
          await expectLater(file.readScreenEntry(_entry(), 800), _fails(kind));
        },
      );
      expect(hits, 1);
    });
  }

  for (final location in [
    _file.toString(),
    'https://nd7.baidupcs.com/file/book',
  ]) {
    test('rejects page redirects even to a file endpoint $location', () async {
      await _serveScreens(
        (request) {
          request.response.statusCode = 302;
          request.response.headers.set('location', location);
        },
        (file) async {
          await expectLater(
            file.readScreenEntry(_entry(), 800),
            _fails(SourceErrorKind.protocol),
          );
        },
      );
    });
  }

  for (final tag in [null, _quoted, _tag.toLowerCase()]) {
    test('renderer revision $tag does not match a bare tag', () async {
      await _serveScreens((request) => _image(request, tag: tag), (file) async {
        await expectLater(
          file.readScreenEntry(_entry(), 800),
          _fails(SourceErrorKind.integrity),
        );
      });
    });
  }

  final tooWide = Uint8List.fromList(_png);
  ByteData.sublistView(tooWide).setUint32(16, 801);
  for (final (issue, respond) in <(String, void Function(HttpRequest))>[
    ('too wide', (r) => _image(r, data: tooWide)),
    ('type mismatch', (r) => _image(r, type: 'image/jpeg')),
    ('HTML', (r) => _image(r, type: 'text/html')),
    ('damaged image', (r) => _image(r, data: Uint8List(20))),
    ('no explicit length', (r) => _image(r, chunked: true)),
    (
      'unexpected range',
      (r) {
        r.response.headers.set('content-range', 'bytes 0-67/68');
        _image(r);
      },
    ),
  ]) {
    test('$issue cannot be treated as a screen image', () async {
      await _serveScreens(respond, (file) async {
        await expectLater(
          file.readScreenEntry(_entry(), 800),
          _fails(SourceErrorKind.protocol),
        );
      });
    });
  }

  for (final status in [413, 415]) {
    test('renderer status $status skips only the affected entry', () async {
      var hits = 0;
      await _serveScreens(
        (request) {
          if (++hits == 1) {
            request.response.statusCode = status;
          } else {
            _image(request);
          }
        },
        (file) async {
          expect(await file.readScreenEntry(_entry(), 800), isNull);
          expect(await file.readScreenEntry(_entry(order: 18), 800), _png);
        },
      );
      expect(hits, 2);
    });
  }

  for (final status in [502, 503, 504]) {
    test('renderer status $status backs off only the current book', () async {
      var hits = 0;
      await _serve(
        (request) {
          if (request.headers.value('range') != 'bytes=0-0') {
            expect(request.headers.value('if-match'), _tag);
          }
          _respond(request);
        },
        () async {
          final file = await _open();
          expect(await file.readScreenEntry(_entry(), 800), isNull);
          expect(await file.readScreenEntry(_entry(order: 18), 1024), isNull);
          expect(hits, 1);
          expect(await file.read(1, 2), _bytes.sublist(1, 3));
          final next = await _open();
          expect(await next.readScreenEntry(_entry(), 1024), _png);
        },
        onOrigin: _advertise,
        onPage: (request) {
          if (++hits == 1) {
            request.response.statusCode = status;
          } else {
            _image(request);
          }
        },
      );
      expect(hits, 2);
    });
  }

  for (final owner in [false, true]) {
    test(
      'cancelling a pending page does not trigger fallback (close=$owner)',
      () async {
        final started = Completer<void>();
        final release = Completer<void>();
        final cancel = CancellationController();
        var hits = 0;
        await _serveScreens(
          (request) async {
            if (++hits == 1) {
              started.complete();
              await release.future;
            }
            _image(request);
          },
          (file) async {
            final result = expectLater(
              file.readScreenEntry(_entry(), 800, cancellation: cancel.token),
              _fails(SourceErrorKind.cancelled),
            );
            try {
              await started.future.timeout(_guard);
              if (owner) {
                await file.close();
              } else {
                cancel.cancel();
              }
              await result.timeout(_guard);
            } finally {
              release.complete();
            }
            if (!owner) {
              expect(await file.readScreenEntry(_entry(), 800), _png);
            }
          },
        );
        expect(hits, owner ? 1 : 2);
      },
    );
  }
}
