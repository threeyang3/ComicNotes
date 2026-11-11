import 'dart:io';

import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

import 'schema_test_utils.dart';

Annotation note(String id, {DateTime? deletedAt}) => Annotation(
  id: id,
  documentId: 'document',
  pageId: 'page',
  publicationId: 'publication',
  pageIndex: 2,
  kind: AnnotationKind.region,
  title: '雨夜的告别',
  body: '',
  tags: ['构图'],
  region: NormalizedRect(.1, .2, .7, .8),
  reviewStatus: AnnotationReviewStatus.organized,
  source: const AnnotationSourceSnapshot(
    seriesTitle: '原作快照',
    publicationTitle: '首卷',
    fingerprint: 'original-fingerprint',
    format: 'cbz',
  ),
  deletedAt: deletedAt,
  createdAt: DateTime.utc(2026),
  updatedAt: DateTime.utc(2026),
);

void main() {
  for (final sqlite in [false, true]) {
    group(sqlite ? 'SQLite lifecycle' : 'Memory lifecycle', () {
      late AnnotationStore store;
      Database? db;
      setUp(() {
        if (sqlite) {
          db = sqlite3.openInMemory();
          store = SqliteAnnotationStore(db!);
        } else {
          store = MemoryAnnotationStore();
        }
      });
      tearDown(() => db?.dispose());

      test(
        'trash is hidden in every normal scope, count, tag and text query',
        () {
          final recycled = note(
            'recycled',
            deletedAt: DateTime.utc(2026, 11, 3),
          );
          store.save(recycled);
          expect(store.forPage('document', 'page'), isEmpty);
          expect(store.forDocument('document'), isEmpty);
          expect(store.forPublication('publication'), isEmpty);
          expect(store.recentTags(), isEmpty);
          expect(store.query(AnnotationQuery(text: '雨夜')), isEmpty);
          expect(store.count(AnnotationQuery()), 0);
          final query = AnnotationQuery(
            deletion: AnnotationDeletion.deleted,
            reviewStatus: AnnotationReviewStatus.organized,
            text: '雨夜',
          );
          expect(store.query(query).single.toJson(), recycled.toJson());
          expect(store.count(query), 1);
          expect(
            store.query(
              AnnotationQuery(
                deletion: AnnotationDeletion.all,
                reviewStatus: AnnotationReviewStatus.inbox,
              ),
            ),
            isEmpty,
          );
        },
      );

      test('title search and manual review filter precede pagination', () {
        store.saveAll([
          note('organized'),
          Annotation.fromJson({
            ...note('inbox').toJson(),
            'reviewStatus': 'inbox',
          }),
        ]);
        final query = AnnotationQuery(
          text: '雨夜',
          reviewStatus: AnnotationReviewStatus.organized,
          limit: 1,
        );
        expect(store.query(query).single.id.value, 'organized');
        expect(store.count(query), 1);
        expect(store.count(AnnotationQuery(text: '原作快照')), 2);
        expect(store.count(AnnotationQuery(text: '首卷')), 2);
      });

      test('lazy physical deletion failure leaves every record intact', () {
        store.saveAll([note('a'), note('b')]);
        Iterable<Object> failing() sync* {
          yield 'a';
          throw StateError('selection failed');
        }

        expect(() => store.deleteAll(failing()), throwsStateError);
        expect(store.count(AnnotationQuery()), 2);
        expect(store.recentTags(), ['构图']);
      });

      test(
        'source directory selects exactly one representative per document including trash',
        () {
          Annotation candidate(
            String id,
            String document,
            int updated, {
            bool source = false,
            String? seriesId,
            bool deleted = false,
            int microseconds = 0,
          }) => Annotation.fromJson({
            ...note(id).toJson(),
            'documentId': document,
            'source': source
                ? {
                    ...note(id).source!.toJson(),
                    if (seriesId != null) 'seriesId': seriesId,
                  }
                : null,
            'deletedAt': deleted
                ? DateTime.utc(2026, 11, 3).toIso8601String()
                : null,
            'updatedAt': DateTime.utc(
              2026,
              11,
              2,
              updated,
              0,
              0,
              0,
              microseconds,
            ).toIso8601String(),
          });
          store.saveAll([
            candidate('a-new-without-source', 'doc-a', 10),
            candidate(
              'a-older-source',
              'doc-a',
              1,
              source: true,
              deleted: true,
            ),
            candidate('a-latest-source', 'doc-a', 2, source: true),
            candidate('b-active', 'doc-b', 4),
            candidate('b-trashed', 'doc-b', 5, deleted: true),
            candidate('c-z', 'doc-c', 6, source: true),
            candidate('c-a', 'doc-c', 6, source: true),
            candidate('d-older', 'doc-d', 7, source: true),
            candidate('d-newer', 'doc-d', 7, source: true, microseconds: 1),
            candidate('e-newer-legacy', 'doc-e', 9, source: true),
            candidate(
              'e-stable-series',
              'doc-e',
              8,
              source: true,
              seriesId: 'work-e',
            ),
          ]);

          final directory = store.sourceRepresentatives();
          expect(directory.map((n) => n.documentId.value), [
            'doc-a',
            'doc-b',
            'doc-c',
            'doc-d',
            'doc-e',
          ]);
          expect(directory.map((n) => n.id.value), [
            'a-latest-source',
            'b-trashed',
            'c-a',
            'd-newer',
            'e-stable-series',
          ]);
          expect(directory[1].deletedAt, isNotNull);
          expect(directory.first.source, isNotNull);
          expect(directory.last.source!.seriesId!.value, 'work-e');
          expect(
            store.count(AnnotationQuery(deletion: AnnotationDeletion.all)),
            11,
          );
        },
      );
    });
  }

  test(
    'v12 migration keeps original note content and defaults lifecycle fields',
    () {
      final db = sqlite3.openInMemory();
      addTearDown(db.dispose);
      final initial = SqliteAnnotationStore(db);
      final original = note('old');
      initial.save(original);
      db.execute('DROP INDEX annotations_lifecycle');
      for (final column in [
        'title',
        'review_status',
        'deleted_at',
        'source_json',
      ]) {
        db.execute('ALTER TABLE annotations DROP COLUMN $column');
      }
      db.execute('DROP TABLE download_queue_items');
      db.execute('DROP TABLE comic_scan_reports');
      dropCompanionSchema(db);
      db.execute('PRAGMA user_version = 12');

      final migrated = SqliteAnnotationStore(db).forDocument('document').single;
      expect(db.userVersion, comicNotesSchemaVersion);
      expect(migrated.toJson(), {
        ...original.toJson(),
        'title': '',
        'reviewStatus': 'inbox',
        'deletedAt': null,
        'source': null,
      });
      expect(db.select('PRAGMA foreign_key_check'), isEmpty);
    },
  );

  test('trash and its full immutable source survive a database restart', () {
    final temp = Directory.systemTemp.createTempSync('notes-restart-');
    addTearDown(() => temp.deleteSync(recursive: true));
    final path = '${temp.path}/notes.sqlite';
    final original = note('recycled', deletedAt: DateTime.utc(2026, 11, 3));
    var db = sqlite3.open(path);
    SqliteAnnotationStore(db).save(original);
    db.dispose();
    db = sqlite3.open(path);
    addTearDown(db.dispose);
    final store = SqliteAnnotationStore(db);
    expect(store.forDocument('document'), isEmpty);
    final recovered = store
        .query(AnnotationQuery(deletion: AnnotationDeletion.deleted))
        .single;
    expect(recovered.toJson(), original.toJson());
    store.save(Annotation.fromJson({...recovered.toJson(), 'deletedAt': null}));
    expect(store.forDocument('document').single.toJson(), {
      ...original.toJson(),
      'deletedAt': null,
    });
  });

  test(
    'failed physical batch deletion rolls back records and tag relations',
    () {
      final db = sqlite3.openInMemory();
      addTearDown(db.dispose);
      final store = SqliteAnnotationStore(db);
      store.saveAll([note('a'), note('b')]);
      db.execute('''CREATE TRIGGER reject_delete BEFORE DELETE ON annotations
      WHEN OLD.id = 'b' BEGIN SELECT RAISE(ABORT, 'test failure'); END''');
      expect(
        () => store.deleteAll(['a', 'b']),
        throwsA(isA<SqliteException>()),
      );
      expect(store.count(AnnotationQuery()), 2);
      expect(store.query(AnnotationQuery(tags: ['构图'])), hasLength(2));
    },
  );
}
