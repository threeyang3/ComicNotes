import 'dart:io';

import 'package:comicnotes/app/comicnotes_app.dart';
import 'package:comicnotes/features/translation/translation_settings.dart';
import 'package:comicnotes_translation/comicnotes_translation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'online_catalog_test_fixture.dart';

void main() {
  testWidgets(
    'global settings search opens and saves both translation services',
    (tester) async {
      final directory = await tester.runAsync(
        () => Directory.systemTemp.createTemp('manjian-global-settings-'),
      );
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await directory!.delete(recursive: true);
      });
      const platform = MethodChannel('comicnotes/platform');
      final messenger = tester.binding.defaultBinaryMessenger;
      final keys = <String, String>{};
      messenger.setMockMethodCallHandler(platform, (call) async {
        final args = call.arguments as Map?;
        switch (call.method) {
          case 'read':
            return keys[args!['key']];
          case 'write':
            keys[args!['key'] as String] = args['value'] as String;
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(platform, null));
      final library = (await tester.runAsync(CatalogTestFixture.create))!;
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await library.close();
      });
      await _openSettings(
        tester,
        ComicNotesApp(
          catalog: library.catalog,
          documentsDirectory: '${directory!.path}/books',
        ),
      );

      await _search(tester, 'deepl');
      await _tap(tester, '配置 DeepL…');
      expect(find.text('DeepL 翻译设置'), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('translation-deepl-key')),
        'test-only-deepl-key',
      );
      await _tap(tester, '保存配置');

      await _search(tester, 'deepseek');
      await _tap(tester, '配置 AI 服务…');
      expect(find.text('AI 翻译与讲解设置'), findsOneWidget);
      await tester.tap(
        find.byKey(const ValueKey('translation-deepseek-preset')),
      );
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('translation-online-key')),
        'test-only-ai-key',
      );
      await _tap(tester, '保存配置');

      final store = TranslationSettingsStore.forPreferencesFile(
        File('${directory.path}/reader-preferences.json'),
      );
      expect(store.value.deeplEndpoint, DeepLTranslationProvider.apiEndpoint);
      expect(store.value.endpoint, DeepSeekPreset.endpoint);
      expect(store.value.model, DeepSeekPreset.model);
      expect(store.value.provider, ReadingTranslationProvider.apple);
      expect(keys[store.value.deeplCredentialReference], 'test-only-deepl-key');
      expect(keys[store.value.credentialReference], 'test-only-ai-key');
      expect(store.file!.readAsStringSync(), isNot(contains('test-only')));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('settings manages an OPDS login without browsing the catalog', (
    tester,
  ) async {
    final fixture = (await tester.runAsync(CatalogTestFixture.create))!;
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await fixture.close();
    });
    fixture.service.attach();
    await _openSettings(tester, ComicNotesApp(catalog: fixture.catalog));
    await _search(tester, 'opds');
    await _tap(tester, '管理连接…');
    expect(find.text('OPDS 连接'), findsOneWidget);
    await _tap(tester, '添加连接');
    await tester.enterText(find.widgetWithText(TextField, '名称'), '家庭书库');
    await tester.enterText(
      find.widgetWithText(TextField, 'OPDS 1.2 地址'),
      'https://catalog.example/opds',
    );
    await _tap(tester, '使用用户名和密码');
    await tester.enterText(find.widgetWithText(TextField, '用户名'), 'fixture');
    await tester.enterText(find.widgetWithText(TextField, '密码'), 'initial');
    expect(find.text('保存并浏览'), findsNothing);
    await _tap(tester, '保存');

    final store = fixture.service.store;
    final connection = store.connections.single;
    expect(connection.name, '家庭书库');
    expect(store.isConnected(connection.id), isTrue);
    expect(fixture.vault.values.single, contains('initial'));

    await tester.tap(find.byTooltip('管理 家庭书库'));
    await tester.pumpAndSettle();
    await _tap(tester, '修改名称');
    await tester.enterText(find.byType(TextFormField), '书房');
    await _tap(tester, '保存');
    expect(store.connections.single.name, '书房');

    await tester.tap(find.byTooltip('管理 书房'));
    await tester.pumpAndSettle();
    await _tap(tester, '断开连接');
    await _tap(tester, '断开连接');
    expect(store.isConnected(connection.id), isFalse);
    expect(fixture.vault, isEmpty);
    expect(find.textContaining('已断开'), findsOneWidget);

    await tester.tap(find.byTooltip('管理 书房'));
    await tester.pumpAndSettle();
    await _tap(tester, '重新连接原账号');
    await tester.enterText(find.widgetWithText(TextField, '用户名'), 'fixture');
    await tester.enterText(find.widgetWithText(TextField, '密码'), 'updated');
    await _tap(tester, '保存');
    expect(store.connections.single.id, connection.id);
    expect(store.connections.single.uri, connection.uri);
    expect(store.isConnected(connection.id), isTrue);
    expect(fixture.vault.values.single, contains('updated'));
    expect(fixture.secretReads, isEmpty);
    await _tap(tester, '完成');
    expect(find.text('OPDS 连接'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}

Future<void> _openSettings(WidgetTester tester, ComicNotesApp app) async {
  tester.view.physicalSize = const Size(1120, 780);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(app);
  await tester.pumpAndSettle();
  await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
  await tester.sendKeyEvent(LogicalKeyboardKey.comma);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
  await tester.pumpAndSettle();
}

Future<void> _search(WidgetTester tester, String query) async {
  await tester.enterText(find.byKey(const ValueKey('settings-search')), query);
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, String label) async {
  final button = find.text(label);
  await tester.ensureVisible(button);
  await tester.tap(button);
  await tester.pumpAndSettle();
}
