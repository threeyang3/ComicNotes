import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:comicnotes/features/accounts/cloud_accounts.dart';
import 'package:comicnotes/features/discovery/discovery_store.dart';
import 'package:comicnotes/features/discovery/wikipedia_publication.dart';
import 'package:comicnotes/features/discovery/wikipedia_publication_client.dart';
import 'package:comicnotes/features/discovery/wikipedia_publication_service.dart';
import 'package:comicnotes/features/library/series_related_links_store.dart';
import 'package:comicnotes/features/library/local_import_removal.dart';
import 'package:comicnotes/features/notes/note_attachments.dart';
import 'package:comicnotes/features/notes/note_export_service.dart';
import 'package:comicnotes/features/settings/sync_settings_status.dart';
import 'package:comicnotes/features/sync/notes_sync_data.dart';
import 'package:comicnotes/features/sync/nutstore_sync.dart';
import 'package:comicnotes/features/sync/personal_data_sync_data.dart';
import 'package:comicnotes/features/reviews/personal_review.dart';
import 'package:comicnotes/features/reviews/personal_review_store.dart';
import 'package:comicnotes/features/reading_stats/reading_statistics_store.dart';
import 'package:comicnotes/features/sync/epub_study_sync_data.dart';
import 'package:comicnotes/features/sync/reading_progress_sync.dart';
import 'package:comicnotes/features/reader/reader_preferences_store.dart';
import 'package:comicnotes/features/reader/epub_reader_state.dart';
import 'package:comicnotes/features/light_novel/light_novel_store.dart';
import 'package:comicnotes/features/upload/baidu_import_upload.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_source_baidu/comicnotes_source_baidu.dart';
import 'package:comicnotes_source_quark/comicnotes_source_quark.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:sqlite3/sqlite3.dart';

import 'support/cloud_opds_fixture.dart';

import 'remote_fixture.dart';

const _directory = '/dav/Sync/Manjian Sync/';
const _incrementalDirectory = '/dav/Sync/Manjian Sync Incremental/';
final _target = SourceLocator('webdav:/Sync/');
const _document = DocumentId('volume-1');
const _series = SeriesId('series-1');
const _publication = PublicationId('publication-1');
const _davUser = 'fixture@example.com';
const _davPassword = 'fixture-webdav-password';
const _baiduCredentialRef = 'local/keychain/baidu-ref';
const _origin = '/first-device/original/volume.cbz';

// Frozen v1 payload. Keep it independent of the production serializers.
const _historicalV1 = '''{
  "version": 1,
  "notes": {
    "format": "manjian-notes-sync", "version": 1,
    "records": [{"note": {
      "id": "legacy-note", "documentId": "legacy-volume", "pageId": "legacy-page",
      "publicationId": "legacy-publication", "pageIndex": 1,
      "kind": "bookmark", "body": "旧版笔记正文", "title": "旧版笔记标题",
      "reviewStatus": "organized", "deletedAt": null, "source": null,
      "region": null, "style": {"color": 4284724893, "strokeWidth": 2.0, "opacity": 1.0},
      "tags": ["旧标签"], "coordinateSpaceVersion": 1,
      "createdAt": "2026-11-01T00:00:00.000Z", "updatedAt": "2026-11-02T00:00:00.000Z"
    }}],
    "deleted": ["already-deleted-note"]
  },
  "reading": {
    "version": 1,
    "progress": [["cbz", "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb", 2, 1, true, "2026-11-02T00:00:00.000Z"]],
    "library": [{
      "series": {"id": "legacy-series", "title": "旧版漫画", "author": null,
        "createdAt": "2026-11-01T00:00:00.000Z", "updatedAt": "2026-11-01T00:00:00.000Z"},
      "publication": {"id": "legacy-publication", "title": "第一卷", "type": "volume",
        "number": 1, "sortOrder": 0, "releaseDate": null},
      "document": {"id": "legacy-volume", "format": "cbz", "title": null, "pageCount": 2,
        "fingerprint": "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb",
        "createdAt": "2026-11-01T00:00:00.000Z", "updatedAt": "2026-11-01T00:00:00.000Z"},
      "edition": null, "editionIsManual": false, "locations": ["/legacy/第一卷.cbz"]
    }],
    "libraryDeleted": ["already-deleted-volume"]
  },
  "accounts": [{"provider": "baidu", "accountId": "123456", "authProfileId": "development:fixture", "displayName": "旧版网盘"}]
}''';
const _oldFile =
    '${_directory}manjian-progress-00000000-0000-4000-8000-000000000001.json';

