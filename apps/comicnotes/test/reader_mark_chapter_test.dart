import 'package:comicnotes/features/reader/reader_launcher.dart';
import 'package:comicnotes/features/reader/reader_mark_chapter.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'editorial_fixture.dart';

void main() {
  test('chapter suggestions use preceding numbers and avoid duplicates', () {
    EditorialChapter chapter(String title, int page) =>
        EditorialChapter(id: 'chapter-$page', title: title, pageIndex: page);

    expect(readerChapterSuggestion([], 0), '第 1 话');
    expect(readerChapterSuggestion([chapter('第１２話 遇见', 6)], 7), '第 13 话');
    expect(
      readerChapterSuggestion([
        chapter('Chapter 9', 3),
        chapter('Ch. 10', 9),
      ], 6),
      '新章节',
    );
    expect(readerChapterSuggestion([chapter('序章', 1)], 5), '第 2 话');
  });

  testWidgets('current-page shortcut and toolbar update the saved navigator', (
    tester,
  ) async {
    final fixture = EditorialFixture();
    addTearDown(fixture.close);
    _actor(tester);
    var opens = 0;
    await _openReader(tester, fixture, () => opens++);
    await tester.sendKeyEvent(LogicalKeyboardKey.end);
    await tester.pumpAndSettle();
    await _shortcut(tester);

    const key = ValueKey('reader-mark-chapter-title');
    final field = find.byKey(key);
    expect(find.text('文件第 3 页'), findsOneWidget);
    expect(tester.widget<TextField>(field).controller?.text, '第 2 话');
    final editable = find.descendant(
      of: field,
      matching: find.byType(EditableText),
    );
    expect(tester.widget<EditableText>(editable).focusNode.hasFocus, isTrue);
    await tester.enterText(field, '第 2 话 新的目录');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(field, findsNothing);

    final saved = fixture.catalog.editorialContent(editorialBook)!;
    expect(saved.overridesChapters, isTrue);
    expect(saved.chapters.map((chapter) => chapter.title), [
      '原始章节',
      '第 2 话 新的目录',
    ]);
    expect(saved.chapters.last.pageIndex, 2);
    expect(saved.chapters.last.pageId, 'page-2');
    expect(fixture.document.embeddedComicInfo?.chapters.single.title, '原始章节');

    await tester.tap(find.byTooltip('导航'));
    await tester.pumpAndSettle();
    expect(find.text('第 2 话 新的目录'), findsOneWidget);
    await tester.tap(find.byTooltip('关闭导航'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('标记为章节'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(field).controller?.text, '第 2 话 新的目录');
    await tester.enterText(field, '更新标题');
    await tester.tap(find.text('保存章节'));
    await tester.pumpAndSettle();
    final edited = fixture.catalog.editorialContent(editorialBook)!;
    expect(edited.chapters, hasLength(2));
    expect(edited.chapters.last.id, saved.chapters.last.id);
    expect(edited.chapters.last.title, '更新标题');
    expect(opens, 1);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('quick marking preserves a draft created while saving', (
    tester,
  ) async {
    final fixture = EditorialFixture();
    addTearDown(fixture.close);
    final draft = EditorialContent(metadata: {EditorialField.writer: '保留的草稿'});
    _actor(
      tester,
      beforeId: () {
        final state = fixture.catalog.editorialState(editorialBook);
        fixture.catalog.saveEditorialDraft(
          editorialBook,
          draft,
          fingerprint: state.fingerprint,
          baseRevision: state.revision,
        );
      },
    );
    await _openReader(tester, fixture, () {});
    await tester.sendKeyEvent(LogicalKeyboardKey.end);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('标记为章节'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存章节'));
    await tester.pumpAndSettle();
    expect(find.textContaining('此卷已有新的整理草稿'), findsOneWidget);
    expect(fixture.catalog.editorialContent(editorialBook), isNull);
    expect(
      fixture.catalog
          .editorialDraft(editorialBook)!
          .content
          .metadata[EditorialField.writer],
      '保留的草稿',
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}

void _actor(WidgetTester tester, {VoidCallback? beforeId}) {
  const channel = MethodChannel('comicnotes/editorial');
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(channel, (call) async {
    expect(call.method, 'installationId');
    beforeId?.call();
    return 'mark-chapter-test';
  });
  addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
}

Future<void> _openReader(
  WidgetTester tester,
  EditorialFixture fixture,
  VoidCallback onOpen,
) async {
  tester.view.physicalSize = const Size(1280, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final launcher = ReaderLauncher(
    catalog: fixture.catalog,
    annotationStore: MemoryAnnotationStore(),
    openDocument: (_) async {
      onOpen();
      return fixture.document;
    },
  );
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => launcher.open(context, editorialBook),
            child: const Text('打开阅读器'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('打开阅读器'));
  await tester.pumpAndSettle();
}

Future<void> _shortcut(WidgetTester tester) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
  await tester.sendKeyEvent(LogicalKeyboardKey.keyM);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
  await tester.pumpAndSettle();
}
