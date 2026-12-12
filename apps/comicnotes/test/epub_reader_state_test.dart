import 'dart:convert';
import 'dart:io';

import 'package:comicnotes/features/reader/epub_reader_state.dart';
import 'package:comicnotes/features/reader/reader_preferences_store.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  const first = EpubReaderLocation(
    cfi: 'epubcfi(/6/2[chapter-one]!/4/2/1:24)',
    href: 'OPS/Text/第一章.xhtml',
    spineIndex: 0,
    page: 3,
    pageCount: 18,
  );
  const second = EpubReaderLocation(
    cfi: 'epubcfi(/6/4[chapter-two]!/4/2/1:35)',
    href: 'OPS/Text/chapter-two.xhtml',
    spineIndex: 1,
    page: 8,
    pageCount: 11,
  );

  test(
    'resume compares the selected location revision, including verified aliases',
    () {
      final initial = DateTime.utc(2026, 1, 1);
      var now = initial;
      final store = EpubReaderStateStore(clock: () => now)
        ..saveLocation('local', 'edition', first);
      now = initial.add(const Duration(minutes: 2));
      store
        ..saveLocation('alias', 'edition', second)
        ..resolveLocalDocument = (id, fingerprint) =>
            id == 'alias' ? 'local' : id;

      EpubReaderLocation? resume(int chapter, DateTime at) => store.locationFor(
        'local',
        'edition',
        catalogPosition: (spineIndex: chapter, updatedAt: at),
      );

      final later = now.add(const Duration(microseconds: 1));
      expect(resume(0, initial.add(const Duration(minutes: 1))), second);
      expect(resume(0, now), second);
      expect(resume(1, later), second);
      // A newer catalog position may also be an intentional move backwards.
      expect(resume(0, later), isNull);
      expect(store.locationFor('local', 'edition'), second);
    },
  );

  test('EPUB and comic preferences share one atomic backed-up file', () async {
    final directory = Directory.systemTemp.createTempSync('epub-preferences-');
    addTearDown(() => directory.deleteSync(recursive: true));
    final file = File('${directory.path}/reader-preferences.json');
    final preferences = ReaderPreferencesStore(file: file);
    addTearDown(preferences.dispose);
    preferences.save('comic-series', const ReaderPreferences(brightness: .6));
    preferences.epub.saveLocation('novel', 'revision', first);
    preferences.epub.saveSettings(
      preferences.epub.settings.copyWith(fontSize: 26, flow: 'scrolled'),
    );
    final mark = preferences.epub.addBookmark(
      'novel',
      'revision',
      location: first,
      title: '第一章',
    );
    preferences.rememberLastRead('novel');
    preferences.setDefaults(const ReaderPreferences(doublePage: true));
    preferences.epub.saveLocation('novel', 'revision', second);
    preferences.reset('unrelated');
    await preferences.flush();

    final restored = ReaderPreferencesStore(file: file);
    addTearDown(restored.dispose);
    expect(restored.forSeries('comic-series').brightness, .6);
    expect(restored.defaults.doublePage, isTrue);
    expect(restored.lastReadDocumentId, 'novel');
    expect(restored.epub.settings.fontSize, 26);
    expect(restored.epub.settings.flow, 'scrolled');
    expect(restored.epub.locationFor('novel', 'revision'), second);
    expect(restored.epub.bookmarksFor('novel', 'revision').single.id, mark.id);
    expect(File('${file.path}.tmp').existsSync(), isFalse);
    expect(directory.listSync().length, 1);
  });

  test('legacy preferences load EPUB defaults without rewriting the file', () {
    final directory = Directory.systemTemp.createTempSync('epub-legacy-');
    addTearDown(() => directory.deleteSync(recursive: true));
    final original = jsonEncode({
      'version': 3,
      'defaults': const ReaderPreferences(brightness: .7).toJson(),
      'series': <String, Object?>{},
    });
    final file = File('${directory.path}/reader-preferences.json')
      ..writeAsStringSync(original);
    final preferences = ReaderPreferencesStore(file: file);
    addTearDown(preferences.dispose);
    expect(preferences.defaults.brightness, .7);
    expect(preferences.epub.settings, const EpubReaderSettings());
    expect(preferences.epub.locationFor('novel', 'revision'), isNull);
    expect(file.readAsStringSync(), original);
  });

  test(
    'SQLite migrates old EPUB settings and commits only the changed location',
    () async {
      final directory = Directory.systemTemp.createTempSync(
        'epub-position-db-',
      );
      addTearDown(() => directory.deleteSync(recursive: true));
      final file = File('${directory.path}/reader-preferences.json');
      final legacy = ReaderPreferencesStore(file: file);
      legacy.save('comics', const ReaderPreferences(brightness: .7));
      legacy.epub.saveLocation('novel', 'edition', first);
      final bookmark = legacy.epub.addBookmark(
        'novel',
        'edition',
        location: first,
      );
      legacy.epub.saveSettings(legacy.epub.settings.copyWith(fontSize: 28));
      await legacy.flush();
      legacy.dispose();
      final before = file.readAsStringSync();
      final path = '${directory.path}/library.sqlite';

      final db = sqlite3.open(path);
      try {
        migrateComicNotesDatabase(db);
        final preferences = ReaderPreferencesStore(file: file, database: db);
        try {
          expect(preferences.epub.settings.fontSize, 28);
          expect(
            preferences.epub.bookmarksFor('novel', 'edition').single.id,
            bookmark.id,
          );
          final base = db
              .select('SELECT snapshot_json FROM epub_reader_state')
              .single;
          preferences.epub.saveLocation('novel', 'edition', second);
          final positionVersion = preferences.epub.syncVersions
              .singleWhere((row) => row.identity.kind == 'epub-location')
              .key;
          expect(positionVersion, isNotEmpty);
          expect(file.readAsStringSync(), before);
          expect(
            db.select('SELECT snapshot_json FROM epub_reader_state').single,
            base,
          );
          expect(
            db
                .select('SELECT document_id FROM epub_reader_position_changes')
                .single['document_id'],
            'novel',
          );
          db.execute('''
          CREATE TEMP TRIGGER fail_epub_position BEFORE INSERT ON epub_reader_position_changes
          BEGIN SELECT RAISE(ABORT, 'test storage failure'); END
        ''');
          expect(
            () => preferences.epub.saveLocation('novel', 'edition', first),
            throwsA(isA<SqliteException>()),
          );
          expect(preferences.epub.locationFor('novel', 'edition'), second);
        } finally {
          preferences.dispose();
        }
      } finally {
        db.dispose();
      }
      final reopenedDb = sqlite3.open(path);
      addTearDown(reopenedDb.dispose);
      final reopened = ReaderPreferencesStore(file: file, database: reopenedDb);
      addTearDown(reopened.dispose);
      expect(reopened.epub.locationFor('novel', 'edition'), second);
      expect(
        reopened.epub.bookmarksFor('novel', 'edition').single.id,
        bookmark.id,
      );
      reopened.save('comics', const ReaderPreferences(brightness: .6));
      await reopened.flush();
      expect(
        (jsonDecode(file.readAsStringSync()) as Map).containsKey('epub'),
        isFalse,
      );
      reopened.epub.renameBookmark('novel', 'edition', bookmark.id, '已修改');
      expect(
        reopenedDb.select('SELECT * FROM epub_reader_position_changes'),
        isEmpty,
      );
      final loaded = ReaderPreferencesStore(file: file, database: reopenedDb);
      addTearDown(loaded.dispose);
      expect(loaded.epub.locationFor('novel', 'edition'), second);
      expect(loaded.epub.bookmarksFor('novel', 'edition').single.title, '已修改');
      expect(loaded.forSeries('comics').brightness, .6);
    },
  );

  test(
    'SQLite position updates prune discarded rows without resurrecting base history',
    () {
      final db = sqlite3.openInMemory();
      addTearDown(db.dispose);
      migrateComicNotesDatabase(db);
      final store = EpubReaderStateStore(database: db);
      const maximum = EpubReaderStateStore.maximumDocuments;
      for (var i = 0; i < maximum; i++) {
        store.saveLocation('book-$i', 'edition', first);
      }
      store.addBookmark('book-0', 'edition', location: first);
      for (var i = maximum; i < maximum * 3; i++) {
        store.saveLocation('book-$i', 'edition', second);
      }
      expect(
        db
            .select('SELECT count(*) AS n FROM epub_reader_position_changes')
            .single['n'],
        lessThanOrEqualTo(maximum * 2),
      );
      final reopened = EpubReaderStateStore(database: db);
      expect(reopened.syncError, isNull);
      expect(reopened.bookmarksFor('book-0', 'edition'), hasLength(1));
      expect(reopened.locationFor('book-1', 'edition'), isNull);
      expect(reopened.locationFor('book-$maximum', 'edition'), isNull);
      expect(
        reopened.locationFor('book-${maximum * 3 - 1}', 'edition'),
        second,
      );
    },
  );

  test('clamps restored settings and rejects nonfinite or unknown values', () {
    final settings = EpubReaderSettings.fromJson({
      'fontSize': 120,
      'fontFamily': 'https://remote.invalid/font.woff',
      'lineHeight': double.nan,
      'margin': -4,
      'theme': 'invalid',
      'flow': 'scrolled',
    });
    expect(settings.fontSize, 40);
    expect(settings.fontFamily, 'system');
    expect(settings.lineHeight, 1.6);
    expect(settings.margin, 8);
    expect(settings.theme, 'paper');
    expect(settings.flow, 'scrolled');
    expect(
      settings.copyWith(fontSize: 1, lineHeight: 9, margin: double.infinity),
      const EpubReaderSettings(
        fontSize: 12,
        lineHeight: 2.4,
        margin: 24,
        flow: 'scrolled',
      ),
    );
    expect(
      EpubReaderSettings.fromJson(jsonDecode(jsonEncode(settings.toJson()))),
      settings,
    );
  });

  test('native integral doubles keep EPUB progress and the same CFI', () {
    final native = {
      ...second.toJson(),
      'spineIndex': 1.0,
      'page': 8.0,
      'pageCount': 11.0,
    };
    final location = EpubReaderLocation.tryFromJson(native)!;
    expect(location, second);
    expect(location.displayTarget, second.cfi);
    for (final key in ['spineIndex', 'page', 'pageCount']) {
      expect(location.toJson()[key], isA<int>());
    }

    for (final invalid in [
      -1.0,
      100000.0,
      1.25,
      double.nan,
      double.infinity,
      double.negativeInfinity,
      '1',
    ]) {
      expect(
        EpubReaderLocation.tryFromJson({...native, 'spineIndex': invalid}),
        isNull,
      );
    }

    for (final invalid in [2.5, double.infinity, double.nan, '4']) {
      final invalidPage = EpubReaderLocation.tryFromJson({
        ...native,
        'page': invalid,
      })!;
      expect(invalidPage.page, 1);
      expect(invalidPage.pageCount, 11);
      final invalidTotal = EpubReaderLocation.tryFromJson({
        ...native,
        'pageCount': invalid,
      })!;
      expect(invalidTotal.page, 1);
      expect(invalidTotal.pageCount, 1);
    }

    final bounded = EpubReaderLocation.tryFromJson({
      ...native,
      'page': 1000002.0,
      'pageCount': 1000001.0,
    })!;
    expect(bounded.page, 1000000);
    expect(bounded.pageCount, 1000000);
  });

  test('semantic anchor survives page count and typography changes', () {
    final saved = <String>[];
    final store = EpubReaderStateStore(
      onPersist: (snapshot) => saved.add(jsonEncode(snapshot)),
    );
    store.saveLocation('doc', 'revision-a', first);
    store.saveSettings(store.settings.copyWith(fontSize: 30, margin: 64));
    final restored = EpubReaderStateStore(json: jsonDecode(saved.last));
    expect(restored.settings.fontSize, 30);
    expect(restored.locationFor('doc', 'revision-a'), first);
    expect(restored.locationFor('doc', 'revision-a')?.displayTarget, first.cfi);

    final relocated = EpubReaderLocation.tryFromJson({
      ...first.toJson(),
      'page': 7,
      'pageCount': 40,
    })!;
    restored.saveLocation('doc', 'revision-a', relocated);
    expect(restored.locationFor('doc', 'revision-a')?.displayTarget, first.cfi);
    expect(restored.locationFor('doc', 'revision-a')?.page, 7);
  });

  test('exact file revision and document identity isolate all positions', () {
    final store = EpubReaderStateStore();
    store.saveLocation('doc', 'revision-a', first);
    final mark = store.addBookmark('doc', 'revision-a', location: first);
    expect(store.locationFor('doc', 'revision-b'), isNull);
    expect(store.bookmarksFor('doc', 'revision-b'), isEmpty);
    expect(store.locationFor('other', 'revision-a'), isNull);

    store.saveLocation('doc', 'revision-b', second);
    // A late event from a closed old revision cannot overwrite the new one.
    store.saveLocation('doc', 'revision-a', first);
    final restored = EpubReaderStateStore(
      json: jsonDecode(jsonEncode(store.toJson())),
    );
    expect(restored.locationFor('doc', 'revision-a'), first);
    expect(restored.locationFor('doc', 'revision-b'), second);
    expect(restored.bookmarksFor('doc', 'revision-a').single.id, mark.id);
    expect(restored.bookmarksFor('doc', 'revision-b'), isEmpty);
  });

  test(
    'bookmarks deduplicate semantic locations, rename and remain immutable',
    () {
      final store = EpubReaderStateStore();
      final mark = store.addBookmark(
        'doc',
        'revision',
        location: first,
        title: '第一章',
      );
      final same = store.addBookmark(
        'doc',
        'revision',
        location: EpubReaderLocation.tryFromJson({
          ...first.toJson(),
          'page': 6,
        })!,
      );
      expect(same.id, mark.id);
      store.addBookmark('doc', 'revision', location: second);
      store.renameBookmark('doc', 'revision', mark.id, '  引子\n与回忆  ');
      expect(store.bookmarksFor('doc', 'revision').first.title, '引子 与回忆');
      expect(
        store.bookmarksFor('doc', 'revision').first.createdAt,
        mark.createdAt,
      );
      expect(
        () => store.bookmarksFor('doc', 'revision').clear(),
        throwsUnsupportedError,
      );
      store.removeBookmark('doc', 'other-revision', mark.id);
      expect(store.bookmarksFor('doc', 'revision').length, 2);
      store.removeBookmark('doc', 'revision', mark.id);
      expect(store.bookmarksFor('doc', 'revision').single.location, second);
    },
  );

  test('corrupt snapshots and individual records do not block valid books', () {
    final store = EpubReaderStateStore();
    store.saveLocation('valid', 'revision', first);
    final mark = store.addBookmark('valid', 'revision', location: first);
    final snapshot = store.toJson();
    final valid = (snapshot['documents'] as List).single as Map;
    final damaged = {
      ...snapshot,
      'documents': [
        null,
        {'documentId': 3, 'fingerprint': []},
        {
          ...valid,
          'bookmarks': [
            null,
            {'id': 4, 'location': []},
            mark.toJson(),
            mark.toJson(),
          ],
        },
        // A duplicate corrupt record must not clobber its valid predecessor.
        {'documentId': 'valid', 'fingerprint': 'revision', 'location': false},
      ],
    };
    final restored = EpubReaderStateStore(json: damaged);
    expect(restored.locationFor('valid', 'revision'), first);
    expect(restored.bookmarksFor('valid', 'revision').length, 1);
    restored.restore({
      'version': 99,
      'settings': {'fontSize': 40},
    });
    expect(restored.settings, const EpubReaderSettings());
    expect(restored.locationFor('valid', 'revision'), isNull);
    for (final value in [null, false, [], 'invalid']) {
      expect(() => restored.restore(value), returnsNormally);
    }
  });

  test('paths cannot escape the publication; damaged CFI uses safe href', () {
    for (final href in [
      '../outside.xhtml',
      'OPS/../../outside.xhtml',
      'https://example.com/book',
      '//example.com/book',
      '/etc/passwd',
      'file:///etc/passwd',
      'OPS\\chapter.xhtml',
      'chapter.xhtml?remote=true',
      'chapter\u0000.xhtml',
    ]) {
      expect(
        EpubReaderLocation.tryFromJson({...first.toJson(), 'href': href}),
        isNull,
        reason: href,
      );
    }
    final fallback = EpubReaderLocation.tryFromJson({
      ...first.toJson(),
      'cfi': 'javascript:alert(1)',
      'href': 'OPS/100%真实.xhtml#heading',
      'page': 100,
      'pageCount': 2,
    })!;
    expect(fallback.cfi, isNull);
    expect(fallback.displayTarget, 'OPS/100%真实.xhtml#heading');
    expect(fallback.page, 2);
    expect(
      EpubReaderLocation.tryFromJson({...first.toJson(), 'spineIndex': -1}),
      isNull,
    );
  });

  test(
    'failed atomic persistence keeps previous settings, progress and marks',
    () {
      var fail = false;
      final store = EpubReaderStateStore(
        onPersist: (_) {
          if (fail) throw const FileSystemException('simulated disk failure');
        },
      );
      store.saveLocation('doc', 'revision', first);
      final mark = store.addBookmark('doc', 'revision', location: first);
      final before = jsonEncode(store.toJson());
      fail = true;
      for (final operation in <void Function()>[
        () => store.saveSettings(store.settings.copyWith(fontSize: 28)),
        () => store.saveLocation('doc', 'revision', second),
        () => store.removeBookmark('doc', 'revision', mark.id),
        () => store.renameBookmark('doc', 'revision', mark.id, '改名'),
        () => store.addBookmark('doc', 'revision', location: second),
      ]) {
        expect(operation, throwsA(isA<FileSystemException>()));
        expect(jsonEncode(store.toJson()), before);
      }
    },
  );

  test('synchronous snapshots cannot overtake newer progress or settings', () {
    final snapshots = <Map<String, Object?>>[];
    final store = EpubReaderStateStore(onPersist: snapshots.add);
    store.saveLocation('doc', 'revision', first);
    store.saveSettings(store.settings.copyWith(theme: 'dark'));
    store.saveLocation('doc', 'revision', second);
    final bookmark = store.addBookmark('doc', 'revision', location: second);
    final restored = EpubReaderStateStore(json: snapshots.last);
    expect(restored.settings.theme, 'dark');
    expect(restored.locationFor('doc', 'revision'), second);
    expect(restored.bookmarksFor('doc', 'revision').single.id, bookmark.id);
    // Snapshots received by a persistence owner do not refer to mutable state.
    expect(EpubReaderStateStore(json: snapshots.first).settings.theme, 'paper');
    expect(
      EpubReaderStateStore(
        json: snapshots.first,
      ).locationFor('doc', 'revision'),
      first,
    );
    final count = snapshots.length;
    store.saveLocation('doc', 'revision', second);
    store.saveSettings(store.settings);
    expect(snapshots.length, count);
  });

  test(
    'bounded history evicts old positions while retaining user bookmarks',
    () {
      final store = EpubReaderStateStore();
      final mark = store.addBookmark('bookmarked', 'revision', location: first);
      for (
        var index = 0;
        index < EpubReaderStateStore.maximumDocuments;
        index++
      ) {
        store.saveLocation('doc-$index', 'revision', first);
      }
      expect(store.bookmarksFor('bookmarked', 'revision').single.id, mark.id);
      expect(store.locationFor('doc-0', 'revision'), isNull);
      expect(store.locationFor('doc-1', 'revision'), first);
      expect(
        (store.toJson()['documents'] as List).length,
        EpubReaderStateStore.maximumDocuments,
      );
    },
  );

  test(
    'bookmark bounds reject additional writes instead of dropping old marks',
    () {
      final store = EpubReaderStateStore();
      for (
        var index = 0;
        index < EpubReaderStateStore.maximumBookmarksPerDocument;
        index++
      ) {
        store.addBookmark(
          'doc',
          'revision',
          location: EpubReaderLocation(
            cfi: 'epubcfi(/6/2!/4/2/1:$index)',
            href: 'OPS/chapter.xhtml',
            spineIndex: 0,
          ),
        );
      }
      final firstId = store.bookmarksFor('doc', 'revision').first.id;
      expect(
        () => store.addBookmark('doc', 'revision', location: second),
        throwsStateError,
      );
      expect(store.bookmarksFor('doc', 'revision').first.id, firstId);
      expect(
        store.bookmarksFor('doc', 'revision').length,
        EpubReaderStateStore.maximumBookmarksPerDocument,
      );
    },
  );
}
