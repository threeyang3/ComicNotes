import 'dart:convert';

import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:test/test.dart';

const fingerprint =
    'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
EditorialContent value(String title) =>
    EditorialContent(metadata: {EditorialField.summary: title});

void main() {
  test('invalid dates ISBN languages directions and URLs are rejected', () {
    for (final pair in [
      (EditorialField.releaseDate, '2025-02-29'),
      (EditorialField.japaneseReleaseDate, '2026-13-01'),
      (EditorialField.isbn, '9781234567890'),
      (EditorialField.language, '../ja'),
      (EditorialField.readingDirection, 'rtl'),
      (EditorialField.sourceLinks, 'file:///private/book.cbz'),
      (EditorialField.sourceLinks, 'https://user:password@example.com/book'),
    ]) {
      expect(
        () => normalizeEditorialValue(pair.$1, pair.$2),
        throwsFormatException,
        reason: pair.toString(),
      );
    }
    expect(
      normalizeEditorialValue(EditorialField.releaseDate, '2024-02-29'),
      '2024-02-29',
    );
    expect(
      normalizeEditorialValue(EditorialField.isbn, '978-0-306-40615-7'),
      '9780306406157',
    );
    expect(
      normalizeEditorialValue(EditorialField.isbn, '0-306-40615-2'),
      '0306406152',
    );
    expect(
      normalizeEditorialValue(EditorialField.edition, '彩版 / 臺版'),
      '台版 · 彩版',
    );
  });

  test(
    'explicit empty values round-trip as clears rather than missing fields',
    () {
      final content = EditorialContent(
        metadata: {EditorialField.publisher: '', EditorialField.summary: null},
      );
      final loaded = EditorialContent.fromJson(
        jsonDecode(jsonEncode(content.toJson())),
      );
      expect(loaded.metadata.containsKey(EditorialField.publisher), isTrue);
      expect(loaded.metadata[EditorialField.publisher], isNull);
      expect(loaded.metadata.containsKey(EditorialField.title), isFalse);
    },
  );

  test('chapter IDs hierarchies and unbounded content are validated', () {
    EditorialChapter chapter(String id, {String? parent}) =>
        EditorialChapter(id: id, title: id, pageIndex: 0, parentId: parent);
    expect(
      () => EditorialContent(chapters: [chapter('x'), chapter('x')]),
      throwsFormatException,
    );
    expect(
      () => EditorialContent(chapters: [chapter('x', parent: 'missing')]),
      throwsFormatException,
    );
    expect(
      () => EditorialContent(
        chapters: [
          chapter('x', parent: 'y'),
          chapter('y', parent: 'x'),
        ],
      ),
      throwsFormatException,
    );
    expect(
      () => EditorialContent(metadata: {EditorialField.summary: 'a' * 16385}),
      throwsFormatException,
    );
    expect(
      () => EditorialState(
        fingerprint: fingerprint,
        pageCount: 1,
        heads: [
          EditorialRevision(
            id: 'r',
            clock: const {'a': 1},
            updatedAt: DateTime.utc(2026),
            content: EditorialContent(
              chapters: [EditorialChapter(id: 'c', title: 'c', pageIndex: 1)],
            ),
          ),
        ],
      ),
      throwsFormatException,
    );
  });

  test(
    'concurrent clocks are order-independent and a reviewed edit dominates both',
    () {
      final initial = EditorialState(fingerprint: fingerprint, pageCount: 3);
      final a = initial.edit(
        value('a'),
        actor: 'a',
        expectedRevision: initial.revision,
        now: DateTime.utc(2026),
      );
      final b = initial.edit(
        value('b'),
        actor: 'b',
        expectedRevision: initial.revision,
        now: DateTime.utc(2025),
      );
      final merged = a.merge(b);
      expect(merged.revision, b.merge(a).revision);
      expect(merged.hasConflicts, isTrue);
      expect(
        () => merged.edit(
          value('lost conflict'),
          actor: 'a',
          expectedRevision: merged.revision,
        ),
        throwsStateError,
      );
      final resolved = merged.edit(
        value('reviewed'),
        actor: 'a',
        expectedRevision: merged.revision,
        resolveConflicts: true,
      );
      expect(resolved.merge(a).merge(b).heads, hasLength(1));
      expect(
        resolved
            .merge(a)
            .merge(b)
            .heads
            .single
            .content
            .metadata[EditorialField.summary],
        'reviewed',
      );
    },
  );

  test('revision collision with different content is never accepted', () {
    final original = EditorialRevision(
      id: 'same',
      clock: const {'a': 1},
      content: value('a'),
      updatedAt: DateTime.utc(2026),
    );
    final corrupt = EditorialRevision(
      id: 'same',
      clock: const {'a': 1},
      content: value('b'),
      updatedAt: DateTime.utc(2026),
    );
    expect(
      () => EditorialState(
        fingerprint: fingerprint,
        pageCount: 3,
        heads: [original, corrupt],
      ),
      throwsFormatException,
    );
  });

  test(
    'future fields and versions fail explicitly rather than silently losing data',
    () {
      final raw = value('a').toJson();
      (raw['metadata'] as Map)['futureField'] = 'new';
      expect(() => EditorialContent.fromJson(raw), throwsFormatException);
      final state = EditorialState(
        fingerprint: fingerprint,
        pageCount: 3,
      ).toJson();
      state['version'] = 2;
      expect(() => EditorialState.fromJson(state), throwsFormatException);
    },
  );

  test('history preserves undo redo while replacing a branched redo chain', () {
    final history = EditorialHistory(value('initial'));
    history.push(value('one'));
    history.push(value('two'));
    history.undo();
    expect(history.current.metadata[EditorialField.summary], 'one');
    history.redo();
    expect(history.current.metadata[EditorialField.summary], 'two');
    history.undo();
    history.push(value('replacement'));
    expect(history.canRedo, isFalse);
    for (var i = 0; i < 60; i++) {
      history.push(value('change $i'));
    }
    var undos = 0;
    while (history.canUndo) {
      history.undo();
      undos++;
    }
    expect(undos, 49);
  });
}
