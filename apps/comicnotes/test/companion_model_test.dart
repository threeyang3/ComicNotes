import 'dart:convert';

import 'package:comicnotes/features/companions/companion_model.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final pages = [
    for (var i = 0; i < 2; i++)
      DocumentPage(
        id: PageId('local-$i'),
        pageIndex: i,
        sourceName: '$i.jpg',
        locator: SourcePageLocator(
          entryName: '$i.jpg',
          entryOccurrence: 0,
          archiveOrder: i,
          uncompressedSize: 10,
          crc32: i + 1,
        ),
      ),
  ];
  CompanionIdentity identity({
    String raw = 'a',
    String content = 'b',
    String fingerprint = 'c',
    int count = 2,
    String format = 'cbz',
  }) => CompanionIdentity(
    format: format,
    fingerprint: fingerprint * 64,
    pageCount: count,
    pageMapDigest: companionDigest(companionPageMap(pages)),
    fileSha256: raw * 64,
    pageContentDigest: content * 64,
  );
  ManjianCompanion snapshot({
    String value = '作者',
    Iterable<String> parents = const [],
  }) => ManjianCompanion.create(
    identity: identity(),
    documentHint: 'foreign-library-id',
    content: EditorialContent(
      overridesChapters: true,
      metadata: {EditorialField.writer: value, EditorialField.publisher: null},
      chapters: [
        EditorialChapter(
          id: 'chapter-1',
          title: '一',
          pageIndex: 0,
          pageId: 'foreign-page',
          resource: '0.jpg',
        ),
        EditorialChapter(
          id: 'chapter-2',
          title: '二',
          pageIndex: 1,
          parentId: 'chapter-1',
          resource: '1.jpg',
        ),
      ],
    ),
    parents: parents,
  );

  test(
    'portable snapshot preserves null clears and hierarchy, not page UUIDs',
    () {
      final original = snapshot();
      final restored = ManjianCompanion.decode(original.encode());
      expect(restored.revision, original.revision);
      expect(
        restored.content.metadata.containsKey(EditorialField.publisher),
        isTrue,
      );
      expect(restored.content.metadata[EditorialField.publisher], isNull);
      expect(restored.content.chapters.last.parentId, 'chapter-1');
      expect(restored.encode(), isNot(contains('foreign-page')));
      final remapped = restored.forPages(pages);
      expect(remapped.chapters.first.pageId, 'local-0');
      expect(remapped.chapters.last.pageId, 'local-1');
    },
  );

  test('full byte equality works; weak fingerprint alone never works', () {
    expect(identity().sameContent(identity()), isTrue);
    expect(identity().sameContent(identity(raw: 'd', content: 'e')), isFalse);
    expect(identity().sameContent(identity(count: 3)), isFalse);
    expect(identity().sameContent(identity(fingerprint: 'd')), isFalse);
  });

  test('CBZ metadata-only rewrite requires equal strong page digest', () {
    expect(identity().sameContent(identity(raw: 'd')), isTrue);
    expect(
      identity(format: 'pdf').sameContent(identity(format: 'pdf', raw: 'd')),
      isFalse,
    );
  });

  test('exact companion names do not collide across comic extensions', () {
    final s = snapshot();
    expect(isCompanionName('Book.cbz.manjian.json', 'Book.cbz'), isTrue);
    expect(
      isCompanionName(
        companionRevisionName('Book.cbz', s.revision),
        'Book.cbz',
      ),
      isTrue,
    );
    expect(isCompanionName('Book.epub.manjian.json', 'Book.cbz'), isFalse);
    expect(isCompanionName('Book.cbz.mangatag.json', 'Book.cbz'), isFalse);
    expect(isCompanionName('Book.cbz.manjian.json.tmp', 'Book.cbz'), isFalse);
  });

  test('content tampering and private field injection are rejected', () {
    final raw = jsonDecode(snapshot().encode()) as Map<String, dynamic>;
    raw['content']['metadata']['writer'] = 'tampered';
    expect(
      () => ManjianCompanion.decode(jsonEncode(raw)),
      throwsFormatException,
    );
    final private = jsonDecode(snapshot().encode()) as Map<String, dynamic>;
    private['notes'] = ['secret'];
    expect(
      () => ManjianCompanion.decode(jsonEncode(private)),
      throwsFormatException,
    );
  });

  test(
    'future versions are rejected, never silently rewritten as old JSON',
    () {
      final raw = jsonDecode(snapshot().encode()) as Map<String, dynamic>;
      raw['version'] = 2;
      expect(
        () => ManjianCompanion.decode(jsonEncode(raw)),
        throwsFormatException,
      );
    },
  );

  test('branch selection uses ancestry, not filename or mtime', () {
    final first = snapshot();
    final left = snapshot(value: '左', parents: [first.revision]);
    final right = snapshot(value: '右', parents: [first.revision]);
    final fork = CompanionBundle([right, first, left]);
    expect(fork.hasConflicts, isTrue);
    expect(fork.headIds, {left.revision, right.revision});
    final merged = snapshot(value: '人工合并', parents: fork.headIds);
    final bundle = CompanionBundle([merged, first, left, right]);
    expect(bundle.hasConflicts, isFalse);
    expect(bundle.heads.single.revision, merged.revision);
    expect(bundle.records, hasLength(4));
  });

  test('a standalone latest snapshot is recoverable without its ancestors', () {
    final first = snapshot();
    final latest = snapshot(value: '最新', parents: [first.revision]);
    expect(
      CompanionBundle([
        latest,
      ]).heads.single.content.metadata[EditorialField.writer],
      '最新',
    );
  });

  test('filename-matched foreign content is not adopted', () {
    final bundle = CompanionBundle([snapshot()]);
    expect(
      () => bundle.verify(identity(raw: 'd', content: 'e')),
      throwsStateError,
    );
  });

  test('page IDs from a foreign installation never override local mapping', () {
    final wrong = [
      DocumentPage(
        id: const PageId('wrong'),
        pageIndex: 0,
        sourceName: 'wrong.jpg',
        locator: const SourcePageLocator(
          entryName: 'wrong.jpg',
          entryOccurrence: 0,
          archiveOrder: 0,
          uncompressedSize: 10,
          crc32: 1,
        ),
      ),
    ];
    expect(() => snapshot().forPages(wrong), throwsStateError);
  });
}