void main() {
  for (final incremental in [false, true]) {
    test(
      'OPDS round trip over WebDAV with images (incremental=$incremental)',
      () async {
        final temp = await Directory.systemTemp.createTemp('opds-dav-');
        addTearDown(() => temp.delete(recursive: true));
        final dav = await _DavFixture.start();
        final a = _device(temp, dav.endpoint, 'opds-a')..setPollingPaused(true);
        final b = _device(temp, dav.endpoint, 'opds-b')..setPollingPaused(true);
        final date = DateTime.utc(2026, 12, 15);
        final edition = addOpdsEdition(a.catalog, readAt: date);
        final id = edition.documentId;
        final note = Annotation(
          id: 'dav-note',
          documentId: id.value,
          pageId: 'opds-book-page-1',
          pageIndex: 1,
          publicationId: 'external-view-opds-book',
          kind: AnnotationKind.pageNote,
          body: '摘录',
          createdAt: date,
          updatedAt: date,
        );
        a.notes.store.save(note);
        final png = image.encodePng(image.Image(width: 4, height: 3));
        await a.notes.attachments.restoreExact(
          note,
          ResolvedAnnotationImage(
            bytes: png,
            quality: AnnotationImageQuality.original,
            alreadyCropped: true,
          ),
        );
        await a.chooseFolder(
          const SourceId('opds-a'),
          _target,
          incremental: incremental,
        );
        expect(a.message, isNull);
        await b.chooseFolder(
          const SourceId('opds-b'),
          _target,
          incremental: incremental,
        );
        expect(b.message, isNull);
        final target = b.catalog.onlineCatalogs;
        expect(target.isConnected(edition.connectionId), isFalse);
        expect(target.savedEntries(recentOnly: true).single.favorite, isTrue);
        expect(target.progressForDocument(id)?.pageIndex, 1);
        expect(b.notes.store.forDocument(id.value).single.body, '摘录');
        expect((await b.notes.attachments.read(note))?.bytes, png);
        expect(b.catalog.entries, isEmpty);
        target.setFavorite(edition.connectionId, edition.entryId, false);
        target.saveLocalMetadata(
          edition.connectionId,
          edition.entryId,
          title: '自定义书名',
        );
        b.notes.store.delete(note.id);
        await b.syncNow();
        expect(b.message, isNull);
        await a.syncNow();
        expect(a.message, isNull);
        expect(
          a.catalog.onlineCatalogs.savedEntries().single.favorite,
          isFalse,
        );
        expect(a.catalog.onlineCatalogs.savedEntries().single.title, '自定义书名');
        expect(a.notes.store.forDocument(id.value), isEmpty);
        expect(
          a.catalog.onlineCatalogs.isConnected(edition.connectionId),
          isTrue,
        );
      },
    );

    test(
      'personal sidecar exchanges, deduplicates and preserves conflicts (incremental=$incremental)',
      () async {
        final temp = await Directory.systemTemp.createTemp('personal-sidecar-');
        addTearDown(() => temp.delete(recursive: true));
        final dav = await _DavFixture.start();
        final owners =
            <
              String,
              ({
                SqlitePersonalDataStore journal,
                PersonalReviewStore reviews,
                ReadingStatisticsStore statistics,
              })
            >{};
        void attach(
          String name,
          Database db,
          NutstoreSyncController controller,
        ) {
          final journal = SqlitePersonalDataStore(db);
          final reviews = PersonalReviewStore(db, personalData: journal);
          final statistics = ReadingStatisticsStore(db, journal);
          SqliteVocabularyStore(db, personalData: journal);
          SqliteTranslationStore(db, personalData: journal);
          controller.attachPersonalData(PersonalDataSyncData(journal));
          owners[name] = (
            journal: journal,
            reviews: reviews,
            statistics: statistics,
          );
          addTearDown(() async {
            controller.attachPersonalData(null);
            reviews.dispose();
            statistics.dispose();
            await journal.dispose();
          });
        }

        final a = _device(
          temp,
          dav.endpoint,
          'personal-a',
          onOpened: (db, controller) => attach('a', db, controller),
        );
        final b = _device(
          temp,
          dav.endpoint,
          'personal-b',
          onOpened: (db, controller) => attach('b', db, controller),
        );
        final legacy = _device(temp, dav.endpoint, 'old-personal-reader');
        for (final controller in [a, b, legacy]) {
          controller.setPollingPaused(true);
        }
        final reviewTarget = ReviewTarget.series(_series);
        void save(String owner, String comment) {
          final store = owners[owner]!.reviews;
          store.save(
            reviewTarget,
            rating: 8,
            comment: comment,
            expectedRevision: store.get(reviewTarget)?.revision ?? 0,
          );
        }

        save('a', '最初短评');
        final started = DateTime.utc(2026, 11, 19);
        owners['a']!.statistics.save(
          ReadingTimeSession(
            id: 'reading-session',
            localDay: '2026-11-19',
            target: const ReadingActivityTarget(
              documentId: 'volume-1',
              publicationId: 'publication-1',
              seriesId: 'series-1',
              documentTitle: '第一卷',
              seriesTitle: '测试系列',
            ),
            startedAt: started,
            updatedAt: started.add(const Duration(minutes: 1)),
            elapsedMilliseconds: 60000,
          ),
        );
        await a.chooseFolder(
          const SourceId('personal-a'),
          _target,
          incremental: incremental,
        );
        await b.chooseFolder(
          const SourceId('personal-b'),
          _target,
          incremental: incremental,
        );
        expect(a.message, isNull);
        expect(b.message, isNull);
        expect(owners['b']!.reviews.get(reviewTarget)!.comment, '最初短评');
        expect(owners['b']!.statistics.summary().total, 60000);
        await b.syncNow();
        expect(owners['b']!.statistics.summary().total, 60000);
        await legacy.chooseFolder(
          const SourceId('old-personal-reader'),
          _target,
          incremental: incremental,
        );
        expect(legacy.message, isNull);
        final source =
            a.registry.require(const SourceId('personal-a'))
                as WebDavStorageSource;
        final storage = source.syncStorage(_target, incremental: incremental);
        final names = await storage.listSyncManifests();
        expect(names.personalData, hasLength(2));
        final ownName = 'manjian-personal-data-${a.target!.deviceId}.json';
        final oldBytes = (await storage.readPersonalDataManifest(ownName))!;
        final legacyManifest =
            jsonDecode(
                  utf8.decode(
                    (await storage.readManifest(
                      'manjian-progress-${a.target!.deviceId}.json',
                    ))!,
                  ),
                )
                as Map;
        expect(legacyManifest.keys, isNot(contains('personalData')));
        expect(utf8.decode(oldBytes), isNot(contains('credentialRef')));
        // Offline edits must remain separate until an explicit choice.
        save('a', '设备甲的修改');
        save('b', '设备乙的修改');
        await a.syncNow();
        await b.syncNow();
        await a.syncNow();
        expect(a.personalData!.conflicts, hasLength(1));
        expect(a.lastReport?.conflicts, 1);
        expect(a.lastReport?.details, contains('上次核对发现 1 项冲突'));
        final candidates = a.personalData!.conflicts.single;
        expect(candidates.map((row) => row.value!['comment']).toSet(), {
          '设备甲的修改',
          '设备乙的修改',
        });
        final selected = candidates.firstWhere(
          (row) => row.value!['comment'] == '设备乙的修改',
        );
        a.personalData!.resolve(
          selected,
          expectedToken: owners['a']!.journal.token(selected.kind, selected.id),
        );
        await a.syncNow();
        await b.syncNow();
        expect(b.personalData!.conflicts, isEmpty);
        expect(owners['b']!.reviews.get(reviewTarget)!.comment, '设备乙的修改');
        owners['b']!.reviews.clear(
          reviewTarget,
          expectedRevision: owners['b']!.reviews.get(reviewTarget)!.revision,
        );
        await b.syncNow();
        await a.syncNow();
        await storage.writePersonalDataManifest(
          'manjian-personal-data-00000000-0000-4000-8000-000000000123.json',
          oldBytes,
        );
        await a.syncNow();
        expect(owners['a']!.reviews.get(reviewTarget)!.deleted, isTrue);
        expect(owners['a']!.statistics.summary().total, 60000);
        // Unreadable own files are never replaced by a partial local snapshot.
        final directory = incremental ? _incrementalDirectory : _directory;
        final damaged =
            '{"format":"manjian-personal-data","version":99,"records":[]}';
        dav.files['$directory$ownName'] = utf8.encode(damaged);
        await a.syncNow();
        expect(a.message, contains('无法识别或校验失败'));
        expect(utf8.decode(dav.files['$directory$ownName']!), damaged);
        expect(owners['a']!.reviews.get(reviewTarget)!.deleted, isTrue);
      },
    );
  }

  for (final incremental in [false, true]) {
    test(
      'failed chunks preserve the head and retry publishes a bare V3 pointer '
      'verified in each folder (incremental=$incremental)',
      () async {
        final directory = incremental ? _incrementalDirectory : _directory;
        final temp = await Directory.systemTemp.createTemp('personal-chunks-');
        addTearDown(() => temp.delete(recursive: true));
        final dav = await _DavFixture.start();
        SqlitePersonalDataStore attach(
          Database db,
          NutstoreSyncController controller, {
          int maximum = SqlitePersonalDataStore.maximumRecords,
        }) {
          final journal = SqlitePersonalDataStore(
            db,
            maximumStoredVersions: maximum,
          );
          journal.registerKind(
            'vocabulary',
            validate: (_, _) {},
            project: (_, _) {},
          );
          controller.attachPersonalData(PersonalDataSyncData(journal));
          controller.setPollingPaused(true);
          addTearDown(() async {
            controller.attachPersonalData(null);
            await journal.dispose();
          });
          return journal;
        }

        late final SqlitePersonalDataStore sender;
        final a = _device(
          temp,
          dav.endpoint,
          'personal-chunks-a',
          onOpened: (db, controller) => sender = attach(db, controller),
        );
        sender.write('vocabulary', 'old', null);
        await a.chooseFolder(
          const SourceId('personal-chunks-a'),
          _target,
          incremental: incremental,
        );
        final ownName = 'manjian-personal-data-${a.target!.deviceId}.json';
        final deviceId = a.target!.deviceId;
        final oldManifest = dav.files['$directory$ownName']!;
        for (var i = 0; i < 26; i++) {
          sender.write('vocabulary', 'word-$i', {'human': '日' * 110000});
        }
        final objectDirectory =
            '${directory}personal-data-objects/${a.target!.deviceId}/';
        var successfulObjectMoves = 0;
        dav.failMoveWhen = (target) =>
            target.startsWith(objectDirectory) && successfulObjectMoves++ == 1;
        await a.syncNow();
        expect(a.message, contains('可稍后重试'));
        expect(dav.files['$directory$ownName'], oldManifest);
        final interruptedObjects = dav.files.keys
            .where((path) => path.startsWith(objectDirectory))
            .toSet();
        expect(interruptedObjects, hasLength(1));
        expect(interruptedObjects.single, isNot(contains('manjian-pending-')));

        await a.syncNow();
        expect(a.message, isNull);
        final headBytes = dav.files['$directory$ownName']!;
        final head = jsonDecode(utf8.decode(headBytes)) as Map;
        expect(
          dav.files['${directory}bases/${sha256.convert(headBytes)}.json'],
          isNull,
        );
        expect(head['version'], 3);
        expect(head['device'], ownName);
        final descriptors = head['chunks'] as List;
        expect(descriptors, hasLength(3));
        for (final chunk in descriptors) {
          final id = chunk['object'] as String;
          final path = '$objectDirectory${id[0]}/$id.json';
          final bytes = dav.files[path]!;
          expect(bytes.length, chunk['bytes']);
          expect(sha256.convert(bytes).toString(), chunk['sha256']);
          expect(interruptedObjects, isNot(contains(path)));
        }
        expect(dav.files[interruptedObjects.single], isNotNull);
        await a.syncNow();
        expect(a.message, isNull);
        expect(dav.files['$directory$ownName'], headBytes);

        late final SqlitePersonalDataStore receiver;
        final b = _device(
          temp,
          dav.endpoint,
          'personal-chunks-b',
          onOpened: (db, controller) =>
              receiver = attach(db, controller, maximum: 1),
        );
        await b.chooseFolder(
          const SourceId('personal-chunks-b'),
          _target,
          incremental: incremental,
        );
        expect(b.message, contains('超过同步容量'));
        expect(receiver.allVersions(), isEmpty);
        expect(sender.selected('vocabulary', 'old')!.deleted, isTrue);

        // A restore may copy the head ahead of its objects. Choosing the
        // folder keeps the device ID but must verify the new object paths.
        const restoredRoot = '/dav/Restored/';
        final restoredDirectory = directory.replaceFirst(
          '/dav/Sync/',
          restoredRoot,
        );
        dav
          ..folders.add(restoredRoot)
          ..directories.addAll([restoredRoot, restoredDirectory])
          ..files['$restoredDirectory$ownName'] = headBytes;
        final restoredTarget = SourceLocator('webdav:/Restored/');
        await a.chooseFolder(
          const SourceId('personal-chunks-a'),
          restoredTarget,
          incremental: incremental,
        );
        expect(a.target!.deviceId, deviceId);
        expect(a.message, contains('无法识别或校验失败'));
        expect(a.lastSuccessfulSyncAt, isNull);
        expect(nutstoreSettingsStatus(a).text, '同步需查看');
        expect(dav.files['$restoredDirectory$ownName'], headBytes);
        expect(
          dav.transfers.any(
            (transfer) =>
                transfer.method == 'GET' &&
                transfer.path.startsWith(
                  '${restoredDirectory}personal-data-objects/',
                ),
          ),
          isTrue,
        );

        final restoredObjects = objectDirectory.replaceFirst(
          directory,
          restoredDirectory,
        );
        dav.directories.addAll([
          '${restoredDirectory}personal-data-objects/',
          restoredObjects,
        ]);
        for (final chunk in descriptors) {
          final id = chunk['object'] as String;
          final shard = id[0];
          dav.directories.add('$restoredObjects$shard/');
          dav.files['$restoredObjects$shard/$id.json'] =
              dav.files['$objectDirectory$shard/$id.json']!;
        }
        await a.syncNow();
        expect(a.message, isNull);
        expect(a.lastSuccessfulSyncAt, isNotNull);
        expect(nutstoreSettingsStatus(a).text, '已就绪');
        expect(dav.files['$restoredDirectory$ownName'], headBytes);
      },
    );
  }

  test(
    'maintenance requires a valid own head while a broken peer warns',
    () async {
      final temp = await Directory.systemTemp.createTemp('personal-gc-owner-');
      addTearDown(() => temp.delete(recursive: true));
      final dav = await _DavFixture.start();
      const device = SourceId('personal-gc');
      final controller = _device(
        temp,
        dav.endpoint,
        device.value,
        onOpened: (db, controller) {
          final journal = SqlitePersonalDataStore(db);
          journal.registerKind(
            'vocabulary',
            validate: (_, _) {},
            project: (_, _) {},
          );
          journal.write('vocabulary', 'removed-word', null);
          controller.attachPersonalData(PersonalDataSyncData(journal));
          controller.setPollingPaused(true);
          addTearDown(() async {
            controller.attachPersonalData(null);
            await journal.dispose();
          });
        },
      );
      await controller.chooseFolder(device, _target);
      expect(controller.message, isNull);
      final deviceId = controller.target!.deviceId;
      final ownName = 'manjian-personal-data-$deviceId.json';
      final ownFile = '$_directory$ownName';
      final original = dav.files[ownFile]!;
      final bytes = utf8.encode('[{}]');
      final id =
          '00000000-0000-4000-8000-000000000123-${sha256.convert(bytes)}';
      final storage =
          (controller.registry.require(device) as WebDavStorageSource)
              .syncStorage(_target);
      await storage.writePersonalDataObjects(ownName, {id: bytes});
      final ownObjects = '${_directory}personal-data-objects/$deviceId/';
      final orphan = '${id[0]}/$id.json';
      dav.files['${ownObjects}unreferenced.json'] = utf8.encode(
        jsonEncode({
          'version': 1,
          'objects': {orphan: DateTime.utc(2020).millisecondsSinceEpoch},
        }),
      );

      // A freshly selected target forces a new maintenance pass.
      dav.files[ownFile] = utf8.encode('{bad');
      await controller.chooseFolder(device, _target);
      expect(controller.message, contains('无法识别或校验失败'));
      expect(dav.files['$ownObjects$orphan'], bytes);

      dav.files[ownFile] = original;
      dav.files['${_directory}manjian-personal-data-00000000-0000-4000-8000-000000000456.json'] =
          utf8.encode('{bad');
      await controller.chooseFolder(device, _target);
      expect(controller.message, contains('无法识别或校验失败'));
      expect(dav.files['$ownObjects$orphan'], isNull);
      expect(dav.files[ownFile], original);
    },
  );

  test(
    'personal reading checkpoints batch separately from manual edits',
    () async {
      final delays = <Duration>[];
      await runZoned(
        () async {
          final temp = await Directory.systemTemp.createTemp('personal-batch-');
          addTearDown(() => temp.delete(recursive: true));
          final dav = await _DavFixture.start();
          late final SqlitePersonalDataStore journal;
          final controller = _device(
            temp,
            dav.endpoint,
            'personal-batch',
            onOpened: (db, sync) {
              journal = SqlitePersonalDataStore(db);
              for (final kind in ['reading-time', 'vocabulary']) {
                journal.registerKind(
                  kind,
                  validate: (_, _) {},
                  project: (_, _) {},
                );
              }
              sync.attachPersonalData(PersonalDataSyncData(journal));
              addTearDown(() async {
                sync.attachPersonalData(null);
                await journal.dispose();
              });
            },
          );
          controller.setPollingPaused(true);
          await controller.chooseFolder(
            const SourceId('personal-batch'),
            _target,
          );
          final ownName =
              'manjian-personal-data-${controller.target!.deviceId}.json';
          delays.clear();
          for (final milliseconds in [30000, 60000, 90000]) {
            journal.write('reading-time', 'fixture-session', {
              'elapsedMilliseconds': milliseconds,
            });
            await Future<void>.delayed(Duration.zero);
          }
          expect(
            delays.where((delay) => delay == const Duration(minutes: 2)),
            hasLength(1),
          );
          expect(delays, isNot(contains(const Duration(seconds: 8))));
          expect(dav.files.containsKey('$_directory$ownName'), isFalse);
          expect(
            journal
                .selected('reading-time', 'fixture-session')!
                .value!['elapsedMilliseconds'],
            90000,
          );

          journal.write('vocabulary', 'user-initiated', {'note': '明确编辑'});
          await Future<void>.delayed(Duration.zero);
          expect(delays, contains(const Duration(seconds: 8)));
          await controller.syncNow();
          final published = utf8.decode(dav.files['$_directory$ownName']!);
          expect(published, contains('90000'));
          expect(published, contains('明确编辑'));
        },
        zoneSpecification: ZoneSpecification(
          createTimer: (self, parent, zone, delay, run) {
            delays.add(delay);
            return parent.createTimer(zone, delay, run);
          },
        ),
      );
    },
  );

  for (final incremental in [false, true]) {
    test(
      'EPUB reading sidecar integrates without changing legacy envelopes (incremental=$incremental)',
      () async {
        final temp = await Directory.systemTemp.createTemp('epub-sidecar-');
        addTearDown(() => temp.delete(recursive: true));
        final dav = await _DavFixture.start();
        final a = _device(temp, dav.endpoint, 'epub-a');
        final b = _device(temp, dav.endpoint, 'epub-b');
        final old = _device(temp, dav.endpoint, 'legacy-reader');
        for (final controller in [a, b, old]) {
          controller.setPollingPaused(true);
        }
        EpubStudySyncData attach(
          NutstoreSyncController controller,
          String name,
        ) {
          final preferences = ReaderPreferencesStore(
            file: File('${temp.path}/$name/reader-preferences.json'),
          );
          final notes = LightNovelStore(
            file: File('${temp.path}/$name/light-novel.json'),
          );
          final data = EpubStudySyncData(
            epub: preferences.epub,
            lightNovels: notes,
            catalog: controller.catalog,
          );
          controller.attachReadingData(data);
          addTearDown(() async {
            controller.attachReadingData(null);
            await preferences.flushBestEffort();
            data.dispose();
            preferences.dispose();
            notes.dispose();
          });
          return data;
        }

        final readingA = attach(a, 'epub-a'), readingB = attach(b, 'epub-b');
        final fingerprint = 'epub-text-v1:${'a' * 64}';
        const location = EpubReaderLocation(
          cfi: 'epubcfi(/6/2!/4/2/1:32)',
          href: 'OPS/first.xhtml',
          spineIndex: 0,
          page: 4,
          pageCount: 10,
        );
        readingA.epub.saveLocation('text-book', fingerprint, location);
        final mark = readingA.epub.addBookmark(
          'text-book',
          fingerprint,
          location: location,
          title: '同步书签',
        );
        readingA.lightNovels.install();
        final note = readingA.lightNovels.addNote(
          seriesId: _series,
          publicationId: _publication,
          anchor: LightNovelTextAnchor(
            documentId: const DocumentId('text-book'),
            fingerprint: fingerprint,
            cfi: location.cfi,
            href: location.href,
            quote: 'Fixture text',
          ),
          kind: LightNovelNoteKind.excerpt,
          body: '同步文字批注',
        );
        await a.chooseFolder(
          const SourceId('epub-a'),
          _target,
          incremental: incremental,
        );
        await b.chooseFolder(
          const SourceId('epub-b'),
          _target,
          incremental: incremental,
        );
        expect(a.message, isNull);
        expect(b.message, isNull);
        expect(readingB.epub.locationFor('text-book', fingerprint), location);
        expect(
          readingB.epub.bookmarksFor('text-book', fingerprint).single.id,
          mark.id,
        );
        expect(readingB.lightNovels.noteFor(note.id)!.body, '同步文字批注');
        expect(readingB.lightNovels.installed, isFalse);

        final source =
            a.registry.require(const SourceId('epub-a')) as WebDavStorageSource;
        final storage = source.syncStorage(_target, incremental: incremental);
        final legacy =
            jsonDecode(
                  utf8.decode(
                    (await storage.readManifest(
                      'manjian-progress-${a.target!.deviceId}.json',
                    ))!,
                  ),
                )
                as Map;
        expect(legacy.keys.toSet(), {
          'version',
          'organization',
          'remoteReferences',
          'notes',
          'reading',
          'accounts',
        });
        expect(decodeReadingSyncPayload(legacy['reading']).progress, isEmpty);
        await old.chooseFolder(
          const SourceId('legacy-reader'),
          _target,
          incremental: incremental,
        );
        expect(old.message, isNull);
        final listed = await storage.listSyncManifests();
        expect(listed.readingData, hasLength(2));
        expect(listed.library, hasLength(3));

        // Offline devices may leave identical full snapshots indefinitely.
        // Multiple mirrors must coalesce, then remain stale after deletion.
        for (var mirror = 0; mirror < 3; mirror++) {
          await storage.writeReadingDataManifest(
            'manjian-reading-data-00000000-0000-4000-8000-00000000001$mirror.json',
            utf8.encode(readingA.encode()),
          );
        }

        readingA.epub.removeBookmark('text-book', fingerprint, mark.id);
        readingA.lightNovels.removeNote(note.id);
        await a.syncNow();
        await b.syncNow();
        expect(readingB.epub.bookmarksFor('text-book', fingerprint), isEmpty);
        expect(readingB.lightNovels.notes(), isEmpty);
        expect(readingA.encode(), readingB.encode());

        if (!incremental) {
          final own =
              '${_directory}manjian-reading-data-${a.target!.deviceId}.json';
          final future = utf8.encode(
            '{"format":"manjian-reading-data","version":99,"records":[]}',
          );
          dav.files[own] = future;
          final before = a.lastSuccessfulSyncAt;
          await a.syncNow();
          expect(a.message, contains('部分 EPUB'));
          expect(a.lastSuccessfulSyncAt, before);
          expect(dav.files[own], future);
        }
      },
    );
  }

  test(
    'migrates two existing devices and downloads small edits after restart',
    () async {
      final temp = await Directory.systemTemp.createTemp('nutstore-migration-');
      addTearDown(() => temp.delete(recursive: true));
      final dav =
          await _DavFixture.start(); // No ETag in either listings or GET.
      const sourceA = SourceId('migration-a');
      const sourceB = SourceId('migration-b');
      var a = _device(temp, dav.endpoint, sourceA.value);
      var b = _device(temp, dav.endpoint, sourceB.value);
      final when = DateTime.utc(2026, 11, 13);
      final book = _editorialBook();
      a.catalog.add(book);

      Annotation bookmark(int index, String body, DateTime updatedAt) =>
          Annotation(
            id: 'migration-note-${index.toString().padLeft(3, '0')}',
            documentId: _document.value,
            publicationId: _publication.value,
            pageId: book.document.pages.first.id.value,
            pageIndex: 0,
            kind: AnnotationKind.bookmark,
            body: body,
            createdAt: when,
            updatedAt: updatedAt,
          );
      for (var index = 0; index < 80; index++) {
        final owner = index.isEven ? a : b;
        owner.notes.store.save(
          bookmark(index, '原有笔记 $index ${'x' * 160}', when),
        );
      }
      void updateProgress(NutstoreSyncController device, int page) {
        device.catalog.updateProgress(
          DocumentProgress(
            documentId: _document,
            pageId: book.document.pages[page].id,
            pageIndex: page,
            updatedAt: when.add(Duration(minutes: page)),
          ),
        );
      }

      updateProgress(a, 1);
      final coverDirectory = await Directory(
        '${temp.path}/migration-a/metadata-covers',
      ).create();
      final png = image.encodePng(image.Image(width: 8, height: 8));
      final excerptPng = image.encodePng(image.Image(width: 9, height: 9));
      final cover = await File(
        '${coverDirectory.path}/migration.png',
      ).writeAsBytes(png);
      a.catalog.saveSeries(
        Series(id: _series, title: '保留书目', coverUri: cover.uri),
      );
      final excerpt = Annotation(
        id: 'migration-excerpt',
        documentId: _document.value,
        publicationId: _publication.value,
        pageId: book.document.pages.first.id.value,
        pageIndex: 0,
        kind: AnnotationKind.region,
        region: NormalizedRect(.1, .1, .5, .5),
        body: '带截图的旧笔记',
        createdAt: when,
        updatedAt: when,
      );
      await b.notes.attachments.restoreExact(
        excerpt,
        ResolvedAnnotationImage(
          bytes: excerptPng,
          quality: AnnotationImageQuality.original,
          alreadyCropped: true,
        ),
      );
      b.notes.store.save(excerpt);
      const baiduId = SourceId('migration-baidu');
      b.accounts.save(
        SourceAccount(
          id: baiduId,
          provider: 'baidu',
          accountId: '123456',
          authProfileId: 'development:fixture',
          displayName: '保留来源配置',
          credentialRef: _baiduCredentialRef,
          createdAt: when,
          updatedAt: when,
          lifecycle: SourceLifecycle.configured,
          enabled: true,
        ),
      );

      // B has published changes A has not read yet.
      _saveEditorial(a, _editorialContent('旧目录里的第一话'));
      await a.chooseFolder(sourceA, _target);
      await b.chooseFolder(sourceB, _target);
      expect(a.message, isNull);
      expect(b.message, isNull);
      expect(a.notes.store.readAllForSync(), hasLength(40));
      final ids = [a.target!.deviceId, b.target!.deviceId];
      final oldFiles = {
        for (final entry in dav.files.entries)
          if (entry.key.startsWith(_directory)) entry.key: entry.value.toList(),
      };
      final compatB = '${_directory}manjian-progress-${ids[1]}.json';
      final incrementalA =
          '${_incrementalDirectory}manjian-progress-${ids[0]}.json';
      final incrementalB =
          '${_incrementalDirectory}manjian-progress-${ids[1]}.json';

      // A failed read of the old data and a failed publish both retain the setup.
      dav.transfers.clear();
      dav.forbiddenPath = compatB;
      await a.migrateToIncremental();
      expect(a.message, contains('HTTP 403'));
      expect(a.target!.incremental, isFalse);
      expect(
        dav.files.keys.where((p) => p.startsWith(_incrementalDirectory)),
        isEmpty,
      );
      dav.forbiddenPath = null;
      dav.failMoveOnce = incrementalA;
      await a.migrateToIncremental();
      expect(a.target!.incremental, isFalse);
      expect(a.message, contains('仍使用兼容同步'));
      expect(
        (jsonDecode(await a.settings.readAsString()) as Map)['incremental'],
        isNull,
      );
      expect(a.notes.store.readAllForSync(), hasLength(81));
      expect(dav.files.containsKey(incrementalA), isFalse);

      await a.migrateToIncremental();
      await b.migrateToIncremental();
      for (final (index, device) in [a, b].indexed) {
        expect(device.message, isNull);
        expect(device.target!.incremental, isTrue);
        expect(device.target!.deviceId, ids[index]);
        expect(device.target!.sourceId, [sourceA, sourceB][index]);
        expect(device.target!.directory, _target);
        expect(device.catalog.entries.single.series.title, '保留书目');
        expect(device.catalog.entries.single.progress?.pageIndex, 1);
        expect(
          device.catalog.editorialContent(_document)!.chapters.single.title,
          '旧目录里的第一话',
        );
        expect(device.notes.store.readAllForSync(), hasLength(81));
        expect(
          (await device.notes.attachments.read(excerpt))?.bytes,
          excerptPng,
        );
        expect(
          await File.fromUri(
            device.catalog.entries.single.series.coverUri!,
          ).readAsBytes(),
          png,
        );
        final account = device.accounts.all().singleWhere(
          (row) => row.provider == 'baidu',
        );
        expect(account.accountId, '123456');
        if (index == 1) expect(account.credentialRef, _baiduCredentialRef);
      }
      expect({
        for (final entry in dav.files.entries)
          if (entry.key.startsWith(_directory)) entry.key: entry.value,
      }, oldFiles);
      expect(
        dav.transfers.where(
          (r) => r.method == 'PUT' && r.path.startsWith(_directory),
        ),
        isEmpty,
      );

      Future<void> sync(NutstoreSyncController device) async {
        await device.syncNow();
        expect(device.message, isNull);
      }

      await sync(a);
      await sync(b);
      final bases = {
        for (final entry in dav.files.entries)
          if (entry.key.startsWith('${_incrementalDirectory}bases/'))
            entry.key: entry.value.length,
      };
      final mainBaseSizes = [
        for (final path in [incrementalA, incrementalB])
          bases['${_incrementalDirectory}bases/${(jsonDecode(utf8.decode(dav.files[path]!)) as Map)['base']}.json']!,
      ];
      expect(mainBaseSizes, everyElement(greaterThan(15000)));

      Future<void> measure(
        String label,
        NutstoreSyncController receiver,
        String changedPath,
        int baseSize,
      ) async {
        dav.transfers.clear();
        await sync(receiver);
        final reads = dav.transfers
            .where((r) => r.method == 'GET' && r.bytes > 0)
            .toList();
        expect(
          reads.any(
            (r) => r.path.startsWith(_directory) || r.path.contains('/bases/'),
          ),
          isFalse,
        );
        final changed = reads.singleWhere((r) => r.path == changedPath);
        final total = reads.fold<int>(0, (bytes, read) => bytes + read.bytes);
        expect(changed.bytes, lessThan(baseSize ~/ 10));
        expect(total, lessThan(baseSize ~/ 10));
        final writes = dav.transfers.where((r) => r.method == 'PUT');
        expect(writes.every((r) => !r.path.contains('/bases/')), isTrue);
        debugPrint(
          'NUTSTORE MIGRATION $label: base $baseSize B, changed index ${changed.bytes} B, all file downloads $total B',
        );
      }

      final changedNote = bookmark(
        20,
        '只改一条笔记',
        when.add(const Duration(seconds: 1)),
      );
      a.notes.store.save(changedNote);
      await sync(a);
      b = await _restartDevice(temp, b, dav.endpoint, sourceB.value);
      await measure(
        'one note after restart',
        b,
        incrementalA,
        mainBaseSizes[0],
      );
      expect(b.notes.store.noteForSync(changedNote.id)?.body, changedNote.body);

      await sync(
        a,
      ); // Both devices have observed the note before changing progress.
      updateProgress(b, 2);
      await sync(b);
      a = await _restartDevice(temp, a, dav.endpoint, sourceA.value);
      await measure(
        'one progress after restart',
        a,
        incrementalB,
        mainBaseSizes[1],
      );
      expect(a.catalog.entries.single.progress?.pageIndex, 2);
      expect(a.notes.store.readAllForSync(), hasLength(81));
    },
  );

  test(
    'incremental WebDAV sends a small patch and exchanges offline edits',
    () async {
      final temp = await Directory.systemTemp.createTemp('nutstore-delta-');
      addTearDown(() => temp.delete(recursive: true));
      final dav = await _DavFixture.start()
        ..listingTags = true
        ..responseTags = true;
      final a = _device(temp, dav.endpoint, 'delta-a');
      final b = _device(temp, dav.endpoint, 'delta-b');
      final legacy = _device(temp, dav.endpoint, 'delta-legacy');
      for (final device in [a, b, legacy]) {
        device.setPollingPaused(true);
      }
      final book = _editorialBook();
      a.catalog.add(book);
      final when = DateTime.utc(2026, 11, 13);
      Annotation note(String id, String body, DateTime changed) => Annotation(
        id: id,
        documentId: _document.value,
        publicationId: _publication.value,
        pageId: 'page-0',
        pageIndex: 0,
        kind: AnnotationKind.bookmark,
        body: body,
        createdAt: when,
        updatedAt: changed,
      );
      for (var i = 0; i < 80; i++) {
        a.notes.store.save(
          note(
            'note-${i.toString().padLeft(3, '0')}',
            '原有笔记 $i ${'x' * 160}',
            when,
          ),
        );
      }
      final title = book.series.title;
      String core(NutstoreSyncController c) =>
          'manjian-progress-${c.target!.deviceId}.json';
      const deltaDir = '/dav/Sync/Manjian Sync Incremental/';
      Future<void> sync(NutstoreSyncController device) async {
        await device.syncNow();
        expect(device.message, isNull);
      }

      // An older client can still use the original full snapshot independently.
      await a.chooseFolder(const SourceId('delta-a'), _target);
      expect(a.message, isNull);
      final legacyPath = '$_directory${core(a)}';
      final legacyBytes = List<int>.of(dav.files[legacyPath]!);
      await legacy.chooseFolder(const SourceId('delta-legacy'), _target);
      expect(legacy.catalog.entries.single.series.title, title);
      await a.chooseFolder(
        const SourceId('delta-a'),
        _target,
        incremental: true,
      );
      expect(a.message, isNull);
      await b.chooseFolder(
        const SourceId('delta-b'),
        _target,
        incremental: true,
      );
      expect(b.message, isNull);
      await sync(a);
      await sync(b);
      expect(b.notes.store.readAllForSync(), hasLength(80));
      final own = '$deltaDir${core(a)}';
      final before = jsonDecode(utf8.decode(dav.files[own]!)) as Map;
      final baseSize =
          dav.files['${deltaDir}bases/${before['base']}.json']!.length;
      expect(baseSize, greaterThan(15000));

      // A and B change independent records before either syncs again.
      a.notes.store.save(
        note('note-020', '只改一条', when.add(const Duration(seconds: 1))),
      );
      b.notes.store.save(
        note('note-040', '另一台设备修改', when.add(const Duration(seconds: 2))),
      );
      dav.transfers.clear();
      await sync(a);
      final writes = dav.transfers.where((r) => r.method == 'PUT').toList();
      expect(writes.map((r) => r.path), [own]);
      final deltaBytes = writes.single.bytes;
      expect(deltaBytes, lessThan(baseSize ~/ 10));
      final patched = jsonDecode(utf8.decode(dav.files[own]!)) as Map;
      expect(patched['base'], before['base']);
      expect(patched['operations'], isNotEmpty);
      dav.transfers.clear();
      await sync(b);
      final reads = dav.transfers
          .where((r) => r.method == 'GET' && r.bytes > 0)
          .toList();
      expect(reads.map((r) => r.path), [own]);
      expect(reads.single.bytes, deltaBytes);
      expect(
        b.notes.store.noteForSync(const AnnotationId('note-020'))?.body,
        '只改一条',
      );
      debugPrint(
        'NUTSTORE DELTA: base $baseSize B, patch upload $deltaBytes B, peer download ${reads.single.bytes} B',
      );
      await sync(a);
      expect(
        a.notes.store.noteForSync(const AnnotationId('note-040'))?.body,
        '另一台设备修改',
      );
      expect(a.notes.store.readAllForSync(), hasLength(80));
      expect(dav.files[legacyPath], legacyBytes);

      final fresh = _device(temp, dav.endpoint, 'delta-fresh');
      fresh.setPollingPaused(true);
      await fresh.chooseFolder(
        const SourceId('delta-fresh'),
        _target,
        incremental: true,
      );
      expect(fresh.message, isNull);
      expect(fresh.notes.store.readAllForSync(), hasLength(80));
      expect(
        fresh.notes.store.noteForSync(const AnnotationId('note-020'))?.body,
        '只改一条',
      );
      expect(
        fresh.notes.store.noteForSync(const AnnotationId('note-040'))?.body,
        '另一台设备修改',
      );

      // A failed rebase can leave an unreferenced immutable file but must
      // leave the last published head usable. Retrying reuses that base.
      final oldHead = dav.files[own]!.toList();
      final largeEdit = '多处变化' * 7000;
      a.notes.store.save(
        note('note-020', largeEdit, when.add(const Duration(seconds: 3))),
      );
      dav.failPutOnce = own;
      await a.syncNow();
      expect(a.message, isNotNull);
      expect(dav.files[own], oldHead);
      await sync(b);
      expect(
        b.notes.store.noteForSync(const AnnotationId('note-020'))?.body,
        '只改一条',
      );
      await sync(a);
      final rebased = jsonDecode(utf8.decode(dav.files[own]!)) as Map;
      expect(rebased['operations'], isEmpty);
      expect(rebased['base'], isNot(before['base']));
      await sync(b);
      expect(
        b.notes.store.noteForSync(const AnnotationId('note-020'))?.body,
        largeEdit,
      );
      expect(b.notes.store.readAllForSync(), hasLength(80));

      // A bad head must not overwrite the last usable local snapshot.
      dav.files[own] = utf8.encode(
        jsonEncode({...rebased, 'digest': '0' * 64}),
      );
      final published = dav.files['$deltaDir${core(b)}']!.toList();
      await b.syncNow();
      expect(b.message, contains('同步已暂停'));
      expect(dav.files['$deltaDir${core(b)}'], published);
      expect(b.notes.store.readAllForSync(), hasLength(80));
    },
  );

  test(
    'unchanged rounds download only DAV metadata; two devices still exchange changes',
    () async {
      final temp = await Directory.systemTemp.createTemp(
        'nutstore-quiet-sync-',
      );
      addTearDown(() => temp.delete(recursive: true));
      final dav = await _DavFixture.start()
        ..listingTags = true
        ..responseTags = true;
      final a = _device(temp, dav.endpoint, 'quiet-a');
      final b = _device(temp, dav.endpoint, 'quiet-b');
      a.setPollingPaused(true);
      b.setPollingPaused(true);

      Future<File> makeCover(int seed) async {
        final dir = await Directory(
          '${temp.path}/quiet-a/metadata-covers',
        ).create();
        final random = Random(seed);
        final pixels = Uint8List.fromList(
          List.generate(640 * 640 * 3, (_) => random.nextInt(256)),
        );
        final png = image.encodePng(
          image.Image.fromBytes(
            width: 640,
            height: 640,
            bytes: pixels.buffer,
            numChannels: 3,
          ),
        );
        return File('${dir.path}/cover-$seed.png').writeAsBytes(png);
      }

      final originalCover = await makeCover(19);
      final book = _editorialBook();
      a.catalog.add(book);
      void editSeries(String title, File cover) => a.catalog.saveSeries(
        Series(id: _series, title: title, coverUri: cover.uri),
      );
      editSeries('Quiet library', originalCover);
      Future<void> sync(NutstoreSyncController device) async {
        await device.syncNow();
        expect(device.message, isNull);
      }

      await a.chooseFolder(const SourceId('quiet-a'), _target);
      expect(a.message, isNull);
      await b.chooseFolder(const SourceId('quiet-b'), _target);
      expect(b.message, isNull);
      expect(
        await File.fromUri(
          b.catalog.entries.single.series.coverUri!,
        ).readAsBytes(),
        await originalCover.readAsBytes(),
      );
      // A first read seeds versions for existing files (including own MOVE).
      await sync(a);
      await sync(b);

      Future<void> expectIdle(
        String label,
        NutstoreSyncController device,
      ) async {
        dav.transfers.clear();
        await sync(device);
        final bodies = dav.transfers.where((r) => r.method == 'GET').toList();
        final metadata = dav.transfers.where((r) => r.method == 'PROPFIND');
        expect(bodies, isEmpty);
        expect(metadata, isNotEmpty);
        expect(dav.transfers.where((r) => r.method == 'PUT'), isEmpty);
        // Use the actual response bytes, not the file size from PROPFIND.
        final metaBytes = metadata.fold<int>(0, (total, r) => total + r.bytes);
        debugPrint(
          'NUTSTORE $label: 0 file GETs, 0 file bytes, '
          '${metadata.length} PROPFINDs / $metaBytes metadata bytes',
        );
      }

      await expectIdle('A idle', a);
      await expectIdle('B idle', b);

      final revisedCover = await makeCover(20);
      editSeries('Renamed on A', revisedCover);
      final now = DateTime.utc(2026, 11, 13);
      b.notes.store.save(
        Annotation(
          id: 'bookmark-on-b',
          documentId: _document.value,
          publicationId: _publication.value,
          pageId: 'bookmark-page',
          pageIndex: 2,
          kind: AnnotationKind.bookmark,
          body: 'Created on B',
          createdAt: now,
          updatedAt: now,
        ),
      );
      await sync(a);
      dav.transfers.clear();
      await sync(b);
      final coverReads = dav.transfers
          .where((r) => r.method == 'GET' && r.path.endsWith('.png'))
          .toList();
      expect(
        coverReads,
        hasLength(1),
        reason: 'only the new cover needs recovery',
      );
      expect(coverReads.single.bytes, await revisedCover.length());
      expect(b.catalog.entries.single.series.title, 'Renamed on A');
      expect(
        await File.fromUri(
          b.catalog.entries.single.series.coverUri!,
        ).readAsBytes(),
        await revisedCover.readAsBytes(),
      );
      await sync(a);
      expect(
        a.notes.store
            .readForSync(const AnnotationId('bookmark-on-b'))
            ?.note
            .body,
        'Created on B',
      );
      await sync(b);
      await expectIdle('A after edits', a);
      await expectIdle('B after edits', b);
    },
  );

  test(
    'chapter edit companions preserve legacy payloads and relay metadata',
    () async {
      final temp = await Directory.systemTemp.createTemp('nutstore-edits-');
      addTearDown(() => temp.delete(recursive: true));
      final dav = await _DavFixture.start();
      final a = _device(temp, dav.endpoint, 'edits-a');
      final b = _device(temp, dav.endpoint, 'edits-b');
      a.catalog.add(_editorialBook());
      _saveEditorial(a, _editorialContent('第一话', publisher: '人工出版社'));
      a.catalog.updateProgress(
        DocumentProgress(
          documentId: _document,
          pageIndex: 2,
          updatedAt: DateTime.utc(2026, 11, 10),
        ),
      );
      await a.chooseFolder(const SourceId('edits-a'), _target);
      expect(a.message, isNull);
      final legacyPath = _chapterPath(a);
      final editPath = _chapterEditsPath(a);
      final legacy = jsonDecode(utf8.decode(dav.files[legacyPath]!)) as Map;
      expect(legacy.keys, unorderedEquals(['version', 'directories']));
      final tuple = (legacy['directories'] as List).single as List;
      expect(tuple, hasLength(6));
      expect(
        LibraryChapterDirectory.fromJson(tuple).chapters.single.title,
        '第一话',
      );
      expect(jsonEncode(legacy), isNot(contains('人工出版社')));
      final edits = jsonDecode(utf8.decode(dav.files[editPath]!)) as Map;
      final decoded = LibraryChapterDirectory.fromEditorialJson(
        (edits['directories'] as List).single,
      );
      expect(
        decoded.editorial!.heads.single.content.metadata[EditorialField
            .publisher],
        '人工出版社',
      );
      expect(
        decoded.editorial!.heads.single.content.chapters.single.evidence,
        '人工核对 OCR 候选',
      );
      expect(utf8.decode(dav.files[editPath]!), isNot(contains(temp.path)));
      final store =
          (a.registry.require(const SourceId('edits-a')) as WebDavStorageSource)
              .syncStorage(_target);
      final names = await store.listSyncManifests();
      expect(names.chapters, [legacyPath.split('/').last]);
      expect(names.chapterEdits, [editPath.split('/').last]);
      expect(await store.listManifests(), [
        'manjian-progress-${a.target!.deviceId}.json',
      ]);

      await b.chooseFolder(const SourceId('edits-b'), _target);
      expect(b.message, isNull);
      expect(b.catalog.pagesForDocument(_document), isEmpty);
      final received = b.catalog.editorialContent(_document)!;
      expect(received.metadata[EditorialField.publisher], '人工出版社');
      expect(
        received.metadata[EditorialField.japaneseReleaseDate],
        '2020-01-02',
      );
      expect(received.chapters.single.id, 'edited-chapter');
      expect(received.chapters.single.source, 'ocr-title');
      expect(b.catalog.entries.single.progress?.pageIndex, 2);
      final relayed =
          jsonDecode(utf8.decode(dav.files[_chapterPath(b)]!)) as Map;
      expect((relayed['directories'] as List).single, tuple);

      // A new device can recover all accepted edits from a receiver which has
      // not downloaded the comic, even after the original sender is absent.
      dav.files.remove(
        '${_directory}manjian-progress-${a.target!.deviceId}.json',
      );
      dav.files.remove(legacyPath);
      dav.files.remove(editPath);
      final c = _device(temp, dav.endpoint, 'edits-c');
      await c.chooseFolder(const SourceId('edits-c'), _target);
      expect(c.message, isNull);
      expect(
        c.catalog.editorialState(_document).revision,
        b.catalog.editorialState(_document).revision,
      );
      expect(c.catalog.entries.single.progress?.pageIndex, 2);
    },
  );

  test(
    'chapter edits retain offline conflicts and manual deletions over stale snapshots',
    () async {
      final temp = await Directory.systemTemp.createTemp(
        'nutstore-edit-conflict-',
      );
      addTearDown(() => temp.delete(recursive: true));
      final dav = await _DavFixture.start();
      final a = _device(temp, dav.endpoint, 'conflicts-a');
      final b = _device(temp, dav.endpoint, 'conflicts-b');
      a.catalog.add(_editorialBook());
      _saveEditorial(a, _editorialContent('原章节'));
      await a.chooseFolder(const SourceId('conflicts-a'), _target);
      await b.chooseFolder(const SourceId('conflicts-b'), _target);
      b.catalog.saveDocumentPages(_document, _editorialPages());
      final oldLegacy = List<int>.of(dav.files[_chapterPath(a)]!);
      final oldEdits = List<int>.of(dav.files[_chapterEditsPath(a)]!);

      _saveEditorial(a, _editorialContent('Mac 修订', publisher: '甲出版社'));
      _saveEditorial(b, _editorialContent('iPad 修订', publisher: '乙出版社'));
      await a.syncNow();
      await b.syncNow();
      await a.syncNow();
      expect(a.catalog.editorialState(_document).hasConflicts, isTrue);
      expect(b.catalog.editorialState(_document).heads, hasLength(2));
      expect(b.message, contains('并发修订'));
      expect(
        b.catalog
            .editorialState(_document)
            .heads
            .map((h) => h.content.chapters.single.title),
        unorderedEquals(['Mac 修订', 'iPad 修订']),
      );
      expect(
        () => _saveEditorial(b, EditorialContent(overridesChapters: true)),
        throwsStateError,
      );
      b.catalog.saveEditorial(
        _document,
        EditorialContent(
          overridesChapters: true,
          metadata: {EditorialField.publisher: '确认出版社'},
        ),
        actor: 'resolve-device',
        expectedRevision: b.catalog.editorialState(_document).revision,
        resolveConflicts: true,
      );
      await b.syncNow();
      await a.syncNow();
      expect(a.catalog.editorialState(_document).hasConflicts, isFalse);
      expect(a.catalog.editorialContent(_document)!.chapters, isEmpty);

      // Neither an older reader's legacy projection nor a stale causal edit
      // may resurrect a chapter the user explicitly removed.
      dav.files[_chapterPath(a)] = oldLegacy;
      dav.files[_chapterEditsPath(a)] = oldEdits;
      await b.syncNow();
      await a.syncNow();
      expect(a.message, isNull);
      expect(b.message, isNull);
      expect(a.catalog.chapterCache(_document)!.chapters, isEmpty);
      expect(b.catalog.editorialContent(_document)!.chapters, isEmpty);
      expect(
        b.catalog
            .editorialContent(_document)!
            .metadata[EditorialField.publisher],
        '确认出版社',
      );
    },
  );

  test(
    'invalid own chapter edit companion survives while progress still synchronizes',
    () async {
      final temp = await Directory.systemTemp.createTemp(
        'nutstore-edit-invalid-',
      );
      addTearDown(() => temp.delete(recursive: true));
      final dav = await _DavFixture.start();
      final a = _device(temp, dav.endpoint, 'invalid-a');
      final b = _device(temp, dav.endpoint, 'invalid-b');
      a.catalog.add(_editorialBook());
      _saveEditorial(a, _editorialContent('保留章节', publisher: '保留出版社'));
      await a.chooseFolder(const SourceId('invalid-a'), _target);
      await b.chooseFolder(const SourceId('invalid-b'), _target);
      final valid = utf8.decode(dav.files[_chapterEditsPath(a)]!);
      final changedRevision = jsonDecode(valid) as Map;
      final changedDirectory =
          (changedRevision['directories'] as List).single as Map;
      final revision =
          ((changedDirectory['state'] as Map)['heads'] as List).single as Map;
      ((revision['content'] as Map)['metadata'] as Map)['publisher'] =
          '同一修订冒名修改';
      final wrongIdentity = jsonDecode(valid) as Map;
      final wrongDirectory =
          (wrongIdentity['directories'] as List).single as Map;
      (wrongDirectory['state'] as Map)['fingerprint'] = 'b' * 64;
      final damagedCases = [
        '{"version":99,"directories":[]}',
        jsonEncode(wrongIdentity),
        jsonEncode(changedRevision),
      ];
      for (var index = 0; index < damagedCases.length; index++) {
        final damaged = damagedCases[index];
        dav.files[_chapterEditsPath(a)] = utf8.encode(damaged);
        a.catalog.updateProgress(
          DocumentProgress(
            documentId: _document,
            pageIndex: index,
            updatedAt: DateTime.utc(2026, 11, 11, 0, 0, index),
          ),
        );
        await a.syncNow();
        await b.syncNow();
        expect(a.message, contains('章节目录未能同步'));
        expect(b.message, contains('章节目录未能同步'));
        expect(utf8.decode(dav.files[_chapterEditsPath(a)]!), damaged);
        expect(b.catalog.entries.single.progress?.pageIndex, index);
        expect(
          b.catalog
              .editorialContent(_document)!
              .metadata[EditorialField.publisher],
          '保留出版社',
        );
        expect(
          b.catalog.editorialContent(_document)!.chapters.single.title,
          '保留章节',
        );
      }
    },
  );

  test(
    'remark sidecars sync independent notes and preserve V2 compatibility',
    () async {
      final temp = await Directory.systemTemp.createTemp('nutstore-remarks-');
      addTearDown(() => temp.delete(recursive: true));
      final dav = await _DavFixture.start();
      final a = _device(temp, dav.endpoint, 'remarks-a');
      final b = _device(temp, dav.endpoint, 'remarks-b');
      a.catalog.add(
        LibraryEntry(
          series: Series(id: _series, title: '备注测试'),
          publication: const Publication(
            id: _publication,
            seriesId: _series,
            title: '第一卷',
          ),
          document: Document(
            id: _document,
            format: DocumentFormat.cbz,
            pageCount: 3,
            fingerprint: 'a' * 64,
          ),
        ),
      );
      final volume = LibraryRemarkTarget.publication(_publication);
      final series = LibraryRemarkTarget.series(_series);
      a.catalog.saveRemark(volume, '这本书有缺漏');
      a.catalog.saveRemark(series, '还需要补齐第二卷');
      await a.chooseFolder(const SourceId('remarks-a'), _target);
      await b.chooseFolder(const SourceId('remarks-b'), _target);
      expect(a.message, isNull);
      expect(b.message, isNull);
      expect(b.catalog.remarkFor(volume), '这本书有缺漏');
      expect(b.catalog.remarkFor(series), '还需要补齐第二卷');
      final device = a.target!.deviceId;
      final sidecar = '${_directory}manjian-remarks-$device.json';
      final originalSidecar = List<int>.of(dav.files[sidecar]!);
      final core =
          jsonDecode(
                utf8.decode(
                  dav.files['${_directory}manjian-progress-$device.json']!,
                ),
              )
              as Map<String, Object?>;
      expect(
        core.keys,
        unorderedEquals([
          'version',
          'organization',
          'remoteReferences',
          'notes',
          'reading',
          'accounts',
        ]),
      );
      expect(jsonEncode(core), isNot(contains('这本书有缺漏')));
      expect(
        () => OrganizationSnapshot.fromJson(core['organization']),
        returnsNormally,
      );

      // Clearing is a newer causal revision, so replaying an old device snapshot
      // cannot bring the old quality remark back.
      b.catalog.saveRemark(volume, '');
      await b.syncNow();
      await a.syncNow();
      expect(a.catalog.remarkFor(volume), isEmpty);
      expect(a.catalog.remarkFor(series), '还需要补齐第二卷');
      dav.files[sidecar] = originalSidecar;
      await b.syncNow();
      await a.syncNow();
      expect(a.catalog.remarkFor(volume), isEmpty);
      expect(b.catalog.remarkFor(volume), isEmpty);

      a.catalog.saveRemark(volume, 'Mac 的备注');
      b.catalog.saveRemark(volume, 'iPad 的备注');
      await a.syncNow();
      await b.syncNow();
      await a.syncNow();
      final conflict = b.organizationConflicts.singleWhere(
        (item) => item.table == 'publication_remarks' && item.field == 'body',
      );
      expect(conflict.values, unorderedEquals(['Mac 的备注', 'iPad 的备注']));
      b.resolveOrganizationConflict(
        conflict,
        conflict.values.indexOf('iPad 的备注'),
      );
      await b.syncNow();
      await a.syncNow();
      expect(a.catalog.remarkFor(volume), 'iPad 的备注');
      expect(a.organizationConflicts, isEmpty);

      final moves = dav.moves;
      await a.syncNow();
      expect(dav.moves, moves);
      // A damaged own sidecar must remain intact for recovery.
      dav.files[sidecar] = utf8.encode('{broken');
      a.catalog.saveRemark(volume, '尚未上传的新备注');
      await a.syncNow();
      expect(a.message, contains('备注未能同步'));
      expect(utf8.decode(dav.files[sidecar]!), '{broken');
      expect(a.catalog.remarkFor(volume), '尚未上传的新备注');
    },
  );

  test(
    'keeps the last successful Nutstore sync across restart and stop',
    () async {
      final temp = await Directory.systemTemp.createTemp('nutstore-history-');
      addTearDown(() => temp.delete(recursive: true));
      final dav = await _DavFixture.start();
      const id = 'history';
      final first = _device(temp, dav.endpoint, id, inMemory: true);
      expect(nutstoreSettingsStatus(first).label, '未启用');
      expect(nutstoreSettingsStatus(first).details, ['上次成功：暂无记录']);

      await first.chooseFolder(const SourceId(id), _target);
      final successfulAt = first.lastSuccessfulSyncAt!;
      final successfulStatus = nutstoreSettingsStatus(first);
      expect(successfulStatus.label, '已启用');
      expect(successfulStatus.text, '已就绪');

      final restarted = _device(temp, dav.endpoint, id, inMemory: true);
      await restarted.restore();
      expect(
        restarted.lastSuccessfulSyncAt?.isAtSameMomentAs(successfulAt),
        isTrue,
      );
      expect(
        nutstoreSettingsStatus(restarted).details,
        successfulStatus.details,
      );
      restarted.registry.unregister(const SourceId(id));
      expect(nutstoreSettingsStatus(restarted).text, '等待连接');
      await restarted.disable();
      expect(nutstoreSettingsStatus(restarted).label, '已停用');

      final stopped = _device(temp, dav.endpoint, id, inMemory: true);
      await stopped.restore();
      expect(nutstoreSettingsStatus(stopped).label, '已停用');
      expect(nutstoreSettingsStatus(stopped).details, successfulStatus.details);
    },
  );

  test(
    '403 pauses automatic sync across restart; manual sync can recover',
    () async {
      final temp = await Directory.systemTemp.createTemp('nutstore-quota-');
      addTearDown(() => temp.delete(recursive: true));
      final dav = await _DavFixture.start();
      const id = 'quota';
      final first = _device(temp, dav.endpoint, id, inMemory: true);
      late void Function(Timer) poll;
      late Timer pollTimer;
      var scheduledEdits = 0;
      final interceptTimers = ZoneSpecification(
        createTimer: (self, parent, zone, duration, callback) {
          if (duration == const Duration(seconds: 8)) scheduledEdits++;
          return parent.createTimer(zone, duration, callback);
        },
        createPeriodicTimer: (self, parent, zone, duration, callback) {
          final timer = parent.createPeriodicTimer(zone, duration, callback);
          if (duration == const Duration(minutes: 2)) {
            poll = callback;
            pollTimer = timer;
          }
          return timer;
        },
      );

      await runZoned(
        () => first.chooseFolder(const SourceId(id), _target),
        zoneSpecification: interceptTimers,
      );
      final successfulAt = first.lastSuccessfulSyncAt!;
      final selected = first.target!;
      // A 403 on an optional companion should pause the entire sync.
      dav.files[_chapterPath(first)] = utf8.encode(
        '{"version":1,"directories":[]}',
      );
      dav.forbiddenPath = _chapterPath(first);
      await first.syncNow();
      expect(first.message, contains('HTTP 403'));
      expect(first.lastSuccessfulSyncAt, successfulAt);
      final saved = jsonDecode(await first.settings.readAsString()) as Map;
      final retryAfter = DateTime.parse(saved['automaticRetryAfter'] as String);
      expect(
        retryAfter.difference(DateTime.now()).inMinutes,
        inInclusiveRange(350, 360),
      );
      expect(saved['enabled'], isTrue);

      dav.transfers.clear();
      runZoned(first.schedule, zoneSpecification: interceptTimers);
      poll(pollTimer);
      expect(first.syncing, isFalse);
      expect(scheduledEdits, 0);
      expect(dav.transfers, isEmpty);
      first.setPollingPaused(true);

      final restarted = _device(temp, dav.endpoint, id, inMemory: true);
      await runZoned(restarted.restore, zoneSpecification: interceptTimers);
      poll(pollTimer);
      expect(restarted.target!.deviceId, selected.deviceId);
      expect(restarted.target!.directory, selected.directory);
      expect(
        restarted.lastSuccessfulSyncAt!.isAtSameMomentAs(successfulAt),
        isTrue,
      );
      expect(restarted.message, contains('自动重试已推迟'));
      expect(restarted.syncing, isFalse);
      expect(scheduledEdits, 0);
      expect(dav.transfers, isEmpty);

      dav.forbiddenPath = null;
      await restarted.syncNow();
      expect(dav.transfers, isNotEmpty);
      expect(restarted.message, isNull);
      final resumed =
          jsonDecode(await restarted.settings.readAsString()) as Map;
      expect(resumed.containsKey('automaticRetryAfter'), isFalse);

      dav.forbiddenPath = _directory;
      await restarted.syncNow();
      expect(restarted.message, contains('HTTP 403'));
      restarted.setPollingPaused(true);
      final expired =
          jsonDecode(await restarted.settings.readAsString()) as Map;
      expired['automaticRetryAfter'] = DateTime.now()
          .subtract(const Duration(minutes: 1))
          .toIso8601String();
      await restarted.settings.writeAsString(jsonEncode(expired));
      dav.forbiddenPath = null;
      dav.transfers.clear();

      final afterExpiry = _device(temp, dav.endpoint, id, inMemory: true);
      await runZoned(afterExpiry.restore, zoneSpecification: interceptTimers);
      expect(afterExpiry.message, isNull);
      final idle = Completer<void>();
      afterExpiry.addListener(() {
        if (!afterExpiry.busy && !idle.isCompleted) idle.complete();
      });
      poll(pollTimer);
      expect(afterExpiry.syncing, isTrue);
      await idle.future;
      expect(afterExpiry.message, isNull);
      expect(dav.transfers, isNotEmpty);
    },
  );

  test(
    'Quark account sidecars restore pending accounts independently',
    () async {
      final temp = await Directory.systemTemp.createTemp(
        'nutstore-quark-accounts-',
      );
      addTearDown(() => temp.delete(recursive: true));
      final dav = await _DavFixture.start();
      final a = _device(
        temp,
        dav.endpoint,
        'quark-accounts-a',
        quarkAccounts: true,
      );
      var notifications = 0;
      final b = _device(
        temp,
        dav.endpoint,
        'quark-accounts-b',
        quarkAccounts: true,
        onAccountsMerged: () => notifications++,
      );
      final now = DateTime.utc(2026, 11, 6);
      const local = 'local:00000000-0000-4000-8000-000000000001';
      final stable = 'uid-sha256:${'c' * 64}';
      final verifier = 'pbkdf2-sha256-v1:${'a' * 32}:${'b' * 64}';

      void save(
        String id,
        String account,
        String profile, {
        String? pinVerifier,
      }) {
        a.accounts.save(
          SourceAccount(
            id: SourceId(id),
            provider: 'quark',
            accountId: account,
            authProfileId: profile,
            displayName: 'Fixture $id',
            credentialRef: 'fixture-quark-local-credential-$id',
            createdAt: now,
            updatedAt: now,
            lifecycle: SourceLifecycle.configured,
            quarkPinVerifier: pinVerifier,
          ),
        );
      }

      String manifest(NutstoreSyncController device, String prefix) =>
          '$_directory$prefix-${device.target!.deviceId}.json';

      save(
        'local-quark',
        local,
        quarkLocalAuthProfileId,
        pinVerifier: verifier,
      );
      await a.chooseFolder(const SourceId('quark-accounts-a'), _target);
      final core = manifest(a, 'manjian-progress');
      final refs = manifest(a, 'manjian-quark');
      final settings = manifest(a, 'manjian-quark-accounts');
      expect(dav.files[refs], isNull);
      final coreText = utf8.decode(dav.files[core]!);
      expect((jsonDecode(coreText) as Map)['accounts'], [
        {
          'provider': 'nutstore',
          'accountId': _davUser,
          'authProfileId': WebDavStorageSource.nutstoreEndpoint.toString(),
          'displayName': 'Fixture Nutstore',
        },
      ]);
      expect(coreText, isNot(contains(local)));
      final settingsText = utf8.decode(dav.files[settings]!);
      expect(jsonDecode(settingsText), {
        'version': 1,
        'accounts': [
          {
            'provider': 'quark',
            'accountId': local,
            'authProfileId': quarkLocalAuthProfileId,
            'displayName': 'Fixture local-quark',
            'quarkPinVerifier': verifier,
          },
        ],
      });
      expect(settingsText, isNot(contains('fixture-quark-local-credential')));

      const oldReferences =
          '{"version":1,"remoteReferences":[],"relocations":[]}';
      dav.files[refs] = utf8.encode(oldReferences);
      await b.chooseFolder(const SourceId('quark-accounts-b'), _target);
      final imported = b.accounts.all().singleWhere(
        (row) => row.provider == 'quark',
      );
      expect(imported.accountId, local);
      expect(imported.id, isNot(const SourceId('local-quark')));
      expect(imported.lifecycle, SourceLifecycle.disconnected);
      expect(imported.quarkPinVerifier, verifier);
      expect(b.registry.contains(imported.id), isFalse);
      expect(notifications, 1);
      final receivingSettings = manifest(b, 'manjian-quark-accounts');
      expect(utf8.decode(dav.files[receivingSettings]!), settingsText);
      expect(utf8.decode(dav.files[refs]!), oldReferences);

      save('stable-quark', stable, 'quark-web-cookie-v1');
      await a.syncNow();
      const unknown = '{"version":99,"accounts":[]}';
      dav.files[receivingSettings] = utf8.encode(unknown);
      dav.files[_oldFile] = utf8.encode(_historicalV1);
      await b.syncNow();
      expect(b.message, contains('部分夸克账号配置未能同步'));
      expect(utf8.decode(dav.files[receivingSettings]!), unknown);
      expect(utf8.decode(dav.files[refs]!), oldReferences);
      expect(
        b.accounts
            .all()
            .singleWhere((row) => row.accountId == stable)
            .lifecycle,
        SourceLifecycle.disconnected,
      );
      expect(b.accounts.all().any((row) => row.displayName == '旧版网盘'), isTrue);
    },
  );

  test(
    'Quark sidecars bind the same account and retire verified moves independently of V2',
    () async {
      final temp = await Directory.systemTemp.createTemp('nutstore-quark-');
      addTearDown(() => temp.delete(recursive: true));
      final dav = await _DavFixture.start();
      final a = _device(temp, dav.endpoint, 'quark-a');
      final b = _device(temp, dav.endpoint, 'quark-b');
      final now = DateTime.utc(2026, 11, 6);
      const rawFid = '四巻/原本:? %';
      final original = QuarkLocator.file(rawFid);
      final moved = QuarkLocator.file('fourth/移動');
      final account = 'uid-sha256:${'a' * 64}';
      final other = 'uid-sha256:${'b' * 64}';
      const initialRevision = 'mtime:1788659123000';
      const movedRevision = 'mtime:1788659124000';
      const stablePage = PageId('quark-stable-page');
      final document = Document(
        id: _document,
        format: DocumentFormat.cbz,
        pageCount: 3,
        fingerprint: 'd' * 64,
        expectedRemoteSize: 1024,
        expectedRemoteRevision: initialRevision,
        pages: const [
          DocumentPage(
            id: stablePage,
            pageIndex: 1,
            sourceName: '002.jpg',
            locator: SourcePageLocator(
              entryName: '002.jpg',
              entryOccurrence: 0,
              archiveOrder: 1,
              uncompressedSize: 10,
              crc32: 20,
            ),
          ),
        ],
      );

      void authorize(NutstoreSyncController device, String account, String id) {
        final source = SourceId(id);
        device.accounts.save(
          SourceAccount(
            id: source,
            provider: 'quark',
            accountId: account,
            authProfileId: 'quark-web-cookie-v1',
            displayName: 'Fixture Quark',
            credentialRef: 'fixture-local-quark-ref-$id',
            createdAt: now,
            updatedAt: now,
            lifecycle: SourceLifecycle.configured,
            enabled: true,
          ),
        );
        // Sync consults the registry but never opens the cloud file.
        device.registry.register(LocalStorageSource(id: source));
      }

      String core(NutstoreSyncController device) =>
          '${_directory}manjian-progress-${device.target!.deviceId}.json';
      String sidecar(NutstoreSyncController device) =>
          '${_directory}manjian-quark-${device.target!.deviceId}.json';
      Iterable<String> fids(NutstoreSyncController device) =>
          device.catalog.exportRemoteReferences().map((link) => link.fileId);

      authorize(a, account, 'quark-origin');
      final replica = DocumentReplica(
        id: const DocumentReplicaId('quark-original'),
        documentId: _document,
        sourceId: const SourceId('quark-origin'),
        locator: original,
        kind: DocumentReplicaKind.remote,
      );
      a.catalog.add(
        LibraryEntry(
          series: Series(id: _series, title: 'Quark manga'),
          publication: const Publication(
            id: _publication,
            seriesId: _series,
            title: '第一卷',
          ),
          document: document,
          replica: replica,
        ),
      );
      a.catalog.updateProgress(
        DocumentProgress(
          documentId: _document,
          pageId: stablePage,
          pageIndex: 1,
          updatedAt: now,
        ),
      );
      final note = Annotation(
        id: 'quark-bookmark',
        documentId: _document.value,
        publicationId: _publication.value,
        pageId: stablePage.value,
        pageIndex: 1,
        kind: AnnotationKind.bookmark,
        body: 'Keep the Quark book page ID',
        createdAt: now,
        updatedAt: now,
      );
      a.notes.store.save(note);

      await a.chooseFolder(const SourceId('quark-a'), _target);
      expect(a.message, isNull);
      final v2Text = utf8.decode(dav.files[core(a)]!);
      expect(v2Text, isNot(contains('quark-origin')));
      expect(v2Text, isNot(contains('uid-sha256')));
      final v2 = jsonDecode(v2Text) as Map<String, Object?>;
      expect(v2['version'], 2);
      expect(v2['remoteReferences'], isEmpty);
      final accountRows = v2['accounts'] as List<Object?>;
      expect(accountRows, hasLength(1));
      expect((accountRows.single as Map)['provider'], 'nutstore');
      final sidecarText = utf8.decode(dav.files[sidecar(a)]!);
      expect(sidecarText, isNot(contains('fixture-local-quark-ref')));
      expect(sidecarText, isNot(contains('quark-origin')));
      expect(jsonDecode(sidecarText), {
        'version': 1,
        'remoteReferences': [
          [_document.value, 'quark', account, rawFid, 1024, initialRevision],
        ],
        'relocations': [],
      });
      final legacyNames =
          await (a.registry.require(const SourceId('quark-a'))
                  as WebDavStorageSource)
              .syncStorage(_target)
              .listManifests();
      expect(legacyNames, [core(a).substring(_directory.length)]);

      await b.chooseFolder(const SourceId('quark-b'), _target);
      expect(b.message, isNull);
      expect(b.catalog.entries.single.document.id, _document);
      expect(b.catalog.entries.single.replica, isNull);
      expect(b.catalog.entries.single.isSyncedOnly, isTrue);
      expect(b.catalog.entries.single.progress?.pageIndex, 1);
      expect(b.notes.store.noteForSync(note.id)?.pageId, stablePage);
      expect(fids(b), [rawFid]);

      authorize(b, other, 'quark-other');
      expect(b.catalog.entries.single.replica, isNull);
      authorize(b, account, 'quark-same');
      final firstBinding = b.catalog.entries.single.replica!;
      expect(firstBinding.sourceId, const SourceId('quark-same'));
      expect(firstBinding.locator, original);
      b.registry.unregister(const SourceId('quark-same'));
      expect(b.catalog.entries.single.replica, isNull);
      expect(fids(b), [rawFid]);
      b.registry.register(const LocalStorageSource(id: SourceId('quark-same')));

      final destination = SourceStat(
        locator: moved,
        kind: SourceEntryKind.file,
        size: 1024,
        revision: movedRevision,
      );
      expect(
        () => a.catalog.relocateQuarkReplica(
          previous: replica,
          verified: document,
          destination: destination,
          beforeCommit: () => throw StateError('revoked'),
        ),
        throwsStateError,
      );
      expect(fids(a), [rawFid]);
      expect(a.catalog.entries.single.replica?.locator, original);
      expect(
        a.catalog.relocateQuarkReplica(
          previous: replica,
          verified: document,
          destination: destination,
          beforeCommit: () {},
        ),
        isTrue,
      );
      expect(a.catalog.entries.single.progress?.pageId, stablePage);
      expect(a.catalog.pagesForDocument(_document).single.id, stablePage);
      expect(a.catalog.exportRemoteRelocations(), isEmpty);

      await a.syncNow();
      expect(a.message, isNull);
      final movedFid = QuarkLocator.fileId(moved)!;
      expect(fids(a), [movedFid]);
      // A stale positive reference from another device cannot restore the old FID.
      expect(utf8.decode(dav.files[sidecar(b)]!), sidecarText);
      await b.syncNow();
      expect(b.message, isNull);
      expect(fids(b), [movedFid]);
      expect(b.catalog.entries.single.replica?.locator, moved);
      expect(b.catalog.entries.single.progress?.pageIndex, 1);
      expect(b.notes.store.noteForSync(note.id)?.pageId, stablePage);

      const damaged = '{"version":99}';
      final priorSuccess = b.lastSuccessfulSyncAt;
      expect(priorSuccess, isNotNull);
      dav.files[sidecar(b)] = utf8.encode(damaged);
      a.catalog.updateProgress(
        DocumentProgress(
          documentId: _document,
          pageIndex: 2,
          updatedAt: now.add(const Duration(seconds: 1)),
        ),
      );
      await a.syncNow();
      await b.syncNow();
      expect(b.message, contains('夸克网盘来源未能同步'));
      expect(b.lastSuccessfulSyncAt, priorSuccess);
      expect(nutstoreSettingsStatus(b).text, '同步需查看');
      expect(utf8.decode(dav.files[sidecar(b)]!), damaged);
      expect(b.catalog.entries.single.progress?.pageIndex, 2);
      expect(fids(b), [movedFid]);
    },
  );

  test(
    'Quark PIN reauthorization restores a synced CBZ at its previous page',
    () async {
      final temp = await Directory.systemTemp.createTemp(
        'nutstore-quark-reader-',
      );
      addTearDown(() => temp.delete(recursive: true));
      final dav = await _DavFixture.start();
      const originDav = SourceId('quark-reader-a');
      const receivingDav = SourceId('quark-reader-b');
      final a = _device(
        temp,
        dav.endpoint,
        originDav.value,
        quarkAccounts: true,
        inMemory: true,
      );
      final b = _device(
        temp,
        dav.endpoint,
        receivingDav.value,
        quarkAccounts: true,
        inMemory: true,
      );

      const pin = '012345';
      const otherPin = '654321';
      const originCookie = 'session=fixture-quark-reader-origin';
      const receivingCookie = 'session=fixture-quark-reader-receiving';
      const otherCookie = 'session=fixture-quark-reader-unrelated';
      const otherNameCookie = 'session=fixture-quark-reader-other-name';
      final bytes = remoteArchive(count: 3);
      final originTransport = _QuarkReaderTransport({originCookie: bytes});
      final otherBytes = remoteArchive(count: 2);
      final receiverTransport = _QuarkReaderTransport({
        receivingCookie: bytes,
        otherCookie: otherBytes,
        otherNameCookie: otherBytes,
      }, otherNameCookie: otherNameCookie);
      final aCredentials = _QuarkReaderCredentials();
      final bCredentials = _QuarkReaderCredentials();
      final aCloud = _quarkReaderAccounts(a, originTransport, aCredentials);
      final bCloud = _quarkReaderAccounts(b, receiverTransport, bCredentials);

      expect(await aCloud.connectQuark(cookie: originCookie), isTrue);
      final origin = aCloud.rows(CloudSourceKind.quark).single;
      expect(origin.quarkPinVerifier, isNull);
      final source = a.registry.require(origin.id);
      final binding = SourceBinding(a.registry, source);
      final token = CancellationController().token;
      final entries = await const BrowseDirectory().execute(
        binding,
        QuarkLocator.root,
        cancellation: token,
      );
      final original =
          (await AddRemotePublication(
                catalog: a.catalog,
                validateFirstPage: checkImage,
              ).execute(
                binding: binding,
                entry: entries.single,
                title: '第一卷',
                newSeriesTitle: '夸克跨设备阅读',
                cancellation: token,
              ))
              .entry;
      final id = original.document.id;
      expect(original.document.pageCount, 3);
      expect(original.document.fingerprint, isNotNull);
      final previousPage = a.catalog.pagesForDocument(id)[1];
      final now = DateTime.utc(2026, 11, 8);
      a.catalog.updateProgress(
        DocumentProgress(
          documentId: id,
          pageId: previousPage.id,
          pageIndex: previousPage.pageIndex,
          updatedAt: now,
        ),
      );
      final note = Annotation(
        id: 'quark-reader-cross-device-note',
        documentId: id.value,
        publicationId: original.publication.id.value,
        pageId: previousPage.id.value,
        pageIndex: previousPage.pageIndex,
        kind: AnnotationKind.bookmark,
        body: '第二页继续阅读',
        createdAt: now,
        updatedAt: now,
      );
      a.notes.store.save(note);

      expect(
        await aCloud.connectQuark(
          cookie: originCookie,
          reconnect: origin.id,
          pin: pin,
          confirmLocalAccount: true,
        ),
        isTrue,
      );
      final enrolled = aCloud.rows(CloudSourceKind.quark).single;
      expect(enrolled.id, origin.id);
      expect(isPortableQuarkPinVerifier(enrolled.quarkPinVerifier), isTrue);

      await a.chooseFolder(originDav, _target);
      expect(a.message, isNull);
      final sender = a.target!.deviceId;
      final core =
          jsonDecode(
                utf8.decode(
                  dav.files['${_directory}manjian-progress-$sender.json']!,
                ),
              )
              as Map;
      expect(core['remoteReferences'], isEmpty);
      expect(
        (core['accounts'] as List).map((row) => (row as Map)['provider']),
        ['nutstore'],
      );
      expect(dav.files['${_directory}manjian-quark-$sender.json'], isNull);
      final refs = utf8.decode(
        dav.files['${_directory}manjian-quark-local-$sender.json']!,
      );
      expect(jsonDecode(refs), {
        'version': 1,
        'remoteReferences': [
          [id.value, 'quark', enrolled.accountId, _quarkReaderFid, null, null],
        ],
      });
      for (final secret in [
        origin.id.value,
        enrolled.credentialRef,
        originCookie,
      ]) {
        expect(refs, isNot(contains(secret)));
      }
      expect(refs, isNot(contains(jsonEncode(pin))));

      await b.chooseFolder(receivingDav, _target);
      expect(b.message, isNull);
      final placeholder = bCloud.rows(CloudSourceKind.quark).single;
      expect(placeholder.accountId, enrolled.accountId);
      expect(placeholder.id, isNot(origin.id));
      expect(placeholder.lifecycle, SourceLifecycle.disconnected);
      final incoming = b.catalog.browseDocument(id)!;
      expect(incoming.isSyncedOnly, isTrue);
      expect(incoming.replica, isNull);
      expect(incoming.progress?.pageIndex, 1);
      expect(b.notes.store.noteForSync(note.id)?.body, note.body);
      expect(receiverTransport.requests, isEmpty);
      expect(bCredentials.data, isEmpty);

      for (final (cookie, enteredPin) in [
        (receivingCookie, otherPin),
        (otherNameCookie, pin),
      ]) {
        expect(
          await bCloud.connectQuark(
            cookie: cookie,
            reconnect: placeholder.id,
            pin: enteredPin,
            confirmLocalAccount: true,
          ),
          isFalse,
        );
        expect(b.catalog.browseDocument(id)!.replica, isNull);
        expect(bCredentials.data, isEmpty);
      }
      expect(
        await bCloud.connectQuark(
          cookie: otherCookie,
          pin: otherPin,
          confirmLocalAccount: true,
        ),
        isTrue,
      );
      final unrelated = bCloud
          .rows(CloudSourceKind.quark)
          .singleWhere((row) => row.id != placeholder.id);
      expect(unrelated.displayName, placeholder.displayName);
      expect(unrelated.accountId, isNot(placeholder.accountId));
      expect(b.registry.contains(unrelated.id), isTrue);
      expect(b.catalog.browseDocument(id)!.replica, isNull);

      expect(
        await bCloud.connectQuark(
          cookie: receivingCookie,
          reconnect: placeholder.id,
          pin: pin,
          confirmLocalAccount: true,
        ),
        isTrue,
      );
      final ready = b.catalog.browseDocument(id)!;
      expect(ready.isSyncedOnly, isFalse);
      expect(ready.replica!.sourceId, placeholder.id);
      expect(ready.replica!.locator, QuarkLocator.file(_quarkReaderFid));
      expect(ready.document.fingerprint, original.document.fingerprint);
      expect(ready.progress?.pageIndex, previousPage.pageIndex);
      expect(receiverTransport.requests.map((request) => request.uri.path), [
        for (var login = 0; login < 4; login++) ...[
          '/account/info',
          '/1/clouddrive/file/sort',
        ],
      ]);
      expect(
        receiverTransport.requests
            .where((request) => request.uri.path.endsWith('/sort'))
            .map((request) => request.uri.queryParameters['_size']),
        everyElement('1'),
      );

      receiverTransport.requests.clear();
      final store = SqliteDocumentStore(
        (b.accounts as SqliteSourceAccountStore).database,
      );
      final opener = OpenDocumentUseCase(
        documents: store,
        replicas: store,
        pageMaps: b.catalog,
        sources: b.registry,
      );
      final opened = await opener.execute(id);
      try {
        expect(opened.id, id);
        expect(opened.fingerprint, original.document.fingerprint);
        expect(opened.pageCount, 3);
        final resumePage = ready.progress!.pageIndex;
        expect(
          await opened.readPage(resumePage),
          ZipDecoder().decodeBytes(bytes).files[resumePage].content,
        );
      } finally {
        await opened.close();
      }
      expect(
        receiverTransport.requests.any(
          (request) => request.uri.host == _quarkReaderContentHost,
        ),
        isTrue,
      );
      expect(
        receiverTransport.requests
            .where((request) => request.uri.host != _quarkReaderContentHost)
            .map((request) => request.cookie),
        everyElement(receivingCookie),
      );
      await bCloud.disconnect(placeholder.id);
      expect(b.registry.contains(unrelated.id), isTrue);
      expect(b.catalog.browseDocument(id)!.replica, isNull);
      expect(
        b.catalog.browseDocument(id)!.progress?.pageIndex,
        previousPage.pageIndex,
      );
      expect(b.notes.store.noteForSync(note.id)?.body, note.body);
      await expectLater(opener.execute(id), throwsA(isA<SourceException>()));
    },
    timeout: const Timeout(Duration(minutes: 3)),
    skip: !quarkEnabled ? 'Requires Quark Debug opt-in' : false,
  );

  test(
    'Quark local accounts never publish or bind portable references',
    () async {
      final temp = await Directory.systemTemp.createTemp(
        'nutstore-quark-local-',
      );
      addTearDown(() => temp.delete(recursive: true));
      final dav = await _DavFixture.start();
      final a = _device(temp, dav.endpoint, 'quark-local-a');
      final b = _device(temp, dav.endpoint, 'quark-local-b');
      final now = DateTime.utc(2026, 11, 6);
      const origin = SourceId('quark-local-origin');
      const receiving = SourceId('quark-local-receiving');
      const account = 'local:00000000-0000-4000-8000-000000000001';
      const rawFid = 'fixture-local-file-id';
      const revision = 'mtime:1788659123000';
      for (final (device, id, accountId) in [
        (a, origin, account),
        (b, receiving, 'local:00000000-0000-4000-8000-000000000002'),
      ]) {
        device.accounts.save(
          SourceAccount(
            id: id,
            provider: 'quark',
            accountId: accountId,
            authProfileId: quarkLocalAuthProfileId,
            displayName: 'Fixture Quark',
            credentialRef: 'fixture-quark-credential-ref',
            createdAt: now,
            updatedAt: now,
            lifecycle: SourceLifecycle.configured,
            enabled: true,
          ),
        );
        device.registry.register(LocalStorageSource(id: id));
      }
      a.catalog.add(
        LibraryEntry(
          series: Series(id: _series, title: 'Local Quark manga'),
          publication: const Publication(
            id: _publication,
            seriesId: _series,
            title: '第一卷',
          ),
          document: Document(
            id: _document,
            format: DocumentFormat.cbz,
            pageCount: 0,
            expectedRemoteSize: 1024,
            expectedRemoteRevision: revision,
          ),
          replica: DocumentReplica(
            id: const DocumentReplicaId('quark-local-book'),
            documentId: _document,
            sourceId: origin,
            locator: QuarkLocator.file(rawFid),
            kind: DocumentReplicaKind.remote,
          ),
        ),
      );
      await a.chooseFolder(const SourceId('quark-local-a'), _target);
      expect(a.message, isNull);
      expect(a.catalog.entries.single.replica?.sourceId, origin);
      expect(a.catalog.exportRemoteReferences(), isEmpty);
      final device = a.target!.deviceId;
      final core = utf8.decode(
        dav.files['${_directory}manjian-progress-$device.json']!,
      );
      expect(core, contains('Local Quark manga'));
      for (final privateValue in [
        account,
        rawFid,
        origin.value,
        quarkLocalAuthProfileId,
      ]) {
        expect(core, isNot(contains(privateValue)));
      }
      expect(core, isNot(contains('fixture-quark-credential-ref')));
      final sidecar = '${_directory}manjian-quark-$device.json';
      expect(dav.files, isNot(contains(sidecar)));

      // A forged sidecar cannot turn this local identity into a portable one.
      dav.files[sidecar] = utf8.encode(
        jsonEncode({
          'version': 1,
          'remoteReferences': [
            [_document.value, 'quark', account, rawFid, 1024, revision],
          ],
          'relocations': [],
        }),
      );
      await b.chooseFolder(const SourceId('quark-local-b'), _target);
      expect(b.message, contains('夸克网盘来源未能同步'));
      expect(b.catalog.entries.single.isSyncedOnly, isTrue);
      expect(b.catalog.entries.single.replica, isNull);
      expect(b.catalog.exportRemoteReferences(), isEmpty);
    },
  );

  test(
    'verified source moves survive an older device snapshot and relay',
    () async {
      final temp = await Directory.systemTemp.createTemp(
        'nutstore-relocations-',
      );
      addTearDown(() => temp.delete(recursive: true));
      final dav = await _DavFixture.start();
      final a = _device(temp, dav.endpoint, 'moves-a');
      final b = _device(temp, dav.endpoint, 'moves-b');
      final now = DateTime.utc(2026, 11, 6);
      final old = SourceLocator('file:123456789012345678');
      final moved = SourceLocator('file:123456789012345679');
      const accountId = '123456';
      const origin = SourceId('baidu-origin');
      const stablePage = PageId('move-stable-page');
      final fingerprint = 'd' * 64;
      final document = Document(
        id: _document,
        format: DocumentFormat.cbz,
        pageCount: 3,
        fingerprint: fingerprint,
        pages: const [
          DocumentPage(
            id: stablePage,
            pageIndex: 1,
            sourceName: '002.jpg',
            locator: SourcePageLocator(
              entryName: '002.jpg',
              entryOccurrence: 0,
              archiveOrder: 1,
              uncompressedSize: 10,
              crc32: 20,
            ),
          ),
        ],
      );

      SourceId authorize(NutstoreSyncController device) {
        final id = device.accounts
            .all()
            .singleWhere((account) => account.accountId == accountId)
            .id;
        final source = BaiduNetdiskStorageSource(
          id: id,
          credentials: StaticBaiduCredentialProvider('synthetic-only'),
        );
        addTearDown(source.dispose);
        device.registry.register(source);
        return id;
      }

      String core(NutstoreSyncController device) =>
          '${_directory}manjian-progress-${device.target!.deviceId}.json';
      String extension(NutstoreSyncController device) =>
          '${_directory}manjian-relocations-${device.target!.deviceId}.json';
      List<SourceLocator> locations(NutstoreSyncController device) => device
          .catalog
          .exportRemoteReferences()
          .map((reference) => reference.locator)
          .map(SourceLocator.new)
          .toList();

      a.accounts.save(
        SourceAccount(
          id: origin,
          provider: 'baidu',
          accountId: accountId,
          authProfileId: 'development:fixture',
          displayName: 'Fixture Baidu',
          credentialRef: _baiduCredentialRef,
          createdAt: now,
          updatedAt: now,
          lifecycle: SourceLifecycle.configured,
          enabled: true,
        ),
      );
      authorize(a);
      final replica = DocumentReplica(
        id: const DocumentReplicaId('move-original'),
        documentId: _document,
        sourceId: origin,
        locator: old,
        kind: DocumentReplicaKind.remote,
      );
      a.catalog.add(
        LibraryEntry(
          series: Series(id: _series, title: 'Moved manga'),
          publication: const Publication(
            id: _publication,
            seriesId: _series,
            title: 'Original volume title',
            number: 1,
          ),
          document: document,
          replica: replica,
        ),
      );
      a.catalog.updateProgress(
        DocumentProgress(
          documentId: _document,
          pageId: stablePage,
          pageIndex: 1,
          updatedAt: now,
        ),
      );
      final note = Annotation(
        id: 'move-bookmark',
        documentId: _document.value,
        publicationId: _publication.value,
        pageId: stablePage.value,
        pageIndex: 1,
        kind: AnnotationKind.bookmark,
        body: 'Retain this note',
        createdAt: now,
        updatedAt: now,
      );
      a.notes.store.save(note);

      await a.chooseFolder(const SourceId('moves-a'), _target);
      await b.chooseFolder(const SourceId('moves-b'), _target);
      expect(a.message, isNull);
      expect(b.message, isNull);
      final peerAccount = authorize(b);
      expect(b.catalog.entries.single.replica?.locator, old);
      final stale = List<int>.of(dav.files[core(b)]!);
      final staleCore =
          '${_directory}manjian-progress-00000000-0000-4000-8000-000000000123.json';

      expect(
        a.catalog.relocateBaiduReplica(
          previous: replica,
          verified: document,
          location: moved,
          size: 4096,
          revision: 'new-revision',
        ),
        isTrue,
      );
      await a.syncNow();
      expect(a.message, isNull);
      expect(locations(a), [moved]);
      expect(a.catalog.entries.single.progress?.pageId, stablePage);
      expect(a.catalog.pagesForDocument(_document).single.id, stablePage);
      expect(dav.files[extension(a)], isNotNull);
      expect(
        (jsonDecode(utf8.decode(dav.files[core(a)]!)) as Map).keys,
        unorderedEquals([
          'version',
          'organization',
          'remoteReferences',
          'notes',
          'reading',
          'accounts',
        ]),
      );
      final legacyNames =
          await (a.registry.require(const SourceId('moves-a'))
                  as WebDavStorageSource)
              .syncStorage(_target)
              .listManifests();
      expect(legacyNames, hasLength(2));

      await b.syncNow();
      expect(b.message, isNull);
      expect(b.catalog.entries.single.replica?.locator, moved);
      expect(b.catalog.entries.single.replica?.sourceId, peerAccount);
      expect(locations(b), [moved]);
      expect(dav.files[extension(b)], isNotNull);

      // Replay a V2-only snapshot after the first move has already arrived.
      dav.files[staleCore] = stale;
      await b.syncNow();
      expect(b.catalog.entries.single.replica?.locator, moved);
      expect(locations(b), [moved]);
      expect(b.catalog.entries.single.progress?.pageIndex, 1);
      expect(b.notes.store.noteForSync(note.id)?.pageId, stablePage);
      expect(
        b.catalog.entries.single.publication.title,
        'Original volume title',
      );

      final relay = dav.files[extension(b)]!;
      const damaged = '{"version":99}';
      dav.files[extension(b)] = utf8.encode(damaged);
      a.catalog.updateProgress(
        DocumentProgress(
          documentId: _document,
          pageIndex: 2,
          updatedAt: now.add(const Duration(seconds: 1)),
        ),
      );
      await a.syncNow();
      await b.syncNow();
      expect(b.message, contains('网盘换源记录未能同步'));
      expect(utf8.decode(dav.files[extension(b)]!), damaged);
      expect(b.catalog.entries.single.progress?.pageIndex, 2);
      expect(locations(b), [moved]);
      dav.files[extension(b)] = relay;

      // The receiving device relays the move, independently of the sender.
      dav.files.remove(core(a));
      dav.files.remove(extension(a));
      final c = _device(temp, dav.endpoint, 'moves-c');
      await c.chooseFolder(const SourceId('moves-c'), _target);
      authorize(c);
      expect(c.message, isNull);
      expect(locations(c), [moved]);
      expect(c.catalog.entries.single.replica?.locator, moved);
      expect(c.catalog.entries.single.progress?.pageIndex, 2);
      expect(c.notes.store.noteForSync(note.id)?.body, note.body);
    },
  );

  test(
    'shares chapter directories without changing the core V2 manifest',
    () async {
      final temp = await Directory.systemTemp.createTemp('nutstore-chapters-');
      addTearDown(() => temp.delete(recursive: true));
      final dav = await _DavFixture.start();
      final sender = _device(temp, dav.endpoint, 'chapters-sender');
      final receiver = _device(temp, dav.endpoint, 'chapters-receiver');
      final fingerprint = 'a' * 64;
      const localStamp = '/first-device/private/chapter-source';
      sender.catalog.add(
        LibraryEntry(
          series: Series(id: _series, title: '目录测试'),
          publication: Publication(
            id: _publication,
            seriesId: _series,
            title: '第一卷',
            number: 1,
          ),
          document: Document(
            id: _document,
            format: DocumentFormat.cbz,
            pageCount: 3,
            fingerprint: fingerprint,
          ),
        ),
      );
      void saveChapters(String title) => sender.catalog.saveChapterCache(
        _document,
        DocumentChapterCacheEntry(
          sourceVersion: localStamp,
          fingerprint: fingerprint,
          pageCount: 3,
          chapters: [(title: title, pageIndex: 1)],
        ),
      );

      saveChapters('第一话');
      const senderId = SourceId('chapters-sender');
      await sender.chooseFolder(senderId, _target);
      final device = sender.target!.deviceId;
      final coreName = 'manjian-progress-$device.json';
      final chapterPath = '${_directory}manjian-chapters-$device.json';
      final core = jsonDecode(utf8.decode(dav.files['$_directory$coreName']!));
      expect(
        (core as Map).keys,
        unorderedEquals([
          'version',
          'organization',
          'remoteReferences',
          'notes',
          'reading',
          'accounts',
        ]),
      );
      expect(core['version'], 2);
      expect(utf8.decode(dav.files[chapterPath]!), isNot(contains(localStamp)));
      final legacyNames =
          await (sender.registry.require(senderId) as WebDavStorageSource)
              .syncStorage(_target)
              .listManifests();
      expect(legacyNames, [coreName]);

      await receiver.chooseFolder(const SourceId('chapters-receiver'), _target);
      expect(receiver.message, isNull);
      expect(receiver.catalog.entries.single.replica, isNull);
      expect(receiver.catalog.chapterCache(_document)?.sourceVersion, isEmpty);
      expect(receiver.catalog.chapterCache(_document)?.chapters, [
        (title: '第一话', pageIndex: 1),
      ]);
      final receivedChapterPath =
          '${_directory}manjian-chapters-${receiver.target!.deviceId}.json';
      expect(dav.files[receivedChapterPath], dav.files[chapterPath]);

      saveChapters('第一话修订');
      await sender.syncNow();
      await receiver.syncNow();
      expect(receiver.catalog.chapterCache(_document)?.chapters, [
        (title: '第一话修订', pageIndex: 1),
      ]);

      // A malformed optional manifest must survive as-is and cannot block
      // the regular library/progress exchange on either device.
      const damaged = '{"version":99}';
      dav.files[chapterPath] = utf8.encode(damaged);
      sender.catalog.updateProgress(
        DocumentProgress(
          documentId: _document,
          pageIndex: 2,
          updatedAt: DateTime.utc(2026, 11, 6),
        ),
      );
      await sender.syncNow();
      expect(sender.message, contains('章节目录未能同步'));
      expect(utf8.decode(dav.files[chapterPath]!), damaged);
      await receiver.syncNow();
      expect(receiver.message, contains('章节目录未能同步'));
      expect(receiver.catalog.entries.single.progress?.pageIndex, 2);
      expect(receiver.catalog.chapterCache(_document)?.chapters, [
        (title: '第一话修订', pageIndex: 1),
      ]);

      // A new device can recover the accepted directory from the receiver
      // even if the originating device's two manifests are removed.
      dav.files.remove('$_directory$coreName');
      dav.files.remove(chapterPath);
      final third = _device(temp, dav.endpoint, 'chapters-third');
      await third.chooseFolder(const SourceId('chapters-third'), _target);
      expect(third.message, isNull);
      expect(third.catalog.entries.single.progress?.pageIndex, 2);
      expect(third.catalog.chapterCache(_document)?.chapters, [
        (title: '第一话修订', pageIndex: 1),
      ]);
    },
  );

  test('restores and republishes a frozen v1 snapshot', () async {
    final temp = await Directory.systemTemp.createTemp('nutstore-v1-');
    addTearDown(() => temp.delete(recursive: true));
    final dav = await _DavFixture.start();
    dav.files[_oldFile] = utf8.encode(_historicalV1);
    final receiver = _device(temp, dav.endpoint, 'receiver');
    await receiver.chooseFolder(const SourceId('receiver'), _target);

    expect(receiver.message, isNull);
    final book = receiver.catalog.entries.single;
    expect(book.document.id, const DocumentId('legacy-volume'));
    expect(book.progress?.pageIndex, 1);
    expect(book.originLocations, ['/legacy/第一卷.cbz']);
    expect(receiver.catalog.exportLibraryDeletions(), [
      const DocumentId('already-deleted-volume'),
    ]);
    final note = receiver.notes.store.noteForSync(
      const AnnotationId('legacy-note'),
    );
    expect(note?.body, '旧版笔记正文');
    expect(note?.title, '旧版笔记标题');
    expect(note?.tags, ['旧标签']);
    expect(
      receiver.notes.store.permanentDeletions(),
      contains(const AnnotationId('already-deleted-note')),
    );
    expect(
      receiver.accounts.all().any((row) => row.displayName == '旧版网盘'),
      isTrue,
    );
    expect(utf8.decode(dav.files[_oldFile]!), _historicalV1);

    // Only the receiver's published snapshot remains accessible to a third Mac.
    dav.files.remove(_oldFile);
    final third = _device(temp, dav.endpoint, 'third');
    await third.chooseFolder(const SourceId('third'), _target);
    expect(third.message, isNull);
    expect(third.catalog.entries.single.originLocations, book.originLocations);
    expect(third.notes.store.noteForSync(note!.id)?.toJson(), note.toJson());
  });

  test(
    'unknown and damaged snapshots leave published and local data intact',
    () async {
      final temp = await Directory.systemTemp.createTemp('nutstore-invalid-');
      addTearDown(() => temp.delete(recursive: true));
      final dav = await _DavFixture.start();
      dav.files[_oldFile] = utf8.encode(_historicalV1);
      final receiver = _device(temp, dav.endpoint, 'receiver');
      await receiver.chooseFolder(const SourceId('receiver'), _target);
      final ownPath = dav.files.keys.singleWhere((path) => path != _oldFile);
      final ownBytes = dav.files[ownPath]!.toList();
      final moves = dav.moves;
      final lastSyncedAt = receiver.lastSyncedAt;
      const id = AnnotationId('legacy-note');
      final original = receiver.notes.store.noteForSync(id)!.toJson();
      final damaged = _historicalV1
          .replaceFirst('"title": "旧版笔记标题",', '')
          .replaceAll('2026-11-02T00:00:00.000Z', '2026-11-03T00:00:00.000Z');
      final future = _historicalV1.replaceFirst('"version": 1', '"version": 2');
      final futureField = _historicalV1.replaceFirst(
        '"title": "旧版笔记标题",',
        '"title": "旧版笔记标题", "newTitle": "future",',
      );
      final conflict = _historicalV1.replaceFirst(
        '"libraryDeleted": ["already-deleted-volume"]',
        '"libraryDeleted": ["legacy-volume"]',
      );
      final malformedAccounts = _historicalV1.replaceFirst(
        '"displayName": "旧版网盘"',
        '"displayName": 42',
      );
      for (final payload in [
        damaged,
        future,
        futureField,
        conflict,
        malformedAccounts,
      ]) {
        dav.files[_oldFile] = utf8.encode(payload);
        await receiver.syncNow();
        expect(receiver.message, contains('同步已暂停'), reason: payload);
        expect(receiver.notes.store.noteForSync(id)?.toJson(), original);
        expect(
          receiver.catalog.entries.single.document.id,
          const DocumentId('legacy-volume'),
        );
        expect(receiver.lastSyncedAt, lastSyncedAt);
        expect(dav.files[ownPath], ownBytes);
        expect(utf8.decode(dav.files[_oldFile]!), payload);
        expect(dav.moves, moves);
      }

      dav.files[_oldFile] = utf8.encode(_historicalV1);
      dav.files[ownPath] = utf8.encode(future);
      await receiver.syncNow();
      expect(receiver.message, contains('同步已暂停'));
      expect(utf8.decode(dav.files[ownPath]!), future);
      expect(dav.moves, moves);
    },
  );

  test(
    'V2 propagates organization edits, cover bytes, and durable removals',
    () async {
      final temp = await Directory.systemTemp.createTemp(
        'nutstore-organization-',
      );
      addTearDown(() => temp.delete(recursive: true));
      final dav = await _DavFixture.start();
      final a = _device(temp, dav.endpoint, 'catalog-a');
      final b = _device(temp, dav.endpoint, 'catalog-b');
      final dbA = (a.accounts as SqliteSourceAccountStore).database;
      final dbB = (b.accounts as SqliteSourceAccountStore).database;
      final linksA = SeriesRelatedLinksStore(
        dbA,
        onChanged: a.catalog.organizationDidChange,
      );
      final linksB = SeriesRelatedLinksStore(dbB);
      final discoveryA = DiscoveryStore(
        dbA,
        onOrganizationChanged: a.catalog.organizationDidChange,
      );
      final discoveryB = DiscoveryStore(dbB);
      final publicationA = WikipediaPublicationService(dbA);
      final publicationB = WikipediaPublicationService(dbB);
      final now = DateTime.utc(2026, 11, 5);
      final series = Series(
        id: _series,
        title: 'Original',
        createdAt: now,
        updatedAt: now,
      );
      a.catalog.add(
        LibraryEntry(
          series: series,
          publication: Publication(
            id: _publication,
            seriesId: _series,
            title: 'Volume 1',
            number: 1,
          ),
          document: Document(
            id: _document,
            format: DocumentFormat.cbz,
            pageCount: 2,
            fingerprint: 'a' * 64,
          ),
        ),
      );
      await a.chooseFolder(const SourceId('catalog-a'), _target);
      await b.chooseFolder(const SourceId('catalog-b'), _target);
      expect(b.catalog.entries.single.series.title, 'Original');

      final cachedCover = await Directory(
        '${temp.path}/catalog-a/metadata-covers',
      ).create();
      final cover = File('${cachedCover.path}/chosen.png');
      final pixels = image.encodePng(image.Image(width: 5, height: 7));
      await cover.writeAsBytes(pixels);

      a.catalog.saveSeries(
        Series(
          id: _series,
          title: 'Revised title',
          author: 'Revised author',
          originalTitle: '原題',
          sortTitle: 'Title, Revised',
          coverUri: cover.uri,
          createdAt: series.createdAt,
        ),
      );
      dbA.execute(
        "UPDATE publications SET number=8, release_date=?, cover_uri=? WHERE id=?",
        [now.toIso8601String(), cover.uri.toString(), _publication.value],
      );
      a.catalog.saveDocumentEdition(_document, 'Deluxe');
      const shelf = ShelfId('shared-shelf');
      a.catalog.saveShelf(
        Shelf(id: shelf, title: 'Reading', sortOrder: 4),
        initialSeries: _series,
      );
      a.catalog.setDocumentOnShelf(shelf, _document, true);
      a.catalog.setShelfExclusion(shelf, _document, true);
      a.catalog.setWantToRead(_series, true);
      final link = linksA.add(
        _series,
        url: 'https://example.com/book?edition=2#volume8',
        label: 'Deluxe source',
      );
      discoveryA.applyMetadata(_series.value, {
        'id': 123,
        'name': 'Source',
        'author': 'Automated author',
        'tags': ['Adventure'],
      });
      final moegirl = Uri.parse('https://zh.moegirl.org.cn/漫画');
      publicationA.setMoegirlLink(_series.value, moegirl);
      final range = WikipediaPublicationRange(
        section: ['出版書籍'],
        headers: ['日本', '發售日期'],
        records: [
          const WikipediaVolumeRecord(
            volume: 1,
            status: WikipediaVolumeStatus.released,
            date: '2026-01-01',
          ),
        ],
        anchor: '出版書籍',
      );
      publicationA.save(
        _series.value,
        WikipediaPublicationPreview(
          page: const WikipediaPageIdentity(pageId: 81, title: '漫画'),
          revision: 312,
          fetchedAt: now,
          result: WikipediaPublicationParse(ranges: [range], reasons: []),
        ),
        range: range,
        userLabel: '普通版',
      );
      await a.syncNow();
      await b.syncNow();

      var mirrored = b.catalog.entries.single;
      expect(b.message, isNull);
      expect(mirrored.series.title, 'Revised title');
      expect(mirrored.series.author, 'Revised author');
      expect(mirrored.series.originalTitle, '原題');
      expect(mirrored.series.sortTitle, 'Title, Revised');
      expect(mirrored.publication.number, 8);
      expect(mirrored.publication.releaseDate, now);
      expect(mirrored.edition, 'Deluxe');
      expect(mirrored.editionIsManual, isTrue);
      expect(b.catalog.shelves.single.sortOrder, 4);
      expect(b.catalog.seriesOnShelf(shelf).single.id, _series);
      expect(b.catalog.documentsOnShelf(shelf), {_document});
      expect(b.catalog.excludedFromShelf(shelf), {_document});
      expect(b.catalog.wantToReadSeriesIds, {_series});
      expect(linksB.linksFor(_series).single.url, link.url);
      expect(discoveryB.metadata(_series.value)?['tags'], ['Adventure']);
      expect(publicationB.moegirlLink(_series.value), moegirl);
      final reference = publicationB.reference(_series.value)!;
      expect(reference.page.pageId, 81);
      expect(reference.revision, 312);
      expect(reference.range?.records.single.date, '2026-01-01');
      expect(reference.userLabel, '普通版');
      expect(mirrored.replica, isNull);
      expect(mirrored.series.coverUri?.toString(), isNot(cover.uri.toString()));
      expect(
        await File.fromUri(mirrored.series.coverUri!).readAsBytes(),
        pixels,
      );
      expect(
        await File.fromUri(mirrored.publication.coverUri!).readAsBytes(),
        pixels,
      );
      expect(
        dav.files.values.any(
          (bytes) =>
              utf8.decode(bytes, allowMalformed: true).contains(cover.path),
        ),
        isFalse,
      );

      final stale = _device(temp, dav.endpoint, 'catalog-stale');
      await stale.chooseFolder(const SourceId('catalog-stale'), _target);
      final aBook = a.catalog.entries.single;
      final bBook = b.catalog.entries.single;
      a.catalog.saveSeries(
        Series(
          id: _series,
          title: 'A title',
          author: aBook.series.author,
          originalTitle: aBook.series.originalTitle,
          sortTitle: aBook.series.sortTitle,
          coverUri: aBook.series.coverUri,
          createdAt: aBook.series.createdAt,
        ),
      );
      b.catalog.saveSeries(
        Series(
          id: _series,
          title: bBook.series.title,
          author: null,
          originalTitle: bBook.series.originalTitle,
          sortTitle: bBook.series.sortTitle,
          coverUri: bBook.series.coverUri,
          createdAt: bBook.series.createdAt,
        ),
      );
      b.catalog.setWantToRead(_series, false);
      b.catalog.setDocumentOnShelf(shelf, _document, false);
      b.catalog.setShelfExclusion(shelf, _document, false);
      linksB.remove(_series, link.id);
      discoveryB.removeMetadata(_series.value);
      publicationB.remove(_series.value);
      publicationB.setMoegirlLink(_series.value, null);
      b.catalog.saveDocumentEdition(_document, null);
      await a.syncNow();
      await b.syncNow();
      await a.syncNow();
      mirrored = a.catalog.entries.single;
      expect(a.organizationConflicts, isEmpty);
      expect(mirrored.series.title, 'A title');
      expect(mirrored.series.author, isNull);
      expect(mirrored.edition, isNull);
      expect(mirrored.editionIsManual, isTrue);
      expect(a.catalog.wantToReadSeriesIds, isEmpty);
      expect(a.catalog.documentsOnShelf(shelf), isEmpty);
      expect(a.catalog.excludedFromShelf(shelf), isEmpty);
      expect(linksA.linksFor(_series), isEmpty);
      expect(discoveryA.metadata(_series.value), isNull);
      expect(publicationA.moegirlLink(_series.value), isNull);
      expect(publicationA.reference(_series.value), isNull);
      discoveryA.applyMetadata(_series.value, {
        'id': 123,
        'author': 'automatic',
      });
      expect(a.catalog.entries.single.series.author, isNull);

      // Both writers observed the same base before editing the same field.
      a.catalog.saveShelf(Shelf(id: shelf, title: 'Shelf A', sortOrder: 4));
      b.catalog.saveShelf(Shelf(id: shelf, title: 'Shelf B', sortOrder: 4));
      await a.syncNow();
      await b.syncNow();
      final conflict = b.organizationConflicts.singleWhere(
        (row) => row.table == 'shelves' && row.field == 'title',
      );
      expect(conflict.values, unorderedEquals(['Shelf A', 'Shelf B']));
      b.resolveOrganizationConflict(
        conflict,
        conflict.values.indexOf('Shelf A'),
      );
      await b.syncNow();
      await a.syncNow();
      expect(a.organizationConflicts, isEmpty);
      expect(a.catalog.shelves.single.title, 'Shelf A');

      a.catalog.deleteShelf(shelf);
      await a.syncNow();
      await b.syncNow();
      await stale.syncNow();
      expect(a.catalog.entries.single.document.id, _document);
      expect(b.catalog.shelves, isEmpty);
      expect(stale.catalog.shelves, isEmpty);
    },
  );

  test(
    'V2 binds pending Baidu files only under the receiving account',
    () async {
      final temp = await Directory.systemTemp.createTemp(
        'nutstore-baidu-binding-',
      );
      addTearDown(() => temp.delete(recursive: true));
      final dav = await _DavFixture.start();
      final a = _device(temp, dav.endpoint, 'portable-a');
      final b = _device(temp, dav.endpoint, 'portable-b');
      const origin = SourceId('authorized-on-a');
      final locator = SourceLocator('file:9223372036854775806');
      final now = DateTime.utc(2026, 11, 5);
      final revision = 'a' * 32;
      void saveAccount(
        NutstoreSyncController device,
        SourceId id,
        String identity,
      ) {
        device.accounts.save(
          SourceAccount(
            id: id,
            provider: 'baidu',
            accountId: identity,
            authProfileId: 'development:fixture',
            displayName: 'Fixture Baidu',
            credentialRef: 'local/keychain/${id.value}',
            lifecycle: SourceLifecycle.configured,
            enabled: true,
            createdAt: now,
            updatedAt: now,
          ),
        );
      }

      void authorize(NutstoreSyncController device, SourceId id) {
        final source = BaiduNetdiskStorageSource(
          id: id,
          credentials: StaticBaiduCredentialProvider('synthetic-only'),
        );
        addTearDown(source.dispose);
        device.registry.register(source);
      }

      saveAccount(a, origin, '12345');
      authorize(a, origin);
      a.catalog.importRemote(
        RemoteImport(
          document: Document(
            id: _document,
            format: DocumentFormat.cbz,
            pageCount: 0,
            expectedRemoteRevision: revision,
            expectedRemoteSize: 4096,
          ),
          replica: DocumentReplica(
            id: const DocumentReplicaId('original-remote'),
            documentId: _document,
            sourceId: origin,
            locator: locator,
            kind: DocumentReplicaKind.remote,
          ),
          title: 'Remote volume',
          newSeriesTitle: 'Remote series',
          deferred: true,
          pages: const [],
        ),
        beforeCommit: () {},
      );
      await a.chooseFolder(const SourceId('portable-a'), _target);
      await b.chooseFolder(const SourceId('portable-b'), _target);
      expect(a.message, isNull);
      expect(b.message, isNull);
      expect(b.catalog.entries.single.replica, isNull);
      expect(b.catalog.entries.single.document.needsPreparation, isTrue);

      const other = SourceId('different-baidu-identity');
      saveAccount(b, other, '67890');
      authorize(b, other);
      expect(b.catalog.entries.single.replica, isNull);
      final correct = b.accounts
          .all()
          .singleWhere((row) => row.accountId == '12345')
          .id;
      expect(correct, isNot(origin));
      authorize(b, correct);
      var entry = b.catalog.entries.single;
      expect(entry.replica?.sourceId, correct);
      expect(entry.replica?.locator, locator);
      expect(entry.document.expectedRemoteRevision, revision);
      expect(entry.document.expectedRemoteSize, 4096);
      b.registry.unregister(correct);
      entry = b.catalog.entries.single;
      expect(entry.replica, isNull);
      expect(entry.document.id, _document);
    },
  );

  test(
    '115 sidecar preserves V2 compatibility and binds only the authorized identity',
    () async {
      final temp = await Directory.systemTemp.createTemp('nutstore-115-');
      addTearDown(() => temp.delete(recursive: true));
      final dav = await _DavFixture.start();
      final a = _device(temp, dav.endpoint, 'pan-a');
      final b = _device(temp, dav.endpoint, 'pan-b');
      final now = DateTime.utc(2026, 11, 5);
      final locator = SourceLocator('115:file/42');
      final revision = 'sha1:${'b' * 40}:4096';
      void authorize(NutstoreSyncController device, SourceId id, String uid) {
        device.accounts.save(
          SourceAccount(
            id: id,
            provider: '115',
            accountId: uid,
            authProfileId: 'openlist:115cloud_go',
            displayName: '测试昵称',
            credentialRef: 'private-keychain-reference/${id.value}',
            createdAt: now,
            updatedAt: now,
            lifecycle: SourceLifecycle.configured,
            enabled: true,
          ),
        );
        final source = BaiduNetdiskStorageSource(
          id: id,
          credentials: StaticBaiduCredentialProvider('private-fixture-token'),
        );
        addTearDown(source.dispose);
        device.registry.register(source);
      }

      const first = SourceId('pan-a-origin');
      authorize(a, first, '100');
      a.catalog.importRemote(
        RemoteImport(
          document: Document(
            id: _document,
            format: DocumentFormat.cbz,
            pageCount: 0,
            expectedRemoteRevision: revision,
            expectedRemoteSize: 4096,
          ),
          replica: DocumentReplica(
            id: const DocumentReplicaId('pan-local-replica'),
            documentId: _document,
            sourceId: first,
            locator: locator,
            kind: DocumentReplicaKind.remote,
          ),
          title: '测试卷',
          newSeriesTitle: '测试作品',
          deferred: true,
          pages: const [],
        ),
        beforeCommit: () {},
      );
      await a.chooseFolder(const SourceId('pan-a'), _target);
      await b.chooseFolder(const SourceId('pan-b'), _target);
      expect(a.message, isNull);
      expect(b.message, isNull);
      expect(b.catalog.entries.single.replica, isNull);
      final deviceId = a.target!.deviceId;
      final main = dav.files['${_directory}manjian-progress-$deviceId.json']!;
      expect(jsonDecode(utf8.decode(main))['version'], 2);
      expect(jsonDecode(utf8.decode(main))['remoteReferences'], isEmpty);
      final path = '${_directory}manjian-115-$deviceId.json';
      final text = utf8.decode(dav.files[path]!);
      expect(jsonDecode(text)['remoteReferences'], [
        [_document.value, '115', '100', '42', 4096, revision],
      ]);
      expect(text, isNot(contains('private-')));
      expect(text, isNot(contains('openlist:')));
      authorize(b, const SourceId('pan-b-unrelated'), '200');
      expect(b.catalog.entries.single.replica, isNull);
      const correct = SourceId('pan-b-correct');
      authorize(b, correct, '100');
      expect(b.catalog.entries.single.replica?.sourceId, correct);
      expect(b.catalog.entries.single.replica?.locator, locator);
      expect(b.catalog.entries.single.document.id, _document);
      final unknown = utf8.encode('{"version":2,"remoteReferences":[]}');
      dav.files[path] = unknown;
      await a.syncNow();
      expect(dav.files[path], unknown);
      expect(a.message, contains('部分115网盘来源'));
    },
  );

  test('Nutstore sync exchanges data between independent libraries', () async {
    final temp = await Directory.systemTemp.createTemp('nutstore-sync-');
    addTearDown(() => temp.delete(recursive: true));
    final dav = await _DavFixture.start();
    final a = _device(temp, dav.endpoint, 'first');
    final b = _device(temp, dav.endpoint, 'second');
    final now = DateTime.utc(2026, 11, 1);
    final documents = await Directory('${temp.path}/first/documents').create();
    final managed = await File(
      '${documents.path}/volume.cbz',
    ).writeAsBytes([1]);
    final fingerprint = 'a' * 64;
    const page = PageId('page-2');
    final note = Annotation(
      id: 'shared-note',
      documentId: _document.value,
      publicationId: _publication.value,
      pageId: page.value,
      pageIndex: 1,
      kind: AnnotationKind.region,
      region: NormalizedRect(.1, .1, .5, .5),
      title: 'Shared note',
      body: 'The bridge scene',
      createdAt: now,
      updatedAt: now,
    );
    final png = image.encodePng(image.Image(width: 8, height: 8));
    a.notes.store.save(note);
    await a.notes.attachments.restoreExact(
      note,
      ResolvedAnnotationImage(
        bytes: png,
        quality: AnnotationImageQuality.original,
        alreadyCropped: true,
      ),
    );
    a.catalog.add(
      LibraryEntry(
        series: Series(id: _series, title: 'Shared manga'),
        publication: Publication(
          id: _publication,
          seriesId: _series,
          title: 'Volume 1',
        ),
        document: Document(
          id: _document,
          format: DocumentFormat.cbz,
          pageCount: 2,
          fingerprint: fingerprint,
          pages: const [
            DocumentPage(
              id: page,
              pageIndex: 1,
              sourceName: '002.jpg',
              locator: SourcePageLocator(
                entryName: '002.jpg',
                entryOccurrence: 0,
                archiveOrder: 1,
                uncompressedSize: 10,
                crc32: 20,
              ),
            ),
          ],
        ),
        replica: DocumentReplica(
          id: const DocumentReplicaId('local-volume'),
          documentId: _document,
          sourceId: const SourceId('local'),
          location: managed.path,
          kind: DocumentReplicaKind.managedLocal,
        ),
        originLocations: const [_origin],
      ),
    );
    const baiduId = SourceId('first-baidu');
    a.accounts.save(
      SourceAccount(
        id: baiduId,
        provider: 'baidu',
        accountId: '123456',
        authProfileId: 'development:fixture',
        displayName: 'My Baidu',
        credentialRef: _baiduCredentialRef,
        createdAt: now,
        updatedAt: now,
        lifecycle: SourceLifecycle.configured,
        enabled: true,
      ),
    );
    final baidu = BaiduNetdiskStorageSource(
      id: baiduId,
      credentials: StaticBaiduCredentialProvider('fixture-token'),
    );
    addTearDown(baidu.dispose);
    a.registry.register(baidu);
    final database = (a.accounts as SqliteSourceAccountStore).database;
    final replicas = SqliteDocumentStore(database);
    final baiduUpload = BaiduImportUploadController(
      database: database,
      catalog: a.catalog,
      replicas: replicas,
      accounts: a.accounts,
      registry: a.registry,
      documentsDirectory: documents.path,
    );
    addTearDown(baiduUpload.dispose);
    expect(
      a.catalog.recordBaiduUpload(
        _document,
        BaiduUploadedReplica(
          accountKey: BaiduImportUploadController.accountKey('123456'),
          fsid: '9876543',
        ),
      ),
      isTrue,
    );
    baiduUpload.reconcile();
    expect(replicas.replicasForDocument(_document), hasLength(2));

    await a.chooseFolder(const SourceId('first'), _target);
    expect(a.message, isNull);
    expect(a.lastSyncedAt, isNotNull);

    a.catalog.updateProgress(
      DocumentProgress(
        documentId: _document,
        pageId: page,
        pageIndex: 1,
        updatedAt: now,
      ),
    );
    final credentials = _DisconnectCredentials();
    await SourceAccounts(
      records: a.accounts,
      credentials: credentials,
      registry: a.registry,
      factory: (_, _, _, _, _) => throw StateError('Unexpected account login'),
    ).disconnect(baiduId);
    expect(a.registry.contains(baiduId), isFalse);
    expect(credentials.deleted, _baiduCredentialRef);
    expect(
      replicas.replicasForDocument(_document).single.kind,
      DocumentReplicaKind.managedLocal,
    );
    final removal = LocalImportRemoval(
      replicas: replicas,
      usage: ReplicaUsage(),
      offline: SqliteOfflineStore(database),
      documentsDirectory: documents.path,
    );
    expect((await removal.remove(_document)).deletedFiles, 1);
    expect(await managed.exists(), isFalse);
    expect(replicas.replicasForDocument(_document), isEmpty);
    final retained = a.catalog.entries.single;
    expect(retained.series.id, _series);
    expect(retained.progress?.pageIndex, 1);
    expect(a.notes.store.noteForSync(note.id)?.toJson(), note.toJson());
    expect((await a.notes.attachments.read(note))?.bytes, png);
    await a.syncNow();
    expect(a.message, isNull);

    await b.chooseFolder(const SourceId('second'), _target);
    expect(b.message, isNull);
    expect(b.lastSyncedAt, isNotNull);
    expect(b.target!.deviceId, isNot(a.target!.deviceId));

    final mirrored = b.catalog.entries.single;
    expect(mirrored.series.id, _series);
    expect(mirrored.document.id, _document);
    expect(mirrored.document.fingerprint, fingerprint);
    expect(mirrored.publication.title, 'Volume 1');
    expect(mirrored.progress?.pageIndex, 1);
    expect(mirrored.progress?.updatedAt, now);
    expect(mirrored.originLocations, [_origin]);
    expect(mirrored.replica, isNull);
    expect(mirrored.isSyncedOnly, isTrue);
    expect(b.notes.store.noteForSync(note.id)?.toJson(), note.toJson());
    expect((await b.notes.attachments.read(note))?.bytes, png);
    final discovered = b.accounts.all().singleWhere(
      (account) => account.provider == 'baidu',
    );
    expect(discovered.displayName, 'My Baidu');
    expect(discovered.accountId, '123456');
    expect(discovered.lifecycle, SourceLifecycle.disconnected);
    expect(discovered.enabled, isFalse);
    expect(discovered.id, isNot(baiduId));
    expect(discovered.credentialRef, isNot(_baiduCredentialRef));

    expect(dav.files.keys.where((path) => path.endsWith('.png')), hasLength(1));
    final manifests = dav.files.entries.where(
      (entry) => entry.key.endsWith('.json'),
    );
    expect(manifests, hasLength(2));
    for (final entry in manifests) {
      expect(entry.key, startsWith('${_directory}manjian-progress-'));
      final text = utf8.decode(entry.value);
      for (final localValue in [
        _davPassword,
        _baiduCredentialRef,
        managed.path,
      ]) {
        expect(text, isNot(contains(localValue)));
      }
      final snapshot = jsonDecode(text) as Map<String, Object?>;
      expect(
        snapshot['accounts'],
        contains(
          equals({
            'provider': 'baidu',
            'accountId': '123456',
            'authProfileId': 'development:fixture',
            'displayName': 'My Baidu',
          }),
        ),
      );
    }

    final firstNotes = NoteService(
      a.notes.store,
      now: () => now.subtract(const Duration(hours: 2)),
    );
    final secondNotes = NoteService(
      b.notes.store,
      now: () => now.subtract(const Duration(hours: 3)),
    );
    final trashed = firstNotes.deleteAll([note]).single;
    expect(firstNotes.deleteAll([note]), isEmpty);
    expect(a.notes.store.noteForSync(note.id)?.deletedAt, trashed.deletedAt);
    expect(trashed.updatedAt, note.updatedAt);
    await a.syncNow();
    await b.syncNow();
    expect(a.message, isNull);
    expect(b.message, isNull);
    expect(b.notes.store.noteForSync(note.id)?.toJson(), trashed.toJson());
    expect((await b.notes.attachments.read(trashed))?.bytes, png);

    expect(secondNotes.restoreAll([trashed]).single.toJson(), note.toJson());
    await b.syncNow();
    await a.syncNow();
    expect(a.message, isNull);
    expect(b.message, isNull);
    expect(a.notes.store.noteForSync(note.id)?.toJson(), note.toJson());
    expect(b.notes.store.noteForSync(note.id)?.toJson(), note.toJson());
    expect((await a.notes.attachments.read(note))?.bytes, png);

    final moves = dav.moves;
    final notesRevision = b.notesRevision;
    final libraryRevision = b.libraryRevision;
    await b.syncNow();
    expect(b.message, isNull);
    expect(b.notesRevision, notesRevision);
    expect(b.libraryRevision, libraryRevision);
    expect(dav.moves, moves);

    a.catalog.permanentlyDeleteLibraryDocument(_document);
    await a.syncNow();
    expect(a.message, isNull);
    await b.syncNow();
    expect(b.message, isNull);
    expect(b.catalog.entries, isEmpty);
    expect(b.catalog.exportLibraryDeletions(), contains(_document));
    expect(b.notes.store.noteForSync(note.id)?.body, note.body);
    expect((await b.notes.attachments.read(note))?.bytes, png);
  });
}

