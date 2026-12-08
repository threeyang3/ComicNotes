import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:comicnotes/features/documents/local_document_factory.dart';
import 'package:comicnotes/features/documents/mobi_content_versions.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_source_baidu/comicnotes_source_baidu.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

import 'support/counting_local_fingerprints.dart';

const _id = DocumentId('baidu-reading-mobi');
const _seriesId = SeriesId('baidu-reading-series');
const _accountSourceId = SourceId('fixture-baidu-account');
const _fsid = '42';
const _pageCount = 32;
const _savedIndex = 26;

void main() {
  test(
    'local MOBI reuses a cold fingerprint and rejects a length change',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'manjian-mobi-fingerprint-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final input = await File(
        '${directory.path}/local.mobi',
      ).writeAsBytes(_mobi());
      final records = Directory('${directory.path}/fingerprints');
      final firstCache = CountingLocalFingerprints(records);
      final first = await LocalDocumentFactory(localFingerprints: firstCache)
          .inspect(
            id: _id,
            format: DocumentFormat.mobi,
            source: await LocalFileDataSource.open(input.path),
          );
      addTearDown(first.close);
      expect(firstCache.hashes, 1);
      final fingerprint = first.fingerprint;
      final pages = first.documentPages;
      await first.close();

      final coldCache = CountingLocalFingerprints(records);
      final factory = LocalDocumentFactory(localFingerprints: coldCache);
      final saved = Document(
        id: _id,
        format: DocumentFormat.mobi,
        pageCount: pages.length,
        fingerprint: fingerprint,
      );
      Future<ComicDocument> reopen() async => factory.open(
        document: saved,
        source: await LocalFileDataSource.open(input.path),
        pageMap: pages,
      );
      final unchanged = await reopen();
      addTearDown(unchanged.close);
      expect(unchanged.fingerprint, fingerprint);
      expect(
        unchanged.documentPages.map((page) => page.id),
        pages.map((page) => page.id),
      );
      expect(await unchanged.readPage(26), _imageRecord(26));
      expect(coldCache.hashes, 0);
      await unchanged.close();

      final before = await input.stat();
      await input.writeAsBytes([0], mode: FileMode.append);
      await input.setLastModified(before.modified);
      expect(await input.length(), before.size + 1);
      await expectLater(reopen(), throwsA(isA<ComicDocumentException>()));
      expect(coldCache.hashes, 1);
    },
  );

  test(
    'ordinary Baidu reading resumes a verified MOBI by range without the whole-file cache',
    () async {
      final fixture = await _BaiduBook.create();
      await fixture.verifyWholeFile();

      final transport = _BaiduTransport(fixture.book);
      final opened = await fixture
          .opener(transport, cacheName: 'cold-reopen')
          .openForReading(_id);
      addTearDown(opened.close);
      expect(transport.contentBytes, greaterThan(0));
      final indexBytes = transport.contentBytes;
      final progress = fixture.catalog.browseDocument(_id)!.progress!;

      expect(opened.fingerprint, fixture.fingerprint);
      expect(opened.documentPages.map((page) => page.id), fixture.pageIds);
      expect(opened.documentPages[progress.pageIndex].id, progress.pageId);
      expect(
        sha256.convert(await opened.readPage(progress.pageIndex)),
        sha256.convert(_imageRecord(_savedIndex)),
      );
      expect(transport.contentBytes, greaterThan(indexBytes));
      expect(transport.contentBytes, lessThan(fixture.book.length ~/ 4));
      expect(
        transport.ranges.any((range) => range.$1 > fixture.book.length ~/ 2),
        isTrue,
      );
      expect(fixture.wholeFile('cold-reopen').existsSync(), isFalse);
      fixture.expectSameIdentity();
    },
  );

  test('a changed Baidu MD5 cannot reuse verified MOBI pages', () async {
    final fixture = await _BaiduBook.create();
    await fixture.verifyWholeFile();
    final changed = Uint8List.fromList(fixture.book)
      ..[fixture.book.length - 3] = 1;
    expect(md5.convert(changed), isNot(md5.convert(fixture.book)));
    final transport = _BaiduTransport(changed);

    // Keep the already verified whole-file cache in place. An old cache hit
    // cannot hide a source version change or supply incorrectly bound pages.
    await expectLater(
      fixture.opener(transport, cacheName: 'verified').openForReading(_id),
      throwsA(isA<ComicDocumentFingerprintMismatch>()),
    );
    expect(transport.metadataRequests, greaterThan(0));
    expect(transport.ranges, isEmpty);
    fixture.expectSameIdentity();
  });
}

