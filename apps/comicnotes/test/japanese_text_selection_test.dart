import 'package:comicnotes/features/translation/japanese_text_selection.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'native substring selection copies and queries only that phrase',
    (tester) async {
      final copied = <String>[];
      final queried = <String>[];
      final saved = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied.add((call.arguments as Map)['text'] as String);
          }
          return null;
        },
      );
      addTearDown(() {
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        );
      });
      await tester.pumpWidget(
        _host(
          JapaneseSelectableText(
            text: '彼女は気が利く人だ。',
            onLookup: (text) async => queried.add(text),
            onAddVocabulary: (text) async => saved.add(text),
          ),
        ),
      );
      await _select(tester, 3, 7);
      await tester.tap(find.byKey(const ValueKey('japanese-selected-copy')));
      await tester.pump();
      expect(copied, ['気が利く']);
      await tester.tap(find.byKey(const ValueKey('japanese-lookup')));
      await tester.pumpAndSettle();
      expect(queried, ['気が利く']);
      await tester.tap(find.byKey(const ValueKey('japanese-add-vocabulary')));
      await tester.pumpAndSettle();
      expect(saved, ['気が利く']);
    },
  );

  testWidgets(
    'selection menu preserves copy and adds exact reverse selection',
    (tester) async {
      final saved = <String>[];
      await tester.pumpWidget(
        _host(
          JapaneseSelectableText(
            text: '彼女は気が利く人だ。',
            onLookup: (_) async {},
            onAddVocabulary: (text) async => saved.add(text),
          ),
        ),
      );
      await _select(tester, 7, 3);
      final selectable = tester.widget<SelectableText>(
        find.byType(SelectableText),
      );
      final editable = tester.state<EditableTextState>(
        find.byType(EditableText),
      );
      final toolbar =
          selectable.contextMenuBuilder!(
                tester.element(find.byType(SelectableText)),
                editable,
              )
              as AdaptiveTextSelectionToolbar;
      expect(
        toolbar.buttonItems!.any(
          (item) => item.type == ContextMenuButtonType.copy,
        ),
        isTrue,
      );
      toolbar.buttonItems!
          .singleWhere((item) => item.label == '加入生词本')
          .onPressed!();
      await tester.pumpAndSettle();
      expect(saved, ['気が利く']);
    },
  );

  testWidgets(
    'corrected OCR discards old selection and offers new whole text',
    (tester) async {
      final queried = <String>[];
      Widget build(String text) => _host(
        JapaneseSelectableText(
          key: const ValueKey('same-source'),
          text: text,
          onLookup: (text) async => queried.add(text),
          onAddVocabulary: (_) async {},
        ),
      );
      await tester.pumpWidget(build('彼女は気が利く人だ。'));
      await _select(tester, 3, 7);
      await tester.pumpWidget(build('こんにちは'));
      await tester.pumpAndSettle();
      final copy = tester.widget<TextButton>(
        find.byKey(const ValueKey('japanese-selected-copy')),
      );
      expect(copy.onPressed, isNull);
      await tester.tap(find.byKey(const ValueKey('japanese-lookup')));
      await tester.pumpAndSettle();
      expect(queried, ['こんにちは']);
    },
  );
}

Widget _host(Widget child) => MaterialApp(
  home: Scaffold(
    body: Padding(padding: const EdgeInsets.all(20), child: child),
  ),
);

Future<void> _select(WidgetTester tester, int start, int end) async {
  await tester.tap(find.byType(SelectableText));
  final editable = tester.state<EditableTextState>(find.byType(EditableText));
  editable.userUpdateTextEditingValue(
    editable.textEditingValue.copyWith(
      selection: TextSelection(baseOffset: start, extentOffset: end),
    ),
    SelectionChangedCause.keyboard,
  );
  await tester.pump();
}
