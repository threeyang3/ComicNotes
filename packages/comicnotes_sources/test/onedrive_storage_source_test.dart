import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_sources/src/cancellation.dart';
import 'package:comicnotes_sources/src/onedrive_storage_source.dart';
import 'package:comicnotes_sources/src/random_access_data_source.dart';
import 'package:comicnotes_sources/src/source_exception.dart';
import 'package:comicnotes_sources/src/storage_source.dart';
import 'package:test/test.dart';

void main() {
  const drive = 'b!my-drive';
  const rootPath = '/v1.0/drives/$drive/root/children';
  const folderPath = '/v1.0/drives/$drive/items/folder/children';
  const itemPath = '/v1.0/drives/$drive/items/volume';
  late HttpServer server;
  late OneDriveStorageSource source;
  late List<({String path, String? authorization, String? range})> requests;
  late List<bool> refreshes;
  late void Function(HttpRequest) respond;

  setUp(() async {
    requests = [];
    refreshes = [];
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) {
      requests.add((
        path: request.uri.path,
        authorization: request.headers.value('authorization'),
        range: request.headers.value('range'),
      ));
      respond(request);
    });
    source = OneDriveStorageSource(
      id: const SourceId('onedrive/test'),
      driveId: drive,
      accessToken: ({required forceRefresh, cancellation}) async {
        refreshes.add(forceRefresh);
        return forceRefresh ? 'new-token' : 'old-token';
      },
      loopbackPort: server.port,
    );
    addTearDown(source.dispose);
  });

  Uri local(String path, [Map<String, String>? query]) =>
      Uri.http('127.0.0.1:${server.port}', path, query);

  Map<String, Object?> volume({String tag = 'revision-a', String? download}) =>
      {
        'id': 'volume',
        'name': '星之旅 02.cbz',
        'file': {},
        'size': 9,
        'cTag': tag,
        'lastModifiedDateTime': '2026-10-01T10:00:00Z',
        if (download != null) '@microsoft.graph.downloadUrl': download,
      };

  test(
    'initial revision reuses fresh metadata without resolving a download',
    () async {
      var revision = 'revision-a';
      respond = (request) {
        expect(request.uri.path, itemPath);
        sendJson(request.response, volume(tag: revision));
      };
      final locator = OneDriveLocator.item(drive, 'volume');
      final first = await source.openRandomAccess(locator);
      addTearDown(first.close);
      final initial = first as InitialSourceRevision;
      expect(await initial.initialContentRevision(), 'revision-a');
      expect(await initial.initialContentRevision(), 'revision-a');
      expect(requests, hasLength(1));
      await first.close();
      await expectLater(
        initial.initialContentRevision(),
        throwsA(isA<SourceException>()),
      );

      revision = 'revision-b';
      final second = await source.openRandomAccess(locator);
      addTearDown(second.close);
      expect(
        await (second as InitialSourceRevision).initialContentRevision(),
        'revision-b',
      );
      expect(second.identifier, first.identifier);
      expect(requests, hasLength(2));
    },
  );

  test('missing or weak OneDrive tags cannot authorize byte reuse', () async {
    for (final tag in [null, '', ' ', 'W/"revision-a"']) {
      respond = (request) {
        final metadata = volume()..remove('cTag');
        if (tag != null) metadata['eTag'] = tag;
        sendJson(request.response, metadata);
      };
      final input = await source.openRandomAccess(
        OneDriveLocator.item(drive, 'volume'),
      );
      addTearDown(input.close);
      expect(
        await (input as InitialSourceRevision).initialContentRevision(),
        isNull,
      );
    }
    expect(requests, hasLength(4));
  });

  test('finds a sidecar by the file parent and exact sibling name', () async {
    respond = (request) {
      switch (request.uri.path) {
        case itemPath:
          expect(
            request.uri.queryParameters[r'$select']?.split(','),
            contains('parentReference'),
          );
          sendJson(request.response, {
            ...volume(),
            'parentReference': {'id': 'folder', 'driveId': drive},
          });
        case folderPath:
          sendJson(request.response, {
            'value': [
              {
                'id': 'sidecar',
                'name': '星之旅 02.cbz.mangatag.json',
                'file': {},
                'size': 9,
              },
            ],
          });
        default:
          request.response
            ..statusCode = 404
            ..close();
      }
    };
    expect(
      await source.siblingWithSuffix(
        OneDriveLocator.item(drive, 'volume'),
        '.mangatag.json',
      ),
      OneDriveLocator.item(drive, 'sidecar'),
    );
    expect(requests.map((request) => request.path), [itemPath, folderPath]);
  });

  test(
    'stat exposes decoded drive paths without download URLs or IDs',
    () async {
      var parent = '/drives/$drive/root:/%E6%BC%AB%E7%94%BB/Series%20A';
      respond = (request) {
        expect(request.uri.path, itemPath);
        expect(
          request.uri.queryParameters[r'$select']?.split(','),
          contains('parentReference'),
        );
        sendJson(request.response, {
          ...volume(download: 'https://download.invalid/file?token=private'),
          'parentReference': {'id': 'folder', 'driveId': drive, 'path': parent},
        });
      };
      final locator = OneDriveLocator.item(drive, 'volume');
      final stat = await source.stat(locator);
      expect(stat.name, '星之旅 02.cbz');
      expect(stat.path, '/漫画/Series A/星之旅 02.cbz');
      expect(stat.locator, locator);
      parent = '/drive/root:';
      expect((await source.stat(locator)).path, '/星之旅 02.cbz');
      parent = 'https://download.invalid/file?token=private';
      expect((await source.stat(locator)).path, isNull);
      expect(requests, hasLength(3));
    },
  );

  test('browse and companion reads share one active parent listing', () async {
    final started = Completer<void>();
    final release = Completer<void>();
    var name = '星之旅 02.cbz.mangatag.json';
    respond = (request) {
      if (request.uri.path == itemPath) {
        sendJson(request.response, {
          ...volume(),
          'parentReference': {'id': 'folder', 'driveId': drive},
        });
      } else {
        expect(request.uri.path, folderPath);
        if (!started.isCompleted) started.complete();
        release.future.then((_) {
          sendJson(request.response, {
            'value': [
              {'id': 'sidecar', 'name': name, 'file': {}, 'size': 9},
            ],
          });
        });
      }
    };
    final directory = OneDriveLocator.item(drive, 'folder');
    final companion = source.siblingWithSuffix(
      OneDriveLocator.item(drive, 'volume'),
      '.mangatag.json',
    );
    await started.future;
    final cancellation = CancellationController();
    final rejected = expectLater(
      source.list(directory, cancellation: cancellation.token),
      throwsA(sourceError(SourceErrorKind.cancelled)),
    );
    final browsing = source.list(directory);
    final secondBrowser = source.list(directory);
    await Future<void>.delayed(Duration.zero);
    cancellation.cancel();
    await rejected;
    final requestsBeforeRelease = requests
        .where((request) => request.path == folderPath)
        .length;
    release.complete();
    final entries = await browsing;
    final otherEntries = await secondBrowser;
    expect(await companion, OneDriveLocator.item(drive, 'sidecar'));
    expect(requestsBeforeRelease, 1);
    entries[0] = SourceEntry(
      locator: OneDriveLocator.item(drive, 'different'),
      name: '调用方替换的条目',
      kind: SourceEntryKind.file,
    );
    expect(otherEntries.single.name, name);
    name = '更新后的侧车.json';
    expect((await source.list(directory)).single.name, name);
    expect(
      requests.where((request) => request.path == folderPath),
      hasLength(2),
      reason: 'A completed listing is never reused as freshness evidence',
    );
  });

  test('directory requests are isolated between account sources', () async {
    final other = OneDriveStorageSource(
      id: const SourceId('onedrive/other-account'),
      driveId: drive,
      accessToken: ({required forceRefresh, cancellation}) async =>
          'other-token',
      loopbackPort: server.port,
    );
    addTearDown(other.dispose);
    final started = Completer<void>();
    final release = Completer<void>();
    var count = 0;
    respond = (request) {
      if (++count == 2) started.complete();
      release.future.then((_) => sendJson(request.response, {'value': []}));
    };
    final first = source.list(OneDriveLocator.root);
    final second = other.list(OneDriveLocator.root);
    await started.future;
    release.complete();
    expect(await first, isEmpty);
    expect(await second, isEmpty);
    expect(
      requests.map((request) => request.authorization),
      unorderedEquals(['Bearer old-token', 'Bearer other-token']),
    );
  });

  test('failed shared directory scan is retryable', () async {
    respond = (request) {
      request.response
        ..statusCode = 503
        ..close();
    };
    await Future.wait([
      for (var i = 0; i < 2; i++)
        expectLater(
          source.list(OneDriveLocator.root),
          throwsA(sourceError(SourceErrorKind.unavailable)),
        ),
    ]);
    expect(requests, hasLength(1));
    respond = (request) => sendJson(request.response, {'value': []});
    expect(await source.list(OneDriveLocator.root), isEmpty);
    expect(requests, hasLength(2));
  });

  test('disposing a source cancels shared directory authorization', () async {
    final started = Completer<void>();
    final release = Completer<String>();
    CancellationToken? authorization;
    final held = OneDriveStorageSource(
      id: const SourceId('onedrive/held-account'),
      driveId: drive,
      accessToken: ({required forceRefresh, cancellation}) {
        authorization = cancellation;
        if (!started.isCompleted) started.complete();
        return cancellation!.wait(release.future);
      },
      loopbackPort: server.port,
    );
    addTearDown(held.dispose);
    addTearDown(() {
      if (!release.isCompleted) release.complete('late-token');
    });
    final rejected = [
      for (var i = 0; i < 2; i++)
        expectLater(
          held.list(OneDriveLocator.root),
          throwsA(sourceError(SourceErrorKind.cancelled)),
        ),
    ];
    await started.future;
    held.dispose();
    await Future.wait(rejected);
    expect(authorization!.isCancelled, isTrue);
    expect(requests, isEmpty);
    await expectLater(
      held.list(OneDriveLocator.root),
      throwsA(sourceError(SourceErrorKind.cancelled)),
    );
  });

  test(
    'browses all pages and opens a file using an unauthenticated range',
    () async {
      var requireTokenRefresh = true;
      respond = (request) {
        switch (request.uri.path) {
          case rootPath:
            if (requireTokenRefresh) {
              requireTokenRefresh = false;
              request.response
                ..statusCode = 401
                ..close();
            } else if (request.uri.queryParameters['page'] == '2') {
              sendJson(request.response, {
                'value': [volume()],
              });
            } else {
              sendJson(request.response, {
                'value': [
                  {'id': 'folder', 'name': '漫画', 'folder': {}},
                  {
                    'id': 'foreign',
                    'name': '共享目录',
                    'folder': {},
                    'remoteItem': {'id': 'not-on-this-drive'},
                  },
                ],
                '@odata.nextLink': local(rootPath, {'page': '2'}).toString(),
              });
            }
          case folderPath:
            sendJson(request.response, {'value': []});
          case itemPath:
            // Files without the download annotation can use /content's
            // preauthorized redirect.
            sendJson(request.response, volume());
          case '$itemPath/content':
            request.response.redirect(local('/download'), status: 302);
          case '/download':
            request.response.redirect(local('/final'), status: 307);
          case '/final':
            request.response
              ..statusCode = 206
              ..headers.set('Content-Range', 'bytes 3-5/9')
              ..add([3, 4, 5])
              ..close();
          default:
            request.response
              ..statusCode = 404
              ..close();
        }
      };

      final root = await source.list(OneDriveLocator.root);
      expect(root.map((entry) => entry.name), ['漫画', '星之旅 02.cbz']);
      expect(root.first.kind, SourceEntryKind.directory);
      expect(await source.list(root.first.locator), isEmpty);
      expect(root.last.locator, OneDriveLocator.item(drive, 'volume'));
      final stat = await source.stat(root.last.locator);
      expect(stat.size, 9);
      expect(stat.revision, 'revision-a');
      expect(stat.modifiedAt, DateTime.utc(2026, 10, 1, 10));
      final opened = await source.openRandomAccess(root.last.locator);
      addTearDown(opened.close);
      expect(await opened.length(), 9);
      expect(
        await (opened as VersionedRandomAccessDataSource).contentRevision(),
        'revision-a',
      );
      expect(await opened.read(3, 3), [3, 4, 5]);
      expect(await opened.read(9, 100), isEmpty);
      expect(refreshes.take(2), [false, true]);
      expect(requests[1].authorization, 'Bearer new-token');
      expect(
        requests
            .where((request) => request.path.startsWith('/v1.0/'))
            .every((request) => request.range == null),
        isTrue,
      );
      expect(
        requests.where(
          (request) => request.path == '/download' || request.path == '/final',
        ),
        [
          (path: '/download', authorization: null, range: 'bytes=3-5'),
          (path: '/final', authorization: null, range: 'bytes=3-5'),
        ],
      );
    },
  );

  test(
    'rejects foreign locators and an external pagination URL before sending a token',
    () async {
      respond = (request) => sendJson(request.response, {
        'value': [],
        '@odata.nextLink': 'https://example.com/v1.0/me/drive/root/children',
      });
      await expectLater(
        source.stat(OneDriveLocator.item('different-drive', 'volume')),
        throwsA(sourceError(SourceErrorKind.protocol)),
      );
      expect(requests, isEmpty);
      await expectLater(
        source.list(OneDriveLocator.root),
        throwsA(sourceError(SourceErrorKind.protocol)),
      );
      expect(requests, hasLength(1));
      expect(refreshes, [false]);
    },
  );

  test('renewing an expired link rejects a changed file revision', () async {
    var itemRequests = 0;
    respond = (request) {
      if (request.uri.path == itemPath) {
        sendJson(
          request.response,
          volume(
            tag: itemRequests++ == 0 ? 'revision-a' : 'revision-b',
            download: local('/expired').toString(),
          ),
        );
      } else {
        request.response
          ..statusCode = 403
          ..close();
      }
    };
    final opened = await source.openRandomAccess(
      OneDriveLocator.item(drive, 'volume'),
    );
    addTearDown(opened.close);
    await expectLater(
      opened.read(0, 2),
      throwsA(sourceError(SourceErrorKind.integrity)),
    );
    expect(itemRequests, 2);
    expect(
      requests.where((request) => request.path == '/expired'),
      hasLength(1),
    );
  });

  test('rejects shifted ranges and servers that ignore Range', () async {
    var ignoredRange = false;
    respond = (request) {
      if (request.uri.path == itemPath) {
        sendJson(
          request.response,
          volume(download: local('/download').toString()),
        );
      } else if (ignoredRange) {
        request.response
          ..statusCode = 200
          ..add(List<int>.filled(9, 0))
          ..close();
      } else {
        request.response
          ..statusCode = 206
          ..headers.set('Content-Range', 'bytes 2-3/9')
          ..add([2, 3])
          ..close();
      }
    };
    final opened = await source.openRandomAccess(
      OneDriveLocator.item(drive, 'volume'),
    );
    addTearDown(opened.close);
    await expectLater(
      opened.read(1, 2),
      throwsA(sourceError(SourceErrorKind.protocol)),
    );
    ignoredRange = true;
    await expectLater(
      opened.read(1, 2),
      throwsA(sourceError(SourceErrorKind.rangeUnsupported)),
    );
  });

  test(
    'cancels a directory request while its body is still streaming',
    () async {
      final started = Completer<void>();
      respond = (request) {
        request.response
          ..write('{"value":[')
          ..flush().then(started.complete);
      };
      final cancellation = CancellationController();
      final reading = source.list(
        OneDriveLocator.root,
        cancellation: cancellation.token,
      );
      final cancelled = expectLater(
        reading,
        throwsA(sourceError(SourceErrorKind.cancelled)),
      );
      await started.future;
      cancellation.cancel();
      await cancelled;
    },
  );
}

Matcher sourceError(SourceErrorKind kind) =>
    isA<SourceException>().having((error) => error.kind, 'kind', kind);

void sendJson(HttpResponse response, Object json) {
  response.headers.contentType = ContentType.json;
  response.write(jsonEncode(json));
  response.close();
}
