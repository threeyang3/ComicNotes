import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:comicnotes/features/library/library_screen.dart';
import 'package:comicnotes/features/library/local_comic_import.dart';
import 'package:comicnotes/features/library/local_import_dialog.dart';
import 'package:comicnotes/features/light_novel/light_novel_note_editor.dart';
import 'package:comicnotes/features/light_novel/light_novel_store.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'fixtures/library_navigation.dart';

void main() {
  testWidgets(
    'failed note writes retain the editor draft and retry without losing notes',
    (tester) async {
      final root = _workspace();
      final file = File(p.join(root.path, LightNovelStore.fileName));
      final store = LightNovelStore(file: file)..install();
      addTearDown(store.dispose);
      final original = store.addNote(
        seriesId: const SeriesId('series'),
        publicationId: const PublicationId('volume'),
        anchor: _anchor,
        kind: LightNovelNoteKind.note,
        body: '已经保存的评论',
        tags: const ['原标签'],
      );
      final untouched = store.addNote(
        seriesId: const SeriesId('series'),
        publicationId: const PublicationId('volume'),
        anchor: _anchor,
        kind: LightNovelNoteKind.excerpt,
      );
      final before = store.toJson();
      final beforeBytes = file.readAsBytesSync();
      final saved = file.renameSync('${file.path}.saved');
      // A nonempty directory forces the real atomic rename to fail even when
      // tests run as a privileged user, unlike merely changing permissions.
      final blocker = Directory(file.path)..createSync();
      File(p.join(blocker.path, 'keep')).writeAsStringSync('keep');
      var changes = 0;
      store.addListener(() => changes++);
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => editLightNovelNote(context, store, original),
                child: const Text('编辑测试笔记'),
              ),
            ),
          ),
        ),
      );
      _unmountOnTearDown(tester);
      await tester.tap(find.text('编辑测试笔记'));
      await tester.pumpAndSettle();
      const draftBody = '需要重试的评论。\n第二段也必须保留。';
      const draftTags = '人物，伏笔';
      final body = find.byKey(const ValueKey('novel-note-body'));
      final tags = find.byKey(const ValueKey('novel-note-tags'));
      await tester.enterText(body, draftBody);
      await tester.enterText(tags, draftTags);
      await tester.tap(find.widgetWithText(FilledButton, '保存'));
      await tester.pumpAndSettle();

      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.textContaining('草稿仍保留'), findsOneWidget);
      expect(tester.widget<TextField>(body).controller!.text, draftBody);
      expect(tester.widget<TextField>(tags).controller!.text, draftTags);
      expect(store.toJson(), before);
      expect(saved.readAsBytesSync(), beforeBytes);
      expect(changes, 0);

      blocker.deleteSync(recursive: true);
      saved.renameSync(file.path);
      await tester.tap(find.widgetWithText(FilledButton, '保存'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      final updated = store.noteFor(original.id)!;
      expect(updated.body, draftBody);
      expect(updated.tags, ['人物', '伏笔']);
      expect(updated.anchor.toJson(), original.anchor.toJson());
      expect(updated.createdAt, original.createdAt);
      expect(store.noteFor(untouched.id)!.toJson(), untouched.toJson());
      expect(changes, 1);
      final reopened = LightNovelStore(file: file);
      addTearDown(reopened.dispose);
      expect(reopened.toJson(), store.toJson());
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'novel import classifies an existing real EPUB without changing its document ID',
    (tester) async {
      _wideView(tester);
      final root = _workspace();
      final catalog = MemoryLibraryCatalog();
      final managed = Directory(p.join(root.path, 'documents'));
      final source = _epub(root, 1);
      final first = (await tester.runAsync(
        () => LocalComicImporter(
          catalog: catalog,
          directory: managed.path,
        ).importFile(source.path),
      ))!;
      expect(first.existing, isFalse);
      expect(first.entry.document.isReflowableEpub, isTrue);
      final originalId = first.entry.document.id;
      final originalLocation = first.entry.replica!.location;
      final store = LightNovelStore(
        file: File(p.join(root.path, LightNovelStore.fileName)),
      )..install();
      addTearDown(store.dispose);
      expect(store.seriesIds, isEmpty);
      var selections = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: LibraryScreen(
            catalog: catalog,
            documentsDirectory: managed.path,
            lightNovelStore: store,
            selectCbzPath: () async {
              selections++;
              return source.path;
            },
            openDocument: (_) async =>
                throw StateError('Import must not open a reader'),
          ),
        ),
      );
      _unmountOnTearDown(tester);
      await tester.pumpAndSettle();
      await tapLibraryManagement(tester, '轻小说');
      await tester.pumpAndSettle();
      expect(find.text('把轻小说加入书架'), findsOneWidget);
      await tester.runAsync(() => tester.tap(find.text('导入 EPUB')));
      final reuse = find.widgetWithText(FilledButton, '使用书库文件');
      await _until(tester, () => reuse.evaluate().isNotEmpty);
      expect(find.text('书库中已有相同文件'), findsOneWidget);
      await tester.runAsync(() => tester.tap(reuse));
      await _until(
        tester,
        () => store.isLightNovelSeries(first.entry.series.id),
      );

      expect(selections, 1);
      expect(catalog.browseEntries, hasLength(1));
      final reused = catalog.browseEntries.single;
      expect(reused.document.id, originalId);
      expect(reused.document.fingerprint, first.entry.document.fingerprint);
      expect(reused.replica!.location, originalLocation);
      expect(store.seriesIds, {first.entry.series.id});
      await tester.pumpAndSettle();
      expect(
        find.byKey(ValueKey('media-poster-${reused.series.id.value}')),
        findsOneWidget,
      );
      await tester.tap(librarySectionManagement);
      await tester.pumpAndSettle();
      expect(find.text('1 卷 · 1 个版本'), findsOneWidget);
      expect(find.text('把轻小说加入书架'), findsNothing);
      expect(_epubCopies(managed), hasLength(1));
      expect(source.existsSync(), isTrue);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'batch reuse can reselect existing EPUBs and reports each successful result',
    (tester) async {
      _wideView(tester);
      final root = _workspace();
      final catalog = MemoryLibraryCatalog();
      final managed = Directory(p.join(root.path, 'documents'));
      final sources = [_epub(root, 1), _epub(root, 2)];
      final expectedIds = <DocumentId>{};
      await tester.runAsync(() async {
        final importer = LocalComicImporter(
          catalog: catalog,
          directory: managed.path,
        );
        for (final file in sources) {
          expectedIds.add(
            (await importer.importFile(file.path)).entry.document.id,
          );
        }
      });
      final completed = <LocalComicImportResult>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => showLocalImportDialog(
                  context,
                  importer: LocalComicImporter(
                    catalog: catalog,
                    directory: managed.path,
                  ),
                  files: sources.map((file) => file.path).toList(),
                  includeExisting: true,
                  onImported: completed.add,
                ),
                child: const Text('复用已有 EPUB'),
              ),
            ),
          ),
        ),
      );
      _unmountOnTearDown(tester);
      await tester.runAsync(() => tester.tap(find.text('复用已有 EPUB')));
      await _until(tester, () => find.text('导入所选 2 本').evaluate().isNotEmpty);
      expect(find.text('2 本已在书库中，可复用现有文件'), findsOneWidget);
      await tester.tap(find.text('全选／取消'));
      await tester.pump();
      expect(find.text('导入所选 0 本'), findsOneWidget);
      await tester.tap(find.text('全选／取消'));
      await tester.pump();
      expect(find.text('导入所选 2 本'), findsOneWidget);
      await tester.runAsync(() => tester.tap(find.text('导入所选 2 本')));
      await _until(
        tester,
        () => find.text('本轮完成 · 已导入 0 本 · 失败 0 次').evaluate().isNotEmpty,
      );

      expect(completed, hasLength(2));
      expect(completed.every((result) => result.existing), isTrue);
      expect(
        completed.map((result) => result.entry.document.id).toSet(),
        expectedIds,
      );
      expect(catalog.browseEntries, hasLength(2));
      expect(_epubCopies(managed), hasLength(2));
      expect(find.text('导入所选 0 本'), findsOneWidget);
      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );
}

