import 'dart:io';

import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

final class _Peer {
  _Peer({int maximumVersions = SqlitePersonalDataStore.maximumRecords}) {
    data = SqlitePersonalDataStore(db, maximumStoredVersions: maximumVersions);
    vocabulary = SqliteVocabularyStore(db, personalData: data);
  }
  final db = sqlite3.openInMemory();
  late final SqlitePersonalDataStore data;
  late final SqliteVocabularyStore vocabulary;
  Future<void> close() async {
    await data.dispose();
    db.dispose();
  }
}

_Peer peer({int maximumVersions = SqlitePersonalDataStore.maximumRecords}) {
  final value = _Peer(maximumVersions: maximumVersions);
  addTearDown(value.close);
  return value;
}

void main() {
  test(
    'a newer incoming version cannot move an existing ID to another source',
    () {
      final a = peer();
      final original = a.vocabulary.add(
        term: '帰る',
        documentId: 'book',
        pageId: 'page',
        pageDigest: 'a' * 64,
        region: NormalizedRect(.1, .1, .4, .4),
      );
      final current = a.data.allVersions().single;
      final changed = PersonalDataVersion(
        kind: current.kind,
        id: current.id,
        clock: {a.data.writerId: 2},
        updatedAt: current.updatedAt.add(const Duration(seconds: 1)),
        value: {...current.value!, 'pageId': 'different-page'},
      );
      expect(() => a.data.merge([changed]), throwsA(isA<FormatException>()));
      expect(a.vocabulary.get(original.id)?.pageId, 'page');
      expect(a.data.allVersions().single.key, current.key);
    },
  );

  test(
    'a concurrent deletion cannot hide a second candidate with changed provenance',
    () {
      final a = peer(), b = peer();
      final original = a.vocabulary.add(
        term: '帰る',
        documentId: 'book',
        pageId: 'page',
      );
      final current = a.data.allVersions().single;
      b.data.merge(a.data.allVersions());
      b.vocabulary.delete(original.id);
      final changed = PersonalDataVersion(
        kind: current.kind,
        id: current.id,
        clock: {a.data.writerId: 2},
        updatedAt: current.updatedAt.add(const Duration(seconds: 1)),
        value: {...current.value!, 'documentId': 'different-book'},
      );
      expect(
        () => a.data.merge([changed, ...b.data.allVersions()]),
        throwsA(isA<FormatException>()),
      );
      expect(a.vocabulary.get(original.id)?.documentId, 'book');
      expect(a.data.allVersions().single.key, current.key);
    },
  );

  test('explicit saved study text and exact source survive peer import', () {
    final a = peer(), b = peer();
    final saved = a.vocabulary.add(
      term: '帰ろう',
      context: 'もう遅いから、帰ろう。',
      translation: '回去吧',
      reading: 'かえろう',
      dictionaryForm: '帰る',
      partOfSpeech: '动词',
      explanation: '意志形，用于提议。',
      example: '一緒に帰ろう。',
      notes: '个人笔记',
      documentId: 'original-document',
      pageId: 'original-page',
      pageIndex: 7,
      region: NormalizedRect(.1, .2, .4, .6),
      pageDigest: 'a' * 64,
    );
    expect(b.data.merge(a.data.allVersions()), isTrue);
    final copy = b.vocabulary.get(saved.id)!;
    expect(copy.term, saved.term);
    expect(copy.context, saved.context);
    expect(copy.translation, saved.translation);
    expect(copy.reading, saved.reading);
    expect(copy.dictionaryForm, saved.dictionaryForm);
    expect(copy.partOfSpeech, saved.partOfSpeech);
    expect(copy.explanation, saved.explanation);
    expect(copy.example, saved.example);
    expect(copy.notes, saved.notes);
    expect(copy.documentId, saved.documentId);
    expect(copy.pageId, saved.pageId);
    expect(copy.pageIndex, saved.pageIndex);
    expect(copy.region, saved.region);
    expect(copy.pageDigest, saved.pageDigest);
    expect(copy.createdAt, saved.createdAt);
    expect(copy.updatedAt, saved.updatedAt);
    expect(copy.syncToken, isNotEmpty);
    expect(b.data.merge(a.data.allVersions()), isFalse);
  });

  test('new comic identity includes proven page bytes and exact box', () {
    final a = peer();
    VocabularyEntry add(String digest, NormalizedRect region) =>
        a.vocabulary.add(
          term: '帰る',
          context: '家に帰る。',
          documentId: 'book',
          pageId: 'page',
          pageDigest: digest * 64,
          region: region,
        );
    final firstBox = NormalizedRect(.1, .1, .4, .4);
    final secondBox = NormalizedRect(.6, .6, .9, .9);
    final first = add('a', firstBox);
    final otherBox = add('a', secondBox);
    final changedBytes = add('b', firstBox);
    expect({first.id, otherBox.id, changedBytes.id}, hasLength(3));
    expect(add('a', firstBox).id, first.id);
    expect(
      a.vocabulary
          .findMatching(
            term: '帰る',
            context: '家に帰る。',
            documentId: 'book',
            pageId: 'page',
            pageDigest: 'a' * 64,
            region: secondBox,
          )
          ?.id,
      otherBox.id,
    );
    expect(
      a.vocabulary.findMatching(
        term: '帰る',
        context: '家に帰る。',
        documentId: 'book',
        pageId: 'page',
      ),
      isNull,
    );
  });

  test('EPUB fingerprint and CFI remain original immutable provenance', () {
    final a = peer(), b = peer();
    const source = VocabularyTextSource(
      fingerprint: 'exact-content-fingerprint',
      href: 'Text/chapter.xhtml',
      cfi: 'epubcfi(/6/2!/4/2:5)',
      quote: '家に帰る。',
      prefix: '前の文。',
      suffix: '次の文。',
      bookTitle: '読本',
      chapterTitle: '一章',
    );
    final original = a.vocabulary.add(
      term: '帰る',
      context: source.quote,
      documentId: 'original-book',
      textSource: source,
    );
    b.data.merge(a.data.allVersions());
    final copy = b.vocabulary.get(original.id)!;
    final edited = b.vocabulary.update(copy.copyWith(notes: '我的讲解'));
    expect(edited.textSource?.toJson(), source.toJson());
    expect(edited.documentId, 'original-book');
    expect(edited.pageDigest, isNull);
    expect(edited.createdAt, original.createdAt);
  });

  test('independently saved duplicate passages keep both IDs and edits', () {
    final a = peer(), b = peer();
    VocabularyEntry add(_Peer p, String notes) => p.vocabulary.add(
      term: '帰る',
      context: '家に帰る。',
      documentId: 'book',
      pageId: 'page',
      notes: notes,
    );
    final first = add(a, '甲的笔记'), second = add(b, '乙的笔记');
    a.data.merge(b.data.allVersions());
    b.data.merge(a.data.allVersions());
    for (final p in [a, b]) {
      expect(p.vocabulary.list(), hasLength(2));
      expect(p.vocabulary.get(first.id)?.notes, '甲的笔记');
      expect(p.vocabulary.get(second.id)?.notes, '乙的笔记');
      expect(p.vocabulary.samePassageCount(p.vocabulary.get(first.id)!), 2);
      expect(add(p, '不能覆盖').id, ([first.id, second.id]..sort()).first);
    }
    // The second row keeps a qualified unique key. Removing the original base
    // key must not break deduplication or editing of the retained duplicate.
    a.vocabulary.delete(
      first.id,
      expectedToken: a.vocabulary.get(first.id)!.syncToken,
    );
    final retained = a.vocabulary.update(
      a.vocabulary.get(second.id)!.copyWith(notes: '仍可编辑'),
    );
    expect(retained.notes, '仍可编辑');
    expect(add(a, '不能覆盖').id, second.id);
    expect(a.vocabulary.samePassageCount(retained), 1);
    final different = a.vocabulary.add(
      term: '別',
      context: '別の文。',
      documentId: 'book',
      pageId: 'page',
    );
    expect(
      () =>
          a.vocabulary.update(different.copyWith(term: '帰る', context: '家に帰る。')),
      throwsStateError,
    );
  });

  test(
    'concurrent delete and edit stay recoverable until explicit CAS choice',
    () {
      final a = peer(), b = peer();
      final original = a.vocabulary.add(term: '帰る', notes: '原笔记');
      b.data.merge(a.data.allVersions());
      final draft = a.vocabulary.get(original.id)!;
      a.vocabulary.update(draft.copyWith(notes: '甲的新笔记'));
      b.vocabulary.delete(
        original.id,
        expectedToken: b.vocabulary.get(original.id)!.syncToken,
      );
      final oldDeletion = b.data.allVersions();
      a.data.merge(oldDeletion);
      b.data.merge(a.data.allVersions());
      expect(a.vocabulary.get(original.id), isNull);
      expect(a.vocabulary.hasSyncConflict(original.id), isTrue);
      expect(a.vocabulary.syncCandidates(original.id), hasLength(2));
      expect(
        () => a.vocabulary.update(draft.copyWith(notes: '未核对的草稿')),
        throwsA(isA<PersonalDataConflictException>()),
      );
      expect(
        () => a.vocabulary.delete(original.id),
        throwsA(isA<PersonalDataConflictException>()),
      );
      final token = a.data.token('vocabulary', original.id);
      final choice = a.vocabulary
          .syncCandidates(original.id)
          .singleWhere((row) => !row.deleted);
      a.vocabulary.resolveSyncConflict(
        original.id,
        choice.key,
        expectedToken: token,
      );
      expect(a.vocabulary.get(original.id)?.notes, '甲的新笔记');
      expect(a.vocabulary.hasSyncConflict(original.id), isFalse);
      expect(
        () => a.vocabulary.resolveSyncConflict(
          original.id,
          choice.key,
          expectedToken: token,
        ),
        throwsA(isA<PersonalDataConflictException>()),
      );
      b.data.merge(a.data.allVersions());
      b.data.merge(oldDeletion);
      expect(b.vocabulary.get(original.id)?.notes, '甲的新笔记');
    },
  );

  test('an open editor cannot replace a causally newer remote save', () {
    final a = peer(), b = peer();
    final original = a.vocabulary.add(term: '帰る', notes: '最初');
    b.data.merge(a.data.allVersions());
    final draft = a.vocabulary.get(original.id)!;
    b.vocabulary.update(
      b.vocabulary.get(original.id)!.copyWith(notes: '远端新笔记'),
    );
    a.data.merge(b.data.allVersions());
    final heads = a.data.token('vocabulary', original.id);
    expect(
      () => a.vocabulary.update(draft.copyWith(notes: '旧草稿')),
      throwsA(isA<PersonalDataConflictException>()),
    );
    expect(
      () => a.vocabulary.delete(original.id, expectedToken: draft.syncToken),
      throwsA(isA<PersonalDataConflictException>()),
    );
    expect(a.vocabulary.get(original.id)?.notes, '远端新笔记');
    expect(a.data.token('vocabulary', original.id), heads);
  });

  test(
    'identical concurrent text is editable despite different saved times',
    () {
      final a = peer(), b = peer();
      final original = a.vocabulary.add(term: '帰る');
      b.data.merge(a.data.allVersions());
      a.vocabulary.update(
        a.vocabulary.get(original.id)!.copyWith(notes: '一致的笔记'),
      );
      b.vocabulary.update(
        b.vocabulary.get(original.id)!.copyWith(notes: '一致的笔记'),
      );
      a.data.merge(b.data.allVersions());
      expect(a.vocabulary.syncCandidates(original.id), hasLength(2));
      expect(a.vocabulary.hasSyncConflict(original.id), isFalse);
      expect(
        a.vocabulary
            .update(a.vocabulary.get(original.id)!.copyWith(notes: '下一次修改'))
            .notes,
        '下一次修改',
      );
      expect(a.vocabulary.syncCandidates(original.id), hasLength(1));
    },
  );

  test('journal capacity failure rolls back the saved vocabulary row', () {
    final a = peer(maximumVersions: 1);
    final first = a.vocabulary.add(term: '先');
    expect(() => a.vocabulary.add(term: '後'), throwsA(isA<FormatException>()));
    expect(a.vocabulary.list().map((entry) => entry.id), [first.id]);
    expect(a.data.allVersions(), hasLength(1));
  });

  test(
    'invalid fields reject the complete incoming batch without projection',
    () {
      final a = peer(), b = peer();
      a.vocabulary.add(term: '第一条');
      final second = a.vocabulary.add(term: '第二条');
      final invalid = a.data.selected('vocabulary', second.id)!;
      final injected = PersonalDataVersion(
        kind: invalid.kind,
        id: invalid.id,
        clock: invalid.clock,
        updatedAt: invalid.updatedAt,
        value: {...invalid.value!, 'apiKey': 'never-accepted'},
      );
      expect(
        () => b.data.merge([
          a.data.allVersions().firstWhere((row) => row.id != second.id),
          injected,
        ]),
        throwsA(isA<FormatException>()),
      );
      expect(b.vocabulary.list(), isEmpty);
      expect(b.data.allVersions(), isEmpty);
    },
  );

  test(
    'legacy bootstrap and deletion survive restart without resurrection',
    () async {
      final directory = Directory.systemTemp.createTempSync('vocabulary-sync-');
      final path = '${directory.path}/library.sqlite';
      Database? db;
      SqlitePersonalDataStore? data;
      addTearDown(() async {
        await data?.dispose();
        db?.dispose();
        directory.deleteSync(recursive: true);
      });
      db = sqlite3.open(path);
      final legacy = SqliteVocabularyStore(db).add(term: '昔の收藏', notes: '原笔记');
      data = SqlitePersonalDataStore(db);
      var store = SqliteVocabularyStore(db, personalData: data);
      final before = data.allVersions();
      expect(before.single.clock.keys.single, startsWith('legacy-'));
      store.delete(legacy.id, expectedToken: store.get(legacy.id)!.syncToken);
      await data.dispose();
      data = null;
      db.dispose();
      db = null;
      db = sqlite3.open(path);
      data = SqlitePersonalDataStore(db);
      store = SqliteVocabularyStore(db, personalData: data);
      expect(data.needsBootstrap('vocabulary'), isFalse);
      data.merge(before);
      expect(store.get(legacy.id), isNull);
      expect(data.allVersions().single.deleted, isTrue);
    },
  );
}
