import 'dart:convert';

import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

import 'schema_test_utils.dart';

const fingerprint =
    'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
const changedFingerprint =
    'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';
const bookId = DocumentId('book');
const seriesId = SeriesId('series');
const publicationId = PublicationId('volume');

List<DocumentPage> pages({bool swapped = false, String idPrefix = 'page'}) => [
  for (var index = 0; index < 3; index++)
    DocumentPage(
      id: PageId('$idPrefix-${swapped && index < 2 ? 1 - index : index}'),
      pageIndex: index,
      sourceName: '${swapped && index < 2 ? 1 - index : index}.jpg',
      locator: SourcePageLocator(
        entryName: '${swapped && index < 2 ? 1 - index : index}.jpg',
        entryOccurrence: 0,
        archiveOrder: index,
        uncompressedSize: 20,
        crc32: index + 1,
      ),
    ),
];

SqliteLibraryCatalog catalog(Database db, {String idPrefix = 'page'}) {
  final result = SqliteLibraryCatalog(db);
  result.add(
    LibraryEntry(
      series: Series(id: seriesId, title: '原系列', author: '原作者'),
      publication: const Publication(
        id: publicationId,
        seriesId: seriesId,
        title: '原卷名',
        number: 1,
      ),
      document: Document(
        id: bookId,
        format: DocumentFormat.cbz,
        pageCount: 3,
        fingerprint: fingerprint,
        pages: pages(idPrefix: idPrefix),
      ),
    ),
  );
  addTearDown(result.close);
  return result;
}

EditorialContent content({String title = '手改章节', int index = 1}) =>
    EditorialContent(
      overridesChapters: true,
      chapters: [
        EditorialChapter(
          id: 'chapter',
          title: title,
          pageIndex: index,
          pageId: 'page-1',
          resource: '1.jpg',
        ),
      ],
    );

EditorialState save(
  SqliteLibraryCatalog db,
  EditorialContent value, {
  String actor = 'device-a',
}) => db.saveEditorial(
  bookId,
  value,
  actor: actor,
  expectedRevision: db.editorialState(bookId).revision,
);