class _DisconnectCredentials implements CredentialStore {
  String? deleted;

  @override
  Future<void> delete(String reference) async => deleted = reference;

  @override
  Future<CredentialBundle?> read(String reference) =>
      throw StateError('Unexpected credential read');

  @override
  Future<void> write(String reference, CredentialBundle bundle) =>
      throw StateError('Unexpected credential write');
}

const _quarkReaderFid = '跨设备/原本:? %';
const _quarkReaderContentHost = 'dl-pc-zb-cf.pds.quark.cn';

CloudAccounts _quarkReaderAccounts(
  NutstoreSyncController device,
  _QuarkReaderTransport transport,
  _QuarkReaderCredentials credentials,
) {
  final accounts = SourceAccounts(
    records: device.accounts,
    credentials: credentials,
    registry: device.registry,
    factory: (row, bundle, session, _, _) {
      final api = QuarkApi(
        session: QuarkSession.restore(bundle.accessToken),
        transport: transport,
        requireVerifiedSession: true,
      );
      return AccountRuntime(
        QuarkStorageSource(
          id: row.id,
          displayName: row.displayName,
          api: api,
          session: session,
        ),
        api.close,
      );
    },
  );
  final cloud = CloudAccounts(accounts, quarkTransport: () => transport);
  addTearDown(cloud.dispose);
  addTearDown(() async {
    for (final row in cloud.rows(CloudSourceKind.quark)) {
      await accounts.disconnect(row.id);
    }
  });
  return cloud;
}

