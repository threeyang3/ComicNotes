import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:archive/archive.dart';
import 'package:comicnotes/features/editorial/chapter_candidates.dart';
import 'package:comicnotes/features/editorial/editorial_entry.dart';
import 'package:comicnotes/features/editorial/editorial_session.dart';
import 'package:comicnotes/features/library/series_chapter_loader.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_editorial_native/comicnotes_editorial_native.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'editorial_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late EditorialFixture fixture;
  late EditorialTestNative native;
  late EditorialSession session;
  setUp(() {
    fixture = EditorialFixture();
    native = EditorialTestNative();
    session = EditorialSession(
      catalog: fixture.catalog,
      document: fixture.document,
      native: native,
      localPath: null,
    );
    addTearDown(fixture.close);
  });

  test(
    'save library metadata and chapters, preserving stable anchors and file values',
    () async {
      session.setField(EditorialField.title, '确认卷名');
      session.replaceChapters([
        EditorialChapter(
          id: 'new',
          title: '第三话',
          pageIndex: 0,
          pageId: 'page-2',
          resource: 'Chapter 2/2.png',
        ),
      ]);
      await session.save();
      expect(
        fixture.catalog.browseDocument(editorialBook)!.publication.title,
        '确认卷名',
      );
      expect(
        fixture.catalog.chapterCache(editorialBook)!.chapters.single.pageIndex,
        2,
      );
      expect(session.history.current.chapters.single.pageIndex, 2);
      expect(session.dirty, isFalse);
      expect(fixture.document.embeddedComicInfo!.title, '文件卷名');
    },
  );

  test('async actor acquisition rechecks concurrent catalog edits', () async {
    final ready = Completer<void>();
    native.onIdentity = () => ready.future;
    session.setField(EditorialField.publisher, '第一窗口');
    final saving = session.save();
    final expected = expectLater(saving, throwsStateError);
    fixture.catalog.saveEditorial(
      editorialBook,
      EditorialContent(metadata: {EditorialField.publisher: '第二窗口'}),
      actor: 'other-device',
      expectedRevision: session.state.revision,
    );
    ready.complete();
    await expected;
    expect(
      fixture.catalog
          .editorialContent(editorialBook)!
          .metadata[EditorialField.publisher],
      '第二窗口',
    );
    expect(session.dirty, isTrue);
  });

  test(
    'saving a reviewed proposal checks series identity after actor lookup',
    () async {
      final pending = Completer<void>();
      native.onIdentity = () => pending.future;
      final current = session.history.current;
      final saving = session.save(
        proposedContent: current.copyWith(
          metadata: {EditorialField.japaneseIsbn: '9780306406157'},
        ),
      );
      final expected = expectLater(saving, throwsStateError);
      fixture.catalog.saveSeries(
        Series(id: editorialSeries, title: '并发改名', author: '手工作者'),
      );
      pending.complete();
      await expected;
      expect(fixture.catalog.editorialContent(editorialBook), isNull);
      expect(session.history.current, same(current));
      expect(session.dirty, isFalse);
    },
  );

  test(
    'draft and JSON proposals keep document and content identity boundaries',
    () {
      session.setField(EditorialField.isbn, '9780306406157');
      session.saveDraft();
      expect(
        fixture.catalog
            .editorialDraft(editorialBook)!
            .content
            .metadata[EditorialField.isbn],
        '9780306406157',
      );
      final proposal = jsonDecode(session.exportJSON()) as Map<String, dynamic>;
      proposal['documentId'] = 'another-book';
      expect(
        () => session.loadProposal(jsonEncode(proposal)),
        throwsFormatException,
      );
      proposal['documentId'] = editorialBook.value;
      proposal['content']['chapters'][0]['pageId'] = 'missing-page';
      proposal['content']['chapters'][0]['resource'] = 'missing-resource';
      expect(
        () => session.loadProposal(jsonEncode(proposal)),
        throwsFormatException,
      );
    },
  );

  test(
    'refreshed chapter loader returns the manually reviewed projection',
    () async {
      session.replaceChapters([
        EditorialChapter(
          id: 'manual',
          title: '人工修订',
          pageIndex: 1,
          pageId: 'page-1',
          resource: 'Chapter 1/1.png',
        ),
      ]);
      await session.save();
      fixture.database.execute('DELETE FROM document_chapter_cache');
      final loader = SeriesChapterLoader(
        catalog: fixture.catalog,
        openDocument: (_) async => fixture.document,
      );
      final chapters = await loader.load(
        editorialBook,
        CancellationController().token,
      );
      expect(chapters.single.title, '人工修订');
      expect(chapters.single.pageIndex, 1);
    },
  );

  test(
    'filename candidates use chapter folders once and never commit automatically',
    () {
      final candidates = filenameChapterCandidates(fixture.document);
      expect(candidates.map((c) => c.chapter.title), [
        'Chapter 1',
        'Chapter 2',
      ]);
      expect(candidates.map((c) => c.chapter.pageIndex), [0, 2]);
      expect(session.history.current.chapters.single.title, '原始章节');
    },
  );

  test(
    'OCR printed page numbers require explicit mapping before candidate merge',
    () {
      final candidates = ocrChapterCandidates(
        ['第三十一话', 'Chapter 32 …… 45'],
        fixture.document,
        0,
      );
      expect(candidates, hasLength(2));
      expect(candidates.last.pageReviewed, isFalse);
      expect(candidates.last.printedPage, 45);
      expect(() => mergeChapterCandidates([], candidates), throwsStateError);
      final reviewed = candidates.last.reviewed(
        candidates.last.chapter.copyWith(
          pageIndex: 2,
          pageId: 'page-2',
          resource: 'Chapter 2/2.png',
        ),
      );
      expect(mergeChapterCandidates([], [reviewed]).single.pageIndex, 2);
      expect(
        mergeChapterCandidates([reviewed.chapter], [reviewed]),
        hasLength(1),
      );
    },
  );

  test(
    'associated series date and publisher are not volume edition suggestions',
    () {
      final values = editorialSourceSuggestions({
        'id': 42,
        'name': '原文名',
        'name_cn': '中文名',
        'author': '作者',
        'releaseDate': '1999-01-01',
        'publisher': '系列出版社',
      });
      expect(
        values.any(
          (v) =>
              v.field == EditorialField.releaseDate ||
              v.field == EditorialField.japaneseReleaseDate ||
              v.field == EditorialField.publisher,
        ),
        isFalse,
      );
      expect(values.first.url, 'https://bgm.tv/subject/42');
    },
  );

  test('linked Japanese metadata never suggests a same-number Bangumi URL', () {
    const data = {'provider': 'ja_wikipedia', 'id': 42, 'name': '原文名'};
    const link = 'https://ja.wikipedia.org/wiki/ONE_PIECE';
    final values = editorialSourceSuggestions({...data, 'url': link});
    expect(
      values.where((v) => v.field == EditorialField.sourceLinks).single.value,
      link,
    );
    expect(values.first.source, contains('日文维基百科'));
    expect(values.first.url, link);
    for (final invalid in [null, 'https://bgm.tv/subject/42']) {
      final unlinked = editorialSourceSuggestions({...data, 'url': ?invalid});
      expect(unlinked.single.field, EditorialField.originalTitle);
      expect(unlinked.single.url, isNull);
    }
  });

  test('old drafts and proposals require explicit comparison consent', () {
    session.setField(EditorialField.publisher, '旧草稿出版社');
    session.saveDraft();
    final oldProposal = session.exportJSON();
    final updated = session.state.edit(
      EditorialContent(metadata: {EditorialField.publisher: '新修订出版社'}),
      actor: 'other-device',
      expectedRevision: session.state.revision,
    );
    fixture.catalog.mergeChapterDirectories([
      LibraryChapterDirectory(
        documentId: editorialBook,
        format: fixture.catalog.browseDocument(editorialBook)!.document.format,
        fingerprint: fixture.document.fingerprint,
        pageCount: fixture.document.pageCount,
        updatedAt: DateTime.now().toUtc(),
        chapters: const [],
        editorial: updated,
      ),
    ]);
    final latest = EditorialSession(
      catalog: fixture.catalog,
      document: fixture.document,
      native: native,
      localPath: null,
    );
    expect(() => latest.restoreDraft(), throwsStateError);
    expect(() => latest.loadProposal(oldProposal), throwsStateError);
    expect(latest.history.current.metadata[EditorialField.publisher], '新修订出版社');
    latest.restoreDraft(acceptStaleBase: true);
    expect(latest.history.current.metadata[EditorialField.publisher], '旧草稿出版社');
    latest.loadProposal(oldProposal, acceptStaleBase: true);
  });

  Future<(EditorialFixture, _ExportNative, File)> exportFixture() async {
    final root = await Directory.systemTemp.createTemp(
      'manjian-editorial-export-',
    );
    final source = File('${root.path}/book.cbz');
    final archive = Archive();
    for (var i = 0; i < 3; i++) {
      archive.addFile(
        ArchiveFile.bytes(
          '$i.png',
          image.encodePng(image.Image(width: 10 + i, height: 20)),
        ),
      );
    }
    archive.addFile(
      ArchiveFile.bytes(
        'ComicInfo.xml',
        utf8.encode('<ComicInfo><Title>Original</Title></ComicInfo>'),
      ),
    );
    await source.writeAsBytes(ZipEncoder().encode(archive));
    final document = await CbzDocument.open(source.path, id: editorialBook);
    final fixture = EditorialFixture(document: document);
    final writer = _ExportNative(root);
    addTearDown(() async {
      await fixture.close();
      await root.delete(recursive: true);
    });
    return (fixture, writer, source);
  }

  test(
    'CBZ export resolves stable page anchor instead of stale stored number',
    () async {
      final (f, writer, source) = await exportFixture();
      final editing = EditorialSession(
        catalog: f.catalog,
        document: f.document,
        native: writer,
        localPath: source.path,
      );
      final page = f.document.pageAt(2);
      editing.replaceChapters([
        EditorialChapter(
          id: 'late',
          title: '第三话',
          pageIndex: 0,
          pageId: page.id.value,
          resource: page.sourceName,
        ),
      ]);
      final before = await source.readAsBytes();
      final output = await editing.stageCopy();
      expect(writer.chapters!.single['page'], 2);
      expect(await source.readAsBytes(), before);
      final checked = await CbzDocument.open(output.path, id: editorialBook);
      expect(checked.embeddedComicInfo!.chapters.single.pageIndex, 2);
      await checked.close();
    },
  );

  test('CBZ keeps the full same-page tree alongside one bookmark', () async {
    final (f, writer, source) = await exportFixture();
    final editing = EditorialSession(
      catalog: f.catalog,
      document: f.document,
      native: writer,
      localPath: source.path,
    );
    editing.replaceChapters(_samePageTree(f.document));
    await editing.publishCopyPair(source.parent.path);
    expect(writer.chapters, [
      {'title': '上篇', 'page': 1},
    ]);
    expect(writer.companion['sha256'], await writer.fileDigest(writer.output));
    final saved = writer.companion['chapters'] as List;
    expect(saved, hasLength(2));
    expect(saved.last['parent_id'], 'part');
    expect(saved.last['start']['index'], 1);
    expect(writer.discarded, isTrue);
  });

  test(
    'PDF metadata-only copy preserves outlines and a tree keeps parent IDs',
    () async {
      final f = EditorialFixture(
        document: _PdfDocument(),
        format: DocumentFormat.pdf,
      );
      addTearDown(f.close);
      final writer = _PdfWriter();
      final editing = EditorialSession(
        catalog: f.catalog,
        document: f.document,
        native: writer,
        localPath: 'original.pdf',
      );
      editing.setField(EditorialField.publisher, '出版社');
      editing.setField(EditorialField.translator, '译者');
      await editing.publishCopyPair('copies');
      expect(writer.fields, {'publisher': '出版社'});
      expect(writer.chapters, isNull);
      expect(writer.companion, isNot(contains('chapters')));
      expect(writer.companion['metadata']['translator'], '译者');
      editing.replaceChapters(_samePageTree(f.document));
      await editing.publishCopyPair('copies');
      expect(writer.chapters?.last['parent'], 'part');
      expect(writer.chapters?.last['page'], 1);
      expect(writer.companion['chapters'].last['parent_id'], 'part');
      expect(writer.companion['sha256'], 'b' * 64);
      expect(writer.discarded, 2);
    },
  );

  test(
    'CBZ async concurrent revision discards staged copy before publication',
    () async {
      final (f, writer, source) = await exportFixture();
      final editing = EditorialSession(
        catalog: f.catalog,
        document: f.document,
        native: writer,
        localPath: source.path,
      );
      writer.onStaged = () {
        f.catalog.saveEditorial(
          editorialBook,
          EditorialContent(metadata: {EditorialField.publisher: '新修订'}),
          actor: 'other-device',
          expectedRevision: editing.state.revision,
        );
      };
      await expectLater(editing.stageCopy(), throwsStateError);
      expect(writer.discarded, isTrue);
      expect(await File('${writer.root.path}/staged.cbz').exists(), isFalse);
    },
  );

  test(
    'MangaTag sidecar also projects stale page numbers and full file digest',
    () async {
      final (f, writer, source) = await exportFixture();
      final editing = EditorialSession(
        catalog: f.catalog,
        document: f.document,
        native: writer,
        localPath: source.path,
      );
      final page = f.document.pageAt(1);
      editing.replaceChapters([
        EditorialChapter(
          id: 'middle',
          title: '第二话',
          pageIndex: 0,
          pageId: page.id.value,
          resource: page.sourceName,
        ),
      ]);
      final result = jsonDecode(await editing.mangaTagJSON());
      expect(result['chapters'][0]['start']['index'], 1);
      expect(
        result['sha256'],
        sha256.convert(await source.readAsBytes()).toString(),
      );
    },
  );

  test(
    'shared series changes during export discard the stale staged copy',
    () async {
      final (f, writer, source) = await exportFixture();
      final editing = EditorialSession(
        catalog: f.catalog,
        document: f.document,
        native: writer,
        localPath: source.path,
      );
      writer.onStaged = () {
        final current = f.catalog.browseDocument(editorialBook)!.series;
        f.catalog.saveSeries(
          Series(
            id: current.id,
            title: current.title,
            author: '另一卷更新的作者',
            createdAt: current.createdAt,
          ),
        );
      };
      await expectLater(editing.stageCopy(), throwsStateError);
      expect(writer.discarded, isTrue);
    },
  );

  test('cancel after native staging discards output before publish', () async {
    final (f, writer, source) = await exportFixture();
    final editing = EditorialSession(
      catalog: f.catalog,
      document: f.document,
      native: writer,
      localPath: source.path,
    );
    var active = true;
    writer.onStaged = () => active = false;
    await expectLater(
      editing.stageCopy(isCurrent: () => active),
      throwsStateError,
    );
    expect(writer.discarded, isTrue);
  });
}