const _anchor = LightNovelTextAnchor(
  documentId: DocumentId('synthetic-text'),
  fingerprint: 'epub-text-v1:synthetic',
  cfi: 'epubcfi(/6/2!/4/2,/1:0,/1:8)',
  href: 'OPS/chapter.xhtml',
  quote: '这是一段用于测试保存重试的合成原文。',
  chapterTitle: '第一章',
);

Directory _workspace() {
  final root = Directory.systemTemp.createTempSync('light-novel-workflow-');
  addTearDown(() => root.deleteSync(recursive: true));
  return root;
}

void _wideView(WidgetTester tester) {
  tester.view.physicalSize = const Size(1200, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

void _unmountOnTearDown(WidgetTester tester) {
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
}

Future<void> _until(WidgetTester tester, bool Function() complete) async {
  await tester.runAsync(() async {
    for (var attempt = 0; attempt < 300; attempt++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
      await tester.pump();
      if (complete()) return;
    }
    fail('Expected asynchronous import state did not appear');
  });
  await tester.pumpAndSettle();
}

List<FileSystemEntity> _epubCopies(Directory directory) => directory
    .listSync(recursive: true, followLinks: false)
    .where((file) => file is File && p.extension(file.path) == '.epub')
    .toList();

File _epub(Directory root, int number) {
  final archive = Archive();
  final files = {
    'mimetype': 'application/epub+zip',
    'META-INF/container.xml': '''<?xml version="1.0" encoding="UTF-8"?>
<container xmlns="urn:oasis:names:tc:opendocument:xmlns:container" version="1.0">
<rootfiles><rootfile full-path="OPS/package.opf"
media-type="application/oebps-package+xml"/></rootfiles></container>''',
    'OPS/package.opf':
        '''<?xml version="1.0" encoding="UTF-8"?>
<package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="uid">
<metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
<dc:identifier id="uid">synthetic-light-novel-$number</dc:identifier>
<dc:title>合成轻小说 第 $number 卷</dc:title><dc:creator>合成作者</dc:creator>
<dc:language>zh</dc:language><meta property="rendition:layout">reflowable</meta>
</metadata><manifest><item id="chapter" href="chapter.xhtml"
media-type="application/xhtml+xml"/></manifest>
<spine><itemref idref="chapter"/></spine></package>''',
    'OPS/chapter.xhtml': '''<?xml version="1.0" encoding="UTF-8"?>
<html xmlns="http://www.w3.org/1999/xhtml"><head><title>第一章</title></head>
<body><h1>第一章</h1><p>第 $number 卷的合成正文，用于验证重复导入。</p></body></html>''',
  };
  for (final entry in files.entries) {
    final bytes = utf8.encode(entry.value);
    archive.addFile(ArchiveFile(entry.key, bytes.length, bytes));
  }
  final file = File(p.join(root.path, 'source', '合成轻小说 $number.epub'));
  file.parent.createSync(recursive: true);
  file.writeAsBytesSync(ZipEncoder().encode(archive));
  return file;
}
