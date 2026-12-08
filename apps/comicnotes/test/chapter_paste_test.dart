import 'dart:io';
import 'dart:typed_data';

import 'package:comicnotes/features/editorial/chapter_text_parser.dart';
import 'package:comicnotes/features/editorial/editorial_dialog.dart';
import 'package:comicnotes/features/editorial/editorial_session.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_editorial_native/comicnotes_editorial_native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'editorial_fixture.dart';

void main() {
  test(
    'mixed Chinese and English TOCs preserve titles and parse printed pages',
    () {
      final entries = parseChapterText(
        '\uFEFF目录\r\n第1话 标题 5\r\n01. 迷宫 ... 23\n'
        'Ch.1 Title - 5\n第2话 另一章\t２１\n尾声  104\nExtra……26',
      );
      expect(entries.map((entry) => (entry.title, entry.printedPage)), [
        ('第1话 标题', 5),
        ('01. 迷宫', 23),
        ('Ch.1 Title', 5),
        ('第2话 另一章', 21),
        ('尾声', 104),
        ('Extra', 26),
      ]);
      expect(entries.map((entry) => entry.filePage(4)), [
        9,
        27,
        9,
        25,
        108,
        30,
      ]);
      expect(entries.first.filePage(-5), 0);
    },
  );

  test('title-only rows and bare chapter numbers need manual file pages', () {
    final entries = parseChapterText(
      'Contents:\n第1话 标题\nCh.  2\n03. 标题\nThe year 2024\n',
    );
    expect(entries.map((entry) => entry.title), [
      '第1话 标题',
      'Ch.  2',
      '03. 标题',
      'The year 2024',
    ]);
    expect(entries.map((entry) => entry.filePage(4)), everyElement(isNull));
  });

  testWidgets(
    'offset and chapter selection load the corresponding comic pages',
    (tester) async {
      final document = _TrackedDocument();
      final fixture = EditorialFixture(document: document);
      addTearDown(fixture.close);
      final session = await _editor(tester, fixture, const Size(1120, 820));
      await _paste(tester, '第1话 门 1\n01. 沙滩 ... 2');
      expect(_preview(1), findsOneWidget);
      expect(document.reads, [0]);

      await tester.tap(find.byTooltip('增加偏移量'));
      await tester.pumpAndSettle();
      expect(find.text('印刷第 1 页 → 文件第 2 页'), findsOneWidget);
      expect(_preview(2), findsOneWidget);
      expect(document.reads, [0, 1]);

      await tester.tap(find.text('01. 沙滩'));
      await tester.pumpAndSettle();
      expect(_preview(3), findsOneWidget);
      expect(_preview(2), findsNothing);
      expect(document.reads, [0, 1, 2]);
      await tester.tap(find.text('加入草稿'));
      await tester.pumpAndSettle();

      final created = session.history.current.chapters.skip(1).toList();
      expect(created.map((chapter) => chapter.title), ['第1话 门', '01. 沙滩']);
      expect(created.map((chapter) => chapter.pageIndex), [1, 2]);
      expect(created.map((chapter) => chapter.pageId), [
        document.pageAt(1).id.value,
        document.pageAt(2).id.value,
      ]);
      expect(fixture.catalog.editorialContent(editorialBook), isNull);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('title-only rows wait for a valid page before one-step save', (
    tester,
  ) async {
    final fixture = EditorialFixture(document: _TrackedDocument());
    addTearDown(fixture.close);
    await _editor(tester, fixture, const Size(390, 844));
    await _paste(tester, '第1话 木门');
    final button = find.widgetWithText(FilledButton, '加入并保存');
    expect(tester.widget<FilledButton>(button).onPressed, isNull);
    final filePage = find.byKey(const ValueKey('chapter-paste-file-page-0'));
    await tester.ensureVisible(filePage);
    await tester.enterText(filePage, '8');
    await tester.pumpAndSettle();
    expect(find.text('文件第 8 页超出范围'), findsOneWidget);
    expect(tester.widget<FilledButton>(button).onPressed, isNull);

    await tester.enterText(filePage, '3');
    await tester.pumpAndSettle();
    expect(_preview(3), findsOneWidget);
    await tester.tap(button);
    await tester.pumpAndSettle();
    final saved = fixture.catalog
        .editorialContent(editorialBook)!
        .chapters
        .last;
    expect(saved.title, '第1话 木门');
    expect(saved.pageIndex, 2);
    expect(saved.pageId, fixture.document.pageAt(2).id.value);
    expect(tester.takeException(), isNull);
  });

  for (final format in [DocumentFormat.pdf, DocumentFormat.epub]) {
    testWidgets(
      '$format has native copy preview and adjacent MangaTag actions',
      (tester) async {
        final directory = await tester.runAsync(() async {
          final directory = await Directory.systemTemp.createTemp(
            'editorial-menu-',
          );
          addTearDown(() => directory.delete(recursive: true));
          return directory;
        });
        final fixture = EditorialFixture(format: format);
        addTearDown(fixture.close);
        final label = format.name.toUpperCase();
        final session = await _editor(
          tester,
          fixture,
          const Size(1120, 820),
          localPath: '${directory!.path}/comic.${format.name}',
          native: _CopyNative(),
        );
        final exportMenu = find.byTooltip('导入与导出');
        await tester.tap(exportMenu);
        await tester.pumpAndSettle();
        expect(find.text('在原文件旁写入 .mangatag.json…'), findsOneWidget);
        await tester.tap(find.text('预览并导出 $label 新副本…'));
        await tester.pumpAndSettle();
        expect(find.text('预览 $label 新副本'), findsOneWidget);
        final publish = find.widgetWithText(FilledButton, '生成并校验新副本');
        expect(tester.widget<FilledButton>(publish).onPressed, isNull);
        await tester.tap(find.text('取消'));
        await tester.pumpAndSettle();

        session.replaceChapters(session.history.current.chapters);
        await tester.tap(exportMenu);
        await tester.pumpAndSettle();
        await tester.tap(find.text('预览并导出 $label 新副本…'));
        await tester.pumpAndSettle();
        expect(tester.widget<FilledButton>(publish).onPressed, isNotNull);
        await tester.tap(find.text('取消'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );
  }
}

Future<EditorialSession> _editor(
  WidgetTester tester,
  EditorialFixture fixture,
  Size size, {
  String? localPath,
  EditorialTestNative? native,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final session = EditorialSession(
    catalog: fixture.catalog,
    document: fixture.document,
    native: native ?? EditorialTestNative(),
    localPath: localPath,
  );
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showEditorialDialog(context, session),
            child: const Text('打开整理器'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('打开整理器'));
  await tester.pumpAndSettle();
  return session;
}

Future<void> _paste(WidgetTester tester, String text) async {
  await tester.tap(find.byKey(const ValueKey('editorial-paste-chapters')));
  await tester.pumpAndSettle();
  await tester.enterText(
    find.byKey(const ValueKey('chapter-paste-text')),
    text,
  );
  await tester.pumpAndSettle();
}

Finder _preview(int page) =>
    find.byKey(ValueKey('chapter-paste-preview-page-$page'));

class _TrackedDocument extends EditorialTestDocument {
  final reads = <int>[];

  @override
  Future<Uint8List> readPage(int index) async {
    reads.add(index);
    return super.readPage(index);
  }
}

class _CopyNative extends EditorialTestNative {
  @override
  Future<NativeEditorialCapabilities> capabilities() async =>
      const NativeEditorialCapabilities(
        available: true,
        languages: [],
        cbzCopy: true,
        pdfCopy: true,
        epubCopy: true,
        revision: 1,
      );
}
