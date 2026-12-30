import 'dart:io';

import 'package:comicnotes/app/comicnotes_app.dart';
import 'package:comicnotes/features/library/document_edition_editor.dart';
import 'package:comicnotes/features/library/edition_tags.dart';
import 'package:comicnotes/features/library/import_title.dart';
import 'package:comicnotes/features/library/library_columns.dart';
import 'package:comicnotes/features/reader/reader_preferences_store.dart';
import 'package:comicnotes/features/settings/app_preferences.dart';
import 'package:comicnotes/features/settings/native_settings.dart';
import 'package:comicnotes/features/settings/settings_catalog.dart';
import 'package:comicnotes/features/settings/settings_page.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'Japanese library, downloads and edition presets never display data keys',
    (tester) async {
      tester.view.physicalSize = const Size(1240, 820);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final prefs = AppPreferencesStore()
        ..setLanguage(AppLanguagePreference.ja);
      addTearDown(prefs.dispose);
      missingTranslations.clear();
      recordMissingTranslations = true;
      addTearDown(() {
        recordMissingTranslations = false;
        missingTranslations.clear();
      });
      await tester.pumpWidget(
        ComicNotesApp(catalog: MemoryLibraryCatalog(), appPreferences: prefs),
      );
      await tester.pumpAndSettle();
      for (final route in {
        'マンガ': '好きなマンガをライブラリに追加しましょう',
        '読みたいリスト': '読みたいリストはまだ空です',
        'ファイル': 'ダウンロード済みのマンガはありません',
      }.entries) {
        await tester.tap(find.text(route.key).hitTestable().first);
        await tester.pumpAndSettle();
        expect(find.text(route.value), findsWidgets);
      }
      expect(find.text('すべてのマンガを見る'), findsWidgets);
      expect(find.textContaining('各巻の詳細画面から'), findsOneWidget);
      await tester.tap(find.text('ローカルインポート').first);
      await tester.pumpAndSettle();
      expect(find.text('この端末から取り込んだマンガはありません'), findsWidgets);
      expect(tr('这个书架还没有漫画'), 'この本棚にはまだマンガがありません');
      expect(tr('本机使用有界逐字搜索；支持中日韩短词，内容较多时可能稍慢。'), contains('日本語'));
      await tester.pumpWidget(const SizedBox.shrink());
      AppLocale.current = AppLanguage.ja;
      String? result;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  result = (await chooseDocumentEdition(
                    context,
                    title: '設定',
                    message: '',
                    current: '自分の名前',
                  ))?.edition;
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.text('中国大陸版'), findsOneWidget);
      expect(find.text('モノクロ'), findsOneWidget);
      expect(find.text('民间'), findsNothing);
      await tester.tap(find.text('有志訳'));
      await tester.pumpAndSettle();
      expect(find.textContaining('翻訳グループ名'), findsOneWidget);
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(result, '民间版 · 自分の名前');
      expect(missingTranslations, isEmpty);
      expect(editionTagDisplayLabel('设置'), '设置');
      expect(nativeEditionTag('黑白')['label'], 'モノクロ');
      expect(ImportTitle.volumeLabel(2), '第 2 卷');
      expect(ImportTitle.displayName('星', '第 2 卷', 2), '星 · 第2巻');
      expect(LibraryListColumn.localFiles.tokenHelp, contains('{本机数}（端末内の冊数）'));
      expect(
        LibraryListColumn.localFiles.formatValue(
          '3 / 4',
          '{本机数}',
          fields: {'本机数': '3'},
        ),
        '3',
      );
    },
  );

  tearDown(() {
    AppLocale.current = AppLanguage.zh;
  });

  testWidgets(
    'switching interface language in Settings updates UI immediately and persists',
    (tester) async {
      final dir = Directory.systemTemp.createTempSync('manjian-l10n-test-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final prefFile = File('${dir.path}/app-preferences.json');
      final appPrefs = AppPreferencesStore(file: prefFile);
      final readerPrefs = ReaderPreferencesStore();
      addTearDown(appPrefs.dispose);
      addTearDown(readerPrefs.dispose);

      final appearanceCalls = <MethodCall>[];
      const appearanceChannel = MethodChannel('comicnotes/locale');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        appearanceChannel,
        (call) async {
          appearanceCalls.add(call);
          return null;
        },
      );
      addTearDown(() {
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          appearanceChannel,
          null,
        );
      });

      await tester.pumpWidget(
        ComicNotesApp(
          catalog: MemoryLibraryCatalog(),
          appPreferences: appPrefs,
          readerPreferences: readerPrefs,
        ),
      );
      await tester.pumpAndSettle();

      // Initially Chinese (test host locale is en-US -> falls back to zh).
      expect(AppLocale.current, AppLanguage.zh);
      expect(
        appearanceCalls.where((c) => c.method == 'setLanguage').last.arguments,
        'zh',
      );

      // Switch to Japanese via SettingsMutations (same write path as Settings UI).
      final mutations = SettingsMutations(appPrefs, readerPrefs);
      await mutations.change('language', 'ja');
      await tester.pumpAndSettle();

      expect(AppLocale.current, AppLanguage.ja);
      expect(appPrefs.value.language, AppLanguagePreference.ja);
      expect(
        appearanceCalls.where((c) => c.method == 'setLanguage').last.arguments,
        'ja',
      );

      // Verify persisted preference reloads as Japanese.
      final reloaded = AppPreferencesStore(file: prefFile);
      addTearDown(reloaded.dispose);
      expect(reloaded.value.language, AppLanguagePreference.ja);

      // Render SettingsPage directly in Japanese and switch back to Chinese via UI.
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('ja'),
          supportedLocales: const [Locale('zh', 'CN'), Locale('ja')],
          localizationsDelegates: const [
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          home: Scaffold(
            body: SettingsPage(
              appPreferences: appPrefs,
              readerPreferences: readerPrefs,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('表示言語'), findsOneWidget);
      expect(find.text('外観と起動'), findsOneWidget);
      expect(find.text('一般'), findsOneWidget);
      expect(find.text('視差効果を減らす：オフ'), findsOneWidget);
      expect(find.text('高コントラスト：オフ'), findsOneWidget);

      // Tap the language selector and switch to 简体中文.
      final languageControl = find.byKey(const ValueKey('setting-language'));
      await tester.ensureVisible(languageControl);
      await tester.tap(languageControl);
      await tester.pumpAndSettle();
      await tester.tap(find.text('简体中文').last);
      await tester.pumpAndSettle();

      expect(appPrefs.value.language, AppLanguagePreference.zh);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'NativeSettingsController emits Japanese section titles when ja',
    (tester) async {
      final appPrefs = AppPreferencesStore();
      final readerPrefs = ReaderPreferencesStore();
      addTearDown(appPrefs.dispose);
      addTearDown(readerPrefs.dispose);

      final controller = NativeSettingsController(
        appPreferences: appPrefs,
        readerPreferences: readerPrefs,
      );
      addTearDown(controller.dispose);

      AppLocale.current = AppLanguage.ja;
      appPrefs.setLanguage(AppLanguagePreference.ja);

      final snapshot = controller.snapshot;
      expect(snapshot['language'], 'ja');
      final sections = (snapshot['sections'] as List).cast<Map>();
      final appearance = sections.firstWhere((s) => s['id'] == 'appearance');
      expect(appearance['title'], '外観と起動');
      final items = (appearance['items'] as List).cast<Map>();
      final languageItem = items.firstWhere((i) => i['id'] == 'language');
      expect(languageItem['title'], '表示言語');
    },
  );
}
