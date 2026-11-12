import 'package:comicnotes/features/editorial/editorial_dialog.dart';
import 'package:comicnotes/features/editorial/editorial_presentation.dart';
import 'package:comicnotes/features/editorial/editorial_session.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'editorial_fixture.dart';

void main() {
  test('field groups retain every editable field exactly once', () {
    final fields = [for (final group in editorialFieldGroups) ...group.fields];
    expect(fields, hasLength(EditorialField.values.length));
    expect(fields.toSet(), EditorialField.values.toSet());
    for (final source in [
      'manual',
      'native',
      'sidecar',
      'filename',
      'ocr-title',
      'ocr-toc',
    ]) {
      expect(editorialChapterSourceLabel(source), isNot(source));
    }
    expect(editorialChapterSourceLabel('native'), '文件目录');
  });

  for (final width in [390.0, 1100.0]) {
    testWidgets(
      'editor explains draft/save and hides batch controls by default at $width',
      (tester) async {
        final fixture = EditorialFixture();
        addTearDown(fixture.close);
        final session = _session(fixture);
        await _mount(tester, session, width);
        expect(
          find.byKey(const ValueKey('editorial-chapter-guide')),
          findsOneWidget,
        );
        expect(find.textContaining('文件目录'), findsWidgets);
        expect(find.textContaining('native'), findsNothing);
        expect(find.text('删除所选'), findsNothing);
        expect(find.byType(Checkbox), findsNothing);
        expect(find.text('导入与导出'), findsOneWidget);
        expect(find.textContaining('不覆盖漫画原件'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('editorial-help')));
        await tester.pumpAndSettle();
        expect(find.text('如何整理这卷漫画'), findsOneWidget);
        expect(find.textContaining('文件中的第几张图'), findsWidgets);
        await tester.tap(find.text('明白了'));
        await tester.pumpAndSettle();
        expect(session.dirty, isFalse);
        await tester.tap(
          find.byKey(const ValueKey('editorial-select-chapters')),
        );
        await tester.pumpAndSettle();
        expect(find.text('删除所选'), findsOneWidget);
        expect(find.byType(Checkbox), findsWidgets);
        expect(fixture.catalog.editorialContent(editorialBook), isNull);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'batch delete requires confirmation, promotes children and is undoable',
    (tester) async {
      final fixture = EditorialFixture();
      addTearDown(fixture.close);
      final session = _session(fixture);
      final parent = session.history.current.chapters.single;
      final child = EditorialChapter.manual(
        title: '保留的子章节',
        pageIndex: 1,
        pageId: fixture.document.pageAt(1).id.value,
        parentId: parent.id,
      );
      session.replaceChapters([parent, child]);
      await _mount(tester, session, 1100);
      await tester.tap(find.byKey(const ValueKey('editorial-select-chapters')));
      await tester.pumpAndSettle();
      final row = find.byKey(ValueKey(parent.id));
      await tester.tap(
        find.descendant(of: row, matching: find.byType(Checkbox)),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('删除所选'));
      await tester.pumpAndSettle();
      expect(session.history.current.chapters, hasLength(2));
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(session.history.current.chapters, hasLength(2));
      await tester.tap(find.text('删除所选'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('确认'));
      await tester.pumpAndSettle();
      expect(session.history.current.chapters.single.id, child.id);
      expect(session.history.current.chapters.single.parentId, isNull);
      expect(session.history.current.chapters.single.pageId, child.pageId);
      await tester.tap(find.byTooltip('撤销'));
      await tester.pumpAndSettle();
      expect(session.history.current.chapters.map((c) => c.id), [
        parent.id,
        child.id,
      ]);
      expect(session.history.current.chapters.last.parentId, parent.id);
      expect(fixture.catalog.editorialContent(editorialBook), isNull);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'friendly reading direction labels preserve explicit clears in draft',
    (tester) async {
      final fixture = EditorialFixture();
      addTearDown(fixture.close);
      final session = _session(fixture);
      await _mount(tester, session, 1100);
      await tester.tap(find.widgetWithText(ChoiceChip, '资料'));
      await tester.pumpAndSettle();
      final direction = find.byKey(
        const ValueKey('editorial-reading-direction'),
      );
      await tester.scrollUntilVisible(
        direction,
        180,
        scrollable: find
            .descendant(
              of: find.byType(ListView),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      final popup = find.descendant(
        of: direction,
        matching: find.byType(CNPopupMenuButton<int>),
      );
      await tester.ensureVisible(popup);
      await tester.pumpAndSettle();
      await tester.tap(popup);
      await tester.pumpAndSettle();
      await tester.tap(find.text('从右向左（日漫常用）'));
      await tester.pumpAndSettle();
      expect(
        session.history.current.metadata[EditorialField.readingDirection],
        'rightToLeft',
      );
      await tester.tap(popup);
      await tester.pumpAndSettle();
      await tester.tap(find.text('未指定'));
      await tester.pumpAndSettle();
      expect(
        session.history.current.metadata.containsKey(
          EditorialField.readingDirection,
        ),
        isTrue,
      );
      expect(
        session.history.current.metadata[EditorialField.readingDirection],
        isNull,
      );
      expect(fixture.catalog.editorialContent(editorialBook), isNull);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'chapter edit preserves anchors and only save changes the catalog',
    (tester) async {
      final fixture = EditorialFixture();
      addTearDown(fixture.close);
      final session = _session(fixture);
      final chapter = session.history.current.chapters.single;
      await _mount(tester, session, 1100);
      await tester.tap(find.byKey(ValueKey('editorial-edit-${chapter.id}')));
      await tester.pumpAndSettle();
      final name = find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.labelText == '章节标题',
      );
      await tester.enterText(name, '核对后的第一话');
      await tester.tap(find.text('确定'));
      await tester.pumpAndSettle();
      expect(session.history.current.chapters.single.pageId, chapter.pageId);
      expect(session.history.current.chapters.single.id, chapter.id);
      expect(fixture.catalog.editorialContent(editorialBook), isNull);
      await tester.tap(find.text('保存到书库'));
      await tester.pumpAndSettle();
      expect(
        fixture.catalog.editorialContent(editorialBook)!.chapters.single.title,
        '核对后的第一话',
      );
      expect(tester.takeException(), isNull);
    },
  );
}

EditorialSession _session(EditorialFixture fixture) => EditorialSession(
  catalog: fixture.catalog,
  document: fixture.document,
  native: EditorialTestNative(),
  localPath: null,
);

Future<void> _mount(
  WidgetTester tester,
  EditorialSession session,
  double width,
) async {
  tester.view.physicalSize = Size(width, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(() async => tester.pumpWidget(const SizedBox.shrink()));
  await tester.pumpWidget(
    MaterialApp(
      theme: CNTheme.dark().copyWith(platform: TargetPlatform.macOS),
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showEditorialDialog(context, session),
            child: const Text('整理'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('整理'));
  await tester.pumpAndSettle();
}
