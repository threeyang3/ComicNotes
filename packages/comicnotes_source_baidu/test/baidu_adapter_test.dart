import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_source_baidu/comicnotes_source_baidu.dart';
import 'package:test/test.dart';

void main() {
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

  test('refreshes the dlink once after a temporary-link rejection', () async {
    final bytes = Uint8List.fromList(List<int>.generate(32, (index) => index));
    final transport = _FakeTransport(bytes)..rejectFirstRange = true;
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

  test(
    'opens the first page through the source and CBZ document layers',
    () async {
      final pages = [
        for (var pageIndex = 0; pageIndex < 8; pageIndex++)
          _fixturePage(pageIndex),
      ];
      final archive = Archive()
        ..addFile(ArchiveFile.bytes('001.jpg', pages.first))
        ..addFile(ArchiveFile.bytes('002.jpg', pages[1]))
        ..addFile(ArchiveFile.bytes('003.jpg', pages[2]))
        ..addFile(ArchiveFile.bytes('004.jpg', pages[3]))
        ..addFile(ArchiveFile.bytes('005.jpg', pages[4]))
        ..addFile(ArchiveFile.bytes('006.jpg', pages[5]))
        ..addFile(ArchiveFile.bytes('007.jpg', pages[6]))
        ..addFile(ArchiveFile.bytes('008.jpg', pages[7]));
      final archiveBytes = Uint8List.fromList(ZipEncoder().encode(archive));
      final transport = _FakeTransport(archiveBytes);
      final credentials = StaticBaiduCredentialProvider('access-token');
      final source = BaiduNetdiskStorageSource(
        credentials: credentials,
        transport: transport,
        api: BaiduApiClient(credentials: credentials, transport: transport),
        downloadLinks: _FakeLinkProvider(archiveBytes.length),
      );

      final opened = await source.openRandomAccess(BaiduLocator.file('123'));
      final cached = CachedRandomAccessDataSource(
        opened,
        blockSize: 64 * 1024,
        maxCachedBytes: 256 * 1024,
      );
      final document = await CbzDocument.openSource(
        cached,
        id: const DocumentId('document'),
      );
      addTearDown(document.close);

      expect(document.pageCount, pages.length);
      expect(await document.readPage(0), pages.first);
      expect(transport.bytesRead, lessThan(archiveBytes.length));
      expect(transport.rangeRequests, greaterThan(1));
    },
  );
}

Uint8List _fixturePage(int pageIndex) {
  final random = Random(pageIndex + 1);
  return Uint8List.fromList(
    List<int>.generate(96 * 1024, (_) => random.nextInt(256)),
  );
}

final class _FakeLinkProvider implements BaiduDownloadLinkProvider {
  _FakeLinkProvider(this.size);

  final int size;
  int invalidations = 0;

  @override
  Future<BaiduDownloadLink> link(
    String fsid, {
    CancellationToken? cancellation,
  }) async {
    cancellation?.throwIfCancelled();
    return BaiduDownloadLink(
      fsid: fsid,
      uri: Uri.parse('https://cdn.example.test/file'),
      size: size,
    );
  }

  @override
  Future<void> invalidate(String fsid) async => invalidations++;
}

final class _FakeTransport implements BaiduHttpTransport {
  _FakeTransport(this.bytes);

  final Uint8List bytes;
  bool rejectFirstRange = false;
  bool ignoreRange = false;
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
    if (rejectFirstRange && rangeRequests == 1) {
      return BaiduHttpResponse(
        statusCode: 403,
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
    final body = Uint8List.sublistView(bytes, start, end + 1);
    bytesRead += body.length;
    return BaiduHttpResponse(
      statusCode: 206,
      headers: {'content-range': 'bytes $start-$end/${bytes.length}'},
      body: body,
    );
  }
}
