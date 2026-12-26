import 'dart:convert';
import 'dart:io';
import 'dart:ui' show Rect;
import 'package:flutter/material.dart' show ThemeMode;
import 'package:comicnotes/app/app_dependencies.dart'
    show openStartupPreferences;
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes/features/backup/library_backup.dart';
import 'package:comicnotes/features/privacy/private_library_store.dart';
import 'package:comicnotes/features/web_comics/official_comic_site.dart';
import 'package:comicnotes/features/web_comics/web_comic_document.dart';
import 'package:comicnotes/features/web_comics/web_comic_store.dart';
import 'package:comicnotes/features/reader/reader_preferences_store.dart';
import 'package:comicnotes/features/reader/epub_reader_state.dart';
import 'package:comicnotes/features/light_novel/light_novel_store.dart';
import 'package:comicnotes/features/library/series_background_store.dart';
import 'package:comicnotes/features/library/series_background_selection.dart';
import 'package:comicnotes/features/library/series_related_links_store.dart';
import 'package:crypto/crypto.dart';

import 'fixtures/library_backup_v7.dart';

void main() {
  late Directory root, data, destination;
  late Database database;
  late LibraryBackup service;
  setUp(() {
    root = Directory.systemTemp.createTempSync('manjian-backup-test-');
    data = Directory('${root.path}/data')..createSync();
    destination = Directory('${root.path}/backups')..createSync();
    database = sqlite3.open('${data.path}/comicnotes.sqlite');
    migrateComicNotesDatabase(database);
    database.execute('PRAGMA journal_mode=WAL');
    database.execute('CREATE TABLE backup_probe (value TEXT)');
    database.execute("INSERT INTO backup_probe VALUES ('before')");
    final catalog = SqliteLibraryCatalog(database);
    const seriesId = SeriesId('wanted-series');
    catalog.add(
      LibraryEntry(
        series: Series(id: seriesId, title: 'Wanted series'),
        publication: Publication(
          id: const PublicationId('publication'),
          seriesId: seriesId,
          title: 'Volume 1',
        ),
        document: Document(
          id: const DocumentId('doc'),
          format: DocumentFormat.cbz,
          pageCount: 1,
        ),
      ),
    );
    catalog.setWantToRead(seriesId, true);
    SqliteAnnotationStore(database).save(
      Annotation(
        id: 'backup-note',
        documentId: 'doc',
        pageId: 'page',
        kind: AnnotationKind.region,
        region: NormalizedRect(.1, .2, .7, .8),
        body: 'Backup this note',
        tags: ['tag'],
        createdAt: DateTime.utc(2026),
        updatedAt: DateTime.utc(2026),
      ),
    );

    Directory('${data.path}/note-attachments/note').createSync(recursive: true);
    File(
      '${data.path}/note-attachments/note/image.png',
    ).writeAsStringSync('saved crop');
    Directory('${data.path}/documents').createSync();
    File('${data.path}/documents/book.cbz').writeAsStringSync('comic data');
    File(
      '${data.path}/reader-preferences.json',
    ).writeAsStringSync('{"series":{}}');
    File(
      '${data.path}/app-preferences.json',
    ).writeAsStringSync('{"version":1,"theme":"dark","startupPage":"search"}');
    service = LibraryBackup(data.path);
  });
  tearDown(() {
    database.dispose();
    root.deleteSync(recursive: true);
  });

  void expectLiveLibraryUnchanged() {
    expect(
      database.select('SELECT value FROM backup_probe').single['value'],
      'before',
    );
    expect(
      SqliteAnnotationStore(database).forDocument('doc').single.body,
      'Backup this note',
    );
    expect(
      File('${data.path}/documents/book.cbz').readAsStringSync(),
      'comic data',
    );
    expect(
      File('${data.path}/note-attachments/note/image.png').readAsStringSync(),
      'saved crop',
    );
    expect(
      root.listSync().where(
        (entry) => entry.path.contains('Manjian-before-restore-'),
      ),
      isEmpty,
    );
  }

  Directory legacyBackup({bool brokenMigration = false}) {
    final backup = Directory('${destination.path}/old-backup')..createSync();
    final oldDatabase = File('${backup.path}/comicnotes.sqlite');
    final old = sqlite3.open(oldDatabase.path);
    try {
      old.execute(legacyLibraryV7Sql);
      expect(old.userVersion, 7);
      if (brokenMigration) {
        // SQLite accepts the table, but the v7 → v8 migration creates it.
        old.execute('CREATE TABLE comic_roots (unrelated TEXT)');
        expect(old.select('PRAGMA integrity_check').single.values.single, 'ok');
        expect(old.select('PRAGMA foreign_key_check'), isEmpty);
      }
    } finally {
      old.dispose();
    }
    final preferences = File('${backup.path}/reader-preferences.json')
      ..writeAsStringSync('{"series":{}}');
    String digest(File file) =>
        sha256.convert(file.readAsBytesSync()).toString();
    File('${backup.path}/backup.json').writeAsStringSync('''
{
  "format": "manjian-library-backup",
  "version": 1,
  "dataDirectory": ${jsonEncode(data.path)},
  "createdAt": "2026-03-12T00:00:00.000Z",
  "files": {
    "comicnotes.sqlite": "${digest(oldDatabase)}",
    "reader-preferences.json": "${digest(preferences)}"
  },
  "includesCredentials": false
}
''');
    return backup;
  }

  test(
    'startup reads restored preferences before constructing caches and saving unrelated fields',
    () async {
      final settings = File('${data.path}/app-preferences.json');
      settings.writeAsStringSync(
        '{"version":1,"theme":"dark","automaticCacheLimitMiB":512}',
      );
      final backup = await service.create(destination.path);
      await service.prepareRestore(backup);
      settings.writeAsStringSync('{"version":1,"theme":"light"}');
      database.dispose();
      final preferences = await openStartupPreferences(
        data,
        applyPendingRestore: true,
      );
      database = sqlite3.open('${data.path}/comicnotes.sqlite');
      try {
        expect(preferences.value.theme, ThemeMode.dark);
        expect(preferences.value.automaticCacheLimitMiB, 512);
        preferences.setLibraryListView(!preferences.value.libraryListView);
      } finally {
        preferences.dispose();
      }
      final reopened = await openStartupPreferences(
        data,
        applyPendingRestore: true,
      );
      try {
        expect(reopened.value.theme, ThemeMode.dark);
        expect(reopened.value.automaticCacheLimitMiB, 512);
        expect(service.hasPendingRestore, isFalse);
      } finally {
        reopened.dispose();
      }
    },
  );

  test(
    'web reading, favorites and offline chapter bindings round-trip without credentials or scripts',
    () async {
      final path = '${data.path}/web-comics.sqlite';
      final sensitive = Uri.parse('https://reader.invalid/work?token=secret');
      const source = 'website:copyManga';
      final favorite = WebFavorite(
        source: source,
        sourceName: 'Site',
        comic: 'comic',
        title: 'Title',
        cover: sensitive,
        workUrl: sensitive,
      );
      final store = WebComicStore(path);
      try {
        store
          ..save({
            'key': 'custom',
            'name': 'Site',
            'version': '2',
          }, 'secret-script')
          ..saveSettings('custom', {'authorization': 'secret-cookie'})
          ..remember(
            source,
            'comic',
            'chapter',
            'Title',
            'Chapter',
            'version',
            5,
            half: 1,
            chapterUrl: sensitive,
          )
          ..remember(
            'custom',
            'other',
            null,
            'Book',
            sensitive.toString(),
            '1',
            6,
          )
          ..remember(
            'custom',
            sensitive.toString(),
            null,
            'unsafe',
            'Part',
            '1',
            7,
          )
          ..rememberWebsiteChapter(source, sensitive.toString())
          ..rememberJapaneseWork(source, 'comic')
          ..cacheHome('site', 'secret-cache');
        store.favorites.save(favorite);
        store.archives.record('doc', 'fingerprint', [
          (
            source: source,
            comic: 'comic',
            chapter: 'Chapter',
            chapterStart: 0,
            start: 0,
            origin: (
              episode: 'chapter',
              version: 'version',
              pages: 12,
              url: sensitive,
            ),
          ),
        ]);
      } finally {
        store.close();
      }
      final backup = await service.create(destination.path);
      final info = await service.inspect(backup);
      expect(info['version'], 5);
      expect(info['files'], contains('web-comics.sqlite'));
      final webFile = File('$backup/web-comics.sqlite');
      expect(
        latin1.decode(webFile.readAsBytesSync()),
        isNot(contains('secret')),
      );
      final live = WebComicStore(path);
      try {
        live.remember(
          source,
          'comic',
          'chapter',
          'Title',
          'Chapter',
          'version',
          8,
        );
        live.favorites.remove(favorite);
      } finally {
        live.close();
      }
      await service.prepareRestore(backup);
      database.dispose();
      final previous = await service.applyPendingRestore();
      database = sqlite3.open('${data.path}/comicnotes.sqlite');
      final restored = WebComicStore(path);
      final old = WebComicStore('$previous/web-comics.sqlite');
      try {
        expect(old.history().first.page, 8);
        expect(old.script('custom'), 'secret-script');
        expect(restored.position(source, 'comic', 'chapter', 'version'), (
          page: 5,
          half: 1,
        ));
        expect(restored.resume('custom', 'other', null, '1'), 6);
        expect(restored.history(source: 'custom').single.chapter, isEmpty);
        expect(restored.history(), hasLength(2));
        expect(
          restored.history().every((row) => row.chapterUrl == null),
          isTrue,
        );
        final saved = restored.favorites.entries(limit: 4).single;
        expect(saved.progress?.page, 5);
        expect(saved.work.cover, isNull);
        expect(saved.work.workUrl, isNull);
        expect(restored.isJapaneseWork(source, 'comic'), isTrue);
        final part = restored.archives
            .parts(favorite, 'doc', 'fingerprint')
            .single;
        expect(part.origin.episode, 'chapter');
        expect(part.origin.url, isNull);
        expect(restored.lastWebsiteChapter(source), isNull);
        expect(restored.cachedHome('site'), isNull);
        expect(restored.sources, isEmpty);
        expect(restored.settings('custom'), isEmpty);
      } finally {
        old.close();
        restored.close();
      }
    },
  );

  test(
    'all built-in sites can resume a restored chapter and match the downloaded CBZ without stored links',
    () async {
      final path = '${data.path}/web-comics.sqlite';
      const comic = 'series-1';
      const id = 'ca273fc0-7a05-44f6-a120-761dba578403';
      final fingerprint = sha256.convert(utf8.encode('CBZ pages')).toString();
      final original = WebComicStore(path);
      try {
        for (final site in OfficialComicSite.values) {
          final episode = site.isCopyManga ? id : '0_12_2.html';
          final chapter = site.historyChapter(comic, episode, null)!;
          final doc = WebComicDocument.website(
            site.sourceKey,
            site.workId(chapter),
            chapter.pathSegments.last,
            ['https://img.invalid/1.jpg', 'https://img.invalid/2.jpg'],
            publishedCount: site.isCopyManga ? 2 : null,
            chapterUrl: chapter,
          );
          try {
            original.remember(
              doc.source,
              doc.comic,
              doc.episode,
              'Title',
              'Chapter',
              doc.fingerprint,
              1,
              chapterUrl: chapter,
            );
            original.archives.record(id, fingerprint, [
              (
                source: doc.source,
                comic: doc.comic,
                chapter: 'Chapter',
                chapterStart: 0,
                start: 0,
                origin: doc.pageOrigins.single,
              ),
            ]);
          } finally {
            doc.close();
          }
        }
      } finally {
        original.close();
      }
      await service.prepareRestore(await service.create(destination.path));
      database.dispose();
      await service.applyPendingRestore();
      database = sqlite3.open('${data.path}/comicnotes.sqlite');
      final restored = WebComicStore(path);
      try {
        for (final site in OfficialComicSite.values) {
          final row = restored.history(source: site.sourceKey).single;
          expect(row.chapterUrl, isNull);
          final link = site.historyChapter(
            row.comic,
            row.episode,
            row.chapterUrl,
          );
          expect(
            link?.pathSegments.last,
            site.isCopyManga ? id : '0_12_2.html',
          );
          final work = WebFavorite(
            source: site.sourceKey,
            sourceName: site.title,
            comic: comic,
            title: row.title,
          );
          final part = restored.archives.parts(work, id, fingerprint).single;
          expect(part.origin.url, isNull);
          expect(
            restored.resume(
              row.source,
              row.comic,
              row.episode,
              part.origin.version,
            ),
            1,
          );
        }
      } finally {
        restored.close();
      }
    },
  );

  test(
    'private web backup binds both files and includes committed legacy WAL history',
    () async {
      final privacy = PrivateLibraryStore(
        file: File('${data.path}/${PrivateLibraryStore.fileName}'),
      );
      try {
        final pin = 'pbkdf2-sha256-v1:${'a' * 32}:${'b' * 64}';
        privacy.saveCredentials(pinVerifier: pin, recoveryVerifier: pin);
        privacy.setHidden(const SeriesId('wanted-series'), true);
      } finally {
        privacy.dispose();
      }
      final unlocked = LibraryBackup(
        data.path,
        allowProtectedAccess: () => true,
      );
      final db = sqlite3.open('${data.path}/web-comics.sqlite');
      late String backup;
      try {
        db.execute('PRAGMA journal_mode=WAL');
        db.execute(
          'CREATE TABLE history(source TEXT,comic TEXT,episode TEXT,title TEXT,chapter TEXT,version TEXT,page INTEGER,seen INTEGER)',
        );
        db.execute(
          "INSERT INTO history VALUES('manga','series','episode','Title','Chapter','1',9,2026)",
        );
        db.execute('BEGIN');
        db.execute('UPDATE history SET page=20');
        backup = await unlocked.create(destination.path);
        db.execute('ROLLBACK');
      } finally {
        db.dispose();
      }
      final info = await unlocked.inspect(backup);
      expect(info['version'], 6);
      final manifest = File('$backup/backup.json');
      for (final key in [
        PrivateLibraryStore.fileName,
        WebComicBackup.fileName,
      ]) {
        final files = Map.of(info['files'] as Map)..remove(key);
        manifest.writeAsStringSync(jsonEncode({...info, 'files': files}));
        await expectLater(unlocked.inspect(backup), throwsFormatException);
      }
      manifest.writeAsStringSync(jsonEncode(info));
      await unlocked.prepareRestore(backup);
      database.dispose();
      await unlocked.applyPendingRestore();
      database = sqlite3.open('${data.path}/comicnotes.sqlite');
      final restored = WebComicStore('${data.path}/web-comics.sqlite');
      try {
        expect(restored.position('manga', 'series', 'episode', '1'), (
          page: 9,
          half: null,
        ));
      } finally {
        restored.close();
      }
    },
  );

  test(
    'restore rebuilds the web database even when an imported script has a valid checksum',
    () async {
      final path = '${data.path}/web-comics.sqlite';
      final history = WebComicStore(path);
      try {
        history.remember('custom', 'comic', null, 'Title', 'Part', '1', 2);
      } finally {
        history.close();
      }
      final backup = await service.create(destination.path);
      final imported = File('$backup/web-comics.sqlite');
      final poisoned = WebComicStore(imported.path);
      try {
        poisoned.save({
          'key': 'custom',
          'name': 'Injected',
          'version': '1',
        }, 'untrusted script');
      } finally {
        poisoned.close();
      }
      await expectLater(service.prepareRestore(backup), throwsStateError);
      final manifest = File('$backup/backup.json');
      final json = jsonDecode(manifest.readAsStringSync()) as Map;
      json['files']['web-comics.sqlite'] = sha256
          .convert(imported.readAsBytesSync())
          .toString();
      manifest.writeAsStringSync(jsonEncode(json));
      await service.prepareRestore(backup);
      database.dispose();
      await service.applyPendingRestore();
      database = sqlite3.open('${data.path}/comicnotes.sqlite');
      final restored = WebComicStore(path);
      try {
        expect(restored.sources, isEmpty);
        expect(restored.history().single.page, 2);
      } finally {
        restored.close();
      }
    },
  );

  test('web backups reject links and leave the live library intact', () async {
    final path = '${data.path}/web-comics.sqlite';
    final external = File('${root.path}/external.sqlite')
      ..writeAsStringSync('external');
    Link(path).createSync(external.path);
    await expectLater(service.create(destination.path), throwsStateError);
    expect(destination.listSync(), isEmpty);
    expect(external.readAsStringSync(), 'external');
    expectLiveLibraryUnchanged();
  });

  test(
    'a malformed online history fails before staging any replacement',
    () async {
      final path = '${data.path}/web-comics.sqlite';
      final history = WebComicStore(path);
      try {
        history.remember('custom', 'book', null, 'Book', 'Start', '1', 2);
      } finally {
        history.close();
      }
      final backup = await service.create(destination.path);
      final imported = File('$backup/web-comics.sqlite');
      final invalid = sqlite3.open(imported.path);
      try {
        invalid.execute("UPDATE history SET page='broken'");
      } finally {
        invalid.dispose();
      }
      final manifest = File('$backup/backup.json');
      final json = jsonDecode(manifest.readAsStringSync()) as Map;
      json['files']['web-comics.sqlite'] = sha256
          .convert(imported.readAsBytesSync())
          .toString();
      manifest.writeAsStringSync(jsonEncode(json));
      await expectLater(service.prepareRestore(backup), throwsFormatException);
      expect(service.hasPendingRestore, isFalse);
      expectLiveLibraryUnchanged();
    },
  );

  test(
    'backup omits offline staging while preserving completed objects',
    () async {
      const transfer = '00000000-0000-4000-8000-000000000001';
      final temporary = <String, String>{
        'offline/staging/$transfer.part': 'incomplete download',
        'offline/staging/$transfer.resume.json': '{"written":19}',
        'offline/staging/$transfer.resume.tmp': '{"written":20}',
      };
      const completed = 'offline/objects/$transfer.cbz';
      for (final entry in {
        ...temporary,
        completed: 'completed offline comic',
      }.entries) {
        final file = File('${data.path}/${entry.key}');
        file.parent.createSync(recursive: true);
        file.writeAsStringSync(entry.value);
      }

      final backup = await service.create(destination.path);
      final manifest = await service.inspect(backup);
      final files = manifest['files'] as Map<String, String>;
      expect(files.keys, contains(completed));
      expect(
        files.keys.where((name) => name.startsWith('offline/staging/')),
        isEmpty,
      );
      expect(Directory('$backup/offline/staging').existsSync(), isFalse);
      expect(
        File('$backup/$completed').readAsStringSync(),
        'completed offline comic',
      );
      for (final entry in temporary.entries) {
        expect(
          File('${data.path}/${entry.key}').readAsStringSync(),
          entry.value,
        );
      }
      expectLiveLibraryUnchanged();

      await service.prepareRestore(backup);
      database.dispose();
      await service.applyPendingRestore();
      database = sqlite3.open('${data.path}/comicnotes.sqlite');
      expect(
        File('${data.path}/$completed').readAsStringSync(),
        'completed offline comic',
      );
      expect(Directory('${data.path}/offline/staging').existsSync(), isFalse);
    },
  );

  test(
    'a v1 backup with the original schema v7 restores and migrates',
    () async {
      final backup = legacyBackup();
      final webFile = File('${data.path}/web-comics.sqlite');
      final online = WebComicStore(webFile.path);
      try {
        online.remember('user', 'comic', null, 'Title', 'Start', '1', 3);
      } finally {
        online.close();
      }
      final previousHistory = webFile.readAsBytesSync();
      expect(
        LibraryBackup.onlineRestoreSummary(await service.inspect(backup.path)),
        contains('Manjian-before-restore-'),
      );
      await service.prepareRestore(backup.path);
      database.dispose();
      final previous = await service.applyPendingRestore();
      expect(File('$previous/comicnotes.sqlite').existsSync(), isTrue);
      expect(webFile.existsSync(), isFalse);
      expect(
        File('$previous/web-comics.sqlite').readAsBytesSync(),
        previousHistory,
      );
      database = sqlite3.open('${data.path}/comicnotes.sqlite');
      expect(database.userVersion, 7);
      final restored = SqliteLibraryCatalog(database).entries.single;
      expect(database.userVersion, comicNotesSchemaVersion);
      expect(restored.document.id, const DocumentId('legacy-book'));
      expect(restored.progress?.pageIndex, 2);
      final note = SqliteAnnotationStore(
        database,
      ).forDocument('legacy-book').single;
      expect(note.body, 'Historical note');
      expect(note.title, isEmpty);
      expect(note.tags, ['legacy']);
      expect(
        File('${data.path}/reader-preferences.json').readAsStringSync(),
        '{"series":{}}',
      );
    },
  );

  test(
    'a SQLite-valid v7 backup must pass migration before being queued',
    () async {
      final backup = legacyBackup(brokenMigration: true);
      final external = File('${backup.path}/comicnotes.sqlite');
      final before = await external.readAsBytes();
      await expectLater(
        service.prepareRestore(backup.path),
        throwsA(isA<SqliteException>()),
      );
      expect(service.hasPendingRestore, isFalse);
      expect(await external.readAsBytes(), before);
      expectLiveLibraryUnchanged();
    },
  );

  test(
    'a legacy pending restore must pass migration before the swap',
    () async {
      final backup = legacyBackup(brokenMigration: true);
      final stage = backup.renameSync('${root.path}/.manjian-restore-legacy');
      File('${stage.path}/backup.json').deleteSync();
      final request = File('${root.path}/.manjian-restore-request.json');
      request.writeAsStringSync(
        jsonEncode({'id': 'legacy', 'dataDirectory': data.path}),
      );
      await expectLater(
        service.applyPendingRestore(),
        throwsA(isA<SqliteException>()),
      );
      expectLiveLibraryUnchanged();
    },
  );
  test(
    'WAL snapshot and files restore on next start; pre-restore data is retained',
    () async {
      const seriesId = SeriesId('wanted-series');
      final links = SeriesRelatedLinksStore(database);
      final bookmark = links.add(
        seriesId,
        url: 'https://example.invalid/book?edition=tw#volume',
        label: '台版',
      );
      Directory('${data.path}/series-link-icons').createSync();
      File(
        '${data.path}/series-link-icons/replaceable.png',
      ).writeAsStringSync('cached icon');
      final backup = await service.create(destination.path);
      final copied = sqlite3.open('$backup/comicnotes.sqlite');
      expect(
        copied.select('SELECT value FROM backup_probe').single['value'],
        'before',
      );
      expect(SqliteLibraryCatalog(copied).wantToReadSeriesIds, {seriesId});
      copied.dispose();
      expect(Directory('$backup/series-link-icons').existsSync(), isFalse);
      await service.prepareRestore(backup);
      database.execute("UPDATE backup_probe SET value='after'");
      SqliteLibraryCatalog(database).setWantToRead(seriesId, false);
      links.remove(seriesId, bookmark.id);
      SqliteAnnotationStore(database).delete('backup-note');
      File(
        '${data.path}/documents/book.cbz',
      ).writeAsStringSync('new comic data');
      database.dispose();
      final previous = await service.applyPendingRestore();
      expect(
        File('${data.path}/note-attachments/note/image.png').readAsStringSync(),
        'saved crop',
      );
      expect(
        File('${data.path}/app-preferences.json').readAsStringSync(),
        '{"version":1,"theme":"dark","startupPage":"search"}',
      );
      database = sqlite3.open('${data.path}/comicnotes.sqlite');
      expect(
        database.select('SELECT value FROM backup_probe').single['value'],
        'before',
      );
      expect(SqliteLibraryCatalog(database).wantToReadSeriesIds, {seriesId});
      final restoredLink = SeriesRelatedLinksStore(
        database,
      ).linksFor(seriesId).single;
      expect(restoredLink.id, bookmark.id);
      expect(restoredLink.url, bookmark.url);
      expect(restoredLink.label, bookmark.label);
      expect(
        File('${data.path}/documents/book.cbz').readAsStringSync(),
        'comic data',
      );
      final old = sqlite3.open('$previous/comicnotes.sqlite');
      expect(
        old.select('SELECT value FROM backup_probe').single['value'],
        'after',
      );
      expect(SqliteLibraryCatalog(old).wantToReadSeriesIds, isEmpty);
      old.dispose();
      expect(
        File('$previous/documents/book.cbz').readAsStringSync(),
        'new comic data',
      );
      final note = SqliteAnnotationStore(database).forDocument('doc').single;
      expect(note.body, 'Backup this note');
      expect(note.tags, ['tag']);
      expect(note.region!.left, .1);
      expect(await service.applyPendingRestore(), isNull);
    },
  );
  test(
    'personal restore rotates only staged writer and omits disposable text index',
    () async {
      void register(SqlitePersonalDataStore journal) => journal.registerKind(
        'vocabulary',
        validate: (_, _) {},
        project: (_, _) {},
      );
      final journal = SqlitePersonalDataStore(database);
      register(journal);
      journal.write('vocabulary', 'saved-word', {'text': '备份时的人工稿'});
      final oldWriter = journal.writerId;
      File(
        '${data.path}/content-search.sqlite',
      ).writeAsStringSync('disposable index');
      File(
        '${data.path}/content-search.sqlite-wal',
      ).writeAsStringSync('disposable wal');
      final backup = await service.create(destination.path);
      expect(File('$backup/content-search.sqlite').existsSync(), isFalse);
      expect(File('$backup/content-search.sqlite-wal').existsSync(), isFalse);
      final originalBytes = File('$backup/comicnotes.sqlite').readAsBytesSync();
      for (var i = 0; i < 8; i++) {
        journal.write('vocabulary', 'saved-word', {'text': '已发布稿 $i'});
      }
      final published = journal.allVersions();
      await service.prepareRestore(backup);
      expect(
        File('$backup/comicnotes.sqlite').readAsBytesSync(),
        originalBytes,
      );
      expect(journal.writerId, oldWriter);
      expect(
        journal.selected('vocabulary', 'saved-word')!.value!['text'],
        '已发布稿 7',
      );
      await journal.dispose();
      database.dispose();
      await service.applyPendingRestore();
      database = sqlite3.open('${data.path}/comicnotes.sqlite');
      final restored = SqlitePersonalDataStore(database);
      try {
        register(restored);
        expect(restored.writerId, isNot(oldWriter));
        restored.write('vocabulary', 'saved-word', {'text': '恢复后人工稿'});
        restored.merge(published);
        expect(
          restored.conflicts().single.map((row) => row.value!['text']).toSet(),
          {'已发布稿 7', '恢复后人工稿'},
        );
        expect(
          File('${data.path}/content-search.sqlite').existsSync(),
          isFalse,
        );
      } finally {
        await restored.dispose();
      }
    },
  );

  test(
    'restoring an older snapshot rotates reading writers without modifying source backup',
    () async {
      final prefsFile = File('${data.path}/reader-preferences.json');
      final notesFile = File('${data.path}/${LightNovelStore.fileName}');
      final preferences = ReaderPreferencesStore(file: prefsFile);
      final novels = LightNovelStore(file: notesFile)..install();
      final fingerprint = 'epub-text-v1:${'a' * 64}';
      const location = EpubReaderLocation(
        cfi: 'epubcfi(/6/2!/4/2/1:12)',
        href: 'first.xhtml',
        spineIndex: 0,
      );
      final mark = preferences.epub.addBookmark(
        'novel',
        fingerprint,
        location: location,
        title: 'backup title',
      );
      final note = novels.addNote(
        seriesId: const SeriesId('novel-series'),
        publicationId: const PublicationId('novel-publication'),
        anchor: LightNovelTextAnchor(
          documentId: const DocumentId('novel'),
          fingerprint: fingerprint,
          cfi: location.cfi,
          href: location.href,
          quote: 'Fixture',
        ),
        kind: LightNovelNoteKind.note,
        body: 'backup note',
      );
      final backup = await LibraryBackup(
        service.dataDirectory,
        beforeCreate: preferences.flush,
      ).create(destination.path);
      final backupPreferences = File(
        '$backup/reader-preferences.json',
      ).readAsStringSync();
      final backupNotes = File(
        '$backup/${LightNovelStore.fileName}',
      ).readAsStringSync();
      for (var index = 0; index < 8; index++) {
        preferences.epub.renameBookmark(
          'novel',
          fingerprint,
          mark.id,
          'published title $index',
        );
        novels.updateNote(note.id, body: 'published note $index');
      }
      final publishedMarks = preferences.epub.syncVersions.toList();
      final publishedNotes = novels.syncVersions.toList();
      await service.prepareRestore(backup);
      // Preparation validates the original bytes, then hashes only its rotated
      // staging copy. It never changes the backup or the current live files.
      expect(
        File('$backup/reader-preferences.json').readAsStringSync(),
        backupPreferences,
      );
      expect(
        File('$backup/${LightNovelStore.fileName}').readAsStringSync(),
        backupNotes,
      );
      expect(
        preferences.epub.bookmarksFor('novel', fingerprint).single.title,
        'published title 7',
      );
      await preferences.flush();
      preferences.dispose();
      novels.dispose();
      database.dispose();
      await service.applyPendingRestore();
      database = sqlite3.open('${data.path}/comicnotes.sqlite');
      final restoredPreferences = ReaderPreferencesStore(file: prefsFile);
      final restoredNotes = LightNovelStore(file: notesFile);
      try {
        final newWriter =
            ((restoredPreferences.epub.toJson()['readingSync'])
                as Map)['deviceId'];
        final priorWriter =
            ((jsonDecode(backupPreferences)['epub']['readingSync'])
                as Map)['deviceId'];
        expect(newWriter, isNot(priorWriter));
        for (var index = 0; index < 3; index++) {
          restoredPreferences.epub.renameBookmark(
            'novel',
            fingerprint,
            mark.id,
            'restored title $index',
          );
          restoredNotes.updateNote(note.id, body: 'restored note $index');
        }
        restoredPreferences.epub.mergeSyncVersions(publishedMarks);
        restoredNotes.mergeSyncVersions(publishedNotes);
        expect(
          restoredPreferences.epub.syncConflicts.single
              .map((row) => row.value!['title'])
              .toSet(),
          {'published title 7', 'restored title 2'},
        );
        expect(
          restoredNotes.syncConflicts.single
              .map((row) => row.value!['body'])
              .toSet(),
          {'published note 7', 'restored note 2'},
        );
        await restoredPreferences.flush();
        final reopened = ReaderPreferencesStore(file: prefsFile);
        try {
          expect(
            (reopened.epub.toJson()['readingSync'] as Map)['deviceId'],
            newWriter,
          );
        } finally {
          reopened.dispose();
        }
        expect(service.hasPendingRestore, isFalse);
      } finally {
        restoredPreferences.dispose();
        restoredNotes.dispose();
      }
    },
  );

  test(
    'full backup restores SQLite EPUB position changes and rotates the writer',
    () async {
      final file = File('${data.path}/reader-preferences.json');
      final preferences = ReaderPreferencesStore(
        file: file,
        database: database,
      );
      const first = EpubReaderLocation(href: 'first.xhtml', spineIndex: 0);
      const saved = EpubReaderLocation(
        href: 'second.xhtml',
        spineIndex: 1,
        page: 3,
        pageCount: 8,
      );
      const later = EpubReaderLocation(href: 'third.xhtml', spineIndex: 2);
      preferences.epub.saveLocation('novel', 'version', first);
      final bookmark = preferences.epub.addBookmark(
        'novel',
        'version',
        location: first,
      );
      preferences.epub.saveLocation('novel', 'version', saved);
      final originalWriter =
          (preferences.epub.toJson()['readingSync'] as Map)['deviceId'];
      final originalClocks = preferences.epub.syncVersions
          .map((row) => row.key)
          .toList();
      final archive = await service.create(destination.path);
      preferences.epub.saveLocation('novel', 'version', later);
      final published = preferences.epub.syncVersions.toList();
      await service.prepareRestore(archive);
      expect(preferences.epub.locationFor('novel', 'version'), later);
      preferences.dispose();
      database.dispose();
      await service.applyPendingRestore();
      database = sqlite3.open('${data.path}/comicnotes.sqlite');
      final restored = ReaderPreferencesStore(file: file, database: database);
      addTearDown(restored.dispose);
      expect(restored.epub.locationFor('novel', 'version'), saved);
      expect(
        restored.epub.bookmarksFor('novel', 'version').single.id,
        bookmark.id,
      );
      expect(restored.epub.syncVersions.map((row) => row.key), originalClocks);
      expect(
        (restored.epub.toJson()['readingSync'] as Map)['deviceId'],
        isNot(originalWriter),
      );
      restored.epub.saveLocation('novel', 'version', first);
      expect(() => restored.epub.mergeSyncVersions(published), returnsNormally);
    },
  );

  test(
    'full backup restores optional novel editions, notes and disabled state',
    () async {
      final file = File('${data.path}/${LightNovelStore.fileName}');
      final novels = LightNovelStore(file: file)..install();
      const seriesId = SeriesId('wanted-series');
      const publicationId = PublicationId('publication');
      const documentId = DocumentId('doc');
      novels.classifySeries(seriesId);
      novels.saveEdition(
        const LightNovelEdition(
          seriesId: seriesId,
          publicationId: publicationId,
          documentId: documentId,
          language: 'zh-Hans',
          kind: LightNovelEditionKind.fanTranslation,
          translator: '测试译组',
          extras: '电子特典',
        ),
      );
      final note = novels.addNote(
        seriesId: seriesId,
        publicationId: publicationId,
        anchor: const LightNovelTextAnchor(
          documentId: documentId,
          fingerprint: 'epub-text-v1:backup',
          href: 'OPS/chapter.xhtml',
          cfi: 'epubcfi(/6/2!/4/2,/1:0,/1:8)',
          quote: '备份中的合成原文',
        ),
        kind: LightNovelNoteKind.note,
        body: '恢复后应保留的文字笔记',
        tags: const ['伏笔'],
      );
      novels.disable();
      final saved = novels.toJson();
      novels.dispose();
      final backup = await service.create(destination.path);
      final manifest =
          jsonDecode(File('$backup/backup.json').readAsStringSync()) as Map;
      expect(
        (manifest['files'] as Map).containsKey(LightNovelStore.fileName),
        isTrue,
      );
      file.writeAsStringSync('{}');
      await service.prepareRestore(backup);
      database.dispose();
      await service.applyPendingRestore();
      database = sqlite3.open('${data.path}/comicnotes.sqlite');
      final restored = LightNovelStore(file: file);
      try {
        final restoredJson = restored.toJson();
        expect(
          {...restoredJson}..remove('readingSync'),
          {...saved}..remove('readingSync'),
        );
        expect(
          (restoredJson['readingSync'] as Map)['records'],
          (saved['readingSync'] as Map)['records'],
        );
        expect(
          (restoredJson['readingSync'] as Map)['deviceId'],
          isNot((saved['readingSync'] as Map)['deviceId']),
        );
        expect(restored.enabled, isFalse);
        expect(restored.installed, isTrue);
        restored.enable();
        expect(restored.editionFor(documentId)?.translator, '测试译组');
        expect(restored.noteFor(note.id)?.anchor.quote, '备份中的合成原文');
        expect(restored.noteFor(note.id)?.body, '恢复后应保留的文字笔记');
      } finally {
        restored.dispose();
      }
    },
  );

  test('tampered backup is rejected before live data is touched', () async {
    final backup = await service.create(destination.path);
    File('$backup/documents/book.cbz').writeAsStringSync('tampered');
    await expectLater(service.prepareRestore(backup), throwsStateError);
    expect(
      File('${data.path}/documents/book.cbz').readAsStringSync(),
      'comic data',
    );
    expect(
      File('${root.path}/.manjian-restore-request.json').existsSync(),
      isFalse,
    );
  });

  test('custom series backgrounds survive backup and startup restore', () async {
    const seriesId = SeriesId('wanted-series');
    const assetName = '00000000-0000-4000-8000-000000000001.png';
    final key = sha256.convert(utf8.encode(seriesId.value)).toString();
    final relative = 'series_backgrounds/$key';
    final directory = Directory('${data.path}/$relative')
      ..createSync(recursive: true);
    final bytes = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAusB9Y9Zl1sAAAAASUVORK5CYII=',
    );
    final asset = File('${directory.path}/$assetName')..writeAsBytesSync(bytes);
    final manifest = File('${directory.path}/background.json')
      ..writeAsStringSync(jsonEncode({'version': 1, 'asset': assetName}));
    File('${asset.path}.pending').writeAsStringSync('partial image');
    File(
      '${manifest.path}.${assetName.substring(0, assetName.length - 4)}.pending',
    ).writeAsStringSync('partial setting');
    File(
      '${directory.path}/00000000-0000-4000-8000-000000000002.png',
    ).writeAsStringSync('unused previous image');

    final backup = await service.create(destination.path);
    final description = await service.inspect(backup);
    final files = description['files'] as Map<String, String>;
    expect(
      files.keys,
      containsAll(['$relative/background.json', '$relative/$assetName']),
    );
    expect(files.keys.where((name) => name.endsWith('.pending')), isEmpty);
    await service.prepareRestore(backup);
    directory.deleteSync(recursive: true);
    database.dispose();
    await service.applyPendingRestore();
    database = sqlite3.open('${data.path}/comicnotes.sqlite');
    final restored = SeriesBackgroundStore(data);
    try {
      expect(await restored.load(seriesId), asset.uri);
      expect(await asset.readAsBytes(), bytes);
    } finally {
      await restored.dispose();
    }
    expect(
      files.keys.where((name) => name.startsWith('series_backgrounds/')),
      hasLength(2),
    );
  });

  test(
    'background framing, source and image-free modes survive restore',
    () async {
      const imageId = SeriesId('wanted-series');
      const gradientId = SeriesId('gradient-series');
      const blurredId = SeriesId('blurred-cover-series');
      const assetName = '00000000-0000-4000-8000-000000000003.png';
      final key = sha256.convert(utf8.encode(imageId.value)).toString();
      final relative = 'series_backgrounds/$key';
      final directory = Directory('${data.path}/$relative')
        ..createSync(recursive: true);
      final asset = File('${directory.path}/$assetName')
        ..writeAsBytesSync(
          base64Decode(
            'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAusB9Y9Zl1sAAAAASUVORK5CYII=',
          ),
        );
      const settings = SeriesBackgroundSettings(
        fit: SeriesBackgroundFit.contain,
        focalX: .4,
        focalY: -1,
        cropRect: Rect.fromLTRB(.1, .2, .9, .7),
      );
      final source = SeriesBackgroundSource(
        provider: 'Kitsu',
        title: 'Example manga',
        itemId: '38',
        pageUri: Uri.parse('https://kitsu.app/manga/38'),
        imageUri: Uri.parse(
          'https://media.kitsu.app/manga/38/cover_image/small.png',
        ),
      );
      File('${directory.path}/background.json').writeAsStringSync(
        jsonEncode({
          'version': 2,
          'mode': 'image',
          'asset': assetName,
          'settings': settings.toJson(),
          'source': source.toJson(),
        }),
      );
      final store = SeriesBackgroundStore(data);
      try {
        await store.useGradient(gradientId);
        await store.useBlurredCover(blurredId);
      } finally {
        await store.dispose();
      }
      final gradientKey = sha256
          .convert(utf8.encode(gradientId.value))
          .toString();
      final blurredKey = sha256.convert(utf8.encode(blurredId.value));
      // Neither stale artwork nor a pending selection belongs in the snapshot.
      File(
        '${data.path}/series_backgrounds/$gradientKey/$assetName',
      ).writeAsStringSync('unused image');
      File(
        '${directory.path}/background.json.pending',
      ).writeAsStringSync('pending');

      final backup = await service.create(destination.path);
      final description = await service.inspect(backup);
      final files = description['files'] as Map<String, String>;
      expect(
        files.keys.where((name) => name.startsWith('series_backgrounds/')),
        unorderedEquals([
          '$relative/background.json',
          '$relative/$assetName',
          'series_backgrounds/$gradientKey/background.json',
          'series_backgrounds/$blurredKey/background.json',
        ]),
      );
      await service.prepareRestore(backup);
      Directory('${data.path}/series_backgrounds').deleteSync(recursive: true);
      database.dispose();
      await service.applyPendingRestore();
      database = sqlite3.open('${data.path}/comicnotes.sqlite');
      final restored = SeriesBackgroundStore(data);
      try {
        expect(
          await restored.loadSelection(imageId),
          SeriesBackgroundSelection(
            mode: SeriesBackgroundMode.image,
            uri: asset.uri,
            settings: settings,
            source: source,
          ),
        );
        expect(
          await restored.loadSelection(gradientId),
          const SeriesBackgroundSelection(mode: SeriesBackgroundMode.gradient),
        );
        expect(await restored.load(gradientId), isNull);
        expect(
          await restored.loadSelection(blurredId),
          const SeriesBackgroundSelection(
            mode: SeriesBackgroundMode.blurredCover,
          ),
        );
        expect(await restored.load(blurredId), isNull);
      } finally {
        await restored.dispose();
      }
    },
  );

  test(
    'backup exports only validated background attribution and settings',
    () async {
      const assetName = '00000000-0000-4000-8000-000000000004.png';
      final key = sha256.convert(utf8.encode('wanted-series')).toString();
      final relative = 'series_backgrounds/$key';
      final directory = Directory('${data.path}/$relative')
        ..createSync(recursive: true);
      File('${directory.path}/$assetName').writeAsStringSync('managed image');
      File('${directory.path}/background.json').writeAsStringSync(
        jsonEncode({
          'version': 2,
          'mode': 'image',
          'asset': assetName,
          'settings': {'fit': 'cover', 'focalX': 999, 'focalY': -999},
          'source': {
            'provider': 'Example',
            'title': 'Image',
            'imageUri': 'https://example.org/image.png?token=private',
          },
          'debugToken': 'private',
        }),
      );
      final backup = await service.create(destination.path);
      final exported = await File(
        '$backup/$relative/background.json',
      ).readAsString();
      expect(exported, isNot(contains('private')));
      final parsed = jsonDecode(exported) as Map<String, dynamic>;
      expect(parsed.containsKey('source'), isFalse);
      expect(parsed.containsKey('debugToken'), isFalse);
      expect(parsed['settings'], {
        'fit': 'cover',
        'focalX': 1.0,
        'focalY': -1.0,
      });
      final description = await service.inspect(backup);
      expect(
        (description['files'] as Map<String, String>).keys,
        contains('$relative/$assetName'),
      );
      expectLiveLibraryUnchanged();
    },
  );

  test('background assets cannot follow an external filesystem link', () async {
    final key = sha256.convert(utf8.encode('wanted-series')).toString();
    const assetName = '00000000-0000-4000-8000-000000000001.png';
    final directory = Directory('${data.path}/series_backgrounds/$key')
      ..createSync(recursive: true);
    final external = Directory('${root.path}/external')..createSync();
    final outside = File('${external.path}/$assetName')
      ..writeAsStringSync('outside image');

    void writeSelection(Directory parent) {
      File(
        '${parent.path}/background.json',
      ).writeAsStringSync(jsonEncode({'version': 1, 'asset': assetName}));
    }

    final link = Link('${directory.path}/$assetName');
    try {
      link.createSync(outside.path);
      writeSelection(directory);
    } on FileSystemException catch (error) {
      if (!Platform.isWindows || error.osError?.errorCode != 1314) rethrow;
      // Windows junctions keep the escape test meaningful when creating a
      // symbolic link requires Developer Mode or administrator privileges.
      directory.deleteSync();
      writeSelection(external);
      final result = await Process.run(
        'powershell.exe',
        [
          '-NoProfile',
          '-NonInteractive',
          '-Command',
          r'$ErrorActionPreference = "Stop"; '
              r'New-Item -ItemType Junction -Path $env:MANJIAN_TEST_LINK '
              r'-Target $env:MANJIAN_TEST_LINK_TARGET | Out-Null',
        ],
        environment: {
          'MANJIAN_TEST_LINK': directory.path,
          'MANJIAN_TEST_LINK_TARGET': external.path,
        },
      );
      expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
      expect(
        await FileSystemEntity.type(directory.path, followLinks: false),
        FileSystemEntityType.link,
      );
    }
    await expectLater(service.create(destination.path), throwsStateError);
    expect(destination.listSync(), isEmpty);
    expect(outside.readAsStringSync(), 'outside image');
    expectLiveLibraryUnchanged();
  });

  test(
    'a different source directory cannot restore a library backup',
    () async {
      final backup = await service.create(destination.path);
      final manifestFile = File('$backup/backup.json');
      final manifest = jsonDecode(manifestFile.readAsStringSync()) as Map;
      manifest['dataDirectory'] = '${root.path}/different-library';
      manifestFile.writeAsStringSync(jsonEncode(manifest));

      await expectLater(service.prepareRestore(backup), throwsStateError);
      expect(service.hasPendingRestore, isFalse);
      expectLiveLibraryUnchanged();
    },
  );

  test('restore rejects noncanonical or aliased backup paths', () async {
    final backup = await service.create(destination.path);
    final manifestFile = File('$backup/backup.json');
    final manifest = jsonDecode(manifestFile.readAsStringSync()) as Map;
    final files = Map<String, String>.from(manifest['files'] as Map);
    const recorded = 'documents/book.cbz';
    for (final path in [
      '/documents/book.cbz',
      'documents//book.cbz',
      'documents/./book.cbz',
      'documents/../book.cbz',
      'documents/book.cbz/',
      if (Platform.isWindows) ...[
        r'documents\book.cbz',
        'documents/book.cbz:hidden',
        'documents/book.cbz.',
        'documents/book.cbz ',
        'documents/BOOK.CBZ',
        'documents/CON.cbz',
      ],
    ]) {
      manifestFile.writeAsStringSync(
        jsonEncode({
          ...manifest,
          'files': {...files, path: files[recorded]!},
        }),
      );
      await expectLater(
        service.prepareRestore(backup),
        throwsFormatException,
        reason: path,
      );
      expect(service.hasPendingRestore, isFalse);
      expectLiveLibraryUnchanged();
    }
  });

  for (final broken in [
    'missing image',
    'invalid settings',
    'invalid UTF-8 settings',
  ]) {
    test(
      'optional background $broken does not prevent a library backup',
      () async {
        final key = sha256.convert(utf8.encode('wanted-series')).toString();
        final directory = Directory('${data.path}/series_backgrounds/$key')
          ..createSync(recursive: true);
        final selection = File('${directory.path}/background.json');
        if (broken == 'invalid UTF-8 settings') {
          selection.writeAsBytesSync([0xff, 0xfe, 0x7b]);
        } else {
          selection.writeAsStringSync(
            broken == 'missing image'
                ? jsonEncode({
                    'version': 1,
                    'asset': '00000000-0000-4000-8000-000000000001.png',
                  })
                : '{invalid',
          );
        }
        final backup = await service.create(destination.path);
        final manifest = await service.inspect(backup);
        expect(
          (manifest['files'] as Map<String, String>).keys.where(
            (name) => name.startsWith('series_backgrounds/'),
          ),
          isEmpty,
        );
        expectLiveLibraryUnchanged();
      },
    );
  }

  for (final unsupported in ['background.json.pending', 'unmanaged.txt']) {
    test('restore rejects uncommitted background path $unsupported', () async {
      final backup = await service.create(destination.path);
      final key = sha256.convert(utf8.encode('wanted-series')).toString();
      final relative = 'series_backgrounds/$key/$unsupported';
      final addition = File('$backup/$relative');
      addition.parent.createSync(recursive: true);
      addition.writeAsStringSync('unexpected file');
      final manifestFile = File('$backup/backup.json');
      final manifest = jsonDecode(manifestFile.readAsStringSync()) as Map;
      (manifest['files'] as Map)[relative] = sha256
          .convert(addition.readAsBytesSync())
          .toString();
      manifestFile.writeAsStringSync(jsonEncode(manifest));
      await expectLater(service.prepareRestore(backup), throwsFormatException);
      expect(service.hasPendingRestore, isFalse);
      expectLiveLibraryUnchanged();
    });
  }

  test(
    'full backup restores sync identity and only the Agent enable flag',
    () async {
      final settings = {
        'version': 1,
        'source': 'test-webdav-source',
        'directory': 'webdav:/Test%20Sync/',
        'device': '00000000-0000-4000-8000-000000000001',
        'enabled': false,
        'lastSuccessfulSyncAt': '2026-11-01T12:00:00.000Z',
        'incremental': true,
      };
      final sync = File('${data.path}/nutstore-sync.json')
        ..writeAsStringSync(
          jsonEncode({...settings, 'password': 'fixture-secret'}),
        );
      final agent = File('${data.path}/agent-enabled')
        ..writeAsStringSync('unexpected fixture secret');
      final backup = await service.create(destination.path);
      final manifest = await service.inspect(backup);
      expect(manifest['version'], 3);
      expect(manifest['includesCredentials'], false);
      expect(
        jsonDecode(File('$backup/nutstore-sync.json').readAsStringSync()),
        settings,
      );
      expect(File('$backup/agent-enabled').readAsStringSync(), 'enabled\n');

      await service.prepareRestore(backup);
      sync.deleteSync();
      agent.deleteSync();
      database.dispose();
      await service.applyPendingRestore();
      database = sqlite3.open('${data.path}/comicnotes.sqlite');
      expect(jsonDecode(sync.readAsStringSync()), settings);
      expect(agent.readAsStringSync(), 'enabled\n');
    },
  );

  test('a V2 backup without sync settings remains restorable', () async {
    final backup = await service.create(destination.path);
    final manifestFile = File('$backup/backup.json');
    final manifest = jsonDecode(manifestFile.readAsStringSync()) as Map;
    manifestFile.writeAsStringSync(jsonEncode({...manifest, 'version': 2}));
    await service.prepareRestore(backup);
    database.dispose();
    await service.applyPendingRestore();
    database = sqlite3.open('${data.path}/comicnotes.sqlite');
    expect(
      database.select('SELECT value FROM backup_probe').single['value'],
      'before',
    );
    expect(File('${data.path}/nutstore-sync.json').existsSync(), isFalse);
    expect(File('${data.path}/agent-enabled').existsSync(), isFalse);
  });

  for (final version in [99, 1.0, '1', null]) {
    test(
      'invalid backup version ${jsonEncode(version)} preserves live data',
      () async {
        final backup = await service.create(destination.path);
        final manifest = File('$backup/backup.json');
        final json = jsonDecode(manifest.readAsStringSync()) as Map;
        manifest.writeAsStringSync(jsonEncode({...json, 'version': version}));
        await expectLater(
          service.prepareRestore(backup),
          throwsFormatException,
        );
        expect(service.hasPendingRestore, isFalse);
        expectLiveLibraryUnchanged();
      },
    );
  }

  test('a newer database in a valid v1 manifest preserves live data', () async {
    final backup = await service.create(destination.path);
    final snapshot = File('$backup/comicnotes.sqlite');
    final futureDatabase = sqlite3.open(snapshot.path);
    futureDatabase.userVersion = comicNotesSchemaVersion + 1;
    futureDatabase.dispose();
    final manifest = File('$backup/backup.json');
    final json = jsonDecode(manifest.readAsStringSync()) as Map;
    (json['files'] as Map)['comicnotes.sqlite'] = sha256
        .convert(snapshot.readAsBytesSync())
        .toString();
    manifest.writeAsStringSync(jsonEncode(json));
    await expectLater(service.prepareRestore(backup), throwsStateError);
    expect(service.hasPendingRestore, isFalse);
    expectLiveLibraryUnchanged();
  });

  test(
    'startup rejects a corrupt staged attachment before replacing live data',
    () async {
      final backup = await service.create(destination.path);
      await service.prepareRestore(backup);
      final request = jsonDecode(
        File('${root.path}/.manjian-restore-request.json').readAsStringSync(),
      );
      File(
        '${root.path}/.manjian-restore-${request['id']}/note-attachments/note/image.png',
      ).writeAsStringSync('damaged during staging');
      await expectLater(service.applyPendingRestore(), throwsStateError);
      expectLiveLibraryUnchanged();
      await service.cancelRestore();
      expect(service.hasPendingRestore, isFalse);
    },
  );
  test(
    'cancel leaves current database and external backup unchanged',
    () async {
      final backup = await service.create(destination.path);
      await service.prepareRestore(backup);
      await service.cancelRestore();
      expect(await service.applyPendingRestore(), isNull);
      expect(Directory(backup).existsSync(), isTrue);
      expect(
        database.select('SELECT value FROM backup_probe').single['value'],
        'before',
      );
    },
  );
  test(
    'restart finishes a legacy pending directory swap and keeps rollback copy',
    () async {
      final backup = await service.create(destination.path);
      await service.prepareRestore(backup);
      final requestFile = File('${root.path}/.manjian-restore-request.json');
      final request = jsonDecode(requestFile.readAsStringSync()) as Map;
      requestFile.writeAsStringSync(
        jsonEncode({
          'id': request['id'],
          'dataDirectory': request['dataDirectory'],
        }),
      );
      database.dispose();
      data.renameSync('${root.path}/Manjian-before-restore-${request['id']}');
      data.createSync(); // path_provider recreates the empty support directory.
      await service.applyPendingRestore();
      database = sqlite3.open('${data.path}/comicnotes.sqlite');
      expect(
        database.select('SELECT value FROM backup_probe').single['value'],
        'before',
      );
    },
  );
}
