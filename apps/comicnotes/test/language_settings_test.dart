import 'dart:io';

import 'package:comicnotes/app/comicnotes_app.dart';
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