List<EditorialChapter> _samePageTree(ComicDocument document) => [
  for (final id in ['part', 'chapter'])
    EditorialChapter(
      id: id,
      parentId: id == 'part' ? null : 'part',
      title: id == 'part' ? '上篇' : '第一话',
      pageIndex: 1,
      pageId: document.pageAt(1).id.value,
    ),
];

class _PdfDocument extends EditorialTestDocument {
  @override
  String get fingerprint => 'pdf-sha256:${'a' * 64}';
}

class _PdfWriter extends EditorialTestNative {
  List<Map<String, Object?>>? chapters;
  late Map<String, String?> fields;
  late Map<String, dynamic> companion;
  int discarded = 0;

  @override
  Future<StagedComicCopy> stagePDF({
    required String source,
    required String sha256,
    required int pageCount,
    Map<String, String?> fields = const {},
    List<Map<String, Object?>>? chapters,
  }) async {
    expect(sha256, 'a' * 64);
    this.fields = fields;
    this.chapters = chapters;
    return StagedComicCopy(
      token: 'fixture',
      path: 'staged.pdf',
      sourceBytes: 5,
      outputBytes: 10,
      preservedPrefixBytes: 5,
    );
  }

  @override
  Future<String> fileDigest(String path) async => 'b' * 64;
  @override
  Future<String> publishPDFPair(
    StagedComicCopy copy, {
    required String directory,
    required String name,
    required String sidecar,
  }) async {
    companion = jsonDecode(sidecar);
    return name;
  }

