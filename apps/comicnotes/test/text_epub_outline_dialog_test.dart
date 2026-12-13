import 'package:comicnotes/features/editorial/text_epub_outline_dialog.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final book = EpubPublication(
    packagePath: 'content.opf',
    title: 'test',
    rightToLeft: false,
    spine: [
      for (var i = 0; i < 2; i++)
        EpubSpineItem(
          index: i,
          path: 'Text/$i.xhtml',
          mediaType: 'application/xhtml+xml',
          title: 'chapter $i',
        ),
    ],
    navigation: const [],
  );
  const initial = [
    ComicChapter(id: 'a', title: 'Part 1', pageIndex: 0, fragment: 'heading'),
    ComicChapter(id: 'b', title: 'Start', pageIndex: 0, parentId: 'a'),
    ComicChapter(id: 'c', title: 'Part 2', pageIndex: 1),
  ];
  List<ComicChapter>? result;
  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<void> open(WidgetTester tester, List<ComicChapter> chapters) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1080, 840);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    result = initial;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              result = await editTextEpubOutline(context, book, chapters);
            },
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tap(tester, find.text('open'));
  }

  testWidgets(
    'excludes self and descendants, changes sections without carrying a stale fragment',
    (tester) async {
      await open(tester, initial);
      await tap(tester, find.text('Part 1'));
      final parents = tester.widget<CNDropdownButton<String>>(
        find.byType(CNDropdownButton<String>),
      );
      expect(parents.items!.map((e) => e.value), ['', 'c']);
      await tap(tester, find.byKey(const ValueKey('epub-spine')));
      await tap(tester, find.text('第 2 节 · Text/1.xhtml').last);
      expect(
        tester.widget<TextField>(find.byType(TextField).last).controller!.text,
        isEmpty,
      );
      await tester.enterText(find.byType(TextFormField).first, 'New');
      await tester.enterText(find.byType(TextFormField).at(1), '01');
      await tap(tester, find.text('确定'));
      await tap(tester, find.byTooltip('下移').first);
      await tap(tester, find.text('使用此目录'));
      expect(result!.map((e) => e.id), ['c', 'a', 'b']);
      expect(result![1].title, 'New');
      expect(result![1].number, '01');
      expect(result![1].pageIndex, 1);
      expect(result![1].fragment, isNull);
      expect(result!.last.parentId, 'a');
      expect(initial.first.fragment, 'heading');
    },
  );

  testWidgets(
    'adding a child, validating its anchor and promoting it when deleting its parent',
    (tester) async {
      await open(tester, initial.take(1).toList());
      await tap(tester, find.text('添加章节'));
      await tester.enterText(find.byType(TextFormField).first, 'Child');
      await tap(tester, find.byKey(const ValueKey('epub-parent')));
      await tap(tester, find.text('Part 1').last);
      await tester.enterText(find.byType(TextFormField).last, 'bad id');
      await tap(tester, find.text('确定'));
      expect(find.text('请输入不含空格的元素 ID。'), findsOneWidget);
      await tester.enterText(find.byType(TextFormField).last, 'intro');
      await tap(tester, find.text('确定'));
      expect(find.text('Child'), findsOneWidget);
      await tap(tester, find.byTooltip('删除').first);
      await tap(tester, find.text('使用此目录'));
      expect(result!.single.parentId, isNull);
      expect(result!.single.fragment, 'intro');
      expect(result!.single.id, isNotEmpty);
    },
  );

  testWidgets(
    'empty or cyclic input cannot be exported, cancelling discards all changes',
    (tester) async {
      await open(tester, const [
        ComicChapter(
          id: 'cycle',
          title: 'Heading',
          pageIndex: 0,
          parentId: 'cycle',
        ),
      ]);
      expect(
        tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNull,
      );
      await tap(tester, find.text('取消'));
      expect(result, isNull);
    },
  );
}
