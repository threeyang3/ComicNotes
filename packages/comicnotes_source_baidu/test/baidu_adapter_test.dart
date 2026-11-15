import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:sqlite3/sqlite3.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_source_baidu/comicnotes_source_baidu.dart';
import 'package:test/test.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'fixtures.dart';
import 'package:image/image.dart' as img;
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_library/comicnotes_library.dart';

void main() {
  test(
    'opening a Baidu handle obtains fresh initial metadata exactly once',
    () async {
      final links = _FakeLinkProvider(8)..revision = '1' * 32;
      final transport = _FakeTransport(Uint8List(8));
      final source = BaiduNetdiskStorageSource(
        credentials: StaticBaiduCredentialProvider('test'),
        transport: transport,
        downloadLinks: links,
      );
      addTearDown(source.dispose);
      final input = await source.openRandomAccess(BaiduLocator.file('1'));
      addTearDown(input.close);
      expect(links.loads, 1);
      expect(await input.initialContentRevision(), 'md5:${'1' * 32}');
      expect(links.loads, 1);
      expect(transport.rangeRequests, 0);
      await input.read(0, 2);
      expect(links.loads, 1);
    },
  );

  test(
    'Baidu open still reports missing files before parsing a document',
    () async {
      final links = _FakeLinkProvider(8)
        ..linkError = const SourceException(
          kind: SourceErrorKind.notFound,
          message: 'Missing',
          retryable: false,
        );
      final transport = _FakeTransport(Uint8List(8));
      final source = BaiduNetdiskStorageSource(
        credentials: StaticBaiduCredentialProvider('test'),
        transport: transport,
        downloadLinks: links,
      );
      addTearDown(source.dispose);
      await expectLater(
        source.openRandomAccess(BaiduLocator.file('1')),
        throwsA(
          isA<SourceException>().having(
            (error) => error.kind,
            'kind',
            SourceErrorKind.notFound,
          ),
        ),
      );
      expect(transport.rangeRequests, 0);
    },
  );

  test(
    'cancelling Baidu open discards a late initial metadata result',
    () async {
      final gate = Completer<void>();
      addTearDown(() {
        if (!gate.isCompleted) gate.complete();
      });
      final links = _FakeLinkProvider(8)..gate = gate;
      final transport = _FakeTransport(Uint8List(8));
      final source = BaiduNetdiskStorageSource(
        credentials: StaticBaiduCredentialProvider('test'),
        transport: transport,
        downloadLinks: links,
      );
      addTearDown(source.dispose);
      final cancellation = CancellationController();
      final pending = expectLater(
        source.openRandomAccess(
          BaiduLocator.file('1'),
          cancellation: cancellation.token,
        ),
        throwsA(
          isA<SourceException>().having(
            (error) => error.kind,
            'kind',
            SourceErrorKind.cancelled,
          ),
        ),
      );
      await links.started.future;
      cancellation.cancel();
      await pending;
      gate.complete();
      await Future<void>.delayed(Duration.zero);
      expect(transport.rangeRequests, 0);
    },
  );

  test('initial digest refreshes a prior link and pins this open', () async {
    final links = _FakeLinkProvider(8)..revision = '1' * 32;
    await links.link('1');
    links.revision = '2' * 32;
    final transport = _FakeTransport(Uint8List(8));
    final input = BaiduRandomAccessDataSource(
      sourceId: const SourceId('test'),
      fsid: '1',
      credentials: StaticBaiduCredentialProvider('test'),
      downloadLinks: links,
      transport: transport,
    );
    addTearDown(input.close);
    final revision = 'md5:${'2' * 32}';
    expect(
      await Future.wait([
        input.initialContentRevision(),
        input.initialContentRevision(),
      ]),
      [revision, revision],
    );
    expect(links.invalidations, 1);
    expect(transport.rangeRequests, 0);
    await input.read(0, 2);
    expect(links.invalidations, 1);
    expect(transport.rangeRequests, 1);

    links.revision = '3' * 32;
    await expectLater(
      input.contentRevision(),
      throwsA(
        isA<SourceException>().having(
          (error) => error.kind,
          'kind',
          SourceErrorKind.integrity,
        ),
      ),
    );
    expect(await input.initialContentRevision(), revision);
    await expectLater(
      input.read(2, 2),
      throwsA(
        isA<SourceException>().having(
          (error) => error.kind,
          'kind',
          SourceErrorKind.integrity,
        ),
      ),
    );
    expect(transport.rangeRequests, 1);
    await input.close();
    await expectLater(input.initialContentRevision(), throwsStateError);

    final next = BaiduRandomAccessDataSource(
      sourceId: const SourceId('test'),
      fsid: '1',
      credentials: StaticBaiduCredentialProvider('test'),
      downloadLinks: links,
      transport: transport,
    );
    addTearDown(next.close);
    expect(await next.initialContentRevision(), 'md5:${'3' * 32}');
    expect(next.identifier, input.identifier);
  });

  test('unverified Baidu revisions disable persistent byte reuse', () async {
    for (final revision in [null, '', 'mtime:1748904000000', 'version-1']) {
      final links = _FakeLinkProvider(8)..revision = revision;
      final transport = _FakeTransport(Uint8List(8));
      final input = BaiduRandomAccessDataSource(
        sourceId: const SourceId('test'),
        fsid: '1',
        credentials: StaticBaiduCredentialProvider('test'),
        downloadLinks: links,
        transport: transport,
      );
      addTearDown(input.close);
      expect(await input.initialContentRevision(), isNull);
      expect(await input.initialContentRevision(), isNull);
      expect(links.invalidations, 1);
      expect(transport.rangeRequests, 0);
    }
  });

  test(
    'PDF revision refresh is forwarded through cache and rejects changed links',
    () async {
      final links = _FakeLinkProvider(8)..revision = 'v1';
      final transport = _FakeTransport(Uint8List(8));
      final raw = BaiduRandomAccessDataSource(
        sourceId: const SourceId('test'),
        fsid: '1',
        credentials: StaticBaiduCredentialProvider('test'),
        downloadLinks: links,
        transport: transport,
      );
      final cached = CachedRandomAccessDataSource(raw);
      expect(await cached.contentRevision(), 'v1');
      await raw.read(0, 4);
      links.revision = 'v2';
      await links.invalidate('1');
      await expectLater(
        raw.read(4, 4),
        throwsA(
          isA<SourceException>().having(
            (e) => e.kind,
            'kind',
            SourceErrorKind.integrity,
          ),
        ),
      );
      expect(transport.rangeRequests, 1);
      await cached.close();
    },
  );
  test(
    'C22 fake conditional invalidation preserves a newer link generation',
    () async {
      final links = _FakeLinkProvider(8);
      final old = await links.link('1');
      await links.invalidateRejected('1', old);
      final fresh = await links.link('1');
      await links.invalidateRejected('1', old);
      expect(await links.link('1'), same(fresh));
      expect(links.invalidations, 1);
    },
  );
  for (final url in [
    'https://d.pcs.baidu.com/x?access_token=old',
    'https://d.pcs.baidu.com/x?%61ccess_token=old',
    'https://d.pcs.baidu.com/x#fragment',
  ]) {
    test(
      'C18 rejects duplicate credential query and fragment before transport $url',
      () async {
        final transport = _FakeTransport(Uint8List(8));
        final data = BaiduRandomAccessDataSource(
          sourceId: const SourceId('synthetic'),
          fsid: '1',
          credentials: StaticBaiduCredentialProvider('synthetic'),
          downloadLinks: _FakeLinkProvider(8)..url = url,
          transport: transport,
        );
        await expectLater(data.read(0, 4), throwsA(isA<SourceException>()));
        expect(transport.rangeRequests, 0);
      },
    );
  }
  test(
    'C18 signed raw query survives token append without normalization',
    () async {
      final transport = _FakeTransport(Uint8List(8));
      final data = BaiduRandomAccessDataSource(
        sourceId: const SourceId('synthetic'),
        fsid: '1',
        credentials: StaticBaiduCredentialProvider('a+b'),
        downloadLinks: _FakeLinkProvider(8)
          ..url = 'https://d.pcs.baidu.com/x?sig=a%2Fb&k=1&k=2',
        transport: transport,
      );
      await data.read(0, 4);
      expect(
        transport.lastUri.toString(),
        'https://d.pcs.baidu.com/x?sig=a%2Fb&k=1&k=2&access_token=a%2Bb',
      );
    },
  );
  test('maps Baidu list and stat entries to opaque source locators', () async {
    final bytes = Uint8List(128);
    final transport = _FakeTransport(bytes);
    final credentials = StaticBaiduCredentialProvider('access-token');
    final source = BaiduNetdiskStorageSource(
      credentials: credentials,
      transport: transport,
    );

    final entries = await source.list(BaiduLocator.directory('/library'));
    final stat = await source.stat(BaiduLocator.file('123'));

    expect(entries.single.locator, BaiduLocator.file('123'));
    expect(entries.single.kind, SourceEntryKind.file);
    expect(stat.size, bytes.length);
    expect(
      transport.lastJsonUri?.queryParameters['access_token'],
      'access-token',
    );
    expect(source.capabilities.randomAccess, isTrue);
    expect(source.capabilities.download, isFalse);
  });

  test('finds a same-folder sidecar by opaque Baidu file ID', () async {
    final transport = _FakeTransport(Uint8List(128))..includeSidecar = true;
    final source = BaiduNetdiskStorageSource(
      credentials: StaticBaiduCredentialProvider('synthetic'),
      transport: transport,
    );
    addTearDown(source.dispose);
    expect(
      await source.siblingWithSuffix(
        BaiduLocator.file('123'),
        '.mangatag.json',
      ),
      BaiduLocator.file('124'),
    );
    expect(transport.lastJsonUri?.queryParameters['dir'], '/library');
    expect(transport.rangeRequests, 0);
  });

  test(
    'reads an exact authorized range and appends the access token',
    () async {
      final bytes = Uint8List.fromList(
        List<int>.generate(64, (index) => index),
      );
      final transport = _FakeTransport(bytes);
      final dataSource = BaiduRandomAccessDataSource(
        sourceId: const SourceId('baidu'),
        fsid: '123',
        credentials: StaticBaiduCredentialProvider('access-token'),
        downloadLinks: _FakeLinkProvider(bytes.length),
        transport: transport,
      );

      expect(await dataSource.read(7, 12), bytes.sublist(7, 19));
      expect(transport.rangeRequests, 1);
      expect(
        transport.lastUri?.queryParameters['access_token'],
        'access-token',
      );
      expect(transport.lastHeaders['user-agent'], 'pan.baidu.com');
      expect(transport.lastHeaders['range'], 'bytes=7-18');
    },
  );

  for (final status in [403, 404]) {
    test('refreshes a temporary dlink once after CDN $status', () async {
      final bytes = Uint8List.fromList(
        List<int>.generate(32, (index) => index),
      );
      final transport = _FakeTransport(bytes)..firstRangeError = status;
      final links = _FakeLinkProvider(bytes.length);
      final dataSource = BaiduRandomAccessDataSource(
        sourceId: const SourceId('baidu'),
        fsid: '123',
        credentials: StaticBaiduCredentialProvider('access-token'),
        downloadLinks: links,
        transport: transport,
      );

      expect(await dataSource.read(0, 4), bytes.sublist(0, 4));
      expect(transport.rangeRequests, 2);
      expect(links.invalidations, 1);
    });
  }

  test('rejects a CDN response that ignores Range', () async {
    final bytes = Uint8List.fromList(List<int>.generate(32, (index) => index));
    final transport = _FakeTransport(bytes)..ignoreRange = true;
    final dataSource = BaiduRandomAccessDataSource(
      sourceId: const SourceId('baidu'),
      fsid: '123',
      credentials: StaticBaiduCredentialProvider('access-token'),
      downloadLinks: _FakeLinkProvider(bytes.length),
      transport: transport,
    );

    await expectLater(
      dataSource.read(0, 4),
      throwsA(
        isA<SourceException>().having(
          (error) => error.kind,
          'kind',
          SourceErrorKind.rangeUnsupported,
        ),
      ),
    );
  });

  for (final variant in [
    'wrong bounds',
    'wrong total',
    'short',
    'long',
    'forbidden',
  ]) {
    test('rejects protocol negative $variant with bounded retries', () async {
      final transport = _FakeTransport(Uint8List(32))..variant = variant;
      final data = BaiduRandomAccessDataSource(
        sourceId: const SourceId('baidu'),
        fsid: '123',
        credentials: StaticBaiduCredentialProvider('synthetic'),
        downloadLinks: _FakeLinkProvider(32),
        transport: transport,
      );
      addTearDown(data.close);
      await expectLater(
        data.read(0, 4),
        throwsA(
          isA<SourceException>().having(
            (e) => e.kind,
            'kind',
            variant == 'short'
                ? SourceErrorKind.integrity
                : variant == 'forbidden'
                ? SourceErrorKind.forbidden
                : SourceErrorKind.protocol,
          ),
        ),
      );
      expect(transport.rangeRequests, variant == 'forbidden' ? 2 : 1);
    });
  }
  test('closing one datasource does not close shared transport', () async {
    final transport = _FakeTransport(Uint8List(32));
    final source = BaiduNetdiskStorageSource(
      credentials: StaticBaiduCredentialProvider('synthetic'),
      transport: transport,
      downloadLinks: _FakeLinkProvider(32),
    );
    final first = await source.openRandomAccess(BaiduLocator.file('123'));
    final second = await source.openRandomAccess(BaiduLocator.file('124'));
    await first.close();
    expect(await second.read(0, 4), hasLength(4));
    await second.close();
  });

  test(
    'Application opens, decodes and reopens saved page map via Baidu cache CBZ',
    () async {
      final pages = [
        for (var pageIndex = 0; pageIndex < 8; pageIndex++)
          fixturePage(pageIndex),
      ];
      final archive = Archive()
        ..addFile(ArchiveFile.bytes('001.png', pages.first))
        ..addFile(ArchiveFile.bytes('002.png', pages[1]))
        ..addFile(ArchiveFile.bytes('003.png', pages[2]))
        ..addFile(ArchiveFile.bytes('004.png', pages[3]))
        ..addFile(ArchiveFile.bytes('005.png', pages[4]))
        ..addFile(ArchiveFile.bytes('006.png', pages[5]))
        ..addFile(ArchiveFile.bytes('007.png', pages[6]))
        ..addFile(ArchiveFile.bytes('008.png', pages[7]));
      final archiveBytes = Uint8List.fromList(ZipEncoder().encode(archive));
      final transport = _FakeTransport(archiveBytes);
      final credentials = StaticBaiduCredentialProvider('access-token');
      final source = BaiduNetdiskStorageSource(
        credentials: credentials,
        transport: transport,
        api: BaiduApiClient(credentials: credentials, transport: transport),
        downloadLinks: _FakeLinkProvider(archiveBytes.length),
      );

      const id = DocumentId('document');
      final replica = DocumentReplica(
        id: const DocumentReplicaId('replica'),
        documentId: id,
        sourceId: source.id,
        locator: BaiduLocator.file('123'),
        kind: DocumentReplicaKind.remote,
      );
      final temporary = await Directory.systemTemp.createTemp('f3b-page-map-');
      addTearDown(() => temporary.delete(recursive: true));
      final databasePath = '${temporary.path}/catalog.sqlite';
      var database = sqlite3.open(databasePath);
      addTearDown(() => database.dispose());
      final catalog = SqliteLibraryCatalog(database);
      const seriesId = SeriesId('series');
      catalog.add(
        LibraryEntry(
          series: Series(id: seriesId, title: 'Synthetic'),
          publication: Publication(
            id: const PublicationId('volume'),
            seriesId: seriesId,
            title: 'Synthetic',
          ),
          document: Document(
            id: id,
            format: DocumentFormat.cbz,
            pageCount: pages.length,
          ),
          replica: replica,
        ),
      );
      final store = SqliteDocumentStore(database);
      final useCase = OpenDocumentUseCase(
        documents: store,
        replicas: store,
        pageMaps: catalog,
        sources: SourceRegistry([source]),
        remoteCacheBlockSize: 64 * 1024,
        remoteCacheMaxBytes: 256 * 1024,
      );
      final document = await useCase.execute(id);
      addTearDown(document.close);

      expect(document.pageCount, pages.length);
      expect(await document.readPage(0), pages.first);
      expect(transport.bytesRead, lessThan(archiveBytes.length));
      expect(transport.rangeRequests, greaterThan(1));
      final decoded = img.decodePng(await document.readPage(0));
      expect(decoded?.width, 256);
      expect(decoded?.height, 128);
      print(
        'synthetic CBZ: archive=${archiveBytes.length}, '
        'bytes=${transport.bytesRead}, requests=${transport.rangeRequests}',
      );
      catalog.saveDocumentPages(id, document.documentPages);
      final pageIds = document.pages.map((p) => p.id).toList();
      await document.close();
      database.dispose();
      database = sqlite3.open(databasePath);
      final restoredStore = SqliteDocumentStore(database);
      final reopened = await OpenDocumentUseCase(
        documents: restoredStore,
        replicas: restoredStore,
        pageMaps: SqliteLibraryCatalog(database),
        sources: SourceRegistry([source]),
        remoteCacheBlockSize: 64 * 1024,
        remoteCacheMaxBytes: 256 * 1024,
      ).execute(id);
      addTearDown(reopened.close);
      expect(reopened.id, id);
      expect(reopened.pages.map((p) => p.id), pageIds);
      expect(img.decodePng(await reopened.readPage(0))?.width, 256);
    },
  );
}