class _BaiduBook {
  _BaiduBook(
    this.directory,
    this.database,
    this.catalog,
    this.book,
    this.pages,
  );

  final Directory directory;
  final Database database;
  final SqliteLibraryCatalog catalog;
  final Uint8List book;
  final List<DocumentPage> pages;

  String get fingerprint => pages.first.fingerprint!;
  Iterable<PageId> get pageIds => pages.map((page) => page.id);
  MobiContentVersions _openVerifiedVersions() => MobiContentVersions(
    Directory('${directory.path}/verified-content-versions'),
  );

  static Future<_BaiduBook> create() async {
    final directory = await Directory.systemTemp.createTemp('baidu-mobi-test-');
    addTearDown(() => directory.delete(recursive: true));
    final database = sqlite3.openInMemory();
    addTearDown(database.dispose);
    final catalog = SqliteLibraryCatalog(database);
    final book = _mobi();
    final file = await File(
      '${directory.path}/registered.mobi',
    ).writeAsBytes(book);
    final inspected = await MobiComicDocument.openSource(
      await LocalFileDataSource.open(file.path),
      id: _id,
    );
    final pages = inspected.documentPages;
    final fingerprint = inspected.fingerprint;
    await inspected.close();
    catalog.add(
      LibraryEntry(
        series: Series(id: _seriesId, title: '测试作品'),
        publication: const Publication(
          id: PublicationId('baidu-mobi-volume'),
          seriesId: _seriesId,
          title: '第 1 卷',
        ),
        document: Document(
          id: _id,
          format: DocumentFormat.mobi,
          pageCount: pages.length,
          fingerprint: fingerprint,
        ),
        documentPages: pages,
        replica: DocumentReplica(
          id: const DocumentReplicaId('baidu-mobi-remote'),
          documentId: _id,
          sourceId: _accountSourceId,
          locator: BaiduLocator.file(_fsid),
          kind: DocumentReplicaKind.remote,
          fingerprint: fingerprint,
        ),
        progress: DocumentProgress(
          documentId: _id,
          pageId: pages[_savedIndex].id,
          pageIndex: _savedIndex,
          updatedAt: DateTime.utc(2026, 11, 26),
        ),
      ),
    );
    return _BaiduBook(directory, database, catalog, book, pages);
  }

  File wholeFile(String cacheName) => File(
    '${directory.path}/$cacheName/mobi/${fingerprint.split(':').last}.mobi',
  );

  OpenDocumentUseCase opener(
    _BaiduTransport transport, {
    required String cacheName,
  }) {
    final source = BaiduNetdiskStorageSource(
      id: _accountSourceId,
      credentials: StaticBaiduCredentialProvider('fixture-token'),
      transport: transport,
    );
    addTearDown(source.dispose);
    final session = SourceSession();
    addTearDown(session.revoke);
    final store = SqliteDocumentStore(database);
    return OpenDocumentUseCase(
      documents: store,
      replicas: store,
      pageMaps: catalog,
      sources: SourceRegistry([SessionStorageSource(source, session)]),
      factory: LocalDocumentFactory(
        pdfCacheDirectory: '${directory.path}/$cacheName',
        mobiContentVersions: _openVerifiedVersions(),
      ),
    );
  }

  Future<void> verifyWholeFile() async {
    final transport = _BaiduTransport(book);
    final document = await opener(
      transport,
      cacheName: 'verified',
    ).openForReading(_id);
    try {
      expect(document.fingerprint, 'mobi-sha256:${sha256.convert(book)}');
      expect(document.documentPages.map((page) => page.id), pageIds);
      expect(transport.contentBytes, greaterThanOrEqualTo(book.length));
      expect(wholeFile('verified').lengthSync(), book.length);
      expect(await _openVerifiedVersions().find(fingerprint), (
        md5: md5.convert(book).toString(),
        size: book.length,
      ));
    } finally {
      await document.close();
    }
  }

