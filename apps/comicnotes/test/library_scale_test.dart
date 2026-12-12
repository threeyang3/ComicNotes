import 'dart:collection';

import 'package:comicnotes/features/library/library_sort.dart';
import 'package:comicnotes/features/library/shelf_filter.dart';
import 'package:comicnotes/features/library/shelf_browse_snapshot.dart';
import 'package:comicnotes/features/search/library_search.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

// Keep the fixture and the production browse query in SQLite. Importing files,
// parsing archives and rendering covers are outside these measurements.
void _seed(Database db) {
  db.execute('''
    WITH RECURSIVE works(i) AS (
      VALUES(0) UNION ALL SELECT i + 1 FROM works WHERE i < 999
    )
    INSERT INTO series (id, title, author, created_at, updated_at)
    SELECT printf('%03d', i), printf('星海 Atlas %03d', i), '作者 ' || (i % 50),
           '2025-01-01T00:00:00Z', '2025-01-01T00:00:00Z' FROM works;

    WITH RECURSIVE volumes(v) AS (
      VALUES(1) UNION ALL SELECT v + 1 FROM volumes WHERE v < 10
    )
    INSERT INTO publications (id, series_id, type, title, number, sort_order)
    SELECT printf('%s-%02d', id, v), id, 'volume', '第 ' || v || ' 卷', v, v
      FROM series CROSS JOIN volumes;

    INSERT INTO documents (id, format, original_filename, page_count, created_at, updated_at)
    SELECT id, 'cbz', id || '.cbz', 120,
           datetime('2025-01-01', (series_id * 10 + number) || ' minutes') || 'Z',
           '2025-02-01T00:00:00Z' FROM publications;
    INSERT INTO publication_documents (publication_id, document_id)
    SELECT id, id FROM publications;

    -- Even-numbered works have two completed volumes and one in progress.
    INSERT INTO reading_progress (document_id, page_index, completed, updated_at)
    SELECT id, CASE WHEN number < 3 THEN 119 ELSE 42 END, number < 3,
           datetime('2025-03-01', ((999 - series_id) * 10 + number) || ' minutes') || 'Z'
      FROM publications WHERE series_id % 2 = 0 AND number <= 3;

    INSERT INTO shelves (id, title, created_at)
    VALUES ('pick', '选集', '2025-01-01T00:00:00Z');
    INSERT INTO shelf_series (shelf_id, series_id)
    SELECT 'pick', id FROM series WHERE id % 10 = 0;
  ''');
}

// One warm-up, then five samples. Only results and work counts gate CI.
T _median<T>(String label, T Function() run, {void Function()? prepare}) {
  final samples = <int>[];
  late T result;
  for (var i = 0; i <= 5; i++) {
    prepare?.call();
    final clock = Stopwatch()..start();
    result = run();
    clock.stop();
    if (i > 0) samples.add(clock.elapsedMicroseconds);
  }
  samples.sort();
  debugPrint(
    '10k library | $label | median ${samples[samples.length ~/ 2]} µs',
  );
  return result;
}

class _CountingCatalog extends SqliteLibraryCatalog {
  _CountingCatalog(super.database);

  int browseReads = 0;

  @override
  List<LibraryEntry> get summaryEntries {
    browseReads++;
    return super.summaryEntries;
  }
}

class _CountingTags extends MapView<String, Set<String>> {
  _CountingTags(super.map);

  int reads = 0;

  @override
  Set<String>? operator [](Object? key) {
    reads++;
    return super[key];
  }
}

