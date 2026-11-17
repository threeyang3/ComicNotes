import 'dart:async';

import 'package:comicnotes/features/translation/japanese_lookup_dialog.dart';
import 'package:comicnotes_translation/comicnotes_translation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('only an explicit AI action sends phrase and editable context', (
    tester,
  ) async {
    final requests = <JapaneseLookupRequest>[];
    final saves = <(JapaneseLookupRequest, JapanesePhraseExplanation)>[];
    await _open(
      tester,
      JapaneseLookupDialog(
        text: '気が利く',
        contextText: '彼女は気が利く人だ。',
        explain: (request, _) async {
          requests.add(request);
          return const JapanesePhraseExplanation(
            translation: '细心体贴',
            reading: 'きがきく',
            dictionaryForm: '気が利く',
            partOfSpeech: '惯用表达',
            explanation: '能注意到细节并照顾别人。',
            notes: '读音需要结合原图核对。',
          );
        },
        onSave: (request, result) {
          saves.add((request, result));
          return '已加入生词本';
        },
      ),
    );
    expect(requests, isEmpty);
    expect(saves, isEmpty);
    await tester.tap(find.byKey(const ValueKey('japanese-ai-explain')));
    await tester.pumpAndSettle();
    expect(requests.single.text, '気が利く');
    expect(requests.single.context, '彼女は気が利く人だ。');
    expect(_field(tester, 'japanese-query-translation').text, '细心体贴');
    expect(_field(tester, 'japanese-query-reading').text, 'きがきく');
    expect(saves, isEmpty);
    await tester.tap(find.byKey(const ValueKey('japanese-query-save')));
    await tester.pumpAndSettle();
    expect(saves.single.$1.text, '気が利く');
    expect(saves.single.$2.explanation, '能注意到细节并照顾别人。');
    expect(find.text('已加入生词本'), findsOneWidget);
    await _close(tester);
  });

  testWidgets('editing source cancels pending AI and rejects late result', (
    tester,
  ) async {
    final pending = Completer<JapanesePhraseExplanation>();
    TranslationCancellation? token;
    JapaneseLookupRequest? saved;
    JapanesePhraseExplanation? meaning;
    await _open(
      tester,
      JapaneseLookupDialog(
        text: '古い言葉',
        explain: (_, cancellation) {
          token = cancellation;
          return pending.future;
        },
        onSave: (request, result) {
          saved = request;
          meaning = result;
          return '已保存';
        },
      ),
    );
    await tester.tap(find.byKey(const ValueKey('japanese-ai-explain')));
    await tester.pump();
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('japanese-query-notes')))
          .enabled,
      isFalse,
    );
    await tester.enterText(
      find.byKey(const ValueKey('japanese-query-term')),
      '新しい言葉',
    );
    await tester.pump();
    expect(token!.isCancelled, isTrue);
    pending.complete(const JapanesePhraseExplanation(translation: '旧词的释义'));
    await tester.pumpAndSettle();
    expect(_field(tester, 'japanese-query-translation').text, isEmpty);
    await tester.tap(find.byKey(const ValueKey('japanese-query-save')));
    await tester.pumpAndSettle();
    expect(saved!.text, '新しい言葉');
    expect(meaning!.translation, isEmpty);
    await _close(tester);
  });

  testWidgets(
    'manual draft clears with source and personal notes survive queries',
    (tester) async {
      await _open(
        tester,
        JapaneseLookupDialog(
          text: '気が利く',
          translate: (_, _) async => '很周到',
          explain: (_, _) async => const JapanesePhraseExplanation(
            translation: '细心体贴',
            reading: 'きがきく',
            explanation: '惯用表达',
            notes: '机器补充说明',
          ),
          onSave: (_, _) => '已保存',
        ),
      );
      await tester.enterText(
        find.byKey(const ValueKey('japanese-query-translation')),
        '手填旧词释义',
      );
      await tester.enterText(
        find.byKey(const ValueKey('japanese-query-term')),
        '気が利いた',
      );
      expect(_field(tester, 'japanese-query-translation').text, isEmpty);
      await tester.tap(find.byKey(const ValueKey('japanese-ai-explain')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(
        find.byKey(const ValueKey('japanese-query-notes')),
      );
      await tester.enterText(
        find.byKey(const ValueKey('japanese-query-notes')),
        '我的记忆方法',
      );
      await tester.ensureVisible(
        find.byKey(const ValueKey('japanese-ordinary-translate')),
      );
      await tester.tap(
        find.byKey(const ValueKey('japanese-ordinary-translate')),
      );
      await tester.pumpAndSettle();
      expect(_field(tester, 'japanese-query-translation').text, '很周到');
      expect(_field(tester, 'japanese-query-reading').text, 'きがきく');
      expect(_field(tester, 'japanese-query-notes').text, '我的记忆方法');
      await tester.tap(find.byKey(const ValueKey('japanese-ai-explain')));
      await tester.pumpAndSettle();
      expect(_field(tester, 'japanese-query-notes').text, '我的记忆方法');
      await tester.ensureVisible(
        find.byKey(const ValueKey('japanese-query-term')),
      );
      await tester.enterText(
        find.byKey(const ValueKey('japanese-query-term')),
        '気が利いている',
      );
      await tester.pumpAndSettle();
      expect(_field(tester, 'japanese-query-translation').text, isEmpty);
      expect(_field(tester, 'japanese-query-reading').text, isEmpty);
      expect(_field(tester, 'japanese-query-notes').text, '我的记忆方法');
      expect(find.text('词句或上下文已修改，请重新查询；已保留个人笔记，请核对。'), findsOneWidget);
      await tester.ensureVisible(
        find.byKey(const ValueKey('japanese-ai-explain')),
      );
      await tester.tap(find.byKey(const ValueKey('japanese-ai-explain')));
      await tester.pumpAndSettle();
      expect(_field(tester, 'japanese-query-notes').text, '我的记忆方法');
      await _close(tester);
    },
  );

  testWidgets('closing cancels requests even if a provider returns late', (
    tester,
  ) async {
    final pending = Completer<JapanesePhraseExplanation>();
    TranslationCancellation? token;
    var saves = 0;
    await _open(
      tester,
      JapaneseLookupDialog(
        text: 'ありがとう',
        explain: (_, cancellation) {
          token = cancellation;
          return pending.future;
        },
        onSave: (_, _) {
          saves++;
          return '已保存';
        },
      ),
    );
    await tester.tap(find.byKey(const ValueKey('japanese-ai-explain')));
    await tester.pump();
    await _close(tester);
    expect(token!.isCancelled, isTrue);
    pending.complete(const JapanesePhraseExplanation(translation: '谢谢'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(saves, 0);
  });
}

TextEditingController _field(WidgetTester tester, String key) =>
    tester.widget<TextField>(find.byKey(ValueKey(key))).controller!;

Future<void> _open(WidgetTester tester, Widget dialog) async {
  tester.view.physicalSize = const Size(1100, 1100);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showDialog<void>(
              context: context,
              barrierDismissible: false,
              builder: (_) => dialog,
            ),
            child: const Text('open'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

Future<void> _close(WidgetTester tester) async {
  await tester.tap(find.text('关闭'));
  await tester.pumpAndSettle();
}
