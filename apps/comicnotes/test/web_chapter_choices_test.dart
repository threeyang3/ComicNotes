import 'package:comicnotes/features/web_comics/web_comic_download_dialog.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final (size, keyboard) in const [
    (Size(390, 844), 300.0),
    (Size(844, 390), 214.0),
    (Size(640, 360), 232.0),
  ]) {
    testWidgets(
      'chapter filter keeps results reachable with the keyboard at $size',
      (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        tester.view.padding = const FakeViewPadding(top: 24);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPadding);
        addTearDown(tester.view.resetViewInsets);
        int? selected;
        await tester.pumpWidget(
          MaterialApp(
            theme: CNTheme.light(
              androidTablet: true,
            ).copyWith(platform: TargetPlatform.android),
            home: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () async {
                    selected = await showDialog<int>(
                      context: context,
                      builder: (_) => WebChapterChoices(
                        label: '起始章节',
                        count: 88,
                        selected: 50,
                        title: (index) => '第${index + 1}话',
                      ),
                    );
                  },
                  child: const Text('选章节'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('选章节'));
        await tester.pumpAndSettle();
        final field = find.byType(TextField);
        await tester.tap(field);
        tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        final input = tester.widget<EditableText>(find.byType(EditableText));
        expect(input.focusNode.hasFocus, isTrue);
        expect(
          tester.getSize(find.byType(ListView)).height,
          greaterThanOrEqualTo(52),
        );
        await tester.enterText(field, '无匹配内容');
        await tester.pumpAndSettle();
        expect(find.text('没有匹配的章节'), findsOneWidget);
        await tester.tap(find.byTooltip('清除搜索'));
        await tester.pumpAndSettle();
        expect(input.controller.text, isEmpty);
        expect(find.text('第1话').hitTestable(), findsOneWidget);
        await tester.enterText(field, '第8');
        await tester.pumpAndSettle();
        expect(find.text('第8话').hitTestable(), findsOneWidget);
        if (size.width == 640) {
          tester.view.resetViewInsets();
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(input.controller.text, '第8');
          expect(find.text('第8话').hitTestable(), findsOneWidget);
        }
        await tester.tap(find.text('第8话'));
        await tester.pumpAndSettle();
        expect(selected, 7);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }
}
