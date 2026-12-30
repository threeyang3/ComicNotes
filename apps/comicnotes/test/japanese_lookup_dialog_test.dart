import 'dart:async';

import 'package:comicnotes/features/translation/japanese_lookup_dialog.dart';
import 'package:comicnotes/features/translation/translation_settings.dart';
import 'package:comicnotes_translation/comicnotes_translation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'DeepL phrase translation is explicit and its result can be saved',
    (tester) async {
      final requests = <String>[];
      final saves = <JapanesePhraseExplanation>[];
      var configurations = 0;
      await _open(
        tester,
        JapaneseLookupDialog(
          text: '気が利く',
          contextText: '送らない文脈',
          translateDeepL: (text, _) async {
            requests.add(text);
            return '很周到';
          },
          onConfigureDeepL: () async {
            configurations++;
          },
          onSave: (_, result) {
            saves.add(result);
            return '已保存';
          },
        ),
      );
      expect(requests, isEmpty);
      expect(find.text('日文 → 简体中文'), findsOneWidget);
      await tester.tap(find.text('DeepL 设置'));
      await tester.pumpAndSettle();
      expect(configurations, 1);
      expect(requests, isEmpty);
      await tester.tap(find.byKey(const ValueKey('japanese-deepl-translate')));
      await tester.pumpAndSettle();
      expect(requests, ['気が利く']);
      expect(_field(tester, 'japanese-query-translation').text, '很周到');
      expect(saves, isEmpty);
      await tester.tap(find.byKey(const ValueKey('japanese-query-save')));
      await tester.pumpAndSettle();
      expect(saves.single.translation, '很周到');
      await _close(tester);
    },
  );

  testWidgets('changing a phrase cancels DeepL and rejects its late text', (
    tester,
  ) async {
    final pending = Completer<String>();
    TranslationCancellation? cancellation;
    await _open(
      tester,
      JapaneseLookupDialog(
        text: '古い言葉',
        translateDeepL: (_, token) {
          cancellation = token;
          return pending.future;
        },
        onSave: (_, _) => '已保存',
      ),
    );
    await tester.tap(find.byKey(const ValueKey('japanese-deepl-translate')));
    await tester.pump();
    await tester.enterText(
      find.byKey(const ValueKey('japanese-query-term')),
      '新しい言葉',
    );
    expect(cancellation!.isCancelled, isTrue);
    pending.complete('旧词的译文');
    await tester.pumpAndSettle();
    expect(_field(tester, 'japanese-query-translation').text, isEmpty);
    await _close(tester);
  });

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

  testWidgets(
    'shared preferred provider is primary and all actions stay idle on open',
    (tester) async {
      final calls = <String>[];
      await _open(
        tester,
        JapaneseLookupDialog(
          text: '静かな朝だった。',
          allowParagraph: true,
          preferredProvider: () => ReadingTranslationProvider.online,
          translate: (_, _) async {
            calls.add('apple');
            return '系统译文';
          },
          translateDeepL: (_, _) async {
            calls.add('deepl');
            return 'DeepL 译文';
          },
          translateAi: (_, _) async {
            calls.add('ai');
            return 'AI 译文';
          },
          onSave: (_, _) => '已保存',
        ),
      );
      expect(calls, isEmpty);
      expect(
        tester.widget(find.byKey(const ValueKey('japanese-ai-translate'))),
        isA<FilledButton>(),
      );
      expect(find.text('沿用默认翻译：AI 服务。也可单次选用其他服务。'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('japanese-ai-translate')));
      await tester.pumpAndSettle();
      expect(calls, ['ai']);
      expect(_field(tester, 'japanese-query-translation').text, 'AI 译文');
      await _close(tester);
    },
  );

  testWidgets(
    'long selected paragraphs translate and save notes without truncation or vocabulary writes',
    (tester) async {
      final paragraph = '${'静かな朝だった。' * 400}😀';
      final translated = <String>[];
      final noted = <(JapaneseLookupRequest, JapanesePhraseExplanation)>[];
      var saves = 0;
      var explanations = 0;
      await _open(
        tester,
        JapaneseLookupDialog(
          text: paragraph,
          allowParagraph: true,
          translateAi: (text, _) async {
            translated.add(text);
            return '那是一个安静的早晨。';
          },
          explain: (_, _) async {
            explanations++;
            return const JapanesePhraseExplanation(translation: '不应发送');
          },
          onSave: (_, _) {
            saves++;
            return '已保存';
          },
          onSaveNote: (request, result) {
            noted.add((request, result));
            return true;
          },
        ),
      );
      expect(_field(tester, 'japanese-query-term').text, paragraph);
      expect(translated, isEmpty);
      await tester.ensureVisible(
        find.byKey(const ValueKey('japanese-ai-translate')),
      );
      await tester.tap(find.byKey(const ValueKey('japanese-ai-translate')));
      await tester.pumpAndSettle();
      expect(translated, [paragraph]);
      await tester.ensureVisible(
        find.byKey(const ValueKey('japanese-ai-explain')),
      );
      await tester.tap(find.byKey(const ValueKey('japanese-ai-explain')));
      await tester.pumpAndSettle();
      expect(explanations, 0);
      expect(find.textContaining('1–1000'), findsOneWidget);
      expect(_field(tester, 'japanese-query-term').text, paragraph);
      expect(_field(tester, 'japanese-query-translation').text, '那是一个安静的早晨。');
      await tester.tap(find.byKey(const ValueKey('japanese-query-save')));
      await tester.pumpAndSettle();
      expect(saves, 0);
      expect(find.textContaining('1–2000'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('japanese-query-save-note')));
      await tester.pumpAndSettle();
      expect(noted.single.$1.text, paragraph);
      expect(noted.single.$2.translation, '那是一个安静的早晨。');
      expect(find.text('已保存到文字笔记。'), findsOneWidget);
      expect(saves, 0);
      await _close(tester);
    },
  );

  testWidgets(
    'oversized original is retained and rejected before translation or note save',
    (tester) async {
      final paragraph = '日' * 8193;
      var translations = 0;
      var notes = 0;
      await _open(
        tester,
        JapaneseLookupDialog(
          text: paragraph,
          allowParagraph: true,
          translateAi: (_, _) async {
            translations++;
            return '不应翻译';
          },
          onSave: (_, _) => '不应收藏',
          onSaveNote: (_, _) {
            notes++;
            return true;
          },
        ),
      );
      await tester.ensureVisible(
        find.byKey(const ValueKey('japanese-ai-translate')),
      );
      await tester.tap(find.byKey(const ValueKey('japanese-ai-translate')));
      await tester.pumpAndSettle();
      expect(translations, 0);
      expect(_field(tester, 'japanese-query-term').text, paragraph);
      expect(find.textContaining('1–8192'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('japanese-query-save-note')));
      await tester.pumpAndSettle();
      expect(notes, 0);
      await _close(tester);
    },
  );

  testWidgets(
    'note editor cancellation or write failure keeps editable results for retry',
    (tester) async {
      var attempts = 0;
      await _open(
        tester,
        JapaneseLookupDialog(
          text: '静かな朝だった。',
          allowParagraph: true,
          onSave: (_, _) => '已收藏',
          onSaveNote: (_, result) {
            expect(result.translation, '手动修订的译文');
            attempts++;
            if (attempts == 1) return false;
            if (attempts == 2) throw StateError('test storage failure');
            return true;
          },
        ),
      );
      await tester.ensureVisible(
        find.byKey(const ValueKey('japanese-query-translation')),
      );
      await tester.enterText(
        find.byKey(const ValueKey('japanese-query-translation')),
        '手动修订的译文',
      );
      await tester.tap(find.byKey(const ValueKey('japanese-query-save-note')));
      await tester.pumpAndSettle();
      expect(find.text('已取消保存，查询结果仍保留。'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('japanese-query-save-note')));
      await tester.pumpAndSettle();
      expect(find.text('文字笔记未能保存，查询结果仍保留，请重试。'), findsOneWidget);
      expect(_field(tester, 'japanese-query-translation').text, '手动修订的译文');
      await tester.tap(find.byKey(const ValueKey('japanese-query-save-note')));
      await tester.pumpAndSettle();
      expect(find.text('已保存到文字笔记。'), findsOneWidget);
      expect(attempts, 3);
      await _close(tester);
    },
  );

  testWidgets(
    'editing a paragraph cancels plain AI translation and rejects late text',
    (tester) async {
      final pending = Completer<String>();
      TranslationCancellation? token;
      await _open(
        tester,
        JapaneseLookupDialog(
          text: '前の段落。',
          allowParagraph: true,
          translateAi: (_, cancellation) {
            token = cancellation;
            return pending.future;
          },
          onSave: (_, _) => '已保存',
        ),
      );
      await tester.tap(find.byKey(const ValueKey('japanese-ai-translate')));
      await tester.pump();
      await tester.enterText(
        find.byKey(const ValueKey('japanese-query-term')),
        '次の段落。',
      );
      pending.complete('旧段落的译文');
      await tester.pumpAndSettle();
      expect(token!.isCancelled, isTrue);
      expect(_field(tester, 'japanese-query-translation').text, isEmpty);
      await _close(tester);
    },
  );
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