final class _QuarkReaderCredentials implements CredentialStore {
  final data = <String, CredentialBundle>{};

  @override
  Future<CredentialBundle?> read(String reference) async => data[reference];

  @override
  Future<void> write(String reference, CredentialBundle bundle) async {
    data[reference] = bundle;
  }

  @override
  Future<void> delete(String reference) async {
    data.remove(reference);
  }
}

final class _QuarkReaderTransport implements QuarkTransport {
  _QuarkReaderTransport(this.files, {this.otherNameCookie});

  final Map<String, Uint8List> files;
  final String? otherNameCookie;
  final requests = <({Uri uri, String? cookie})>[];

  @override
  Future<QuarkResponse> send(
    String method,
    Uri uri, {
    required Map<String, String> headers,
    String? body,
    required CancellationToken cancellation,
  }) async {
    cancellation.throwIfCancelled();
    final cookie = headers['Cookie'];
    requests.add((uri: uri, cookie: cookie));
    if (uri.host == _quarkReaderContentHost) {
      expect(method, 'GET');
      expect(cookie, isNull);
      final bytes = files.values.elementAt(int.parse(uri.pathSegments.single));
      final range = RegExp(
        r'^bytes=(\d+)-(\d+)$',
      ).firstMatch(headers['Range']!);
      expect(range, isNotNull);
      final start = int.parse(range![1]!);
      final end = int.parse(range[2]!);
      return QuarkResponse(
        statusCode: 206,
        headers: {
          'content-range': ['bytes $start-$end/${bytes.length}'],
        },
        body: Stream.value(Uint8List.sublistView(bytes, start, end + 1)),
      );
    }
    final bytes = files[cookie];
    expect(
      bytes,
      isNotNull,
      reason: 'Quark must use the device account session',
    );
    final item = {
      'fid': _quarkReaderFid,
      'file': true,
      'dir': false,
      'file_name': '第一卷.cbz',
      'pdir_fid': '0',
      'size': bytes!.length,
      'updated_at': 1794009600000,
    };
    final Object data;
    switch (uri.path) {
      case '/account/info':
        expect(uri.host, 'pan.quark.cn');
        expect(method, 'GET');
        data = {'nickname': cookie == otherNameCookie ? '不同昵称' : '夸克读者'};
      case '/1/clouddrive/file/sort':
        expect(uri.queryParameters['pdir_fid'], '0');
        data = {
          'list': [item],
        };
      case '/1/clouddrive/file/info':
        expect(uri.queryParameters['fid'], _quarkReaderFid);
        data = item;
      case '/1/clouddrive/file/download':
        expect(method, 'POST');
        expect(jsonDecode(body!), {
          'fids': [_quarkReaderFid],
        });
        final slot = files.keys.toList().indexOf(cookie!);
        data = [
          {...item, 'download_url': 'https://$_quarkReaderContentHost/$slot'},
        ];
      default:
        throw StateError('Unexpected Quark fixture request');
    }
    return QuarkResponse(
      statusCode: 200,
      body: Stream.value(
        utf8.encode(jsonEncode({'code': 0, 'success': true, 'data': data})),
      ),
    );
  }