final class _FakeLinkProvider implements BaiduDownloadLinkProvider {
  _FakeLinkProvider(this.size);

  final int size;
  int invalidations = 0;
  int loads = 0;
  final started = Completer<void>();
  Completer<void>? gate;
  SourceException? linkError;
  final _links = <String, BaiduDownloadLink>{};
  String url = "https://cdn.example.test/file";
  String? revision;

  @override
  Future<BaiduDownloadLink> link(
    String fsid, {
    CancellationToken? cancellation,
  }) async {
    cancellation?.throwIfCancelled();
    if (!started.isCompleted) started.complete();
    await gate?.future;
    final error = linkError;
    if (error != null) throw error;
    return _links.putIfAbsent(fsid, () {
      loads++;
      return BaiduDownloadLink(
        fsid: fsid,
        uri: Uri.parse(url),
        size: size,
        rawUrl: url,
        revision: revision,
      );
    });
  }

  @override
  Future<void> invalidate(String fsid) async {
    invalidations++;
    _links.remove(fsid);
  }

  @override
  void dispose() {
    _links.clear();
  }

  @override
  Future<void> invalidateRejected(
    String fsid,
    BaiduDownloadLink rejected,
  ) async {
    if (identical(_links[fsid], rejected)) await invalidate(fsid);
  }
}

