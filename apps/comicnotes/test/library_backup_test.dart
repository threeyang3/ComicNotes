import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes/features/backup/library_backup.dart';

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
  test(
    'WAL snapshot and files restore on next start; pre-restore data is retained',
    () async {
      final backup = await service.create(destination.path);
      final copied = sqlite3.open('$backup/comicnotes.sqlite');
      expect(
        copied.select('SELECT value FROM backup_probe').single['value'],
        'before',
      );
      expect(SqliteLibraryCatalog(copied).wantToReadSeriesIds, {
        const SeriesId('wanted-series'),
      });
      copied.dispose();
      await service.prepareRestore(backup);
      database.execute("UPDATE backup_probe SET value='after'");
      SqliteLibraryCatalog(
        database,
      ).setWantToRead(const SeriesId('wanted-series'), false);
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
      expect(SqliteLibraryCatalog(database).wantToReadSeriesIds, {
        const SeriesId('wanted-series'),
      });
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
    'restart finishes interrupted directory swap and keeps rollback copy',
    () async {
      final backup = await service.create(destination.path);
      await service.prepareRestore(backup);
      final request = jsonDecode(
        File('${root.path}/.manjian-restore-request.json').readAsStringSync(),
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
