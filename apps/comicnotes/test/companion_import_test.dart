import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:comicnotes/features/companions/companion_model.dart';
import 'package:comicnotes/features/companions/companion_service.dart';
import 'package:comicnotes/features/editorial/editorial_entry.dart';
import 'package:comicnotes/features/editorial/editorial_session.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_source_baidu/comicnotes_source_baidu.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:sqlite3/sqlite3.dart';

import 'editorial_fixture.dart' show EditorialTestNative;

const _fileName = 'fixture.cbz';
const _fileTitle = '文件卷名';
const _filePublisher = '文件出版社';
const _restoredTitle = '外挂卷名';
const _restoredPublisher = '外挂出版社';
const _volumeTitle = 'fixture';
const _seriesTitle = '测试作品';
const _folder = '/companion-import';
const _host = 'companion.fixture.invalid';
final _locator = BaiduLocator.file('1');

void main() {
  test(
    'first preparation restores the verified head before ComicInfo fill',
    () async {
      final fixture = await _Fixture.create();
      final base = fixture.snapshot('旧修订');
      final current = fixture.snapshot(
        _restoredTitle,
        parents: [base.revision],
      );
      fixture.addSnapshot(base);
      fixture.addSnapshot(current, revision: true);

      final registration = await fixture.register();
      final id = registration.entry.document.id;
      expect(registration.entry.document.needsPreparation, isTrue);
      expect(fixture.restorations, 0);

      final prepared = await fixture.prepare(registration.entry.series.id);
      addTearDown(prepared.close);
      expect(fixture.restorations, 1);
      expect(
        fixture.catalog.browseDocument(id)!.publication.title,
        _restoredTitle,
      );
      expect(
        fixture.catalog
            .editorialContent(id)!
            .metadata[EditorialField.publisher],
        _restoredPublisher,
      );
      expect(_chapters(fixture, prepared), [('第一话', 2), ('第二话', 5)]);
      await prepared.close();

      final reopened = await fixture.opener.openForReading(id);
      addTearDown(reopened.close);
      expect(_chapters(fixture, reopened), [('第一话', 2), ('第二话', 5)]);
      final saved = fixture.catalog.editorialContent(id)!;
      expect(saved.chapters.map((chapter) => chapter.pageId), [
        reopened.pageAt(2).id.value,
        reopened.pageAt(5).id.value,
      ]);

      final editor = EditorialSession(
        catalog: fixture.catalog,
        document: reopened,
        native: EditorialTestNative(),
        localPath: null,
      );
      editor.setField(EditorialField.title, '本地新卷名');
      editor.setField(EditorialField.publisher, '本地新出版社');
      await editor.save();
      await reopened.close();
      fixture.addSnapshot(
        fixture.snapshot('不应自动采用的新修订', parents: [current.revision]),
        revision: true,
      );

      final repeatedRegistration = await fixture.register();
      expect(repeatedRegistration.created, isFalse);
      expect(repeatedRegistration.entry.document.id, id);
      final repeated = await fixture.prepare(
        repeatedRegistration.entry.series.id,
      );
      addTearDown(repeated.close);
      expect(fixture.restorations, 1);
      expect(fixture.catalog.browseDocument(id)!.publication.title, '本地新卷名');
      expect(
        fixture.catalog
            .editorialContent(id)!
            .metadata[EditorialField.publisher],
        '本地新出版社',
      );
      expect(_chapters(fixture, repeated), [('第一话', 2), ('第二话', 5)]);
    },
  );

  test(
    'restores chapters and publisher while preserving an explicit title',
    () async {
      final fixture = await _Fixture.create();
      fixture.addSnapshot(fixture.snapshot(_restoredTitle));
      final entry = (await fixture.register(
        title: '手选卷名',
        manualTitle: true,
      )).entry;
      final prepared = await fixture.prepare(entry.series.id);
      addTearDown(prepared.close);

      expect(
        fixture.catalog.browseDocument(entry.document.id)!.publication.title,
        '手选卷名',
      );
      expect(
        fixture.catalog
            .editorialContent(entry.document.id)!
            .metadata[EditorialField.publisher],
        _restoredPublisher,
      );
      expect(_chapters(fixture, prepared), [('第一话', 2), ('第二话', 5)]);
    },
  );

  for (final forked in [false, true]) {
    test(
      'keeps ComicInfo when the companion is ${forked ? 'forked' : 'mismatched'}',
      () async {
        final fixture = await _Fixture.create();
        if (forked) {
          final base = fixture.snapshot('共同修订');
          fixture.addSnapshot(base);
          for (final title in ['分叉甲', '分叉乙']) {
            fixture.addSnapshot(
              fixture.snapshot(title, parents: [base.revision]),
              revision: true,
            );
          }
        } else {
          fixture.addSnapshot(
            fixture.snapshot(_restoredTitle, mismatched: true),
          );
        }
        await _expectNativeFallback(fixture);
      },
    );
  }

  test(
    'keeps ComicInfo when companion verification exceeds its read budget',
    () async {
      final fixture = await _Fixture.create(padded: false);
      fixture.addSnapshot(fixture.snapshot(_restoredTitle));
      await _expectNativeFallback(fixture);
    },
  );
}

