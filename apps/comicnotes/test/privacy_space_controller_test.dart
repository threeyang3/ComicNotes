import 'dart:io';

import 'package:comicnotes/features/backup/library_backup.dart';
import 'package:comicnotes/features/privacy/privacy_space_controller.dart';
import 'package:comicnotes/features/privacy/private_library_store.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

void main() {
  const series = SeriesId('hidden-series');
  const public = SeriesId('public-series');

  test(
    'PIN and recovery protect readers without changing series visibility',
    () async {
      final store = PrivateLibraryStore();
      addTearDown(store.dispose);
      final privacy = PrivacySpaceController(store: store);
      addTearDown(privacy.dispose);
      final recovery = createPrivacyRecoveryCode();
      expect(privacy.canOpen(public), isTrue);
      expect(() => privacy.setHidden(series, true), throwsStateError);
      expect(await privacy.setup('617202', recovery), isTrue);
      privacy.setHidden(series, true);
      expect(privacy.isPrivate(series), isTrue);
      expect(privacy.canOpen(series), isTrue);
      privacy.lock();
      expect(privacy.canOpen(series), isFalse);
      expect(privacy.canOpen(public), isTrue);
      expect(await privacy.unlock('123456'), isFalse);

      final opening = privacy.unlock('617202');
      privacy.lock();
      expect(await opening, isFalse);
      expect(privacy.unlocked, isFalse);

      final otherStore = PrivateLibraryStore()..merge(store);
      addTearDown(otherStore.dispose);
      final other = PrivacySpaceController(store: otherStore);
      addTearDown(other.dispose);
      expect(other.isPrivate(series), isTrue);
      expect(other.canOpen(series), isFalse);
      expect(await other.unlock('617202'), isTrue);
      expect(await privacy.recover(recovery.toLowerCase(), '761815'), isTrue);
      expect(privacy.isPrivate(series), isTrue);
      otherStore.merge(store);
      expect(other.unlocked, isFalse);
      expect(await other.unlock('617202'), isFalse);
      expect(await other.unlock('761815'), isTrue);
      other.setHidden(series, false);
      expect(other.isPrivate(series), isFalse);
      store.merge(otherStore);
      expect(privacy.isPrivate(series), isFalse);
    },
  );

  test('complete backups preserve newer privacy flags after restore', () async {
    final root = await Directory.systemTemp.createTemp('privacy-backup-test-');
    addTearDown(() => root.delete(recursive: true));
    final data = await Directory(p.join(root.path, 'data')).create();
    final output = await Directory(p.join(root.path, 'backup')).create();
    final db = sqlite3.open(p.join(data.path, 'comicnotes.sqlite'));
    try {
      migrateComicNotesDatabase(db);
    } finally {
      db.dispose();
    }
    final oldBackup = await LibraryBackup(data.path).create(output.path);
    final file = File(p.join(data.path, PrivateLibraryStore.fileName));
    final store = PrivateLibraryStore(file: file);
    try {
      final pin = 'pbkdf2-sha256-v1:${'a' * 32}:${'b' * 64}';
      store.saveCredentials(pinVerifier: pin, recoveryVerifier: pin);
      store.setHidden(series, true);
    } finally {
      store.dispose();
    }

    await expectLater(
      LibraryBackup(data.path).create(output.path),
      throwsStateError,
    );
    final unlocked = LibraryBackup(data.path, allowProtectedAccess: () => true);
    final newBackup = await unlocked.create(output.path);
    expect((await unlocked.inspect(newBackup))['version'], 4);
    await unlocked.prepareRestore(oldBackup);
    await unlocked.applyPendingRestore();

    final restored = PrivateLibraryStore(file: file);
    try {
      expect(restored.hiddenSeriesIds, {series});
      expect(restored.credentials, isNotNull);
    } finally {
      restored.dispose();
    }
  });

  test('vocabulary excludes hidden sources before paging', () {
    final db = sqlite3.openInMemory();
    addTearDown(db.dispose);
    final catalog = SqliteLibraryCatalog(db);
    final vocabulary = SqliteVocabularyStore(db);
    for (final id in [public, series]) {
      catalog.add(
        LibraryEntry(
          series: Series(id: id, title: id.value),
          publication: Publication(
            id: PublicationId(id.value),
            seriesId: id,
            title: 'Volume',
          ),
          document: Document(
            id: DocumentId(id.value),
            format: DocumentFormat.cbz,
            pageCount: 1,
          ),
        ),
      );
      vocabulary.add(term: id.value, documentId: id.value);
    }
    expect(
      vocabulary.list(limit: 1, excludedSeries: {series}).single.term,
      public.value,
    );
    expect(vocabulary.list(query: 'hidden', excludedSeries: {series}), isEmpty);
  });
}