  @override
  void close() {}
}

List<DocumentPage> _editorialPages() => [
  for (var index = 0; index < 3; index++)
    DocumentPage(
      id: PageId('editorial-page-$index'),
      pageIndex: index,
      sourceName: '$index.jpg',
      locator: SourcePageLocator(
        entryName: '$index.jpg',
        entryOccurrence: 0,
        archiveOrder: index,
        uncompressedSize: 10,
        crc32: index + 1,
      ),
    ),
];

LibraryEntry _editorialBook() => LibraryEntry(
  series: Series(id: _series, title: '资料修订测试'),
  publication: const Publication(
    id: _publication,
    seriesId: _series,
    title: '第一卷',
  ),
  document: Document(
    id: _document,
    format: DocumentFormat.cbz,
    fingerprint: 'a' * 64,
    pageCount: 3,
    pages: _editorialPages(),
  ),
);

EditorialContent _editorialContent(String title, {String publisher = '出版社'}) =>
    EditorialContent(
      overridesChapters: true,
      metadata: {
        EditorialField.publisher: publisher,
        EditorialField.isbn: '9780306406157',
        EditorialField.releaseDate: '2022-03-04',
        EditorialField.japaneseReleaseDate: '2020-01-02',
      },
      chapters: [
        EditorialChapter(
          id: 'edited-chapter',
          title: title,
          pageIndex: 1,
          pageId: 'editorial-page-1',
          resource: '1.jpg',
          source: 'ocr-title',
          evidence: '人工核对 OCR 候选',
        ),
      ],
    );

