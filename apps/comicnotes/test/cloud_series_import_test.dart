import 'dart:convert';
import 'dart:io';

import 'package:comicnotes/features/catalogs/online_catalog_service.dart';
import 'package:comicnotes/features/covers/cover_cache.dart';
import 'package:comicnotes_catalogs/comicnotes_catalogs.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import 'online_catalog_test_fixture.dart';
import 'remote_fixture.dart';
import 'support/cloud_opds_fixture.dart';
import 'support/web_chapter_images.dart';

const _origin = 'https://cloud.invalid';
final _feed = Uri.parse('$_origin/v1/opds/browse?path=books');
final _series = CatalogEntry(
  id: 'urn:manjian:opds:dir:7aae79775f9a3e4c7bda3e5625c2e367',
  title: '薰香花朵凛然绽放',
  sourceUri: Uri.parse('$_origin/v1/opds/catalog'),
  navigationUri: _feed,
  authors: const ['样本作者'],
  summary: '系列简介',
);

CatalogEntry _volume(int n, {String ext = 'cbz', String? title, Uri? source}) =>
    CatalogEntry(
      id: 'urn:manjian:opds:book:${n.toRadixString(16).padLeft(32, '0')}',
      title: title ?? '薰香花朵凜然綻放 第${n.toString().padLeft(2, '0')}卷.$ext',
      sourceUri: source ?? _feed,
      thumbnailUri: Uri.parse('$_origin/v1/opds/cover?path=$n.$ext'),
      links: [
        CatalogLink(
          uri: Uri.parse('$_origin/v1/opds/file?path=$n.$ext&token=secret'),
          rel: 'http://opds-spec.org/acquisition',
          mediaType: switch (ext) {
            'epub' => 'application/epub+zip',
            'pdf' => 'application/pdf',
            _ => 'application/vnd.comicbook+zip',
          },
        ),
      ],
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late CatalogTestFixture fixture;
  late OnlineCatalogService service;
  late CatalogConnection connection;
  int reads = 0;
  setUp(() async {
    fixture = await CatalogTestFixture.create();
    fixture.service.dispose();
    reads = 0;
    service = fixture.service = fixture.newService(
      readManjianBearerToken: () {
        reads++;
        return 'test-bearer';
      },
    )..attach();
    connection = service.syncBuiltinCloudConnection(
      signedIn: true,
      origin: _origin,
    )!;
  });
  tearDown(() async => fixture.close());

  int collect(List<CatalogEntry> entries, {bool Function(SeriesId)? visible}) =>
      service.collectCloudSeries(
        connection,
        _series,
        entries,
        isSeriesVisible: visible,
      );

  test(
    'one native series, existing reading version, incremental admission and sync',
    () async {
      final entries = [
        _volume(1, ext: 'epub'),
        _volume(2),
        _volume(3, ext: 'pdf'),
        _volume(4, title: '薰香花朵凛然绽放 第001-010话.cbz'),
        for (var i = 5; i <= 63; i++) _volume(i),
      ];
      final old = addOpdsEdition(
        fixture.catalog,
        existing: connection,
        entryId: entries[1].id,
        readAt: DateTime.utc(2026),
        id: 'opds-actual-read',
      );
      addOpdsEdition(
        fixture.catalog,
        existing: connection,
        entryId: entries[1].id,
        id: 'opds-unread-edition',
        version: 'v2',
      );
      expect(collect(entries), 63);
      final library = fixture.catalog.entries.toList()
        ..sort(
          (a, b) => a.publication.sortOrder.compareTo(b.publication.sortOrder),
        );
      expect(library, hasLength(63));
      expect(library.map((e) => e.series.id).toSet(), hasLength(1));
      final series = library.first.series;
      expect(series.title, _series.title);
      expect(series.author, '样本作者');
      expect(series.description, '系列简介');
      expect(library[0].publication.title, '第01卷');
      expect(library[0].publication.number, 1);
      expect(library[0].document.format, DocumentFormat.epub);
      expect(library[1].document.id, old.documentId);
      expect(library[1].progress?.pageIndex, 1);
      expect(
        service.store.savedEntry(connection.id, entries[1].id)?.favorite,
        true,
      );
      expect(library[2].document.format, DocumentFormat.pdf);
      expect(library[3].publication.title, '第001-010话');
      expect(library[3].publication.number, isNull);
      expect(library.where((e) => e.document.needsPreparation), hasLength(62));
      final before = jsonEncode(service.store.syncSnapshot().toJson());
      expect(collect(entries), 0);
      expect(jsonEncode(service.store.syncSnapshot().toJson()), before);
      expect(collect([...entries, _volume(64)]), 1);
      expect(fixture.catalog.entries, hasLength(64));
      expect(fixture.catalog.entries.map((e) => e.series.id).toSet(), {
        series.id,
      });
      expect(fixture.secretWrites, isEmpty);
      expect(fixture.secretReads, isEmpty);
      expect(reads, 0);
      final payload = jsonEncode(service.store.syncSnapshot().toJson());
      expect(payload, isNot(contains('secret')));
      expect(payload, isNot(contains('/v1/opds/file')));
      expect(payload, isNot(contains('/v1/opds/cover')));
      final receiver = await CatalogTestFixture.create();
      addTearDown(receiver.close);
      receiver.service.store.mergeSyncSnapshots([
        CatalogSyncSnapshot.decode(jsonDecode(payload)),
      ]);
      expect(receiver.catalog.entries, hasLength(64));
      expect(receiver.catalog.entries.map((e) => e.series.id).toSet(), {
        series.id,
      });
      expect(
        receiver.service.store.syncFeedUri(connection.id, entries[2].id),
        _feed,
      );
      expect(
        receiver.catalog.entries
            .singleWhere((e) => e.document.id == old.documentId)
            .progress
            ?.pageIndex,
        1,
      );
    },
  );

  test(
    'a private membership is neither exposed nor reassigned. No partial commit',
    () {
      final one = _volume(1), two = _volume(2);
      final resource = addOpdsEdition(
        fixture.catalog,
        existing: connection,
        entryId: one.id,
      );
      final manual = service.store.promote(
        resource.documentId,
        newSeriesTitle: '私人归属',
      );
      bool visible(SeriesId id) => id != manual.series.id;
      expect(
        service.store.collectedEntries(connection.id, [
          one.id,
        ], visibility: service.store.visibility(visible)),
        isEmpty,
      );
      expect(() => collect([two, one], visible: visible), throwsStateError);
      expect(service.store.savedEntry(connection.id, two.id), isNull);
      expect(collect([one, two]), 1);
      expect(fixture.catalog.entries, hasLength(2));
      expect(
        service.store
            .collectedEntries(
              connection.id,
              [one.id, two.id],
              visibility: CatalogVisibility.unrestricted,
              preferredSeries: cloudSeriesId(connection, _series),
            )
            .keys
            .first,
        two.id,
      );
      expect(
        fixture.catalog.entries
            .singleWhere((e) => e.document.id == resource.documentId)
            .series
            .id,
        manual.series.id,
      );
    },
  );

  test(
    'stale account, unsafe feed or failed insert never admit a partial series',
    () {
      expect(
        () => collect([
          _volume(1),
          _volume(2, source: Uri.parse('$_feed&token=secret')),
        ]),
        throwsStateError,
      );
      expect(fixture.catalog.entries, isEmpty);
      fixture.db.execute(
        """CREATE TRIGGER reject_second BEFORE INSERT ON publications
      WHEN NEW.number=2 BEGIN SELECT RAISE(ABORT,'test'); END""",
      );
      expect(() => collect([_volume(1), _volume(2)]), throwsA(anything));
      expect(fixture.catalog.entries, isEmpty);
      expect(service.store.savedEntries(), isEmpty);
      expect(fixture.db.select('SELECT * FROM document_replicas'), isEmpty);
      expect(fixture.db.select('SELECT * FROM series'), isEmpty);
      service.syncBuiltinCloudConnection(signedIn: false, origin: _origin);
      expect(() => collect([_volume(1)]), throwsA(isA<CatalogException>()));
    },
  );

  test(
    'only thumbnails on demand, then authenticated feed recovery and range reading',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final archive = remoteArchive(count: 2);
      final image = img.encodePng(img.Image(width: 12, height: 16));
      final requests = <String>[];
      final first = _volume(1);
      server.listen((request) async {
        expect(request.headers.value('authorization'), 'Bearer test-bearer');
        final reply = request.response;
        final path = request.uri.path;
        requests.add(path);
        if (path == '/v1/opds/cover') {
          reply.headers.contentType = ContentType('image', 'png');
          reply.add(image);
        } else if (path == '/v1/opds/browse') {
          reply.headers.contentType = ContentType(
            'application',
            'atom+xml',
            charset: 'utf-8',
          );
          reply.write(
            '''<feed xmlns="$atomNamespace"><id>series</id><title>Series</title>
          <entry><id>${first.id}</id><title>Book 1</title>
          <link rel="http://opds-spec.org/acquisition" type="application/vnd.comicbook+zip" href="/v1/opds/file?path=1.cbz"/>
          <link rel="http://opds-spec.org/image/thumbnail" type="image/png" href="/v1/opds/cover?path=1.cbz"/>
          </entry></feed>''',
          );
        } else {
          expect(path, '/v1/opds/file');
          expect(request.uri.queryParameters, {'path': '1.cbz'});
          final range = RegExp(
            r'^bytes=(\d+)-(\d+)$',
          ).firstMatch(request.headers.value('range')!)!;
          final start = int.parse(range[1]!), end = int.parse(range[2]!);
          reply.statusCode = 206;
          reply.headers.contentType = ContentType.binary;
          reply.headers.set('ETag', '"archive"');
          reply.headers.set(
            'Content-Range',
            'bytes $start-$end/${archive.length}',
          );
          reply.contentLength = end - start + 1;
          reply.add(archive.sublist(start, end + 1));
        }
        await reply.close();
      });
      await HttpOverrides.runWithHttpOverrides(() async {
        expect(collect([first, _volume(2)]), 2);
        expect(requests, isEmpty);
        final id = service.store
            .resourcesForEntry(connection.id, first.id)
            .single
            .documentId;
        final document = fixture.documents.documentById(id)!;
        final covers = CoverCache(
          directory: '${fixture.dir.path}/covers',
          openDocument: (_) => throw StateError('No body'),
        )..loadCatalogCover = service.loadCloudCover;
        addTearDown(covers.dispose);
        expect(await covers.load(document, cachedOnly: true), isNull);
        expect(await covers.load(document), isNotNull);
        expect(await covers.readCachedBytes(document), isNotNull);
        expect(requests, ['/v1/opds/cover']);
        expect(fixture.vault, isEmpty);
        expect(fixture.documents.documentById(id)!.needsPreparation, true);
        final opened = await service.open(id, null);
        try {
          expect(opened.pageCount, 2);
          expect(fixture.documents.documentById(id)!.pageCount, 2);
          expect(requests[1], '/v1/opds/browse');
          expect(requests.last, '/v1/opds/file');
          expect(
            fixture.catalog.entries.where((e) => e.document.needsPreparation),
            hasLength(1),
          );
        } finally {
          await opened.close();
        }
        service.syncBuiltinCloudConnection(signedIn: false, origin: _origin);
        final previous = requests.length;
        expect(await service.loadCloudCover(id), isNull);
        expect(
          await covers.readCachedBytes(fixture.documents.documentById(id)!),
          isNotNull,
        );
        expect(requests.length, previous);
        service.syncBuiltinCloudConnection(signedIn: true, origin: _origin);
        expect(await service.loadCloudCover(id), isNotNull);
        expect(requests.skip(previous), ['/v1/opds/browse', '/v1/opds/cover']);
      }, ChapterImageFixture(server.port, host: 'cloud.invalid'));
    },
  );
}