  @override
  Future<void> discard(StagedComicCopy copy) async {
    discarded++;
  }
}

class _ExportNative extends EditorialTestNative {
  _ExportNative(this.root);
  final Directory root;
  List<Map<String, Object?>>? chapters;
  void Function()? onStaged;
  bool discarded = false;
  late Map<String, dynamic> companion;
  late String output;
  @override
  Future<String> publishCBZPair(
    StagedComicCopy copy, {
    required String directory,
    required String name,
    required String sidecar,
  }) async {
    companion = jsonDecode(sidecar);
    output = '$directory/$name';
    await File(copy.path).copy(output);
    return output;
  }

  @override
  Future<String> fileDigest(String path) async =>
      (await sha256.bind(File(path).openRead()).first).toString();
  @override
  Future<StagedComicCopy> stageCBZ({
    required String source,
    required int pageCount,
    required Map<String, String?> fields,
    List<Map<String, Object?>>? chapters,
    String? requestId,
  }) async {
    this.chapters = chapters;
    final archive = ZipDecoder().decodeBytes(await File(source).readAsBytes());
    final output = Archive();
    for (final file in archive) {
      if (file.name != 'ComicInfo.xml') output.addFile(file);
    }
    output.addFile(
      ArchiveFile.bytes(
        'ComicInfo.xml',
        utf8.encode(
          '<ComicInfo><Title>Original</Title><Pages>${(chapters ?? []).map((c) => '<Page Image="${c['page']}" Bookmark="${c['title']}"/>').join()}</Pages></ComicInfo>',
        ),
      ),
    );
    final path = File('${root.path}/staged.cbz');
    await path.writeAsBytes(ZipEncoder().encode(output));
    onStaged?.call();
    return StagedComicCopy(
      token: 'fixture',
      path: path.path,
      sourceBytes: await File(source).length(),
      outputBytes: await path.length(),
      preservedPrefixBytes: 0,
    );
  }

  @override
  Future<void> discard(StagedComicCopy copy) async {
    discarded = true;
    if (await File(copy.path).exists()) await File(copy.path).delete();
  }
}
