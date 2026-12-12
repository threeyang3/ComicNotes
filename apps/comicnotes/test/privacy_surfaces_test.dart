import 'package:comicnotes/features/privacy/privacy_space_controller.dart';
import 'package:comicnotes/features/privacy/private_library_store.dart';
import 'package:comicnotes/features/reading_stats/reading_statistics_store.dart';
import 'package:comicnotes/features/search/global_search_page.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

const _privateSeries = SeriesId('private-series');
const _publicSeries = SeriesId('public-series');
const _privateDocument = DocumentId('private-document');
const _privatePublication = PublicationId('private-publication');

PrivateLibraryStore _privacyStore() {
  final store = PrivateLibraryStore()
    ..saveCredentials(
      pinVerifier: 'pbkdf2-sha256-v1:${'0' * 32}:${'1' * 64}',
      recoveryVerifier: 'pbkdf2-sha256-v1:${'2' * 32}:${'3' * 64}',
    );
  addTearDown(store.dispose);
  return store;
}

Annotation _note(
  String id, {
  required int minute,
  Object document = 'detached-document',
  Object? publication,
  SeriesId? sourceSeries,
  bool deleted = false,
}) => Annotation(
  id: id,
  documentId: document,
  publicationId: publication,
  pageId: 'page-$id',
  kind: AnnotationKind.pageNote,
  title: '相同搜索词 $id',
  body: '',
  tags: ['tag-$id'],
  source: sourceSeries == null
      ? null
      : AnnotationSourceSnapshot(
          seriesId: sourceSeries,
          seriesTitle: '笔记来源',
          publicationTitle: '第一卷',
        ),
  createdAt: DateTime.utc(2026, 11, 22, 0, minute),
  updatedAt: DateTime.utc(2026, 11, 22, 0, minute),
  deletedAt: deleted ? DateTime.utc(2026, 11, 23) : null,
);