  void expectSameIdentity() {
    final saved = catalog.browseDocument(_id)!;
    expect(saved.document.fingerprint, fingerprint);
    expect(saved.document.pageCount, _pageCount);
    expect(catalog.pagesForDocument(_id).map((page) => page.id), pageIds);
    expect(saved.progress!.pageIndex, _savedIndex);
    expect(saved.progress!.pageId, pages[_savedIndex].id);
  }
}

class _BaiduTransport implements BaiduHttpTransport {
  _BaiduTransport(this.data) : digest = md5.convert(data).toString();

  final Uint8List data;
  final String digest;
  int metadataRequests = 0;
  int contentBytes = 0;
  final ranges = <(int, int)>[];

  @override
  Future<BaiduHttpResponse> getJson(
    Uri uri, {
    Map<String, String> headers = const {},
    CancellationToken? cancellation,
  }) async {
    cancellation?.throwIfCancelled();
    expect(uri.queryParameters['method'], 'filemetas');
    expect(jsonDecode(uri.queryParameters['fsids']!), [int.parse(_fsid)]);
    metadataRequests++;
    return BaiduHttpResponse(
      statusCode: 200,
      headers: const {},
      body: Uint8List.fromList(
        utf8.encode(
          jsonEncode({
            'errno': 0,
            'list': [
              {
                'fs_id': int.parse(_fsid),
                'server_filename': 'fixture.mobi',
                'path': '/fixture.mobi',
                'isdir': 0,
                'size': data.length,
                'md5': digest,
                'dlink': 'https://d.pcs.baidu.com/$_fsid',
              },
            ],
          }),
        ),
      ),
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
    expect(uri.host, 'd.pcs.baidu.com');
    expect(uri.path, '/$_fsid');
    final range = RegExp(r'^bytes=(\d+)-(\d+)$').firstMatch(headers['Range']!)!;
    final start = int.parse(range.group(1)!);
    final end = int.parse(range.group(2)!);
    final body = Uint8List.sublistView(data, start, end + 1);
    expect(body.length, lessThanOrEqualTo(maxBytes));
    ranges.add((start, end));
    contentBytes += body.length;
    return BaiduHttpResponse(
      statusCode: 206,
      headers: {'content-range': 'bytes $start-$end/${data.length}'},
      body: body,
    );
  }
}

Uint8List _mobi() {
  final body = utf8.encode(
    '<html><body>'
    '${[for (var i = 1; i <= _pageCount; i++) '<img recindex="$i"/>'].join()}'
    '</body></html>',
  );
  final first = Uint8List(132);
  ByteData.sublistView(first)
    ..setUint16(0, 1)
    ..setUint32(4, body.length)
    ..setUint16(8, 1)
    ..setUint32(20, 116)
    ..setUint32(28, 65001)
    ..setUint32(36, 6)
    ..setUint32(108, 2);
  first.setRange(16, 20, ascii.encode('MOBI'));
  final records = <List<int>>[
    first,
    body,
    for (var page = 0; page < _pageCount; page++) _imageRecord(page),
  ];
  final header = Uint8List(78 + records.length * 8);
  header.setRange(60, 68, ascii.encode('BOOKMOBI'));
  final offsets = ByteData.sublistView(header)..setUint16(76, records.length);
  var offset = header.length;
  for (final (index, record) in records.indexed) {
    offsets.setUint32(78 + index * 8, offset);
    offset += record.length;
  }
  final book = BytesBuilder(copy: false)..add(header);
  for (final record in records) {
    book.add(record);
  }
  return book.takeBytes();
}

/// A one-pixel GIF with a valid comment large enough to span Range blocks.
Uint8List _imageRecord(int page) {
  final image = base64Decode(
    'R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAAALAAAAAABAAEAAAIBRAA7',
  );
  final commentBlock = Uint8List(255)..[0] = page;
  final record = BytesBuilder(copy: false)
    ..add(Uint8List.sublistView(image, 0, image.length - 1))
    ..add(const [0x21, 0xfe]);
  for (var i = 0; i < 512; i++) {
    record
      ..addByte(255)
      ..add(commentBlock);
  }
  record.add(const [0, 0x3b]);
  return record.takeBytes();
}