void main() {
  const shelf = ShelfId('pick');
  late _CountingCatalog catalog;
  late List<LibraryEntry> entries;
  final tags = {
    for (var i = 0; i < 1000; i += 5) i.toString().padLeft(3, '0'): {'冒险'},
  };

  setUpAll(() {
    final db = sqlite3.openInMemory();
    catalog = _CountingCatalog(db);
    addTearDown(catalog.close);
    _seed(db);
    catalog.setShelfExclusion(shelf, const DocumentId('000-01'), true);
    catalog.setDocumentOnShelf(shelf, const DocumentId('001-01'), true);
    entries = _median('SQLite browse', () => catalog.browseEntries);
    expect(entries, hasLength(10000));
  });

  test('rebuilding a shelf 100 times reuses its committed 10k rows', () {
    final snapshot = ShelfBrowseSnapshot(catalog, onChanged: () {});
    addTearDown(snapshot.clear);
    final initial = snapshot.read();
    expect(initial, hasLength(10000));
    final before = catalog.browseReads;
    final last = _median('cached shelf x100', () {
      var result = initial;
      for (var i = 0; i < 100; i++) {
        result = snapshot.read();
      }
      return result;
    });
    expect(last, same(initial));
    expect(catalog.browseReads, before);
    snapshot.clear();
    expect(snapshot.read(), isNot(same(initial)));
    expect(catalog.browseReads, before + 1);
  });

  test('switching shelves preserves volume overrides and reading filters', () {
    final before = catalog.browseReads;
    final picked = _median('custom shelf', () {
      final selected = catalog.entriesOnShelf(shelf, candidates: entries);
      return filterLibraryEntries(selected, 'shelf:pick');
    });
    expect(catalog.browseReads, before, reason: 'Reuse the supplied rows');
    expect(picked, hasLength(1000));
    final bySeries = summarizeSeries(picked);
    expect(bySeries, hasLength(101));
    final counts = {
      for (final s in bySeries) s.series.id.value: s.documentCount,
    };
    expect(counts['000'], 9);
    expect(counts['001'], 1);

    final reading = _median(
      'tag + reading',
      () => filterLibraryEntries(
        entries,
        'tag:冒险',
        tagsBySeries: tags,
        reading: LibraryReadingFilter.reading,
      ),
    );
    expect(reading, hasLength(100));
    expect(reading.every((entry) => entry.publication.number == 3), isTrue);
    expect(filterLibraryEntries(entries, '未读'), hasLength(8500));
    expect(filterLibraryEntries(entries, '已读完'), hasLength(1000));
  });

  test(
    'switching sort orders preserves all series, volumes and last reads',
    () {
      final summaries = _median(
        'aggregate series',
        () => summarizeSeries(entries),
      );
      expect(summaries, hasLength(1000));
      expect(summaries.every((s) => s.publicationCount == 10), isTrue);
      expect(summaries.where((s) => s.lastRead != null), hasLength(500));

      // Match the library screen: sort the filtered volumes before grouping.
      for (final sort in [
        LibrarySort.title,
        LibrarySort.recentAdded,
        LibrarySort.recentRead,
      ]) {
        final sorted = _median('browse by ${sort.name}', () {
          final volumes = filterLibraryEntries(entries, '全部')
            ..sort(sort.compareEntries);
          return sort.sortSeries(summarizeSeries(volumes));
        });
        final expected = switch (sort) {
          LibrarySort.title => [for (var i = 0; i < 1000; i++) i],
          LibrarySort.recentAdded => [for (var i = 999; i >= 0; i--) i],
          LibrarySort.recentRead => [
            for (var i = 0; i < 1000; i += 2) i,
            for (var i = 999; i >= 1; i -= 2) i,
          ],
        };
        expect(sorted.map((s) => int.parse(s.series.id.value)), expected);
        expect(sorted.first.documents.first.publication.number, switch (sort) {
          LibrarySort.title => 1,
          LibrarySort.recentAdded => 10,
          LibrarySort.recentRead => 3,
        });
      }
    },
  );

  test(
    'repeat and narrower searches avoid rescanning ten thousand volumes',
    () {
      final counted = _CountingTags(tags);
      final search = LibrarySearch({
        for (final entry in entries) entry.document.id: entry,
      }, tagsBySeries: counted);
      LibraryMatches match(String query) {
        counted.reads = 0;
        return search.match(query, books: true, noteSources: true);
      }

      final broad = _median(
        'search Atlas 4',
        () => match('Atlas 4'),
        prepare: search.clear,
      );
      expect(broad.books, hasLength(1000));
      expect(broad.noteSources, hasLength(1000));
      // Only non-matching titles reach the tag fallback for this fixture.
      expect(counted.reads, 9000);
      final repeated = _median('same query x100', () {
        var last = broad;
        for (var i = 0; i < 100; i++) {
          last = search.match('  ATLAS 4 ', books: true, noteSources: true);
        }
        return last;
      }, prepare: () => counted.reads = 0);
      expect(counted.reads, 0);
      expect(repeated.books, same(broad.books));
      expect(repeated.noteSources, same(broad.noteSources));

      final narrower = _median(
        'narrow to Atlas 42',
        () => match('Atlas 42'),
        prepare: () => match('Atlas 4'),
      );
      expect(narrower.books, hasLength(100));
      expect(counted.reads, 900);
      final exact = _median(
        'narrow to Atlas 427',
        () => match('Atlas 427'),
        prepare: () => match('Atlas 42'),
      );
      expect(counted.reads, 90);
      final ids = [
        for (var i = 1; i <= 10; i++)
          DocumentId('427-${i.toString().padLeft(2, '0')}'),
      ];
      expect(exact.books.map((hit) => hit.entry.document.id), ids);
      expect(exact.noteSources, ids.toSet());
      expect(match('Atlas 4').books, hasLength(1000));
    },
  );
}