Future<void> _expectNativeFallback(_Fixture fixture) async {
  final entry = (await fixture.register()).entry;
  final prepared = await fixture.prepare(entry.series.id);
  addTearDown(prepared.close);
  expect(fixture.restorations, 1);
  final saved = fixture.catalog.browseDocument(entry.document.id)!;
  final content = fixture.catalog.editorialContent(entry.document.id)!;
  expect(saved.publication.title, _fileTitle);
  expect(content.metadata[EditorialField.publisher], _filePublisher);
  expect(_chapters(fixture, prepared), [('文件原生章节', 0)]);
}

List<(String, int)> _chapters(_Fixture fixture, ComicDocument document) => [
  for (final chapter in editorialReaderChapters(fixture.catalog, document))
    (chapter.title, chapter.pageIndex),
];

final class _Fixture {
  _Fixture(
    this.catalog,
    this.binding,
    this.transport,
    this.opener,
    this.identity,
  );

  final SqliteLibraryCatalog catalog;
  final SourceBinding binding;
  final _BaiduTransport transport;
  final OpenDocumentUseCase opener;
  final CompanionIdentity identity;
  final cancellation = CancellationController().token;
  late final AddRemotePublication importer;
  int restorations = 0;

  static Future<_Fixture> create({bool padded = true}) async {
    final directory = await Directory.systemTemp.createTemp(
      'manjian-companion-import-',
    );
    addTearDown(() => directory.delete(recursive: true));
    final archive = Archive()
      ..addFile(
        ArchiveFile.bytes(
          'ComicInfo.xml',
          utf8.encode('''
<ComicInfo><Title>$_fileTitle</Title><Publisher>$_filePublisher</Publisher>
<Pages><Page Image="0" Bookmark="文件原生章节"/></Pages></ComicInfo>'''),
        ),
      );
    for (var index = 1; index <= 6; index++) {
      final page = image.Image(width: 8, height: 12)
        ..setPixelRgb(4, 4, index * 20, 0, 0);
      archive.addFile(ArchiveFile.bytes('$index.png', image.encodePng(page)));
    }
    if (padded) {
      // Keep the ZIP index and first two images within the 25% probe budget.
      final random = Random(718);
      archive.addFile(
        ArchiveFile.bytes(
          'unread.bin',
          List<int>.generate(1024 * 1024, (_) => random.nextInt(256)),
        ),
      );
    }
    final bytes = ZipEncoder().encode(archive);
    final file = await File('${directory.path}/$_fileName').writeAsBytes(bytes);
    final original = await CbzDocument.open(
      file.path,
      id: const DocumentId('other-library'),
    );
    final CompanionIdentity identity;
    try {
      identity = CompanionIdentity(
        format: 'cbz',
        fingerprint: original.fingerprint,
        pageCount: original.pageCount,
        pageMapDigest: companionDigest(
          companionPageMap(original.documentPages),
        ),
        fileSize: bytes.length,
        firstPageDigests: [
          for (final page in [0, 1])
            sha256.convert(await original.readPage(page)).toString(),
        ],
      );
    } finally {
      await original.close();
    }

    final transport = _BaiduTransport()..add(_fileName, bytes);
    final credentials = StaticBaiduCredentialProvider('synthetic-token');
    final baidu = BaiduNetdiskStorageSource(
      credentials: credentials,
      transport: transport,
      allowUpload: false,
      api: BaiduApiClient(
        credentials: credentials,
        transport: transport,
        apiBase: Uri.https(_host),
      ),
    );
    addTearDown(baidu.dispose);
    final session = SourceSession();
    addTearDown(session.revoke);
    final source = SessionStorageSource(baidu, session);
    final registry = SourceRegistry([source]);
    final database = sqlite3.openInMemory();
    addTearDown(database.dispose);
    final catalog = SqliteLibraryCatalog(database);
    addTearDown(catalog.close);
    final documents = SqliteDocumentStore(database);
    const factory = DefaultDocumentFactory();
    final environment = CompanionEnvironment(
      database: database,
      catalog: catalog,
      registry: registry,
      documents: documents,
      factory: factory,
    );
    final opener = OpenDocumentUseCase(
      documents: documents,
      replicas: documents,
      pageMaps: catalog,
      sources: registry,
      factory: factory,
    );
    final fixture = _Fixture(
      catalog,
      SourceBinding(registry, source),
      transport,
      opener,
      identity,
    );
    fixture.importer = AddRemotePublication(
      catalog: catalog,
      inspector: factory,
      validateFirstPage: (bytes) async =>
          expect(image.decodePng(bytes), isNotNull),
      onPreparedCompanion: (entry, binding, locator, stat, cancellation) {
        fixture.restorations++;
        return environment.restoreOnImport(
          entry,
          binding,
          locator,
          stat,
          cancellation,
        );
      },
      onPreparedMetadata: (id, fingerprint, info) =>
          fillComicSourceMetadata(catalog, id, fingerprint, info),
    );
    return fixture;
  }