void main() {
  late Database db;
  late SqliteLibraryCatalog store;
  setUp(() {
    db = sqlite3.openInMemory();
    store = catalog(db);
  });

  test(
    'v30 migration is additive and runs through the normal version gate',
    () {
      final prior = <String, List<Map<String, Object?>>>{};
      for (final table in db.select(
        "SELECT name FROM sqlite_master WHERE type='table' ORDER BY name",
      )) {
        final name = table['name'] as String;
        if (name.startsWith('document_editorial')) continue;
        prior[name] = db
            .select('SELECT * FROM $name ORDER BY rowid')
            .map((r) => Map<String, Object?>.from(r))
            .toList();
      }
      db.execute('DROP TABLE document_editorial_drafts');
      db.execute('DROP TABLE document_editorial_state');
      dropCompanionSchema(db);
      db.userVersion = 30;
      migrateComicNotesDatabase(db);
      expect(db.userVersion, comicNotesSchemaVersion);
      for (final table in prior.entries) {
        expect(
          db.select('SELECT * FROM ${table.key} ORDER BY rowid'),
          table.value,
        );
      }
      expect(db.select('PRAGMA foreign_key_check'), isEmpty);
      expect(store.editorialState(bookId).heads, isEmpty);
    },
  );

  test('save preserves identities progress notes and original pages', () {
    store.updateProgress(
      DocumentProgress(
        documentId: bookId,
        pageIndex: 2,
        completed: true,
        updatedAt: DateTime.utc(2026),
      ),
    );
    SqliteAnnotationStore(db).save(
      Annotation(
        id: 'note',
        documentId: bookId,
        pageId: const PageId('page-1'),
        kind: AnnotationKind.pageNote,
        body: '我的笔记',
        createdAt: DateTime.utc(2026),
        updatedAt: DateTime.utc(2026),
      ),
    );
    final protectedTables = [
      'documents',
      'document_pages',
      'reading_progress',
      'annotations',
    ];
    final before = {
      for (final table in protectedTables)
        table: db
            .select('SELECT * FROM $table')
            .map(Map<String, Object?>.from)
            .toList(),
    };
    save(store, content());
    for (final table in protectedTables) {
      expect(db.select('SELECT * FROM $table'), before[table], reason: table);
    }
    expect(store.chapterCache(bookId)!.chapters.single.title, '手改章节');
    expect(
      store.exportChapterDirectories().single.chapters.single.pageIndex,
      1,
    );
  });

  test('refreshing native chapter cache cannot replace a manual directory', () {
    save(store, content());
    store.saveChapterCache(
      bookId,
      DocumentChapterCacheEntry(
        sourceVersion: 'refreshed',
        fingerprint: fingerprint,
        pageCount: 3,
        chapters: const [(title: '原文件新目录', pageIndex: 0)],
      ),
    );
    expect(store.chapterCache(bookId)!.chapters.single.title, '手改章节');
    expect(
      store.exportChapterDirectories().single.chapters.single.title,
      '手改章节',
    );
    expect(
      db
          .select('SELECT chapters FROM document_chapter_cache')
          .single['chapters'],
      contains('原文件新目录'),
    );
    save(store, EditorialContent());
    expect(store.chapterCache(bookId)!.chapters.single.title, '原文件新目录');
  });

  test(
    'metadata-only editing without a local scan preserves known shared chapters',
    () {
      store.mergeChapterDirectories([
        LibraryChapterDirectory(
          documentId: bookId,
          format: DocumentFormat.cbz,
          fingerprint: fingerprint,
          pageCount: 3,
          updatedAt: DateTime.utc(2026),
          chapters: const [(title: '已同步章节', pageIndex: 2)],
        ),
      ]);
      save(
        store,
        EditorialContent(metadata: {EditorialField.publisher: '已核实出版社'}),
      );
      expect(
        store.exportChapterDirectories().single.chapters.single.title,
        '已同步章节',
      );
      expect(
        store.chapterCache(bookId, offline: true)!.chapters.single.pageIndex,
        2,
      );
    },
  );

  test('intentional empty directory remains empty after refresh and sync', () {
    save(store, EditorialContent(overridesChapters: true));
    store.saveChapterCache(
      bookId,
      DocumentChapterCacheEntry(
        sourceVersion: 'new',
        fingerprint: fingerprint,
        pageCount: 3,
        chapters: const [(title: '章节', pageIndex: 0)],
      ),
    );
    expect(store.chapterCache(bookId)!.chapters, isEmpty);
    expect(store.exportChapterDirectories().single.chapters, isEmpty);
  });

  test('save projects stable page IDs instead of stale ordinal positions', () {
    store.saveDocumentPages(bookId, pages(swapped: true));
    final saved = save(store, content());
    expect(saved.heads.single.content.chapters.single.pageIndex, 0);
    expect(store.chapterCache(bookId)!.chapters.single.pageIndex, 0);
  });

  test(
    'missing page anchors fail without writing a state or consuming draft',
    () {
      final invalid = EditorialContent(
        overridesChapters: true,
        chapters: [
          EditorialChapter(
            id: 'bad',
            title: '待修复',
            pageIndex: 1,
            pageId: 'missing',
            resource: 'missing.jpg',
          ),
        ],
      );
      store.saveEditorialDraft(
        bookId,
        invalid,
        fingerprint: fingerprint,
        baseRevision: store.editorialState(bookId).revision,
      );
      expect(() => save(store, invalid), throwsStateError);
      expect(store.editorialState(bookId).heads, isEmpty);
      expect(
        store.editorialDraft(bookId)!.content.chapters.single.title,
        '待修复',
      );
    },
  );

  test(
    'stale revision rejects the complete transaction and preserves draft',
    () {
      final old = store.editorialState(bookId);
      save(store, content(title: '其他窗口保存'));
      store.saveEditorialDraft(
        bookId,
        content(),
        fingerprint: fingerprint,
        baseRevision: old.revision,
      );
      expect(
        () => store.saveEditorial(
          bookId,
          content(),
          actor: 'device-a',
          expectedRevision: old.revision,
        ),
        throwsStateError,
      );
      expect(store.editorialContent(bookId)!.chapters.single.title, '其他窗口保存');
      expect(store.editorialDraft(bookId), isNotNull);
    },
  );

  test('metadata updates existing product records and locks manual fields', () {
    final old = store.editorialState(bookId);
    final fields = store.libraryEditorialFields(bookId);
    final values = <EditorialField, String?>{
      EditorialField.writer: '手改作者',
      EditorialField.title: '手改卷名',
      EditorialField.edition: '台版 · 彩版',
      EditorialField.number: '12',
    };
    store.saveEditorial(
      bookId,
      EditorialContent(
        metadata: {
          ...values,
          EditorialField.releaseDate: '2025-02-28',
          EditorialField.japaneseReleaseDate: '2024-10-01',
          EditorialField.publisher: '当前版本出版社',
        },
      ),
      actor: 'device-a',
      expectedRevision: old.revision,
      libraryChanges: values,
      expectedLibraryFields: fields,
    );
    final entry = store.summaryForDocument(bookId)!;
    expect(entry.series.author, '手改作者');
    expect(entry.publication.title, '手改卷名');
    expect(entry.publication.number, 12);
    expect(entry.edition, '台版 · 彩版');
    expect(
      db.select("SELECT * FROM series_field_locks WHERE field='author'"),
      hasLength(1),
    );
    expect(
      store.editorialContent(bookId)!.metadata[EditorialField.releaseDate],
      '2025-02-28',
    );
  });

  test(
    'reimport preserves manually edited shared fields including a cleared volume number',
    () {
      final existing = store.browseDocument(bookId)!;
      final expected = store.libraryEditorialFields(bookId);
      const edits = {
        EditorialField.seriesTitle: '手改系列',
        EditorialField.writer: '手改作者',
        EditorialField.number: null,
      };
      store.saveEditorial(
        bookId,
        EditorialContent(metadata: edits),
        actor: 'a',
        expectedRevision: store.editorialState(bookId).revision,
        libraryChanges: edits,
        expectedLibraryFields: expected,
      );
      store.add(existing);
      final after = store.summaryForDocument(bookId)!;
      expect(after.series.title, '手改系列');
      expect(after.series.author, '手改作者');
      expect(after.publication.number, isNull);
      expect(
        store
            .editorialContent(bookId)!
            .metadata
            .containsKey(EditorialField.number),
        isTrue,
      );
    },
  );

  test(
    'changed library fields reject saved metadata without partial chapter write',
    () {
      final old = store.editorialState(bookId);
      final expected = store.libraryEditorialFields(bookId);
      store.savePublicationTitle(publicationId, '外部改名');
      final value = content().copyWith(
        metadata: {EditorialField.title: '编辑器改名'},
      );
      expect(
        () => store.saveEditorial(
          bookId,
          value,
          actor: 'device-a',
          expectedRevision: old.revision,
          libraryChanges: {EditorialField.title: '编辑器改名'},
          expectedLibraryFields: expected,
        ),
        throwsStateError,
      );
      expect(store.editorialState(bookId).heads, isEmpty);
      expect(store.summaryForDocument(bookId)!.publication.title, '外部改名');
    },
  );

  test(
    'unapplied product fields cannot become a contradictory editorial overlay',
    () {
      expect(
        () => save(
          store,
          EditorialContent(metadata: {EditorialField.title: '只改影子记录'}),
        ),
        throwsStateError,
      );
      expect(store.editorialState(bookId).heads, isEmpty);
    },
  );

  test(
    'different content keeps previous revisions separate and does not rebind',
    () {
      save(store, content());
      db.execute('UPDATE documents SET fingerprint=? WHERE id=?', [
        changedFingerprint,
        bookId.value,
      ]);
      expect(store.editorialState(bookId).heads, isEmpty);
      expect(store.editorialContent(bookId), isNull);
      expect(
        store
            .unmatchedEditorialStates(bookId)
            .single
            .heads
            .single
            .content
            .chapters
            .single
            .title,
        '手改章节',
      );
      expect(store.exportChapterDirectories(), isEmpty);
      expect(
        () => store.saveEditorialDraft(
          bookId,
          content(),
          fingerprint: fingerprint,
          baseRevision: 'old',
        ),
        throwsStateError,
      );
    },
  );

  test('new manifest keeps the six-element legacy directory readable', () {
    save(store, content());
    final directory = store.exportChapterDirectories().single;
    final legacy = directory.toJson() as List;
    expect(legacy, hasLength(6));
    final readByOldClient = LibraryChapterDirectory.fromJson(
      jsonDecode(jsonEncode(legacy)),
    );
    expect(readByOldClient.chapters.single.title, '手改章节');
    expect(readByOldClient.editorial, isNull);
    final extended = LibraryChapterDirectory.fromEditorialJson(
      jsonDecode(jsonEncode(directory.toEditorialJson())),
    );
    expect(extended.editorial!.revision, directory.editorial!.revision);
  });

  test('extended directory rejects an editorial fingerprint mismatch', () {
    save(store, content());
    final raw =
        jsonDecode(
              jsonEncode(
                store.exportChapterDirectories().single.toEditorialJson(),
              ),
            )
            as Map<String, dynamic>;
    (raw['state'] as Map)['fingerprint'] = changedFingerprint;
    expect(
      () => LibraryChapterDirectory.fromEditorialJson(raw),
      throwsFormatException,
    );
  });

  test('concurrent offline edits retain both heads until explicit review', () {
    final otherDb = sqlite3.openInMemory();
    final other = catalog(otherDb, idPrefix: 'other');
    save(store, content(title: 'A版本'), actor: 'device-a');
    final candidate = content(title: 'B版本').copyWith(
      chapters: [
        content(title: 'B版本').chapters.single.copyWith(pageId: 'other-1'),
      ],
    );
    save(other, candidate, actor: 'device-b');
    final incoming = LibraryChapterDirectory.fromEditorialJson(
      jsonDecode(
        jsonEncode(other.exportChapterDirectories().single.toEditorialJson()),
      ),
    );
    expect(store.mergeChapterDirectories([incoming]), 1);
    expect(store.editorialState(bookId).heads, hasLength(2));
    expect(store.editorialState(bookId).hasConflicts, isTrue);
    expect(store.editorialContent(bookId)!.chapters.single.title, 'A版本');
    expect(() => save(store, content(title: '合并')), throwsStateError);
    final current = store.editorialState(bookId);
    final merged = store.saveEditorial(
      bookId,
      content(title: '审核后版本'),
      actor: 'device-a',
      expectedRevision: current.revision,
      resolveConflicts: true,
    );
    expect(merged.hasConflicts, isFalse);
    expect(other.mergeChapterDirectories(store.exportChapterDirectories()), 1);
    expect(other.editorialContent(bookId)!.chapters.single.title, '审核后版本');
    expect(other.chapterCache(bookId)!.chapters.single.pageIndex, 1);
  });

  test(
    'a device without a local page map relays chapters and revalidates attached pages',
    () {
      save(store, content());
      final peerDb = sqlite3.openInMemory();
      final peer = catalog(peerDb, idPrefix: 'peer');
      peerDb.execute('DELETE FROM document_pages WHERE document_id=?', [
        bookId.value,
      ]);
      expect(peer.mergeChapterDirectories(store.exportChapterDirectories()), 1);
      expect(
        peer.exportChapterDirectories().single.chapters.single.title,
        '手改章节',
      );
      expect(
        peer.chapterCache(bookId, offline: true)!.chapters.single.pageIndex,
        1,
      );
      peer.saveDocumentPages(bookId, pages(idPrefix: 'attached'));
      expect(
        peer.exportChapterDirectories().single.chapters.single.pageIndex,
        1,
      );
      peer.saveDocumentPages(bookId, [
        for (var i = 0; i < 3; i++)
          DocumentPage(
            id: PageId('wrong-$i'),
            pageIndex: i,
            sourceName: 'wrong-$i.jpg',
            locator: pages()[i].locator,
          ),
      ]);
      expect(peer.chapterCache(bookId)!.chapters, isEmpty);
      expect(
        peer.exportChapterDirectories().single.chapters.single.pageIndex,
        1,
      );
      expect(peer.editorialContent(bookId)!.chapters.single.title, '手改章节');
    },
  );

  test('offline metadata edits retain the complete synchronized directory', () {
    save(store, content());
    final peerDb = sqlite3.openInMemory();
    final peer = catalog(peerDb, idPrefix: 'peer');
    peerDb.execute('DELETE FROM document_pages WHERE document_id=?', [
      bookId.value,
    ]);
    peer.mergeChapterDirectories(store.exportChapterDirectories());
    final before = peer.editorialContent(bookId)!;
    final saved = save(
      peer,
      before.copyWith(
        metadata: {EditorialField.publisher: '离线核实的出版社'},
        provenance: {EditorialField.publisher: '用户手动编辑'},
      ),
      actor: 'offline-peer',
    );
    expect(saved.heads.single.content.overridesChapters, isTrue);
    expect(
      saved.heads.single.content.chapters.map((chapter) => chapter.toJson()),
      before.chapters.map((chapter) => chapter.toJson()),
    );
    expect(
      saved.heads.single.content.metadata[EditorialField.publisher],
      '离线核实的出版社',
    );
    expect(peer.pagesForDocument(bookId), isEmpty);
    expect(peer.chapterCache(bookId)!.chapters.single.title, '手改章节');
    store.mergeChapterDirectories(peer.exportChapterDirectories());
    expect(
      store.editorialContent(bookId)!.metadata[EditorialField.publisher],
      '离线核实的出版社',
    );
    expect(store.chapterCache(bookId)!.chapters.single.pageIndex, 1);
  });

  test('offline fresh metadata retains the implicit native directory', () {
    db.execute('DELETE FROM document_pages WHERE document_id=?', [
      bookId.value,
    ]);
    final saved = save(
      store,
      EditorialContent(metadata: {EditorialField.publisher: '仅改资料'}),
    );
    expect(saved.heads.single.content.overridesChapters, isFalse);
    expect(saved.heads.single.content.chapters, isEmpty);
    expect(
      store.editorialContent(bookId)!.metadata[EditorialField.publisher],
      '仅改资料',
    );
  });

  test('offline metadata cannot introduce even an empty manual override', () {
    db.execute('DELETE FROM document_pages WHERE document_id=?', [
      bookId.value,
    ]);
    expect(
      () => save(store, EditorialContent(overridesChapters: true)),
      throwsStateError,
    );
    expect(store.editorialState(bookId).heads, isEmpty);
  });

  test(
    'offline metadata cannot change any directory field or chapter order',
    () {
      final original = content().copyWith(
        chapters: [
          content().chapters.single,
          EditorialChapter(
            id: 'child',
            title: '子章节',
            pageIndex: 2,
            pageId: 'page-2',
            resource: '2.jpg',
            parentId: 'chapter',
            source: 'ocr-title',
            evidence: '原识别行',
          ),
        ],
      );
      final before = save(store, original);
      db.execute('DELETE FROM document_pages WHERE document_id=?', [
        bookId.value,
      ]);
      final metadata = original.copyWith(
        metadata: {EditorialField.publisher: '不能夹带改目录'},
      );
      final changed = <String, EditorialContent>{
        'override': metadata.copyWith(overridesChapters: false),
        'deletion': metadata.copyWith(chapters: const []),
        'order': metadata.copyWith(chapters: original.chapters.reversed),
        'parent': metadata.copyWith(
          chapters: [
            original.chapters.first,
            original.chapters.last.copyWith(clearParent: true),
          ],
        ),
        for (final field in <String, Object?>{
          'title': '新名称',
          'page': 0,
          'pageId': 'page-0',
          'resource': '0.jpg',
          'number': '3',
          'source': 'filename',
          'evidence': '新证据',
        }.entries)
          field.key: metadata.copyWith(
            chapters: [
              EditorialChapter.fromJson({
                ...original.chapters.first.toJson(),
                field.key: field.value,
              }),
              original.chapters.last,
            ],
          ),
      };
      for (final candidate in changed.entries) {
        expect(
          () => save(store, candidate.value),
          throwsStateError,
          reason: candidate.key,
        );
      }
      expect(store.editorialState(bookId).revision, before.revision);
      expect(store.editorialContent(bookId)!.metadata, isEmpty);
    },
  );

  test('offline stale revision rejects metadata and preserves its draft', () {
    final old = save(store, content());
    db.execute('DELETE FROM document_pages WHERE document_id=?', [
      bookId.value,
    ]);
    final changed = content().copyWith(
      metadata: {EditorialField.publisher: '其他窗口已保存'},
    );
    final current = save(store, changed);
    final draft = content().copyWith(
      metadata: {EditorialField.publisher: '旧窗口内容'},
    );
    store.saveEditorialDraft(
      bookId,
      draft,
      fingerprint: fingerprint,
      baseRevision: old.revision,
    );
    expect(
      () => store.saveEditorial(
        bookId,
        draft,
        actor: 'stale-window',
        expectedRevision: old.revision,
      ),
      throwsStateError,
    );
    expect(store.editorialState(bookId).revision, current.revision);
    expect(store.editorialDraft(bookId)!.baseRevision, old.revision);
  });

  test(
    'offline metadata cannot select or resolve concurrent chapter heads',
    () {
      save(store, content(title: '本机目录'));
      final peer = catalog(sqlite3.openInMemory());
      save(peer, content(title: '另一目录'), actor: 'peer');
      store.mergeChapterDirectories(peer.exportChapterDirectories());
      db.execute('DELETE FROM document_pages WHERE document_id=?', [
        bookId.value,
      ]);
      final before = store.editorialState(bookId);
      for (final resolve in [false, true]) {
        expect(
          () => store.saveEditorial(
            bookId,
            store
                .editorialContent(bookId)!
                .copyWith(metadata: {EditorialField.publisher: '未核对页面'}),
            actor: 'offline-reviewer',
            expectedRevision: before.revision,
            resolveConflicts: resolve,
          ),
          throwsStateError,
        );
      }
      expect(store.editorialState(bookId).revision, before.revision);
      expect(store.editorialState(bookId).heads, hasLength(2));
    },
  );

  test('offline metadata never transfers a directory to a new fingerprint', () {
    save(store, content());
    db.execute('DELETE FROM document_pages WHERE document_id=?', [
      bookId.value,
    ]);
    db.execute('UPDATE documents SET fingerprint=? WHERE id=?', [
      changedFingerprint,
      bookId.value,
    ]);
    expect(
      () => save(
        store,
        content().copyWith(metadata: {EditorialField.publisher: '旧文件资料'}),
      ),
      throwsStateError,
    );
    expect(store.editorialState(bookId).heads, isEmpty);
    expect(store.unmatchedEditorialStates(bookId), hasLength(1));
  });

  test('offline metadata rejects changed page counts before writing', () {
    save(store, content());
    db.execute('DELETE FROM document_pages WHERE document_id=?', [
      bookId.value,
    ]);
    db.execute('UPDATE documents SET page_count=4 WHERE id=?', [bookId.value]);
    expect(
      () => save(
        store,
        content().copyWith(metadata: {EditorialField.publisher: '旧页数资料'}),
      ),
      throwsStateError,
    );
    final persisted = EditorialState.fromJson(
      jsonDecode(
        db.select('SELECT state FROM document_editorial_state').single['state']
            as String,
      ),
    );
    expect(persisted.pageCount, 3);
    expect(persisted.heads.single.content.metadata, isEmpty);
  });

  test(
    'a present invalid page map cannot use the offline metadata exception',
    () {
      final before = save(store, content());
      store.saveDocumentPages(bookId, [
        for (var i = 0; i < 3; i++)
          DocumentPage(
            id: PageId('wrong-$i'),
            pageIndex: i,
            sourceName: 'wrong-$i.jpg',
            locator: pages()[i].locator,
          ),
      ]);
      expect(
        () => save(
          store,
          content().copyWith(metadata: {EditorialField.publisher: '映射已坏'}),
        ),
        throwsStateError,
      );
      expect(store.editorialState(bookId).revision, before.revision);
      expect(store.chapterCache(bookId)!.chapters, isEmpty);
    },
  );

  test(
    'legacy projection advances monotonically even when an editor clock goes backwards',
    () {
      store.saveChapterCache(
        bookId,
        DocumentChapterCacheEntry(
          sourceVersion: 'source',
          fingerprint: fingerprint,
          pageCount: 3,
          chapters: const [(title: '原章节', pageIndex: 0)],
        ),
      );
      final original = store.exportChapterDirectories().single;
      final blank = store.editorialState(bookId);
      final edited = blank.edit(
        content(),
        actor: 'old-clock',
        expectedRevision: blank.revision,
        now: DateTime.utc(2000),
      );
      final incoming = LibraryChapterDirectory(
        documentId: bookId,
        format: DocumentFormat.cbz,
        fingerprint: fingerprint,
        pageCount: 3,
        updatedAt: DateTime.utc(2000),
        chapters: const [(title: '手改章节', pageIndex: 1)],
        editorial: edited,
      );
      store.mergeChapterDirectories([incoming]);
      final projected = store.exportChapterDirectories().single;
      expect(projected.updatedAt.isAfter(original.updatedAt), isTrue);
      store.saveChapterCache(
        bookId,
        DocumentChapterCacheEntry(
          sourceVersion: 'source',
          fingerprint: fingerprint,
          pageCount: 3,
          chapters: const [(title: '原章节', pageIndex: 0)],
        ),
      );
      expect(
        store.exportChapterDirectories().single.updatedAt,
        projected.updatedAt,
      );
    },
  );

  test('legacy later snapshots cannot resurrect deleted manual chapters', () {
    save(store, EditorialContent(overridesChapters: true));
    final later = LibraryChapterDirectory(
      documentId: bookId,
      format: DocumentFormat.cbz,
      fingerprint: fingerprint,
      pageCount: 3,
      updatedAt: DateTime.utc(2099),
      chapters: const [(title: '旧设备的目录', pageIndex: 1)],
    );
    expect(store.mergeChapterDirectories([later]), 0);
    expect(store.chapterCache(bookId)!.chapters, isEmpty);
    expect(store.editorialState(bookId).heads, hasLength(1));
  });

  test(
    'rolled-back outer transaction emits no chapter signal or persisted revision',
    () {
      var signals = 0;
      final listener = store.chapterDirectoryChanges.listen((_) => signals++);
      addTearDown(listener.cancel);
      expect(
        () => store.commitOrganizationChanges(() {
          save(store, content());
          throw StateError('abort');
        }),
        throwsStateError,
      );
      expect(store.editorialState(bookId).heads, isEmpty);
      expect(signals, 0);
      save(store, content());
      expect(signals, 1);
    },
  );
}
