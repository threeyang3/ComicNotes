import 'package:comicnotes/features/notes/note_controls.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'popup spans the field and preserves selection across rebuilds',
    (tester) async {
      var selected = 'all';
      var options = const {'all': '全部类型', 'region': '区域摘录'};
      late StateSetter refreshPopup;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 210,
                child: StatefulBuilder(
                  builder: (context, refresh) {
                    refreshPopup = refresh;
                    return NotePopup<String>(
                      label: '内容类型',
                      value: selected,
                      options: options,
                      onSelected: (value) => refresh(() => selected = value),
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      );
      final field = find.byTooltip('内容类型');
      expect(find.byType(AppKitView), findsNothing);
      expect(tester.getSize(field), const Size(210, 32));
      await tester.tapAt(tester.getTopRight(field) + const Offset(-5, 16));
      await tester.pumpAndSettle();
      expect(CNModalActivity.active.value, isTrue);
      final option = find.text('区域摘录');
      final beforeRefresh = tester.getTopLeft(option);
      refreshPopup(() {
        options = const {'region': '区域摘录', 'all': '全部类型'};
      });
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(option), beforeRefresh);
      await tester.tap(option);
      await tester.pumpAndSettle();
      expect(selected, 'region');
      expect(CNModalActivity.active.value, isFalse);
      expect(find.descendant(of: field, matching: option), findsOneWidget);

      await tester.tap(field);
      await tester.pumpAndSettle();
      final checked = tester.widgetList<Semantics>(
        find.ancestor(of: option, matching: find.byType(Semantics)),
      );
      expect(
        checked.any((widget) => widget.properties.checked == true),
        isTrue,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(selected, 'region');
      expect(CNModalActivity.active.value, isFalse);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );
}