  SourceEntry get _entry => SourceEntry(
    locator: _locator,
    name: _fileName,
    kind: SourceEntryKind.file,
    size: identity.fileSize,
  );

  Future<RemoteImportResult> register({
    String title = _volumeTitle,
    bool manualTitle = false,
  }) => importer.register(
    binding: binding,
    entry: _entry,
    title: title,
    manualTitle: manualTitle,
    newSeriesTitle: _seriesTitle,
    cancellation: cancellation,
  );

  Future<ComicDocument> prepare(SeriesId seriesId) async =>
      (await importer.prepareForReading(
        binding: binding,
        entry: _entry,
        title: _volumeTitle,
        seriesId: seriesId,
        cancellation: cancellation,
        deferCompanion: true,
      )).document;

  ManjianCompanion snapshot(
    String title, {
    List<String> parents = const [],
    bool mismatched = false,
  }) => ManjianCompanion.create(
    identity: mismatched
        ? CompanionIdentity(
            format: identity.format,
            fingerprint: identity.fingerprint,
            pageCount: identity.pageCount,
            pageMapDigest: identity.pageMapDigest,
            fileSize: identity.fileSize,
            firstPageDigests: ['f' * 64, identity.firstPageDigests.last],
          )
        : identity,
    documentHint: 'other-library',
    parents: parents,
    content: EditorialContent(
      metadata: {
        EditorialField.title: title,
        EditorialField.publisher: _restoredPublisher,
      },
      overridesChapters: true,
      chapters: [
        EditorialChapter(
          id: 'chapter-1',
          title: '第一话',
          pageIndex: 2,
          resource: '3.png',
        ),
        EditorialChapter(
          id: 'chapter-2',
          title: '第二话',
          pageIndex: 5,
          resource: '6.png',
        ),
      ],
    ),
  );

  void addSnapshot(ManjianCompanion snapshot, {bool revision = false}) =>
      transport.add(
        revision
            ? companionRevisionName(_fileName, snapshot.revision)
            : '$_fileName$companionSuffix',
        utf8.encode(snapshot.encode()),
      );
}

final class _BaiduTransport implements BaiduHttpTransport {
  final _files = <int, ({String name, Uint8List bytes, String md5})>{};

  void add(String name, List<int> bytes) {
    _files[_files.length + 1] = (
      name: name,
      bytes: Uint8List.fromList(bytes),
      md5: md5.convert(bytes).toString(),
    );
  }

  Map<String, Object> _metadata(int id) {
    final file = _files[id]!;
    return {
      'fs_id': id,
      'server_filename': file.name,
      'path': '$_folder/${file.name}',
      'size': file.bytes.length,
      'md5': file.md5,
      'isdir': 0,
      'server_mtime': 1700000000,
      'dlink': 'https://$_host/$id',
    };
  }

  @override
  Future<BaiduHttpResponse> getJson(
    Uri uri, {
    Map<String, String> headers = const {},
    CancellationToken? cancellation,
  }) async {
    cancellation?.throwIfCancelled();
    expect(uri.host, _host);
    final query = uri.queryParameters;
    final Iterable<int> ids;
    switch (query['method']) {
      case 'list':
        expect(query['dir'], _folder);
        ids = _files.keys;
      case 'filemetas':
        ids = (jsonDecode(query['fsids']!) as List).cast<int>();
      default:
        fail('Unexpected Baidu fixture request: ${query['method']}');
    }
    return BaiduHttpResponse(
      statusCode: 200,
      headers: const {},
      body: Uint8List.fromList(
        utf8.encode(
          jsonEncode({'errno': 0, 'list': ids.map(_metadata).toList()}),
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
    expect(uri.host, _host);
    final bytes = _files[int.parse(uri.pathSegments.single)]!.bytes;
    final range = RegExp(r'^bytes=(\d+)-(\d+)$').firstMatch(headers['Range']!)!;
    final start = int.parse(range[1]!);
    final end = int.parse(range[2]!);
    final body = Uint8List.sublistView(bytes, start, end + 1);
    expect(body.length, lessThanOrEqualTo(maxBytes));
    return BaiduHttpResponse(
      statusCode: 206,
      headers: {'content-range': 'bytes $start-$end/${bytes.length}'},
      body: body,
    );
  }
}