void main() {
  for (final persistent in [false, true]) {
    final backend = persistent ? 'SQLite' : 'memory';
    test(
      'hidden annotation identities are excluded before paging in $backend',
      () {
        final db = persistent ? sqlite3.openInMemory() : null;
        if (db != null) addTearDown(db.dispose);
        final store = db == null
            ? MemoryAnnotationStore()
            : SqliteAnnotationStore(db);
        store.saveAll([
          _note('public-a', minute: 1),
          _note('public-b', minute: 2),
          _note('private-doc', minute: 3, document: _privateDocument),
          _note('private-vol', minute: 4, publication: _privatePublication),
          _note('private-source', minute: 5, sourceSeries: _privateSeries),
          _note(
            'private-trash',
            minute: 6,
            sourceSeries: _privateSeries,
            deleted: true,
          ),
        ]);
        final visibility = AnnotationVisibility(
          hiddenSeries: {_privateSeries},
          hiddenDocuments: {_privateDocument},
          hiddenPublications: {_privatePublication},
        );
        AnnotationQuery page(int offset) => AnnotationQuery(
          visibility: visibility,
          text: '相同搜索词',
          deletion: AnnotationDeletion.all,
          limit: 1,
          offset: offset,
        );
        expect(store.count(page(0)), 2);
        expect(store.query(page(0)).single.id.value, 'public-b');
        expect(store.queryIds(page(1)).single.value, 'public-a');
        expect(store.recentTags(visibility: visibility), [
          'tag-public-b',
          'tag-public-a',
        ]);
        expect(
          store.count(AnnotationQuery(deletion: AnnotationDeletion.all)),
          6,
        );
      },
    );

    test('private sessions are excluded from every aggregate in $backend', () {
      final db = persistent ? sqlite3.openInMemory() : null;
      if (db != null) {
        migrateComicNotesDatabase(db);
        addTearDown(db.dispose);
      }
      final store = ReadingStatisticsStore(db);
      addTearDown(store.dispose);
      final now = DateTime(2026, 11, 22, 12);
      void record(SeriesId series, int elapsed) {
        store.save(
          ReadingTimeSession(
            id: series.value,
            localDay: readingLocalDay(now),
            target: ReadingActivityTarget(
              seriesId: series.value,
              documentId: 'doc-${series.value}',
              publicationId: 'vol-${series.value}',
              seriesTitle: series.value,
              documentTitle: '第一卷',
            ),
            startedAt: now,
            updatedAt: now.add(Duration(milliseconds: elapsed)),
            elapsedMilliseconds: elapsed,
          ),
        );
      }

      record(_privateSeries, 60000);
      record(_publicSeries, 1000);
      final visibility = ReadingStatisticsVisibility(
        excludedSeries: {_privateSeries},
      );
      expect(store.summary(now: now, visibility: visibility).total, 1000);
      expect(store.summary(now: now).total, 61000);
      expect(
        store.seriesTotals(visibility: visibility, limit: 1).single.seriesId,
        _publicSeries.value,
      );
      expect(
        store
            .buckets(ReadingStatisticsPeriod.day, now, visibility: visibility)
            .single
            .milliseconds,
        1000,
      );
      expect(
        store
            .dailyBuckets(2026, visibility: visibility)
            .firstWhere((bucket) => bucket.key == readingLocalDay(now))
            .milliseconds,
        1000,
      );
      expect(
        store.volumesForDay(now, visibility: visibility).single.seriesId,
        _publicSeries.value,
      );
    });
  }

  testWidgets(
    'new search waits for committed visibility before exposing notes',
    (tester) async {
      final db = sqlite3.openInMemory();
      final catalog = SqliteLibraryCatalog(db);
      addTearDown(catalog.close);
      final store = _privacyStore()..setHidden(_privateSeries, true);
      final privacy = PrivacySpaceController(store: store);
      addTearDown(privacy.dispose);
      final search = GlobalSearchController()..field.text = '相同搜索词';
      addTearDown(search.dispose);
      final notes = MemoryAnnotationStore([
        _note('hidden', minute: 2, sourceSeries: _privateSeries),
        _note('public', minute: 1, sourceSeries: _publicSeries),
      ]);
      Widget app(LibraryCatalog current, PrivacySpaceController? protection) =>
          MaterialApp(
            home: Scaffold(
              body: GlobalSearchPage(
                catalog: current,
                controller: search,
                store: notes,
                privacy: protection,
                onOpenBook: (_) async {},
                onOpenNote: (_) async {},
              ),
            ),
          );
      final hidden = find.byKey(const ValueKey('search-note-hidden'));
      final visible = find.byKey(const ValueKey('search-note-public'));
      for (final replace in [false, true]) {
        if (replace) {
          await tester.pumpWidget(app(MemoryLibraryCatalog(), null));
          await tester.pumpAndSettle();
          expect(hidden, findsOneWidget);
        }
        db.execute('BEGIN');
        await tester.pumpWidget(app(catalog, privacy));
        await tester.pump();
        expect(hidden, findsNothing);
        db.execute('ROLLBACK');
        await tester.pumpAndSettle();
        expect(hidden, findsNothing);
        expect(visible, findsOneWidget);
      }
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'an alias-only sync hides a peer note in open search only after commit',
    (tester) async {
      LibraryEntry book(
        SeriesId series,
        PublicationId volume,
        DocumentId doc,
      ) => LibraryEntry(
        series: Series(id: series, title: '作品'),
        publication: Publication(id: volume, seriesId: series, title: '第一卷'),
        document: Document(
          id: doc,
          format: DocumentFormat.cbz,
          pageCount: 1,
          fingerprint: 'a' * 64,
        ),
      );
      final db = sqlite3.openInMemory();
      final catalog = SqliteLibraryCatalog(db)
        ..add(book(_privateSeries, _privatePublication, _privateDocument));
      addTearDown(catalog.close);
      final peer = book(
        const SeriesId('peer-series'),
        const PublicationId('peer-publication'),
        const DocumentId('peer-document'),
      );
      final store = _privacyStore()..setHidden(_privateSeries, true);
      final privacy = PrivacySpaceController(store: store);
      addTearDown(privacy.dispose);
      final search = GlobalSearchController()..field.text = '相同搜索词';
      addTearDown(search.dispose);
      final notes = MemoryAnnotationStore([
        _note(
          'peer',
          minute: 2,
          document: peer.document.id,
          publication: peer.publication.id,
          sourceSeries: peer.series.id,
        ),
        _note('public', minute: 1, sourceSeries: _publicSeries),
      ]);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: GlobalSearchPage(
              catalog: catalog,
              controller: search,
              store: notes,
              privacy: privacy,
              onOpenBook: (_) async {},
              onOpenNote: (_) async {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final peerNote = find.byKey(const ValueKey('search-note-peer'));
      expect(peerNote, findsOneWidget);
      // A verified match adds only the alias. No new work or volume is added.
      for (final commit in [false, true]) {
        db.execute('BEGIN');
        expect(catalog.mergeLibraryEntries([peer]), 1);
        expect(catalog.lookupDocumentAlias(peer.document.id), _privateDocument);
        await tester.pumpAndSettle();
        expect(peerNote, findsOneWidget);
        db.execute(commit ? 'COMMIT' : 'ROLLBACK');
        await tester.pumpAndSettle();
        expect(peerNote, commit ? findsNothing : findsOneWidget);
        expect(
          find.byKey(const ValueKey('search-note-public')),
          findsOneWidget,
        );
      }
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('hiding a work removes open search rows and detached notes', (
    tester,
  ) async {
    final store = _privacyStore();
    final privacy = PrivacySpaceController(store: store);
    addTearDown(privacy.dispose);
    final search = GlobalSearchController()..field.text = '相同搜索词';
    addTearDown(search.dispose);
    final catalog = MemoryLibraryCatalog([
      LibraryEntry(
        series: Series(id: _privateSeries, title: '相同搜索词 私密作品'),
        publication: Publication(
          id: _privatePublication,
          seriesId: _privateSeries,
          title: '第一卷',
        ),
        document: Document(
          id: _privateDocument,
          format: DocumentFormat.cbz,
          title: 'private-file.cbz',
          pageCount: 1,
        ),
      ),
    ]);
    final notes = MemoryAnnotationStore([
      _note('private-source', minute: 2, sourceSeries: _privateSeries),
      _note('public', minute: 1, sourceSeries: _publicSeries),
    ]);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: GlobalSearchPage(
            catalog: catalog,
            store: notes,
            controller: search,
            privacy: privacy,
            onOpenBook: (_) async {},
            onOpenNote: (_) async {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('search-book-private-document')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('search-note-private-source')),
      findsOneWidget,
    );
    store.setHidden(_privateSeries, true);
    expect(privacy.unlocked, isFalse);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('search-book-private-document')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('search-note-private-source')),
      findsNothing,
    );
    expect(find.byKey(const ValueKey('search-note-public')), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
