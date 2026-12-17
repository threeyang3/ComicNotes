import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:comicnotes_translation/comicnotes_translation.dart';
import 'package:comicnotes/features/notes/note_export_image.dart';
import 'package:comicnotes/features/sync/source_sync_configs.dart';
import 'package:image/image.dart' as img;

import 'package:comicnotes/app/personal_data_stores.dart';
import 'package:comicnotes/features/light_novel/light_novel_store.dart';
import 'package:comicnotes/features/manjian_cloud/cloud_api.dart';
import 'package:comicnotes/features/manjian_cloud/cloud_library.dart';
import 'package:comicnotes/features/manjian_cloud/cloud_progress.dart';
import 'package:comicnotes/features/notes/note_attachments.dart';
import 'package:comicnotes/features/privacy/private_library_store.dart';
import 'package:comicnotes/features/reader/reader_preferences_store.dart';
import 'package:comicnotes/features/reading_stats/reading_statistics_store.dart';
import 'package:comicnotes/features/reviews/personal_review.dart';
import 'package:comicnotes/features/settings/app_preferences.dart';
import 'package:comicnotes/features/sync/epub_study_sync_data.dart';
import 'package:comicnotes/features/sync/notes_sync_data.dart';
import 'package:comicnotes/features/sync/organization_cover_assets.dart';
import 'package:comicnotes/features/web_comics/web_comic_store.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'support/cloud_fixtures.dart';

class _Remote extends Fake implements CloudApi {
  final assets = <String, Uint8List>{};
  int writes = 0;
  @override
  Future<({Set<String> stored, int used})> reconcileCovers(
    String token,
    int revision,
    Set<String> keep,
  ) async {
    expect(revision, this.revision);
    assets.removeWhere((k, _) => !keep.contains(k));
    return (
      stored: assets.keys.toSet(),
      used: assets.values.fold<int>(0, (size, bytes) => size + bytes.length),
    );
  }

  @override
  Future<Uint8List?> exchangeCover(
    String token,
    int revision,
    String digest, {
    Uint8List? upload,
  }) async {
    expect(revision, this.revision);
    if (upload != null) {
      writes++;
      assets[digest] = upload;
      return null;
    }
    return assets[digest];
  }

  int revision = 0;
  String payload = '';
  @override
  Future<({int revision, String payload})> readLibrary(String token) async =>
      (revision: revision, payload: payload);
  @override
  Future<void> writeLibrary(String token, int expected, String next) async {
    expect(expected, revision);
    revision++;
    payload = next;
  }
}

class _Device {
  final root = Directory.systemTemp.createTempSync('manjian-library-test-');
  final db = sqlite3.openInMemory();
  late final stores = PersonalDataStores.open(db);
  late final catalog = stores.catalog;
  final privacy = PrivateLibraryStore();
  final app = AppPreferencesStore();
  final reader = ReaderPreferencesStore();
  final novels = LightNovelStore();
  late final notes = SqliteAnnotationStore(db);
  late final cloud =
      CloudLibrary(
          catalog: catalog,
          accounts: SqliteSourceAccountStore(db),
          privacy: privacy,
          app: app,
          reader: reader,
          webPath: '${root.path}/web.sqlite',
          covers: OrganizationCoverAssets(root),
          notes: NotesSyncData(
            store: notes,
            attachments: NoteAttachments(root.path),
          ),
          personal: stores.syncData,
        )
        ..study = EpubStudySyncData(
          epub: reader.epub,
          lightNovels: novels,
          catalog: catalog,
        );
  _Device() {
    addTearDown(() async {
      cloud.study?.dispose();
      reader.dispose();
      novels.dispose();
      app.dispose();
      privacy.dispose();
      stores.readingStatistics.dispose();
      stores.personalReviews.dispose();
      await stores.journal.dispose();
      catalog.close();
      root.deleteSync(recursive: true);
    });
  }
  void add(String id) => addCloudBook(
    CloudProgressStore(catalog: catalog, privacy: privacy),
    id,
    fingerprint: (id == 'a' ? 'a' : 'b') * 64,
    readAt: DateTime.utc(2026, 1, 1),
  );
  Future<void> sync(_Remote remote, {bool local = false, String? previous}) =>
      cloud.exchange(
        remote,
        'fake',
        useLocalSettings: local,
        previousSettings: previous,
        active: () => true,
      );
}

