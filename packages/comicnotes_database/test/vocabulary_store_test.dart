import 'dart:io';

import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_translation/comicnotes_translation.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

import 'schema_test_utils.dart';

void main() {
  test('Japanese width and kana search preserves spelling and pagination', () {
    final db = sqlite3.openInMemory();
    addTearDown(db.dispose);
    final store = SqliteVocabularyStore(db);
    const variants = ['ペン', 'ぺん', 'ﾍﾟﾝ', 'へ\u309aん'];
    final entries = [for (final term in variants) store.add(term: term)];
    store.add(term: '鉛筆', reading: 'エンピツ', notes: 'Ｎｏ．２', example: '書ける');
    store.add(term: 'ほか', explanation: 'ボールペン');
    for (final query in variants) {
      final matches = store.list(query: query);
      expect(matches, hasLength(5));
      expect(matches.map((item) => item.term), containsAll(variants));
      expect(
        store.list(query: query, limit: 2, offset: 2).map((e) => e.id),
        matches.skip(2).take(2).map((e) => e.id),
      );
    }
    for (final query in ['えんぴつ', 'ｴﾝﾋﾟﾂ', 'no.2', '書ケル']) {
      expect(store.list(query: query).single.term, '鉛筆');
    }
    expect(store.list(query: 'へん'), isEmpty);
    expect(entries.map((e) => store.get(e.id)!.term), variants);
  });

  test(
    'OCR vocabulary identifies a page and box without merging old entries',
    () {
      final db = sqlite3.openInMemory();
      addTearDown(db.dispose);
      final store = SqliteVocabularyStore(db);
      final left = NormalizedRect(.1, .1, .2, .2);
      final right = NormalizedRect(.7, .7, .9, .9);
      VocabularyEntry save(NormalizedRect box, String notes, String? digest) =>
          store.add(
            term: 'はい',
            context: 'はい',
            documentId: 'book',
            pageId: 'page',
            pageIndex: 0,
            pageDigest: digest,
            region: box,
            notes: notes,
          );
      final legacy = save(left, 'legacy', null);
      final first = save(left, 'A', 'a' * 64);
      final second = save(right, 'B', 'a' * 64);
      final duplicate = save(right, 'C', 'a' * 64);
      final replaced = save(right, 'D', 'b' * 64);
      expect({legacy.id, first.id, second.id, replaced.id}, hasLength(4));
      expect(store.get(legacy.id)!.pageDigest, isNull);
      expect(duplicate.id, second.id);
      expect(duplicate.notes, 'B');
      expect(duplicate.region, right);
      expect(store.get(first.id)!.region, left);
      expect(store.list(), hasLength(4));
    },
  );

  test('v36 upgrade retains OCR, machine results and human corrections', () {
    final db = sqlite3.openInMemory();
    addTearDown(db.dispose);
    final translations = SqliteTranslationStore(db);
    final key = TranslationOcrKey(
      documentId: const DocumentId('book'),
      pageId: const PageId('page'),
      pageDigest: 'a' * 64,
      region: NormalizedRect(0, 0, 1, 1),
      engineVersion: 'vision-1',
    );
    final block = TranslationBlock(
      id: 'line',
      text: '帰れ',
      region: NormalizedRect(.5, .1, .8, .3),
    );
    const engine = TranslationEngine(
      id: 'apple',
      model: 'system',
      promptVersion: 'text-v1',
    );
    translations.saveOcr(key, [block]);
    translations.editSource(key, block.id, '帰ろう');
    final entry = translations.entries(key, engine: engine).single;
    translations.saveTranslation(
      key,
      block.id,
      expectedSourceRevision: entry.sourceRevision,
      engine: engine,
      text: '回去吧',
    );
    translations.editTranslation(key, block.id, '我们回去吧');
    dropVocabularySchema(db);
    db.userVersion = 36;

    migrateComicNotesDatabase(db);
    migrateComicNotesDatabase(db);

    expect(db.userVersion, comicNotesSchemaVersion);
    final retained = translations.entries(key, engine: engine).single;
    expect(retained.block.text, '帰れ');
    expect(retained.effectiveSource, '帰ろう');
    expect(retained.effectiveTranslation, '我们回去吧');
    expect(retained.machineTranslation!.text, '回去吧');
    expect(SqliteVocabularyStore(db).list(), isEmpty);
    expect(db.select('PRAGMA foreign_key_check'), isEmpty);
  });

  test(
    'saved phrase and source survive closing and reopening the database',
    () {
      final directory = Directory.systemTemp.createTempSync('vocabulary-test-');
      Database? db;
      addTearDown(() {
        db?.dispose();
        directory.deleteSync(recursive: true);
      });
      final path = '${directory.path}/library.sqlite';
      db = sqlite3.open(path);
      final store = SqliteVocabularyStore(db);
      final region = NormalizedRect(.1, .2, .4, .6);
      final first = store.add(
        term: '帰ろう',
        context: 'もう遅いから、帰ろう。',
        translation: '回去吧',
        reading: 'かえろう',
        dictionaryForm: '帰る',
        partOfSpeech: '五段动词',
        explanation: '意志形，用于提议。',
        example: '一緒に帰ろう。一起回去吧。',
        notes: '下次复习意志形。',
        documentId: 'book',
        pageId: 'page-3',
        pageIndex: 2,
        region: region,
      );
      db.dispose();
      db = null;
      db = sqlite3.open(path);
      final saved = SqliteLibraryCatalog(db).vocabulary.get(first.id)!;
      expect(saved.term, first.term);
      expect(saved.context, first.context);
      expect(saved.translation, first.translation);
      expect(saved.reading, first.reading);
      expect(saved.dictionaryForm, first.dictionaryForm);
      expect(saved.partOfSpeech, first.partOfSpeech);
      expect(saved.explanation, first.explanation);
      expect(saved.example, first.example);
      expect(saved.notes, first.notes);
      expect(saved.documentId, 'book');
      expect(saved.pageId, 'page-3');
      expect(saved.pageIndex, 2);
      expect(saved.region, region);
      expect(saved.createdAt, first.createdAt);
      expect(saved.updatedAt, first.updatedAt);
    },
  );

  test('adding the same passage preserves a reader edit and creation time', () {
    final db = sqlite3.openInMemory();
    addTearDown(db.dispose);
    final store = SqliteVocabularyStore(db);
    final first = store.add(
      term: '  帰る  ',
      context: ' 家に帰る。 ',
      translation: '回去',
      documentId: 'book',
      pageId: 'page',
    );
    final edited = store.update(
      first.copyWith(translation: '回家；回到原处', notes: '与「返る」区分。'),
    );
    final repeated = store.add(
      term: '帰る',
      context: '家に帰る。',
      translation: '新的机器翻译',
      notes: '机器内容',
      documentId: 'book',
      pageId: 'page',
    );
    expect(repeated.id, first.id);
    expect(repeated.translation, edited.translation);
    expect(repeated.notes, edited.notes);
    expect(repeated.createdAt, first.createdAt);
    expect(repeated.updatedAt, edited.updatedAt);
    expect(
      store
          .findMatching(
            term: ' 帰る ',
            context: ' 家に帰る。 ',
            documentId: 'book',
            pageId: 'page',
          )
          ?.id,
      first.id,
    );
    expect(
      store.findMatching(
        term: '帰る',
        context: '家に帰る。',
        documentId: 'book',
        pageId: 'different-page',
      ),
      isNull,
    );
    expect(store.list(), hasLength(1));
  });

  test('the same word in a different passage remains a separate example', () {
    final db = sqlite3.openInMemory();
    addTearDown(db.dispose);
    final store = SqliteVocabularyStore(db);
    store.add(term: '帰る', context: '家に帰る。', documentId: 'book', pageId: 'p1');
    store.add(term: '帰る', context: '故郷に帰る。', documentId: 'book', pageId: 'p1');
    store.add(term: '帰る', context: '家に帰る。', documentId: 'book', pageId: 'p2');
    expect(store.list(), hasLength(3));
  });

  test(
    'search matches saved text and treats wildcard characters literally',
    () {
      final db = sqlite3.openInMemory();
      addTearDown(db.dispose);
      final store = SqliteVocabularyStore(db);
      final returnHome = store.add(
        term: '帰ろう',
        context: '家に帰ろう。',
        reading: 'かえろう',
        dictionaryForm: '帰る',
        translation: '我们回家吧',
        notes: '意志形',
      );
      final literal = store.add(term: '100%_!', translation: '百分之百');
      store.add(term: '猫', translation: 'cat');
      for (final query in ['帰ろう', 'かえろう', '帰る', '回家', '家に', '意志形']) {
        expect(
          store.list(query: query).single.id,
          returnHome.id,
          reason: query,
        );
      }
      for (final query in ['%', '_', '!']) {
        expect(store.list(query: query).single.id, literal.id, reason: query);
      }
      expect(store.list(query: "' OR 1=1 --"), isEmpty);
      expect(store.list(query: 'CAT').single.term, '猫');
      final firstPage = store.list(limit: 2);
      final secondPage = store.list(limit: 2, offset: 2);
      expect(firstPage, hasLength(2));
      expect(secondPage, hasLength(1));
      expect({
        ...firstPage.map((entry) => entry.id),
        ...secondPage.map((entry) => entry.id),
      }, hasLength(3));
    },
  );

  test('explicit editing and deletion affect only the selected saved word', () {
    final db = sqlite3.openInMemory();
    addTearDown(db.dispose);
    final store = SqliteVocabularyStore(db);
    final first = store.add(term: '猫', translation: 'cat', pageIndex: 2);
    final other = store.add(term: '犬', translation: 'dog');
    final edited = store.update(
      first.copyWith(
        term: '子猫',
        reading: 'こねこ',
        translation: '小猫',
        notes: '手动补充',
      ),
    );
    expect(edited.term, '子猫');
    expect(edited.pageIndex, first.pageIndex);
    expect(edited.createdAt, first.createdAt);
    expect(edited.updatedAt.isBefore(first.updatedAt), isFalse);
    expect(store.list(query: '小猫').single.id, first.id);
    expect(() => store.update(edited.copyWith(term: '犬')), throwsStateError);
    expect(store.get(first.id)!.term, '子猫');
    expect(store.get(other.id)!.translation, 'dog');
    store.delete(first.id);
    store.delete(first.id);
    expect(store.get(first.id), isNull);
    expect(store.list().single.id, other.id);
    expect(() => store.update(edited), throwsStateError);
  });

  test('cache clearing and comic deletion do not remove saved study text', () {
    final db = sqlite3.openInMemory();
    addTearDown(db.dispose);
    final store = SqliteVocabularyStore(db);
    db.execute('''INSERT INTO documents
      (id,format,page_count,fingerprint,created_at,updated_at)
      VALUES ('book','cbz',1,'fingerprint','2026-11-17','2026-11-17')''');
    final saved = store.add(
      term: '猫',
      documentId: 'book',
      pageId: 'p1',
      notes: '保留',
    );
    SqliteTranslationStore(db).clearMachineCaches();
    db.execute('DELETE FROM documents WHERE id=?', ['book']);
    expect(store.get(saved.id)!.notes, '保留');
    expect(store.get(saved.id)!.documentId, 'book');
    expect(db.select('PRAGMA foreign_key_check'), isEmpty);
  });

  test('invalid and oversized entries cannot mutate the saved vocabulary', () {
    final db = sqlite3.openInMemory();
    addTearDown(db.dispose);
    final store = SqliteVocabularyStore(db);
    expect(() => store.add(term: '  '), throwsArgumentError);
    expect(() => store.add(term: 'あ' * 2001), throwsArgumentError);
    expect(
      () => store.add(term: '猫', context: 'あ' * 16001),
      throwsArgumentError,
    );
    expect(() => store.add(term: '猫', pageIndex: -1), throwsArgumentError);
    expect(() => store.list(limit: 0), throwsArgumentError);
    expect(() => store.list(offset: -1), throwsArgumentError);
    expect(store.list(), isEmpty);
  });
}
