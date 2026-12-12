import 'package:comicnotes/features/discovery/discovery_store.dart';
import 'package:comicnotes/features/privacy/privacy_space_controller.dart';
import 'package:comicnotes/features/privacy/private_library_store.dart';
import 'package:comicnotes/features/search/global_search_page.dart';
import 'package:comicnotes/features/search/library_search.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

LibraryEntry _entry(String id, String title) => LibraryEntry(
  series: Series(id: SeriesId(id), title: title),
  publication: Publication(
    id: PublicationId('publication-$id'),
    seriesId: SeriesId(id),
    title: '第一卷',
  ),
  document: Document(
    id: DocumentId(id),
    format: DocumentFormat.cbz,
    originalFilename: '$id.cbz',
    pageCount: 1,
  ),
);

void main() {
  test('narrowing rechecks details and keeps note sources title-only', () {
    final entries = {
      for (final item in [
        _entry('a', 'Rain'),
        _entry('b', 'Rain story'),
        _entry('c', 'Other'),
      ])
        item.document.id: item,
    };
    const tags = {
      'a': {'Rain story'},
      'c': {'rain story 2'},
    };
    final search = LibrarySearch(entries, tagsBySeries: tags);
    LibraryMatches all(String q) =>
        search.match(q, books: true, noteSources: true);
    String? detailForA(LibraryMatches result) => result.books
        .singleWhere((hit) => hit.entry.document.id == const DocumentId('a'))
        .detail;
    expect(detailForA(all('rain')), isNull);
    final longer = all(' Rain STOry ');
    expect(detailForA(longer), 'Rain story');
    expect(longer.noteSources, {const DocumentId('b')});
    expect(identical(all('rain story').books, longer.books), isTrue);
    expect(
      search.match('rain story 2', books: false, noteSources: true).noteSources,
      isEmpty,
    );
    expect(
      all('rain story 2').books.single.entry.document.id,
      const DocumentId('c'),
    );
    for (final text in [
      'rain',
      'b.cbz',
      '',
      '卷',
      '第一卷',
      'c',
      'C.CBZ',
      'Other',
      'unknown',
    ]) {
      final matches = all(text);
      expect(
        matches.books.map((hit) => hit.entry),
        searchLibraryEntries(entries.values, text, tagsBySeries: tags),
      );
      expect(
        matches.noteSources,
        LibrarySearch(
          entries,
        ).match(text, books: false, noteSources: true).noteSources,
      );
    }
  });

  for (final split in [false, true]) {
    testWidgets(
      'search reads committed tags on demand, split database = $split',
      (tester) async {
        final db = sqlite3.openInMemory();
        final catalog = _Catalog(db)..add(_entry('a', 'North'));
        addTearDown(catalog.close);
        final tagDb = split ? sqlite3.openInMemory() : db;
        if (split) {
          final tagCatalog = SqliteLibraryCatalog(tagDb)
            ..add(_entry('a', 'North'));
          addTearDown(tagCatalog.close);
        }
        final metadata = _Tags(tagDb);
        tagDb.execute(
          'INSERT INTO series_metadata(series_id,data,updated_at) VALUES (?,?,?)',
          ['a', '{"tags":["Forest"]}', '2026-12-13T00:00:00Z'],
        );
        final hidden = PrivateLibraryStore()
          ..saveCredentials(
            pinVerifier: 'pbkdf2-sha256-v1:${'0' * 32}:${'1' * 64}',
            recoveryVerifier: 'pbkdf2-sha256-v1:${'2' * 32}:${'3' * 64}',
          );
        addTearDown(hidden.dispose);
        final privacy = PrivacySpaceController(store: hidden);
        addTearDown(privacy.dispose);
        final notes = _Notes();
        final controller = GlobalSearchController();
        addTearDown(controller.dispose);
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: GlobalSearchPage(
                catalog: catalog,
                store: notes,
                controller: controller,
                metadata: metadata,
                privacy: privacy,
                onOpenBook: (_) async {},
                onOpenNote: (_) async {},
              ),
            ),
          ),
        );
        expect((catalog.reads, metadata.reads), (0, 0));
        Future<void> type(String query) async {
          controller.field.text = query;
          await tester.pump(const Duration(milliseconds: 200));
          await tester.pumpAndSettle();
        }

        controller.setScope(GlobalSearchScope.notes);
        await type('for');
        expect((catalog.reads, metadata.reads), (1, 0));
        controller.setScope(GlobalSearchScope.library);
        await type('fores');
        expect(find.textContaining('North'), findsOneWidget);
        expect((catalog.reads, metadata.reads), (1, 1));

        void changeTag() => tagDb.execute(
          'UPDATE series_metadata SET data=? WHERE series_id=?',
          ['{"tags":["River"]}', 'a'],
        );
        tagDb.execute('BEGIN');
        changeTag();
        await type('forest');
        expect(find.textContaining('North'), findsOneWidget);
        expect(metadata.reads, 1);
        tagDb.execute('ROLLBACK');
        await tester.pumpAndSettle();
        expect(find.textContaining('North'), findsOneWidget);
        changeTag();
        await tester.pumpAndSettle();
        expect(find.textContaining('North'), findsNothing);
        await type('river');
        expect(find.textContaining('North'), findsOneWidget);
        expect(
          catalog.reads,
          1,
          reason: 'tag changes keep the catalog projection',
        );
        catalog.add(_entry('b', 'Riverbank'));
        await tester.pumpAndSettle();
        expect(find.textContaining('Riverbank'), findsOneWidget);
        expect(catalog.reads, 2);
        hidden.setHidden(const SeriesId('a'), true);
        await tester.pumpAndSettle();
        expect(find.textContaining('North'), findsNothing);
        expect(metadata.requested, {'b'});
        hidden.setHidden(const SeriesId('a'), false);
        await tester.pumpAndSettle();
        expect(find.textContaining('North'), findsOneWidget);
        controller.setScope(GlobalSearchScope.notes);
        await tester.pumpAndSettle();
        final queries = notes.queries;
        changeTag();
        await tester.pumpAndSettle();
        expect(
          notes.queries,
          queries,
          reason: 'Note-only searches ignore tag changes',
        );
        await tester.pumpWidget(const SizedBox.shrink());
        changeTag();
        await tester.pump();
        expect(tester.takeException(), isNull);
      },
    );
  }
}

class _Catalog extends SqliteLibraryCatalog {
  _Catalog(super.database);
  int reads = 0;

  @override
  List<LibraryEntry> get summaryEntries {
    reads++;
    return super.summaryEntries;
  }
}

class _Tags extends DiscoveryStore {
  _Tags(super.db);
  int reads = 0;
  Set<String> requested = {};
  @override
  Map<String, Set<String>> tagsForSeries(Iterable<String> seriesIds) {
    reads++;
    requested = seriesIds.toSet();
    return super.tagsForSeries(requested);
  }
}

class _Notes extends MemoryAnnotationStore {
  int queries = 0;

  @override
  int count(AnnotationQuery query) {
    queries++;
    return super.count(query);
  }
}
