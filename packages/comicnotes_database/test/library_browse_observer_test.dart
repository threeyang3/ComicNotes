import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

Future<void> _flush() => Future<void>.delayed(Duration.zero);

void main() {
  late Database db;
  setUp(() {
    db = sqlite3.openInMemory();
    addTearDown(db.dispose);
    db.execute('CREATE TABLE series (id INTEGER PRIMARY KEY, title TEXT)');
    db.execute(
      'CREATE TABLE series_metadata (id INTEGER PRIMARY KEY, data TEXT)',
    );
    db.execute('CREATE TABLE want_to_read_series (id INTEGER PRIMARY KEY)');
    db.execute(
      'CREATE TABLE comic_scan_items (id INTEGER PRIMARY KEY, data TEXT)',
    );
    db.execute("INSERT INTO series VALUES (1, '原作')");
    db.execute("INSERT INTO series_metadata VALUES (1, 'original')");
  });

  test(
    'only browse tables invalidate and a transaction notifies once',
    () async {
      var notifications = 0;
      final observer = LibraryBrowseObserver(db, () => notifications++);
      addTearDown(observer.dispose);
      expect(observer.observesDatabase(db), isTrue);

      for (var index = 0; index < 40; index++) {
        db.execute('INSERT INTO comic_scan_items VALUES (?,?)', [
          index,
          '扫描进度',
        ]);
      }
      await _flush();
      expect(notifications, 0);
      expect(observer.entriesRevision, 0);
      expect(observer.metadataRevision, 0);

      db.execute('BEGIN');
      for (var index = 0; index < 40; index++) {
        db.execute('UPDATE series_metadata SET data=? WHERE id=1', ['$index']);
      }
      db.execute("UPDATE series SET title='新版' WHERE id=1");
      db.execute('INSERT INTO want_to_read_series VALUES (1)');
      db.execute('COMMIT');
      expect(notifications, 0);
      await _flush();
      expect(notifications, 1);
      expect(observer.entriesRevision, 1);
      expect(observer.metadataRevision, 40);
      expect(observer.wantToReadRevision, 1);
    },
  );

  test(
    'an open transaction waits and rollback exposes only final values',
    () async {
      final titles = <String>[];
      final observer = LibraryBrowseObserver(db, () {
        expect(db.autocommit, isTrue);
        titles.add(
          db.select('SELECT title FROM series').single['title'] as String,
        );
      });
      addTearDown(observer.dispose);

      db.execute('BEGIN');
      db.execute("UPDATE series SET title='未提交' WHERE id=1");
      await _flush();
      expect(observer.transactionActive, isTrue);
      expect(titles, isEmpty);
      db.execute('ROLLBACK');
      await _flush();
      expect(titles, ['原作']);

      db.execute('SAVEPOINT editing');
      db.execute("UPDATE series SET title='撤销修改' WHERE id=1");
      db.execute('ROLLBACK TO editing');
      db.execute('RELEASE editing');
      await _flush();
      expect(titles.last, '原作');

      db.execute("UPDATE series SET title='已提交' WHERE id=1");
      await _flush();
      expect(titles.last, '已提交');
    },
  );

  test(
    'disposing drops pending notifications and unregisters interest',
    () async {
      var notifications = 0;
      final observer = LibraryBrowseObserver(db, () => notifications++);
      addTearDown(observer.dispose);
      db.execute("UPDATE series SET title='before dispose' WHERE id=1");
      observer.dispose();
      db.execute("UPDATE series SET title='after dispose' WHERE id=1");
      await _flush();
      expect(notifications, 0);
      expect(observer.entriesRevision, 1);
    },
  );
}