void _saveEditorial(NutstoreSyncController device, EditorialContent content) =>
    device.catalog.saveEditorial(
      _document,
      content,
      actor: device.registry.sources.single.id.value,
      expectedRevision: device.catalog.editorialState(_document).revision,
    );

String _chapterPath(NutstoreSyncController device) =>
    '${_directory}manjian-chapters-${device.target!.deviceId}.json';
String _chapterEditsPath(NutstoreSyncController device) =>
    '${_directory}manjian-chapter-edits-${device.target!.deviceId}.json';

NutstoreSyncController _device(
  Directory temp,
  Uri endpoint,
  String name, {
  bool quarkAccounts = false,
  bool inMemory = false,
  bool reopen = false,
  void Function()? onAccountsMerged,
  void Function(Database database, NutstoreSyncController controller)? onOpened,
}) {
  final path = '${temp.path}/$name';
  if (!reopen) Directory(path).createSync();
  final database = inMemory
      ? sqlite3.openInMemory()
      : sqlite3.open('$path/library.sqlite3');
  final catalog = SqliteLibraryCatalog(database);
  final source = WebDavStorageSource(
    id: SourceId(name),
    displayName: 'Fixture Nutstore',
    endpoint: endpoint,
    username: _davUser,
    password: _davPassword,
    allowInsecureLoopback: true,
  );
  final now = DateTime.utc(2026, 11, 1);
  final accounts = SqliteSourceAccountStore(database);
  if (!reopen) {
    accounts.save(
      SourceAccount(
        id: source.id,
        provider: 'nutstore',
        accountId: _davUser,
        authProfileId: WebDavStorageSource.nutstoreEndpoint.toString(),
        displayName: 'Fixture Nutstore',
        credentialRef: 'local/keychain/$name',
        createdAt: now,
        updatedAt: now,
        lifecycle: SourceLifecycle.configured,
        enabled: true,
      ),
    );
  }
  final controller = NutstoreSyncController(
    settings: File('$path/sync.json'),
    notes: NotesSyncData(
      store: SqliteAnnotationStore(database),
      attachments: NoteAttachments('$path/notes'),
    ),
    catalog: catalog,
    accounts: accounts,
    registry: SourceRegistry([source]),
    onAccountsMerged: onAccountsMerged,
    quarkAccountSyncEnabled: quarkAccounts,
  );
  addTearDown(() {
    // An explicit restart may already have closed this instance.
    if (source.session.active) {
      controller.dispose();
      source.dispose();
      catalog.close();
    }
  });
  onOpened?.call(database, controller);
  return controller;
}