void main() {
  test(
    'official sync restores chapters, safe links, vocabulary, edits and disconnected accounts',
    () async {
      final a = _Device(), b = _Device(), remote = _Remote();
      a.add('a');
      final word = a.catalog.vocabulary.add(
        term: '花',
        documentId: 'a',
        pageId: 'a-page-1',
        pageIndex: 1,
      );
      final key = TranslationOcrKey(
        documentId: const DocumentId('a'),
        pageId: const PageId('a-page-1'),
        pageDigest: 'c' * 64,
        region: NormalizedRect(0, 0, 1, 1),
        engineVersion: 'private-engine',
      );
      a.catalog.translations.saveOcr(key, [
        TranslationBlock(
          id: 'box',
          text: '花',
          region: NormalizedRect(.1, .1, .5, .5),
          confidence: .9,
        ),
      ]);
      a.catalog.translations.editSource(key, 'box', '花火');
      a.catalog.translations.editTranslation(key, 'box', '烟花');
      a.catalog.mergeChapterDirectories([
        LibraryChapterDirectory(
          documentId: const DocumentId('a'),
          format: DocumentFormat.cbz,
          fingerprint: 'a' * 64,
          pageCount: 4,
          updatedAt: DateTime.utc(2026),
          chapters: [(title: 'Opening', pageIndex: 0)],
        ),
      ]);
      for (final url in [
        'https://example.org/book',
        'https://example.org/?token=private-token',
      ]) {
        a.db.execute('INSERT INTO series_related_links VALUES(?,?,?,?,?)', [
          'series-a',
          url.contains('?') ? 'private' : 'link',
          url,
          'bookmark',
          0,
        ]);
      }
      mergeSourceSyncConfigs(a.cloud.accounts!, [
        {
          'provider': 'baidu',
          'accountId': '1234',
          'authProfileId': 'development:fixture',
          'displayName': 'Drive',
        },
      ]);
      a.catalog.mergeRemoteReferences([
        const LibraryRemoteReference(
          documentId: 'a',
          provider: 'baidu',
          accountId: '1234',
          fileId: '789',
        ),
      ]);
      await a.sync(remote);
      final wire = utf8.decode(gzip.decode(base64Decode(remote.payload)));
      expect(wire, isNot(contains('private-token')));
      expect(wire, isNot(contains('private-engine')));
      expect(wire, isNot(contains('credentialRef')));
      await b.sync(remote);
      expect(b.catalog.vocabulary.get(word.id)?.term, '花');
      final correction = b.catalog.translations
          .savedCorrections(
            key,
            engine: const TranslationEngine(
              id: 'system',
              model: 'local',
              promptVersion: 'demo',
            ),
          )
          .single;
      expect(correction.effectiveSource, '花火');
      expect(correction.effectiveTranslation, '烟花');
      expect(
        b.catalog.exportChapterDirectories().single.chapters.single.title,
        'Opening',
      );
      expect(
        b.db.select('SELECT url FROM series_related_links').single['url'],
        'https://example.org/book',
      );
      expect(b.cloud.accounts!.all().single.accountId, '1234');
      expect(b.catalog.exportRemoteReferences().single.fileId, '789');
    },
  );

  test(
    'cover bytes travel separately while note attachments stay local and crop anchors survive',
    () async {
      final a = _Device(), b = _Device(), remote = _Remote();
      a.add('a');
      final file = File('${a.root.path}/metadata-covers/test.png')
        ..createSync(recursive: true);
      final png = img.encodePng(img.Image(width: 8, height: 8));
      file.writeAsBytesSync(png);
      a.catalog.savePublicationCover(const PublicationId('volume-a'), file.uri);
      final note = Annotation(
        id: 'selection',
        documentId: 'a',
        publicationId: 'volume-a',
        pageId: 'a-page-1',
        pageIndex: 1,
        kind: AnnotationKind.region,
        region: NormalizedRect(.1, .2, .6, .7),
        coordinateSpaceVersion: 2,
        title: 'crop',
        body: 'sample',
        tags: [],
        createdAt: DateTime.utc(2026),
        updatedAt: DateTime.utc(2026),
      );
      a.notes.save(note);
      await a.cloud.notes.attachments.restoreExact(
        note,
        ResolvedAnnotationImage(
          bytes: img.encodePng(img.Image(width: 4, height: 4)),
          quality: AnnotationImageQuality.original,
          alreadyCropped: true,
        ),
      );
      await a.sync(remote);
      expect(remote.assets.values.single, png);
      final snapshot = jsonDecode(
        utf8.decode(gzip.decode(base64Decode(remote.payload))),
      );
      expect(
        NotesSyncManifest.fromJson(snapshot['notes']).assetDigests,
        isEmpty,
      );
      await b.sync(remote);
      expect(b.cloud.covers.read(remote.assets.keys.single), png);
      final copy = b.notes.readAllForSync().single.note;
      expect(copy.region, note.region);
      expect(await b.cloud.notes.attachments.read(copy), isNull);
      expect(await a.cloud.notes.attachments.read(note), isNotNull);
      final rendered = await cropAnnotationImage(
        copy,
        ResolvedAnnotationImage(
          quality: AnnotationImageQuality.original,
          bytes: png,
        ),
      );
      expect(img.decodePng(rendered)!.width, lessThan(8));
      expect(remote.writes, 1);
      a.catalog.savePublicationCover(const PublicationId('volume-a'), null);
      await a.sync(remote);
      expect(remote.assets, isEmpty);
    },
  );

  test(
    'automatic settings follow remote updates and publish new local edits',
    () async {
      final a = _Device(), b = _Device(), remote = _Remote();
      a.add('a');
      a.app.setTheme(ThemeMode.dark);
      await a.sync(remote);
      await b.sync(remote);
      expect(b.app.value.theme, ThemeMode.dark);
      a.app.setTheme(ThemeMode.light);
      await a.sync(remote, previous: a.cloud.syncedSettings);
      await b.sync(remote, previous: b.cloud.syncedSettings);
      expect(b.app.value.theme, ThemeMode.light);
      b.app.setTheme(ThemeMode.dark);
      await b.sync(remote, previous: b.cloud.syncedSettings);
      await a.sync(remote, previous: a.cloud.syncedSettings);
      expect(a.app.value.theme, ThemeMode.dark);
    },
  );
  test('oversized decompressed data cannot replace either copy', () async {
    final a = _Device(), remote = _Remote();
    a.add('a');
    remote.payload = base64Encode(gzip.encode(List<int>.filled(16777217, 32)));
    await expectLater(a.sync(remote), throwsA(isA<CloudApiException>()));
    expect(remote.revision, 0);
    expect(a.catalog.readDocumentProgress(), hasLength(1));
  });
  test(
    'a peer removal retires a mirror without deleting a local import',
    () async {
      final a = _Device(), b = _Device(), c = _Device(), remote = _Remote();
      a.add('a');
      c.add('a');
      await a.sync(remote);
      await b.sync(remote);
      a.catalog.permanentlyDeleteLibraryDocument(const DocumentId('a'));
      await a.sync(remote);
      await b.sync(remote);
      expect(b.catalog.exportLibraryEntries(includeSynced: true), isEmpty);
      await c.sync(remote);
      expect(c.catalog.exportLibraryEntries(includeSynced: true), hasLength(1));
    },
  );
  test(
    'a separately imported identical edition keeps both progress and text',
    () async {
      final a = _Device(), b = _Device(), remote = _Remote();
      a.add('a');
      addCloudBook(
        CloudProgressStore(catalog: b.catalog, privacy: b.privacy),
        'alias',
      );
      a.notes.save(
        Annotation(
          id: 'note',
          createdAt: DateTime.utc(2026),
          updatedAt: DateTime.utc(2026),
          documentId: 'a',
          publicationId: 'volume-a',
          pageId: 'a-page-1',
          pageIndex: 1,
          kind: AnnotationKind.pageNote,
          coordinateSpaceVersion: 2,
          title: 'title',
          body: 'keep-me',
          tags: ['tag'],
        ),
      );
      await a.sync(remote);
      await b.sync(remote);
      expect(b.catalog.readDocumentProgress().single.progress.pageIndex, 1);
      expect(
        utf8.decode(gzip.decode(base64Decode(remote.payload))),
        contains('keep-me'),
      );
    },
  );
  test(
    'local book removal does not resurrect the book or block other books',
    () async {
      final a = _Device(), remote = _Remote();
      a.add('a');
      await a.sync(remote);
      a.catalog.permanentlyDeleteLibraryDocument(const DocumentId('a'));
      a.add('other');
      await a.sync(remote);
      expect(
        a.catalog
            .exportLibraryEntries(includeSynced: true)
            .single
            .document
            .id
            .value,
        'other',
      );
    },
  );
  test(
    'two empty devices exchange metadata, text, reading sessions, favorites and preferences without assets',
    () async {
      final a = _Device(), b = _Device(), remote = _Remote();
      a.add('a');
      const id = SeriesId('series-a');
      final target = ReviewTarget.series(id);
      final memo = LibraryRemarkTarget.series(id);
      a.catalog
        ..saveShelf(
          Shelf(id: const ShelfId('s'), title: 'Shelf'),
          initialSeries: id,
        )
        ..setWantToRead(id, true)
        ..saveRemark(memo, 'remark');
      a.stores.personalReviews.save(
        target,
        rating: 7,
        comment: 'review',
        expectedRevision: 0,
      );
      final now = DateTime.utc(2026, 1, 1, 12);
      a.stores.readingStatistics.save(
        ReadingTimeSession(
          id: 'reading',
          localDay: '2026-01-01',
          target: const ReadingActivityTarget(
            documentId: 'a',
            publicationId: 'volume-a',
            seriesId: 'series-a',
            documentTitle: 'volume',
            seriesTitle: 'series',
          ),
          startedAt: now,
          updatedAt: now.add(const Duration(minutes: 1)),
          elapsedMilliseconds: 60000,
        ),
      );
      for (final kind in [AnnotationKind.bookmark, AnnotationKind.pageNote]) {
        a.notes.save(
          Annotation(
            id: kind.name,
            documentId: 'a',
            publicationId: 'volume-a',
            pageId: 'page',
            pageIndex: 1,
            kind: kind,
            coordinateSpaceVersion: 2,
            title: 'title',
            body: 'text',
            tags: ['tag'],
            createdAt: now,
            updatedAt: now,
          ),
        );
      }
      a.reader.save(id.value, const ReaderPreferences(brightness: .8));
      a.app.setTheme(ThemeMode.dark);
      final online = WebComicStore(a.cloud.webPath);
      const work = WebFavorite(
        source: 'test',
        sourceName: 'source',
        comic: 'work',
        title: 'online',
      );
      try {
        online.favorites.save(work);
        online.remember(
          'test',
          'work',
          'episode',
          'title',
          'chapter',
          '1',
          5,
          chapterUrl: Uri.parse('https://example.invalid/?secret=123'),
        );
      } finally {
        online.close();
      }
      await a.sync(remote);
      final snapshot = utf8.decode(gzip.decode(base64Decode(remote.payload)));
      expect(snapshot, isNot(contains('/private/')));
      expect(snapshot, isNot(contains('secret=123')));
      await b.sync(remote);
      expect(
        b.reader.accountOverrides({id.value}),
        a.reader.accountOverrides({id.value}),
      );
      expect(b.catalog.shelves.single.title, 'Shelf');
      expect(b.catalog.wantToReadSeriesIds, contains(id));
      expect(b.catalog.remarkFor(memo), 'remark');
      expect(b.catalog.readDocumentProgress().single.progress.pageIndex, 1);
      expect(b.stores.personalReviews.get(target)?.comment, 'review');
      expect(b.stores.readingStatistics.totalMilliseconds(), 60000);
      expect(
        b.notes.readAllForSync().map((s) => s.note.tags),
        everyElement(['tag']),
      );
      expect(b.notes.readAllForSync(), hasLength(2));
      expect(b.app.value.theme, ThemeMode.dark);
      final mirror = WebComicStore(b.cloud.webPath);
      try {
        expect(mirror.favorites.contains(work), isTrue);
        expect(mirror.history().single.page, 5);
        mirror.favorites.remove(work);
      } finally {
        mirror.close();
      }
      b.app.setTheme(ThemeMode.light);
      await b.sync(remote, local: true);
      await a.sync(remote);
      expect(a.app.value.theme, ThemeMode.light);
      final other = WebComicStore(a.cloud.webPath);
      try {
        expect(other.favorites.contains(work), isFalse);
      } finally {
        other.close();
      }
      final revision = remote.revision;
      await a.sync(remote);
      expect(remote.revision, revision);
      expect(a.stores.readingStatistics.totalMilliseconds(), 60000);
    },
  );
  test(
    'private books, remarks, ratings and unrelated records are excluded',
    () async {
      final a = _Device(), remote = _Remote();
      a.add('a');
      a.add('hidden');
      const id = SeriesId('series-hidden');
      a.catalog.saveRemark(LibraryRemarkTarget.series(id), 'invisible');
      a.stores.personalReviews.save(
        ReviewTarget.series(id),
        rating: 8,
        comment: 'invisible',
        expectedRevision: 0,
      );
      a.privacy
        ..saveCredentials(
          pinVerifier: 'pbkdf2-sha256-v1:${'a' * 32}:${'b' * 64}',
          recoveryVerifier: 'pbkdf2-sha256-v1:${'c' * 32}:${'d' * 64}',
        )
        ..setHidden(id, true);
      await a.sync(remote);
      final snapshot = utf8.decode(gzip.decode(base64Decode(remote.payload)));
      expect(snapshot, isNot(contains('hidden')));
      expect(snapshot, isNot(contains('invisible')));
      expect(snapshot, contains('series-a'));
      remote.payload = base64Encode(gzip.encode(utf8.encode('{}')));
      await expectLater(a.sync(remote), throwsFormatException);
      expect(remote.revision, 1);
    },
  );
}
