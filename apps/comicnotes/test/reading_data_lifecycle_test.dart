import 'dart:io';

import 'package:comicnotes/features/library/library_screen.dart';
import 'package:comicnotes/features/light_novel/light_novel_store.dart';
import 'package:comicnotes/features/notes/note_attachments.dart';
import 'package:comicnotes/features/reader/epub_reader_state.dart';
import 'package:comicnotes/features/reader/reader_preferences_store.dart';
import 'package:comicnotes/features/sync/icloud_drive_sync.dart';
import 'package:comicnotes/features/sync/notes_sync_data.dart';
import 'package:comicnotes/features/sync/nutstore_sync.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  testWidgets(
    'library shares reading data with both backends and detaches it',
    (tester) async {
      final directory = Directory.systemTemp.createTempSync(
        'reading-sync-owner-',
      );
      final db = sqlite3.openInMemory();
      final catalog = SqliteLibraryCatalog(db);
      final annotations = SqliteAnnotationStore(db);
      final accounts = SqliteSourceAccountStore(db);
      final registry = SourceRegistry();
      final preferences = ReaderPreferencesStore();
      final novels = LightNovelStore();
      final notes = NotesSyncData(
        store: annotations,
        attachments: NoteAttachments('${directory.path}/attachments'),
      );
      final nutstore = NutstoreSyncController(
        settings: File('${directory.path}/nutstore-sync.json'),
        notes: notes,
        catalog: catalog,
        accounts: accounts,
        registry: registry,
      );
      final iCloud = ICloudDriveSyncController(
        settings: File('${directory.path}/icloud-sync.json'),
        notes: notes,
        catalog: catalog,
        accounts: accounts,
        registry: registry,
        nutstore: nutstore,
      );
      addTearDown(() {
        iCloud.dispose();
        nutstore.dispose();
        preferences.dispose();
        novels.dispose();
        catalog.close();
        directory.deleteSync(recursive: true);
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: CNTheme.light(),
          home: LibraryScreen(
            catalog: catalog,
            annotationStore: annotations,
            openDocument: (_) async => throw StateError('No reader requested'),
            readerPreferences: preferences,
            lightNovelStore: novels,
            nutstoreSync: nutstore,
            icloudDriveSync: iCloud,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final data = nutstore.readingData;
      expect(data, isNotNull);
      expect(iCloud.readingData, same(data));
      expect(data!.epub, same(preferences.epub));
      expect(data.lightNovels, same(novels));
      expect(nutstore.target, isNull);
      expect(iCloud.enabled, isFalse);

      var notifications = 0;
      nutstore.addListener(() => notifications++);
      novels.install();
      expect(notifications, 0);
      final fingerprint = 'epub-text-v1:${'a' * 64}';
      final bookmark = preferences.epub.addBookmark(
        'lifecycle-document',
        fingerprint,
        location: const EpubReaderLocation(
          cfi: 'epubcfi(/6/2!/4/2/1:12)',
          href: 'first.xhtml',
          spineIndex: 0,
        ),
        title: 'A reading bookmark',
      );
      expect(notifications, greaterThan(0));
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox());
      expect(nutstore.readingData, isNull);
      expect(iCloud.readingData, isNull);

      notifications = 0;
      preferences.epub.renameBookmark(
        'lifecycle-document',
        fingerprint,
        bookmark.id,
        'Changed after unmount',
      );
      expect(notifications, 0);
      expect(tester.takeException(), isNull);
    },
  );
}
