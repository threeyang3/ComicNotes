import 'dart:io';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

const _series = SeriesId('work');

Future<void> _flush() => Future<void>.delayed(Duration.zero);

(int, int, int) _revisions(LibraryBrowseObserver observer) => (
  observer.entriesRevision,
  observer.metadataRevision,
  observer.wantToReadRevision,
);

void _addBook(SqliteLibraryCatalog catalog) {
  catalog.add(
    LibraryEntry(
      series: Series(id: _series, title: 'Original'),
      publication: Publication(
        id: const PublicationId('volume'),
        seriesId: _series,
        title: 'Volume',
      ),
      document: Document(
        id: const DocumentId('book'),
        format: DocumentFormat.cbz,
        pageCount: 10,
      ),
    ),
  );
}

void main() {
  test(
    'invalidates every live observer of only the owner connection',
    () async {
      final db = sqlite3.openInMemory();
      addTearDown(db.dispose);
      final other = sqlite3.openInMemory();
      addTearDown(other.dispose);
      final events = <String>[];
      LibraryBrowseObserver listen(Database db, String name) {
        final observer = LibraryBrowseObserver(db, () => events.add(name));
        addTearDown(observer.dispose);
        return observer;
      }

      final first = listen(db, 'first');
      final second = listen(db, 'second');
      final detached = listen(db, 'disposed');
      final unrelated = listen(other, 'unrelated');
      LibraryBrowseObserver.notifyExternalImport(db);
      expect(_revisions(first), (1, 1, 1));
      expect(_revisions(second), (1, 1, 1));
      expect(events, isEmpty);
      detached.dispose();
      LibraryBrowseObserver.notifyExternalImport(db);
      await _flush();
      expect(events, unorderedEquals(['first', 'second']));
      expect(_revisions(first), (2, 2, 2));
      expect(_revisions(second), (2, 2, 2));
      expect(_revisions(detached), (1, 1, 1));
      expect(_revisions(unrelated), (0, 0, 0));
      first.dispose();
      second.dispose();
      LibraryBrowseObserver.notifyExternalImport(db);
      final next = listen(db, 'next');
      LibraryBrowseObserver.notifyExternalImport(db);
      await _flush();
      expect(events, hasLength(3));
      expect(events.last, 'next');
      expect(_revisions(next), (1, 1, 1));
    },
  );

  test(
    'a separate WAL writer refreshes series and shelf projections',
    () async {
      final dir = Directory.systemTemp.createTempSync('browse-import-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final db = sqlite3.open('${dir.path}/library.sqlite');
      db.execute('PRAGMA journal_mode=WAL');
      final owner = SqliteLibraryCatalog(db);
      addTearDown(owner.close);
      final peer = sqlite3.open(owner.librarySyncFile!);
      final writer = SqliteLibraryCatalog(peer);
      addTearDown(writer.close);
      final initialTitles = <String?>[];
      final waiting = owner.observeSeriesChanges(_series, () {
        initialTitles.add(owner.findSeries(_series)?.title);
      });
      addTearDown(waiting.dispose);
      _addBook(writer);
      await _flush();
      expect(initialTitles, isEmpty);
      LibraryBrowseObserver.notifyExternalImport(db);
      await _flush();
      expect(initialTitles, ['Original']);
      expect(_revisions(waiting), (1, 1, 1));
      waiting.dispose();

      final titles = <String>[];
      final series = owner.observeSeriesChanges(_series, () {
        expect(db.autocommit, isTrue);
        titles.add(owner.findSeries(_series)!.title);
      });
      addTearDown(series.dispose);
      var changes = 0;
      final browse = owner.observeBrowseChanges(() => changes++);
      addTearDown(browse.dispose);
      final initial = series.shelvesRevision;
      writer.commitOrganizationChanges(() {
        peer.execute("UPDATE series SET title='From peer'");
        writer.saveShelf(
          Shelf(id: const ShelfId('shelf'), title: 'Favorites'),
          initialSeries: _series,
        );
      });
      await _flush();
      expect(changes, 0);
      expect(titles, isEmpty);
      LibraryBrowseObserver.notifyExternalImport(db);
      expect(series.entriesRevision, 1);
      expect(series.shelvesRevision, isNull);
      await _flush();
      expect(titles, ['From peer']);
      expect(changes, 1);
      expect(series.entriesRevision, 1);
      final refreshed = series.shelvesRevision;
      expect(refreshed, isNot(initial));
      expect(
        refreshed,
        db
            .select('SELECT revision FROM shelf_browse_revision')
            .single['revision'],
      );

      // Even if the import only changes membership, invalidate both caches.
      peer.execute("UPDATE documents SET title='New title'");
      LibraryBrowseObserver.notifyExternalImport(db);
      await _flush();
      expect(series.entriesRevision, 2);
      expect(series.shelvesRevision, isNot(refreshed));
      expect(changes, 2);
      db.execute("UPDATE series SET title='Local'");
      await _flush();
      expect(titles, ['From peer', 'From peer', 'Local']);
      expect(series.entriesRevision, 3);
      expect(changes, 3);
    },
  );

  for (final finish in ['COMMIT', 'ROLLBACK']) {
    test(
      'an external wake waits for the owner transaction to $finish',
      () async {
        final db = sqlite3.openInMemory();
        final owner = SqliteLibraryCatalog(db);
        addTearDown(owner.close);
        _addBook(owner);
        final titles = <String>[];
        final observer = owner.observeSeriesChanges(_series, () {
          expect(db.autocommit, isTrue);
          titles.add(owner.findSeries(_series)!.title);
        });
        addTearDown(observer.dispose);
        db.execute("BEGIN; UPDATE series SET title='Edited'");
        LibraryBrowseObserver.notifyExternalImport(db);
        await _flush();
        expect(titles, isEmpty);
        expect(observer.transactionActive, isTrue);
        db.execute(finish);
        await _flush();
        expect(titles, [finish == 'ROLLBACK' ? 'Original' : 'Edited']);
        expect(_revisions(observer), (1, 1, 1));
        expect(observer.shelvesRevision, isNotNull);
      },
    );
  }
}