Future<NutstoreSyncController> _restartDevice(
  Directory temp,
  NutstoreSyncController device,
  Uri endpoint,
  String name,
) async {
  device.dispose();
  (device.registry.require(SourceId(name)) as WebDavStorageSource).dispose();
  device.catalog.close();
  final restarted = _device(temp, endpoint, name, reopen: true);
  restarted.setPollingPaused(true);
  await restarted.restore();
  expect(restarted.target!.incremental, isTrue);
  return restarted;
}

final class _DavFixture {
  _DavFixture(this.server);
  final HttpServer server;
  final directories = {'/dav/Sync/'};
  final folders = {'/dav/Sync/'};
  final files = <String, List<int>>{};
  int moves = 0;
  String? failPutOnce;
  String? forbiddenPath;
  String? failMoveOnce;
  bool Function(String)? failMoveWhen;
  bool listingTags = false, responseTags = false;
  final transfers = <({String method, String path, int bytes})>[];

  String _etag(List<int> bytes) => '"${sha256.convert(bytes)}"';

  bool _isSyncPath(String path) => folders.any(
    (folder) =>
        path.startsWith('${folder}Manjian Sync/') ||
        path.startsWith('${folder}Manjian Sync Incremental/'),
  );

  Uri get endpoint => Uri.parse('http://127.0.0.1:${server.port}/dav/');

