import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

void main() {
  test('round trips region notes, tags, updates, and deletes', () {
    final database = sqlite3.openInMemory();
    final store = SqliteAnnotationStore(database);
    final created = DateTime.utc(2026, 10, 30, 10);
    final annotation = Annotation(
      id: 'note-1',
      publicationId: 'publication-1',
      pageIndex: 4,
      kind: AnnotationKind.region,
      body: 'Check this translation',
      region: NormalizedRect(.1, .2, .7, .8),
      tags: const ['translation', ' review ', 'translation'],
      createdAt: created,
      updatedAt: created,
    );

    store.save(annotation);
    expect(
      store.forPublication('publication-1').single.toJson(),
      annotation.toJson(),
    );

    final updated = Annotation.fromJson({
      ...annotation.toJson(),
      'body': 'Updated translation',
      'updatedAt': DateTime.utc(2026, 10, 30, 11).toIso8601String(),
    });
    store.save(updated);
    expect(
      store.forPublication('publication-1').single.body,
      'Updated translation',
    );

    store.delete('note-1');
    expect(store.forPublication('publication-1'), isEmpty);
    database.dispose();
  });

  test('keeps annotations isolated by publication', () {
    final database = sqlite3.openInMemory();
    final store = SqliteAnnotationStore(database);
    final now = DateTime.utc(2026);
    store.save(
      Annotation(
        id: 'one',
        publicationId: 'a',
        pageIndex: 0,
        kind: AnnotationKind.pageNote,
        body: 'A',
        createdAt: now,
        updatedAt: now,
      ),
    );
    store.save(
      Annotation(
        id: 'two',
        publicationId: 'b',
        pageIndex: 0,
        kind: AnnotationKind.pageNote,
        body: 'B',
        createdAt: now,
        updatedAt: now,
      ),
    );

    expect(store.forPublication('a').single.id, 'one');
    expect(store.forPublication('b').single.id, 'two');
    database.dispose();
  });
}
