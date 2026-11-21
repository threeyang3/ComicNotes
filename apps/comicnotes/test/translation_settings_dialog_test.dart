import 'package:comicnotes/features/translation/translation_configuration.dart';
import 'package:comicnotes/features/translation/translation_settings.dart';
import 'package:comicnotes/features/translation/translation_settings_dialog.dart';
import 'package:comicnotes_translation/comicnotes_translation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'unreadable settings warning stays inside the explicit configuration dialog',
    (tester) async {
      const warning = '翻译设置未能读取，请重新配置。已保存的识别结果和人工修订仍保留。';
      await _open(tester, onSave: (_) async {}, loadWarning: warning);
      expect(find.text(warning), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(find.text(warning), findsNothing);
    },
  );
  testWidgets(
    'DeepSeek preset changes fields without saving and keeps key empty',
    (tester) async {
      final saves = <OnlineTranslationConfiguration>[];
      await _open(
        tester,
        initial: const TranslationSettings(
          endpoint: 'https://example.test/chat/completions',
          model: 'custom-model',
        ),
        hasSavedKey: true,
        onSave: (edit) async => saves.add(edit),
      );
      final keyField = tester.widget<TextField>(
        find.byKey(const ValueKey('translation-online-key')),
      );
      expect(keyField.obscureText, isTrue);
      expect(keyField.enableSuggestions, isFalse);
      expect(keyField.controller!.text, isEmpty);
      expect(find.text('已保存密钥；留空保留，填写则替换。'), findsOneWidget);
      expect(saves, isEmpty);
      await tester.tap(
        find.byKey(const ValueKey('translation-deepseek-preset')),
      );
      await tester.pumpAndSettle();
      expect(
        _field(tester, 'translation-online-endpoint').text,
        DeepSeekPreset.endpoint,
      );
      expect(
        _field(tester, 'translation-online-model').text,
        DeepSeekPreset.model,
      );
      expect(_field(tester, 'translation-online-key').text, isEmpty);
      expect(find.text('修改服务地址后请重新填写密钥。'), findsOneWidget);
      expect(saves, isEmpty);
      await tester.enterText(
        find.byKey(const ValueKey('translation-online-key')),
        'test-only-key',
      );
      await tester.tap(find.text('保存配置'));
      await tester.pumpAndSettle();
      expect(saves.single.endpoint, DeepSeekPreset.endpoint);
      expect(saves.single.model, DeepSeekPreset.model);
      expect(saves.single.apiKey, 'test-only-key');
      expect(saves.single.deleteKey, isFalse);
      expect(find.text('AI 翻译与讲解设置'), findsNothing);
    },
  );

  testWidgets(
    'translation and explanation prompts restore independently and save edits',
    (tester) async {
      final saves = <OnlineTranslationConfiguration>[];
      await _open(
        tester,
        initial: const TranslationSettings(
          translationPrompt: '原先的翻译风格',
          explanationPrompt: '原先的讲解重点',
        ),
        onSave: (edit) async => saves.add(edit),
      );
      await _expandPrompts(tester);
      await _edit(tester, 'translation-prompt', '先按角色语气翻译');
      await _edit(tester, 'explanation-prompt', '说明口语省略和语法');
      await tester.ensureVisible(find.text('恢复内置翻译提示词'));
      await tester.tap(find.text('恢复内置翻译提示词'));
      await tester.pumpAndSettle();
      expect(
        _field(tester, 'translation-prompt').text,
        TranslationPrompts.defaultTranslation,
      );
      expect(_field(tester, 'explanation-prompt').text, '说明口语省略和语法');
      await tester.ensureVisible(find.text('恢复内置讲解提示词'));
      await tester.tap(find.text('恢复内置讲解提示词'));
      await tester.pumpAndSettle();
      expect(
        _field(tester, 'explanation-prompt').text,
        TranslationPrompts.defaultExplanation,
      );
      expect(saves, isEmpty);
      await _edit(tester, 'translation-prompt', '保留拟声词并自然翻译');
      await _edit(tester, 'explanation-prompt', '用初学者能理解的中文讲解');
      await tester.tap(find.text('保存配置'));
      await tester.pumpAndSettle();
      expect(saves.single.translationPrompt, '保留拟声词并自然翻译');
      expect(saves.single.explanationPrompt, '用初学者能理解的中文讲解');
      expect(saves.single.apiKey, isNull);
    },
  );

  testWidgets(
    'failed save displays a safe error and retains editable settings',
    (tester) async {
      var saves = 0;
      await _open(
        tester,
        onSave: (_) async {
          saves++;
          throw const TranslationFailure('configuration', '请先填写有效的模型名称。');
        },
      );
      await tester.enterText(
        find.byKey(const ValueKey('translation-online-model')),
        'my-edited-model',
      );
      await tester.tap(find.text('保存配置'));
      await tester.pumpAndSettle();
      expect(saves, 1);
      expect(find.text('AI 翻译与讲解设置'), findsOneWidget);
      await tester.ensureVisible(find.text('请先填写有效的模型名称。'));
      expect(find.text('请先填写有效的模型名称。').hitTestable(), findsOneWidget);
      expect(
        _field(tester, 'translation-online-model').text,
        'my-edited-model',
      );
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, '保存配置'))
            .onPressed,
        isNotNull,
      );
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(find.text('AI 翻译与讲解设置'), findsNothing);
    },
  );

  testWidgets(
    'short macOS window scrolls to both prompts and keeps save reachable',
    (tester) async {
      final saves = <OnlineTranslationConfiguration>[];
      await _open(
        tester,
        size: const Size(520, 420),
        platform: TargetPlatform.macOS,
        onSave: (edit) async => saves.add(edit),
      );
      await _expandPrompts(tester);
      await _edit(tester, 'translation-prompt', '翻译保留人物语气');
      await _edit(tester, 'explanation-prompt', '讲解词形变化');
      expect(find.text('保存配置').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('保存配置'));
      await tester.pumpAndSettle();
      expect(saves.single.translationPrompt, '翻译保留人物语气');
      expect(saves.single.explanationPrompt, '讲解词形变化');
      expect(tester.takeException(), isNull);
    },
  );
}

TextEditingController _field(WidgetTester tester, String key) =>
    tester.widget<TextField>(find.byKey(ValueKey(key))).controller!;

Future<void> _expandPrompts(WidgetTester tester) async {
  await tester.ensureVisible(find.text('翻译与讲解提示词'));
  await tester.tap(find.text('翻译与讲解提示词'));
  await tester.pumpAndSettle();
}

Future<void> _edit(WidgetTester tester, String key, String text) async {
  final finder = find.byKey(ValueKey(key));
  await tester.ensureVisible(finder);
  await tester.enterText(finder, text);
  await tester.pumpAndSettle();
}

Future<void> _open(
  WidgetTester tester, {
  TranslationSettings initial = const TranslationSettings(),
  bool hasSavedKey = false,
  required Future<void> Function(OnlineTranslationConfiguration) onSave,
  Size size = const Size(1000, 1000),
  TargetPlatform platform = TargetPlatform.android,
  String? loadWarning,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(platform: platform),
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showOnlineTranslationSettingsDialog(
              context,
              initialSettings: initial,
              loadWarning: loadWarning,
              hasSavedKey: () async => hasSavedKey,
              onSave: onSave,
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
