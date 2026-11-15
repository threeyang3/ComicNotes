import 'dart:convert';
import 'dart:io';

import 'package:comicnotes/features/discovery/discovery_store.dart';
import 'package:comicnotes/features/discovery/wikipedia_publication.dart';
import 'package:comicnotes/features/discovery/wikipedia_publication_client.dart';
import 'package:comicnotes/features/discovery/wikipedia_publication_service.dart';
import 'package:comicnotes/features/library/series_related_links_store.dart';
import 'package:comicnotes/features/notes/note_attachments.dart';
import 'package:comicnotes/features/sync/notes_sync_data.dart';
import 'package:comicnotes/features/sync/nutstore_sync.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import '../test/fixtures/ipad_metadata_sync.dart';

void main() {
  const runPath = String.fromEnvironment('MANJIAN_IPAD_METADATA_FIXTURE_DIR');
  test(
    'Mac publishes synced metadata to the iPad fixture server',
    () async {
      expect(Platform.isMacOS, isTrue);
      expect(p.isAbsolute(runPath), isTrue);
      final run = Directory(runPath);
      final journal = await run.createTemp('mac-library.');
      addTearDown(() => journal.delete(recursive: true));

      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final dav = _FixtureDav();
      server.listen(dav.handle);
      addTearDown(() => server.close(force: true));
      final endpoint = Uri.parse('http://127.0.0.1:${server.port}/dav/');
      final database = sqlite3.open(p.join(journal.path, 'comicnotes.sqlite'));
      final catalog = SqliteLibraryCatalog(database);
      addTearDown(catalog.close);
      final source = metadataDAVSource(
        endpoint,
        const SourceId('metadata-mac'),
      );
      addTearDown(source.dispose);
      final accounts = SqliteSourceAccountStore(database)
        ..save(metadataDAVAccount(source.id));
      final sync = NutstoreSyncController(
        settings: File(p.join(journal.path, 'nutstore-sync.json')),
        notes: NotesSyncData(
          store: SqliteAnnotationStore(database),
          attachments: NoteAttachments(
            p.join(journal.path, 'note-attachments'),
          ),
        ),
        catalog: catalog,
        accounts: accounts,
        registry: SourceRegistry([source]),
      )..setPollingPaused(true);
      addTearDown(sync.dispose);

      catalog.add(
        LibraryEntry(
          series: Series(
            id: metadataSeries,
            title: metadataTitle,
            author: metadataAuthor,
            description: metadataDescription,
          ),
          publication: const Publication(
            id: metadataVolume,
            seriesId: metadataSeries,
            title: metadataVolumeTitle,
            number: 1,
          ),
          document: Document(
            id: metadataDocument,
            format: DocumentFormat.cbz,
            pageCount: 3,
            fingerprint: 'a' * 64,
          ),
        ),
      );
      catalog.saveDocumentEdition(metadataDocument, metadataEdition);
      SeriesRelatedLinksStore(
        database,
      ).add(metadataSeries, url: metadataLinkUrl, label: metadataLinkTitle);
      DiscoveryStore(database).applyMetadata(metadataSeries.value, {
        'id': metadataBangumiId,
        'name': metadataTitle,
        'author': metadataAuthor,
        'summary': metadataDescription,
        'publisher': metadataPublisher,
        'score': 8.6,
        'tags': [metadataTag],
      });
      final range = WikipediaPublicationRange(
        section: const [metadataReferenceSection],
        headers: const ['日本', '發售日期'],
        records: const [
          WikipediaVolumeRecord(
            volume: 1,
            status: WikipediaVolumeStatus.released,
            date: metadataReferenceDate,
          ),
        ],
        anchor: metadataReferenceSection,
      );
      WikipediaPublicationService(database).save(
        metadataSeries.value,
        WikipediaPublicationPreview(
          page: const WikipediaPageIdentity(
            pageId: 8107,
            title: metadataReferenceTitle,
          ),
          revision: 312,
          fetchedAt: DateTime.utc(2026, 11, 15),
          result: WikipediaPublicationParse(ranges: [range], reasons: []),
        ),
        range: range,
        userLabel: '普通版',
      );
      await sync.chooseFolder(source.id, metadataDAVFolder);
      expect(sync.message, isNull);
      expect(sync.lastPublishedSnapshotAt, isNotNull);
      final published = dav.files.keys.where(
        (path) => path.contains('/manjian-progress-') && path.endsWith('.json'),
      );
      expect(published, hasLength(1));
      stdout.writeln(
        'Mac metadata DAV listening at port ${server.port}. '
        'Published ${published.length} library snapshot and '
        '${dav.files.length} total files.',
      );
      final ready = File(p.join(run.path, 'metadata-dav-url.tmp'));
      await ready.writeAsString('$endpoint\n', flush: true);
      await ready.rename(p.join(run.path, 'metadata-dav-url'));

      final stop = File(p.join(run.path, 'stop'));
      final limit = Stopwatch()..start();
      while (!await stop.exists()) {
        if (limit.elapsed >= const Duration(minutes: 10)) {
          fail('Timed out waiting for the iPad metadata fixture runner.');
        }
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
      expect(dav.peerReads, greaterThan(0));
      stdout.writeln('iPad fetched ${dav.peerReads} Mac library snapshot(s).');
    },
    timeout: const Timeout(Duration(minutes: 11)),
  );
}

final class _FixtureDav {
  static const _root = '/dav/Sync/Manjian Sync/';
  static final _authorization =
      'Basic ${base64.encode(utf8.encode('$metadataDAVUsername:$metadataDAVPassword'))}';
  final directories = <String>{};
  final files = <String, List<int>>{};
  int peerReads = 0;

  Future<void> handle(HttpRequest request) async {
    final path = Uri.decodeComponent(request.uri.path);
    final response = request.response;
    if (request.headers.value(HttpHeaders.authorizationHeader) !=
        _authorization) {
      response.statusCode = HttpStatus.unauthorized;
    } else if (!path.startsWith(_root)) {
      response.statusCode = HttpStatus.notFound;
    } else {
      switch (request.method) {
        case 'PROPFIND':
          if (!directories.contains(path)) {
            response.statusCode = HttpStatus.notFound;
            break;
          }
          final rows = [
            _row(path),
            if (request.headers.value('Depth') == '1')
              for (final entry in files.entries)
                if (entry.key.startsWith(path) &&
                    !entry.key.substring(path.length).contains('/'))
                  _row(entry.key, bytes: entry.value.length),
          ];
          response
            ..statusCode = 207
            ..headers.contentType = ContentType('application', 'xml')
            ..write('<multistatus xmlns="DAV:">${rows.join()}</multistatus>');
        case 'MKCOL':
          response.statusCode = directories.add(path)
              ? HttpStatus.created
              : HttpStatus.methodNotAllowed;
        case 'GET':
          if (files[path] case final bytes?) {
            if (path.contains('/manjian-progress-')) peerReads++;
            response.add(bytes);
          } else {
            response.statusCode = HttpStatus.notFound;
          }
        case 'PUT':
          final existing = files.containsKey(path);
          files[path] = await request.fold<List<int>>(
            [],
            (bytes, part) => bytes..addAll(part),
          );
          response.statusCode = existing
              ? HttpStatus.noContent
              : HttpStatus.created;
        case 'MOVE':
          final location = request.headers.value('Destination');
          final destination = location == null ? null : Uri.tryParse(location);
          final target = Uri.decodeComponent(destination?.path ?? '');
          if (!target.startsWith(_root) || !files.containsKey(path)) {
            response.statusCode = HttpStatus.notFound;
          } else if (files.containsKey(target)) {
            response.statusCode = HttpStatus.conflict;
          } else {
            files[target] = files.remove(path)!;
            response.statusCode = HttpStatus.created;
          }
        case 'DELETE':
          files.remove(path);
          response.statusCode = HttpStatus.noContent;
        default:
          response.statusCode = HttpStatus.methodNotAllowed;
      }
    }
    await response.close();
  }

  static String _row(String path, {int? bytes}) =>
      '<response><href>${Uri(path: path)}</href><propstat><prop>'
      '<resourcetype>${bytes == null ? '<collection/>' : ''}</resourcetype>'
      '${bytes == null ? '' : '<getcontentlength>$bytes</getcontentlength>'}'
      '</prop><status>HTTP/1.1 200 OK</status></propstat></response>';
}