  static Future<_DavFixture> start() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final fixture = _DavFixture(server);
    addTearDown(() => server.close(force: true));
    server.listen(fixture._handle);
    return fixture;
  }

  Future<void> _handle(HttpRequest request) async {
    final path = Uri.decodeComponent(request.uri.path);
    final response = request.response;
    final auth = base64.encode(utf8.encode('$_davUser:$_davPassword'));
    if (request.headers.value(HttpHeaders.authorizationHeader) !=
        'Basic $auth') {
      response.statusCode = HttpStatus.unauthorized;
      await response.close();
      return;
    }
    expect(_isSyncPath(path), isTrue, reason: path);
    if (path == forbiddenPath) {
      transfers.add((method: request.method, path: path, bytes: 0));
      response.statusCode = HttpStatus.forbidden;
      await response.close();
      return;
    }
    switch (request.method) {
      case 'PROPFIND':
        if (files[path] case final bytes?) {
          final body = utf8.encode(
            '<multistatus xmlns="DAV:">${_row(path, bytes: bytes.length, etag: listingTags ? _etag(bytes) : null)}</multistatus>',
          );
          transfers.add((
            method: request.method,
            path: path,
            bytes: body.length,
          ));
          response
            ..statusCode = 207
            ..headers.contentType = ContentType('application', 'xml')
            ..add(body);
          break;
        }
        if (!directories.contains(path)) {
          response.statusCode = HttpStatus.notFound;
          break;
        }
        final entries = [
          _row(path),
          if (request.headers.value('Depth') == '1')
            for (final directory in directories)
              if (directory != path &&
                  directory.startsWith(path) &&
                  !directory
                      .substring(path.length, directory.length - 1)
                      .contains('/'))
                _row(directory),
          if (request.headers.value('Depth') == '1')
            for (final file in files.entries)
              if (file.key.startsWith(path) &&
                  !file.key.substring(path.length).contains('/'))
                _row(
                  file.key,
                  bytes: file.value.length,
                  etag: listingTags ? _etag(file.value) : null,
                ),
        ];
        final body = utf8.encode(
          '<multistatus xmlns="DAV:">${entries.join()}</multistatus>',
        );
        transfers.add((method: request.method, path: path, bytes: body.length));
        response
          ..statusCode = 207
          ..headers.contentType = ContentType(
            'application',
            'xml',
            charset: 'utf-8',
          )
          ..add(body);
      case 'MKCOL':
        response.statusCode = directories.add(path)
            ? HttpStatus.created
            : HttpStatus.methodNotAllowed;
      case 'GET':
        final bytes = files[path];
        if (bytes == null) {
          transfers.add((method: request.method, path: path, bytes: 0));
          response.statusCode = HttpStatus.notFound;
        } else {
          transfers.add((
            method: request.method,
            path: path,
            bytes: bytes.length,
          ));
          if (responseTags) {
            response.headers.set(HttpHeaders.etagHeader, _etag(bytes));
          }
          response.add(bytes);
        }
      case 'PUT':
        if (path == failPutOnce) {
          failPutOnce = null;
          await request.drain<void>();
          response.statusCode = HttpStatus.serviceUnavailable;
          break;
        }
        final replacing = files.containsKey(path);
        files[path] = await request.fold<List<int>>(
          [],
          (all, next) => all..addAll(next),
        );
        transfers.add((
          method: request.method,
          path: path,
          bytes: files[path]!.length,
        ));
        if (responseTags) {
          response.headers.set(HttpHeaders.etagHeader, _etag(files[path]!));
        }
        response.statusCode = replacing
            ? HttpStatus.noContent
            : HttpStatus.created;
      case 'MOVE':
        final destination = Uri.parse(request.headers.value('Destination')!);
        final target = Uri.decodeComponent(destination.path);
        if (target == failMoveOnce || (failMoveWhen?.call(target) ?? false)) {
          failMoveOnce = null;
          failMoveWhen = null;
          response.statusCode = HttpStatus.serviceUnavailable;
          break;
        }
        expect(_isSyncPath(target), isTrue, reason: target);
        if (files.containsKey(target)) {
          response.statusCode = HttpStatus.conflict;
          break;
        }
        response.statusCode = HttpStatus.created;
        files[target] = files.remove(path)!;
        moves++;
      case 'DELETE':
        files.remove(path);
        response.statusCode = HttpStatus.noContent;
      default:
        fail('Unexpected request ${request.method} $path');
    }
    await response.close();
  }

  String _row(String path, {int? bytes, String? etag}) =>
      '''
<response>
  <href>${Uri(path: path)}</href>
  <propstat>
    <prop>
      <resourcetype>${bytes == null ? '<collection/>' : ''}</resourcetype>
      ${bytes == null ? '' : '<getcontentlength>$bytes</getcontentlength>'}
      ${etag == null ? '' : '<getetag>$etag</getetag>'}
    </prop>
    <status>HTTP/1.1 200 OK</status>
  </propstat>
</response>
''';
}
