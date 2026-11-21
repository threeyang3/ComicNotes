import 'dart:convert';
import 'dart:io';

import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:crypto/crypto.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

VocabularyTextSource source({
  String fingerprint = 'revision-a',
  String href = 'OEBPS/Text/chapter.xhtml',
  String? cfi = 'epubcfi(/6/4!/4/2,/1:0,/1:2)',
  String quote = '帰ろう',
  String prefix = 'もう遅いから、',
  String suffix = '。',
  String chapterTitle = '第二章',
  String bookTitle = 'ある物語 第 1 巻',
}) => VocabularyTextSource(
  fingerprint: fingerprint,
  href: href,
  quote: quote,
  cfi: cfi,
  prefix: prefix,
  suffix: suffix,
  chapterTitle: chapterTitle,
  bookTitle: bookTitle,
);

void main() {
  test('v38 migration preserves legacy comic identity and manual edits', () {
    final db = sqlite3.openInMemory();
    addTearDown(db.dispose);
    final store = SqliteVocabularyStore(db);
    final old = store.add(
      term: '帰ろう',
      context: 'もう遅いから、帰ろう。',
      documentId: 'comic',
      pageId: 'p2',
      pageIndex: 1,
      region: NormalizedRect(.1, .2, .6, .8),
      translation: '我们回去吧',
      notes: '手动修改',
    );
    db.execute('ALTER TABLE reading_vocabulary DROP COLUMN text_source_json');
    db.userVersion = 38;
    final originalKey = sha256
        .convert(
          utf8.encode(
            jsonEncode([old.term, old.context, old.documentId, old.pageId]),
          ),
        )
        .toString();
    expect(
      db
          .select('SELECT lookup_key FROM reading_vocabulary')
          .single['lookup_key'],
      originalKey,
    );

    migrateComicNotesDatabase(db);
    migrateComicNotesDatabase(db);

    expect(db.userVersion, comicNotesSchemaVersion);
    final kept = store.get(old.id)!;
    expect(kept.textSource, isNull);
    expect(kept.translation, old.translation);
    expect(kept.notes, old.notes);
    expect(kept.region, old.region);
    expect(kept.pageIndex, 1);
    expect(kept.createdAt, old.createdAt);
    expect(kept.updatedAt, old.updatedAt);
    expect(
      store
          .findMatching(
            term: old.term,
            context: old.context,
            documentId: old.documentId,
            pageId: old.pageId,
          )
          ?.id,
      old.id,
    );
    expect(
      store
          .add(
            term: old.term,
            context: old.context,
            documentId: old.documentId,
            pageId: old.pageId,
            translation: '机器重译',
          )
          .translation,
      old.translation,
    );
    expect(db.select('PRAGMA foreign_key_check'), isEmpty);
  });

  test('EPUB semantic anchor survives database close and reopen', () {
    final directory = Directory.systemTemp.createTempSync('epub-vocabulary-');
    Database? db;
    addTearDown(() {
      db?.dispose();
      directory.deleteSync(recursive: true);
    });
    final path = '${directory.path}/vocabulary.sqlite';
    db = sqlite3.open(path);
    final anchor = source(href: 'OEBPS/Text/%E7%AC%AC%E4%BA%8C%E7%AB%A0.xhtml');
    final saved = SqliteVocabularyStore(db).add(
      term: '帰ろう',
      context: '${anchor.prefix}${anchor.quote}${anchor.suffix}',
      translation: '回去吧',
      reading: 'かえろう',
      documentId: 'novel',
      textSource: anchor,
    );
    db.dispose();
    db = null;
    db = sqlite3.open(path);
    final restored = SqliteLibraryCatalog(db).vocabulary.get(saved.id)!;
    expect(restored.textSource!.toJson(), anchor.toJson());
    expect(restored.term, saved.term);
    expect(restored.translation, saved.translation);
    expect(restored.reading, saved.reading);
    expect(restored.documentId, 'novel');
    expect(restored.pageId, isNull);
    expect(restored.pageIndex, isNull);
    expect(restored.region, isNull);
    expect(restored.createdAt, saved.createdAt);
    expect(restored.updatedAt, saved.updatedAt);
  });

  test(
    'repeat EPUB collection preserves edited context, study text and anchor',
    () {
      final db = sqlite3.openInMemory();
      addTearDown(db.dispose);
      final store = SqliteVocabularyStore(db);
      final anchor = source();
      final saved = store.add(
        term: '帰ろう',
        context: 'もう遅いから、帰ろう。',
        documentId: 'novel',
        textSource: anchor,
      );
      final edited = store.update(
        saved.copyWith(
          context: '我手动补充的语境',
          translation: '我们回去吧',
          notes: '意志形；复习',
        ),
      );
      final repeated = store.add(
        term: '  帰ろう ',
        context: saved.context,
        translation: '新的机器结果',
        notes: '自动说明',
        documentId: 'novel',
        textSource: source(bookTitle: '新的显示标题'),
      );
      expect(repeated.id, saved.id);
      expect(repeated.context, edited.context);
      expect(repeated.translation, edited.translation);
      expect(repeated.notes, edited.notes);
      expect(repeated.textSource!.toJson(), anchor.toJson());
      expect(repeated.createdAt, saved.createdAt);
      expect(repeated.updatedAt, edited.updatedAt);
      expect(
        store
            .findMatching(
              term: ' 帰ろう ',
              context: saved.context,
              documentId: 'novel',
              textSource: anchor,
            )
            ?.id,
        saved.id,
      );
      expect(store.list(), hasLength(1));
    },
  );

  test('distinct revisions, chapters and CFIs retain separate examples', () {
    final db = sqlite3.openInMemory();
    addTearDown(db.dispose);
    final store = SqliteVocabularyStore(db);
    final anchors = [
      source(),
      source(fingerprint: 'revision-b'),
      source(href: 'OEBPS/Text/another.xhtml'),
      source(cfi: 'epubcfi(/6/4!/4/4,/1:0,/1:2)'),
    ];
    final entries = [
      for (final anchor in anchors)
        store.add(
          term: '帰ろう',
          context: '同一段文字',
          documentId: 'novel',
          textSource: anchor,
        ),
    ];
    expect(entries.map((entry) => entry.id).toSet(), hasLength(4));
    for (var index = 0; index < anchors.length; index++) {
      expect(
        store
            .findMatching(
              term: '帰ろう',
              context: '同一段文字',
              documentId: 'novel',
              textSource: anchors[index],
            )
            ?.id,
        entries[index].id,
      );
    }
    expect(
      store.findMatching(term: '帰ろう', context: '同一段文字', documentId: 'novel'),
      isNull,
    );
    expect(
      store.findMatching(
        term: '帰ろう',
        context: '同一段文字',
        documentId: 'another-novel',
        textSource: anchors.first,
      ),
      isNull,
    );
  });

  test(
    'explicit text edits cannot retarget the source using a rebuilt entry',
    () {
      final db = sqlite3.openInMemory();
      addTearDown(db.dispose);
      final store = SqliteVocabularyStore(db);
      final anchor = source();
      final saved = store.add(
        term: '帰ろう',
        documentId: 'novel',
        textSource: anchor,
      );
      final updated = store.update(
        VocabularyEntry(
          id: saved.id,
          term: saved.term,
          translation: '我们回去吧',
          documentId: 'different-book',
          textSource: source(fingerprint: 'different-revision'),
          createdAt: DateTime.utc(2000),
          updatedAt: DateTime.utc(2000),
        ),
      );
      expect(updated.translation, '我们回去吧');
      expect(updated.documentId, saved.documentId);
      expect(updated.textSource!.toJson(), anchor.toJson());
      expect(updated.createdAt, saved.createdAt);
    },
  );

  test(
    'href-only legacy anchors use quote context without inventing a CFI',
    () {
      final db = sqlite3.openInMemory();
      addTearDown(db.dispose);
      final store = SqliteVocabularyStore(db);
      final first = store.add(
        term: '帰ろう',
        documentId: 'novel',
        textSource: source(cfi: null),
      );
      final other = store.add(
        term: '帰ろう',
        documentId: 'novel',
        textSource: source(cfi: null, prefix: '雨が降ってきた。'),
      );
      expect(other.id, isNot(first.id));
      expect(first.textSource!.cfi, isNull);
      expect(
        store
            .add(
              term: '帰ろう',
              documentId: 'novel',
              textSource: source(cfi: null),
            )
            .id,
        first.id,
      );
    },
  );

  test(
    'EPUB provenance cannot be mixed with comic coordinates or lack an ID',
    () {
      final db = sqlite3.openInMemory();
      addTearDown(db.dispose);
      final store = SqliteVocabularyStore(db);
      final anchor = source();
      for (final id in [null, '', ' ', 'bad\u0000id', 'x' * 257]) {
        expect(
          () => store.add(term: '帰ろう', documentId: id, textSource: anchor),
          throwsArgumentError,
        );
        expect(
          () => store.findMatching(
            term: '帰ろう',
            documentId: id,
            textSource: anchor,
          ),
          throwsArgumentError,
        );
      }
      expect(
        () => store.add(
          term: '帰ろう',
          documentId: 'novel',
          pageId: 'page',
          textSource: anchor,
        ),
        throwsArgumentError,
      );
      expect(
        () => store.add(
          term: '帰ろう',
          documentId: 'novel',
          pageIndex: 0,
          textSource: anchor,
        ),
        throwsArgumentError,
      );
      expect(
        () => store.add(
          term: '帰ろう',
          documentId: 'novel',
          region: NormalizedRect(0, 0, 1, 1),
          textSource: anchor,
        ),
        throwsArgumentError,
      );
      expect(store.list(), isEmpty);
    },
  );

  test('unsafe chapter paths fail before vocabulary mutation', () {
    final db = sqlite3.openInMemory();
    addTearDown(db.dispose);
    final store = SqliteVocabularyStore(db);
    final paths = [
      '',
      '/outside.xhtml',
      '../outside.xhtml',
      'Text/../outside.xhtml',
      'Text/%2e%2e/outside.xhtml',
      'Text/%2e/outside.xhtml',
      'Text/%2Foutside.xhtml',
      'Text/%5Coutside.xhtml',
      'Text/chap\\ter.xhtml',
      'Text//chapter.xhtml',
      'Text/chapter.xhtml?remote=1',
      'https://example.org/chapter.xhtml',
      '//example.org/chapter.xhtml',
      'javascript:alert(1)',
      'data:text/html,hello',
      'Text/%00chapter.xhtml',
      'Text/%zz.xhtml',
      'Text/%ff.xhtml',
    ];
    for (final path in paths) {
      final anchor = source(href: path);
      expect(
        () => store.add(term: '帰ろう', documentId: 'novel', textSource: anchor),
        throwsArgumentError,
        reason: path,
      );
      expect(
        () => VocabularyTextSource.fromJson(anchor.toJson()),
        throwsFormatException,
        reason: path,
      );
    }
    expect(store.list(), isEmpty);
  });

  test('chapter paths decode once and encoded Japanese paths survive', () {
    for (final path in [
      'OEBPS/Text/%E7%AC%AC%E4%BA%8C%E7%AB%A0.xhtml',
      'OEBPS/Text/%E7%AC%AC2%E7%AB%A0.xhtml#section-2',
      'OEBPS/Text/%252e%252e.xhtml',
      'OEBPS/Text/a%23b.xhtml#section-2',
      'OEBPS/Text/100%25.xhtml',
    ]) {
      final anchor = source(href: path);
      expect(
        () => VocabularyTextSource.fromJson(anchor.toJson()),
        returnsNormally,
        reason: path,
      );
      expect(VocabularyTextSource.fromJson(anchor.toJson()).href, path);
    }
  });

  test('invalid and oversized source fields cannot mutate vocabulary', () {
    final db = sqlite3.openInMemory();
    addTearDown(db.dispose);
    final store = SqliteVocabularyStore(db);
    final anchors = [
      source(fingerprint: ''),
      source(fingerprint: 'a' * 513),
      source(fingerprint: 'bad\nrevision'),
      source(href: 'a' * 4097),
      source(cfi: ''),
      source(cfi: 'epubcfi()'),
      source(cfi: '/6/4!/4/2'),
      source(cfi: 'epubcfi(\n/6/4)'),
      source(cfi: 'epubcfi(${'/2' * 2045})'),
      source(quote: ''),
      source(quote: 'あ' * 8193),
      source(quote: 'bad\u0000quote'),
      source(prefix: 'あ' * 129),
      source(suffix: 'あ' * 129),
      source(chapterTitle: 'あ' * 257),
      source(bookTitle: 'あ' * 1025),
    ];
    for (final anchor in anchors) {
      expect(
        () => store.add(term: '帰ろう', documentId: 'novel', textSource: anchor),
        throwsArgumentError,
      );
    }
    expect(store.list(), isEmpty);
  });

  test(
    'damaged source JSON keeps personal text readable without a return target',
    () {
      final db = sqlite3.openInMemory();
      addTearDown(db.dispose);
      final store = SqliteVocabularyStore(db);
      final saved = store.add(
        term: '帰ろう',
        notes: '我的笔记不能丢',
        documentId: 'novel',
        textSource: source(),
      );
      for (final bad in [
        '{',
        '[]',
        '{}',
        jsonEncode({...source().toJson(), 'cfi': 12}),
        jsonEncode({...source().toJson(), 'href': '../other.xhtml'}),
        jsonEncode({...source().toJson(), 'quote': 'あ' * 8193}),
        'x' * 196609,
      ]) {
        db.execute(
          'UPDATE reading_vocabulary SET text_source_json=? WHERE id=?',
          [bad, saved.id],
        );
        final restored = store.get(saved.id)!;
        expect(restored.notes, saved.notes);
        expect(restored.term, saved.term);
        expect(restored.textSource, isNull);
        expect(store.list().single.id, saved.id);
      }
    },
  );

  test('removing the EPUB document does not delete its saved study text', () {
    final db = sqlite3.openInMemory();
    addTearDown(db.dispose);
    final store = SqliteVocabularyStore(db);
    db.execute('''INSERT INTO documents
      (id,format,page_count,fingerprint,created_at,updated_at)
      VALUES ('novel','epub',1,'revision-a','2026-11-19','2026-11-19')''');
    final anchor = source();
    final saved = store.add(
      term: '帰ろう',
      documentId: 'novel',
      textSource: anchor,
      translation: '回去吧',
      notes: '保留',
    );
    SqliteTranslationStore(db).clearMachineCaches();
    db.execute('DELETE FROM documents WHERE id=?', ['novel']);
    final restored = store.get(saved.id)!;
    expect(restored.notes, '保留');
    expect(restored.textSource!.toJson(), anchor.toJson());
    expect(db.select('PRAGMA foreign_key_check'), isEmpty);
  });

  test(
    'imported mixed or missing source identity disables the return target',
    () {
      final db = sqlite3.openInMemory();
      addTearDown(db.dispose);
      final store = SqliteVocabularyStore(db);
      final saved = store.add(
        term: '帰ろう',
        notes: '保留记录',
        documentId: 'novel',
        textSource: source(),
      );
      for (final values in [
        [null, null, null],
        ['novel', 'comic-page', null],
        ['novel', null, 0],
      ]) {
        db.execute(
          '''UPDATE reading_vocabulary SET
        document_id=?,page_id=?,page_index=? WHERE id=?''',
          [...values, saved.id],
        );
        final restored = store.get(saved.id)!;
        expect(restored.textSource, isNull);
        expect(restored.notes, saved.notes);
      }
    },
  );
}
