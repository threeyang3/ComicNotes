import 'dart:async';

import 'package:comicnotes/features/translation/deepl_settings_dialog.dart';
import 'package:comicnotes/features/translation/translation_configuration.dart';
import 'package:comicnotes/features/translation/translation_settings.dart';
import 'package:comicnotes_translation/comicnotes_translation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'equivalent official addresses select the same API and key scope',
    (tester) async {
      final checked = <String>[];
      await _open(
        tester,
        initial: const TranslationSettings(
          deeplEndpoint: 'HTTPS://API.DEEPL.COM:443/v2/translate',
        ),
        hasSavedKey: (endpoint) async {
          checked.add(endpoint);
          return true;
        },
        onSave: (_) async {},
      );
      expect(checked, [DeepLTranslationProvider.apiEndpoint]);
      expect(find.text('标准 API'), findsOneWidget);
      expect(find.text('此地址已保存密钥；留空保留，填写则替换。'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'short macOS window keeps the hidden key and configuration actions usable',
    (tester) async {
      final saves = <DeepLTranslationConfiguration>[];
      const warning = '翻译设置未能读取，请重新配置。';
      await _open(
        tester,
        size: const Size(520, 420),
        loadWarning: warning,
        hasSavedKey: (_) async => true,
        onSave: (edit) async => saves.add(edit),
      );
      expect(find.text(warning), findsOneWidget);
      final field = tester.widget<TextField>(_keyField);
      expect(field.obscureText, isTrue);
      expect(field.autocorrect, isFalse);
      expect(field.enableSuggestions, isFalse);
      expect(field.controller!.text, isEmpty);
      expect(saves, isEmpty);
      await tester.ensureVisible(_keyField);
      await tester.enterText(_keyField, '  test-only-new-key  ');
      await tester.pumpAndSettle();
      expect(find.text('保存配置').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('保存配置'));
      await tester.pumpAndSettle();
      expect(saves.single.endpoint, DeepLTranslationProvider.apiEndpoint);
      expect(saves.single.apiKey, 'test-only-new-key');
      expect(saves.single.deleteKey, isFalse);
      expect(find.text('DeepL 翻译设置'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'switching endpoint clears typed keys and ignores stale key-status replies',
    (tester) async {
      final standardKey = Completer<bool>();
      final freeKey = Completer<bool>();
      final checked = <String>[];
      final saves = <DeepLTranslationConfiguration>[];
      await _open(
        tester,
        hasSavedKey: (endpoint) {
          checked.add(endpoint);
          return endpoint == DeepLTranslationProvider.apiEndpoint
              ? standardKey.future
              : freeKey.future;
        },
        onSave: (edit) async => saves.add(edit),
      );
      expect(_saveButton(tester).onPressed, isNull);
      await tester.enterText(_keyField, 'test-only-standard-key');
      await _selectFree(tester);
      expect(_controller(tester).text, isEmpty);
      expect(_saveButton(tester).onPressed, isNull);
      expect(checked, [
        DeepLTranslationProvider.apiEndpoint,
        DeepLTranslationProvider.freeApiEndpoint,
      ]);
      freeKey.complete(false);
      await tester.pumpAndSettle();
      expect(_saveButton(tester).onPressed, isNotNull);
      standardKey.complete(true);
      await tester.pumpAndSettle();
      expect(find.text('此地址已保存密钥；留空保留，填写则替换。'), findsNothing);
      expect(find.text('删除此地址的密钥'), findsNothing);
      expect(find.text('密钥单独保存在此设备的安全存储中。'), findsOneWidget);
      expect(_controller(tester).text, isEmpty);
      expect(saves, isEmpty);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
    },
  );

  testWidgets('saving a blank key preserves the selected endpoint credential', (
    tester,
  ) async {
    final saves = <DeepLTranslationConfiguration>[];
    await _open(
      tester,
      initial: const TranslationSettings(
        deeplEndpoint: DeepLTranslationProvider.freeApiEndpoint,
      ),
      hasSavedKey: (_) async => true,
      onSave: (edit) async => saves.add(edit),
    );
    expect(find.text('此地址已保存密钥；留空保留，填写则替换。'), findsOneWidget);
    expect(_controller(tester).text, isEmpty);
    expect(saves, isEmpty);
    await tester.enterText(_keyField, '   ');
    await tester.tap(find.text('保存配置'));
    await tester.pumpAndSettle();
    expect(saves, hasLength(1));
    expect(saves.single.endpoint, DeepLTranslationProvider.freeApiEndpoint);
    expect(saves.single.apiKey, isNull);
    expect(saves.single.deleteKey, isFalse);
    expect(find.text('DeepL 翻译设置'), findsNothing);
  });

  testWidgets('deletion targets the form endpoint and keeps the dialog open', (
    tester,
  ) async {
    final saves = <DeepLTranslationConfiguration>[];
    final saving = Completer<void>();
    await _open(
      tester,
      hasSavedKey: (_) async => true,
      onSave: (edit) {
        saves.add(edit);
        return saving.future;
      },
    );
    await _selectFree(tester);
    await tester.enterText(_keyField, 'test-only-uncommitted-key');
    await tester.tap(find.text('删除此地址的密钥'));
    await tester.pump();
    expect(saves, hasLength(1));
    expect(saves.single.endpoint, DeepLTranslationProvider.freeApiEndpoint);
    expect(saves.single.apiKey, isNull);
    expect(saves.single.deleteKey, isTrue);
    expect(tester.widget<TextField>(_keyField).enabled, isFalse);
    expect(
      tester
          .widget<TextButton>(find.widgetWithText(TextButton, '取消'))
          .onPressed,
      isNull,
    );
    saving.complete();
    await tester.pumpAndSettle();
    expect(find.text('DeepL 翻译设置'), findsOneWidget);
    expect(find.text('删除此地址的密钥'), findsNothing);
    expect(_controller(tester).text, isEmpty);
    expect(_saveButton(tester).onPressed, isNotNull);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(saves, hasLength(1));
  });

  testWidgets(
    'key-status and save failures hide raw errors while preserving the form',
    (tester) async {
      const secret = 'test-only-secret-in-storage-error';
      var saves = 0;
      await _open(
        tester,
        hasSavedKey: (_) async => throw StateError(secret),
        onSave: (_) async {
          saves++;
          throw StateError(secret);
        },
      );
      expect(find.text('暂时无法读取密钥状态，请重试或重新填写。'), findsOneWidget);
      expect(find.textContaining(secret), findsNothing);
      expect(_saveButton(tester).onPressed, isNotNull);
      await tester.enterText(_keyField, 'test-only-replacement-key');
      await tester.tap(find.text('保存配置'));
      await tester.pumpAndSettle();
      expect(saves, 1);
      expect(find.text('DeepL 设置未能保存，请检查密钥和本机存储后重试。'), findsOneWidget);
      expect(find.textContaining(secret), findsNothing);
      expect(_controller(tester).text, 'test-only-replacement-key');
      expect(tester.widget<TextField>(_keyField).obscureText, isTrue);
      expect(_saveButton(tester).onPressed, isNotNull);
      expect(find.text('DeepL 翻译设置'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );
}

Finder get _keyField => find.byKey(const ValueKey('translation-deepl-key'));

TextEditingController _controller(WidgetTester tester) =>
    tester.widget<TextField>(_keyField).controller!;

FilledButton _saveButton(WidgetTester tester) =>
    tester.widget<FilledButton>(find.widgetWithText(FilledButton, '保存配置'));

Future<void> _selectFree(WidgetTester tester) async {
  final endpoint = find.byKey(const ValueKey('translation-deepl-endpoint'));
  await tester.ensureVisible(endpoint);
  await tester.tap(endpoint);
  await tester.pumpAndSettle();
  await tester.tap(find.text('API Free').last);
  await tester.pumpAndSettle();
}

Future<void> _open(
  WidgetTester tester, {
  TranslationSettings initial = const TranslationSettings(),
  required Future<bool> Function(String endpoint) hasSavedKey,
  required Future<void> Function(DeepLTranslationConfiguration) onSave,
  Size size = const Size(1000, 1000),
  String? loadWarning,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(platform: TargetPlatform.macOS),
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showDeepLSettingsDialog(
              context,
              initialSettings: initial,
              hasSavedKey: hasSavedKey,
              onSave: onSave,
              loadWarning: loadWarning,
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