final class _FakeTransport implements BaiduHttpTransport {
  _FakeTransport(this.bytes);

  final Uint8List bytes;
  int? firstRangeError;
  bool ignoreRange = false;
  bool includeSidecar = false;
  String? variant;
  int rangeRequests = 0;
  int bytesRead = 0;
  Uri? lastUri;
  Uri? lastJsonUri;
  Map<String, String> lastHeaders = const {};

  @override
  Future<BaiduHttpResponse> getJson(
    Uri uri, {
    Map<String, String> headers = const {},
    CancellationToken? cancellation,
  }) async {
    lastJsonUri = uri;
    final payload = uri.path.endsWith('/file')
        ? {
            'errno': 0,
            'list': [
              {
                'fsid': 123,
                'filename': 'fixture.cbz',
                'path': '/library/fixture.cbz',
                'isdir': 0,
                'size': bytes.length,
              },
              if (includeSidecar)
                {
                  'fsid': 124,
                  'filename': 'fixture.cbz.mangatag.json',
                  'path': '/library/fixture.cbz.mangatag.json',
                  'isdir': 0,
                  'size': 32,
                },
            ],
          }
        : {
            'errno': 0,
            'list': [
              {
                'fsid': 123,
                'filename': 'fixture.cbz',
                'path': '/library/fixture.cbz',
                'size': bytes.length,
              },
            ],
          };
    return BaiduHttpResponse(
      statusCode: 200,
      headers: const {},
      body: Uint8List.fromList(utf8.encode(jsonEncode(payload))),
    );
  }

