import 'package:comicnotes/features/web_comics/web_work_directory.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'long work directories keep order, search and resume independent',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1470, 856));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final chapters = List.generate(285, (i) => i + 1);
      int? opened;
      String title(int i) => "${i.toString().padLeft(3, '0')}話";
      await tester.pumpWidget(
        MaterialApp(
          theme: CNTheme.light(skin: CNSkin.fjord),
          home: Scaffold(
            body: WebWorkDirectory<int>(
              title: '一部漫画',
              metadata: '原作者',
              description: '作品简介' * 80,
              chapters: chapters,
              chapterTitle: title,
              current: 7,
              progress: '007話 · 第 5 页',
              onRead: () => opened = 7,
              onOpen: (chapter) => opened = chapter,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      double top(int i) => tester.getTopLeft(find.text(title(i))).dy;
      expect(top(6), top(1));
      expect(top(7), greaterThan(top(1)));
      expect(find.text('285話', skipOffstage: false), findsNothing);
      expect(find.bySemanticsLabel(RegExp('上次阅读')), findsOneWidget);
      await tester.tap(find.text('继续阅读'));
      expect(opened, 7);
      await tester.tap(find.text('展开简介'));
      await tester.pumpAndSettle();
      expect(find.text('收起简介'), findsOneWidget);
      await tester.tap(find.text('收起简介'));
      await tester.pumpAndSettle();

      await tester.drag(find.byType(CustomScrollView), const Offset(0, -1250));
      await tester.pumpAndSettle();
      // Scroll far enough down that the directory-start sentinel unmounts.
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -3000));
      await tester.pumpAndSettle();
      await tester.tap(find.text('正序'));
      await tester.pumpAndSettle();
      expect(find.text('285話').hitTestable(), findsOneWidget);
      await tester.tap(find.text('285話'));
      expect(opened, 285);
      await tester.enterText(find.byType(TextField), '027');
      await tester.pumpAndSettle();
      expect(find.text('1 / 285 章'), findsOneWidget);
      await tester.tap(find.text('027話'));
      expect(opened, 27);
      await tester.enterText(find.byType(TextField), '不存在');
      await tester.pumpAndSettle();
      expect(find.text('没有匹配的章节'), findsOneWidget);
      await tester.tap(find.byTooltip('定位上次阅读'));
      await tester.pumpAndSettle();
      expect(find.text('007話').hitTestable(), findsOneWidget);
      expect(opened, 27);
      await tester.enterText(find.byType(TextField), '285');
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('清除筛选'));
      await tester.tap(find.text('倒序'));
      await tester.pumpAndSettle();
      await tester.binding.setSurfaceSize(const Size(390, 844));
      await tester.pumpAndSettle();
      expect(top(2), greaterThan(top(1)));
      expect(chapters.first, 1);
      expect(chapters.last, 285);
      expect(tester.takeException(), isNull);
    },
  );
}