  @override
  Future<BaiduHttpResponse> getRange(
    Uri uri, {
    required Map<String, String> headers,
    required int maxBytes,
    CancellationToken? cancellation,
  }) async {
    cancellation?.throwIfCancelled();
    rangeRequests++;
    lastUri = uri;
    lastHeaders = headers.map(
      (key, value) => MapEntry(key.toLowerCase(), value),
    );
    final failure = variant == 'forbidden'
        ? 403
        : (rangeRequests == 1 ? firstRangeError : null);
    if (failure != null) {
      return BaiduHttpResponse(
        statusCode: failure,
        headers: {},
        body: Uint8List(0),
      );
    }
    if (ignoreRange) {
      final body = bytes.length > maxBytes
          ? Uint8List.sublistView(bytes, 0, maxBytes)
          : bytes;
      bytesRead += body.length;
      return BaiduHttpResponse(statusCode: 200, headers: const {}, body: body);
    }
    final match = RegExp(
      r'^bytes=(\d+)-(\d+)$',
    ).firstMatch(headers['Range'] ?? '');
    if (match == null) throw StateError('Missing Range header');
    final start = int.parse(match.group(1)!);
    final end = int.parse(match.group(2)!);
    final body = Uint8List.sublistView(
      bytes,
      start,
      end +
          1 +
          (variant == 'short'
              ? -1
              : variant == 'long'
              ? 1
              : 0),
    );
    bytesRead += body.length;
    return BaiduHttpResponse(
      statusCode: 206,
      headers: {
        'content-range':
            'bytes ${variant == 'wrong bounds' ? start + 1 : start}-$end/${variant == 'wrong total' ? bytes.length + 1 : bytes.length}',
      },
      body: body,
    );
  }
}
