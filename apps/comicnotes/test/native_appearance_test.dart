import 'dart:io';

import 'package:comicnotes/app/comicnotes_app.dart';
import 'package:comicnotes/features/settings/app_preferences.dart';
import 'package:comicnotes/features/settings/native_appearance.dart';
import 'package:comicnotes_design/comicnotes_design.dart'
    show CNLiquidGlassScope, CNNativeGlass, CNPalette, CNSkin;
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('comicnotes/appearance');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('native appearance forwards supported app themes', () async {
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return null;
    });
    const appearance = NativeAppearance();
    await appearance.setTheme(ThemeMode.light);
    await appearance.setTheme(ThemeMode.dark);
    await appearance.setTheme(ThemeMode.system);
    expect(calls.map((call) => call.method), everyElement('setTheme'));
    expect(calls.map((call) => call.arguments), ['light', 'dark', 'system']);
  });

  test(
    'platforms without the native channel retain Flutter appearance support',
    () async {
      messenger.setMockMethodCallHandler(channel, null);
      await expectLater(
        const NativeAppearance().setTheme(ThemeMode.light),
        completes,
      );
    },
  );

  test(
    'native platform errors are propagated instead of treated as a missing plugin',
    () async {
      messenger.setMockMethodCallHandler(
        channel,
        (call) async => throw PlatformException(code: 'invalid_theme'),
      );
      await expectLater(
        const NativeAppearance().setTheme(ThemeMode.dark),
        throwsA(
          isA<PlatformException>().having(
            (error) => error.code,
            'code',
            'invalid_theme',
          ),
        ),
      );
    },
  );

  testWidgets(
    'startup and successful theme changes sync native appearance and detach on disposal',
    (tester) async {
      final calls = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.arguments as String);
        return null;
      });
      final preferences = AppPreferencesStore()..setTheme(ThemeMode.dark);
      addTearDown(preferences.dispose);
      await tester.pumpWidget(
        ComicNotesApp(
          catalog: MemoryLibraryCatalog(),
          appPreferences: preferences,
        ),
      );
      await tester.pumpAndSettle();
      expect(calls, ['dark']);
      preferences.setStartupPage(AppStartupPage.search);
      await tester.pumpAndSettle();
      expect(calls, ['dark']);
      preferences.setTheme(ThemeMode.light);
      await tester.pumpAndSettle();
      preferences.setTheme(ThemeMode.system);
      await tester.pumpAndSettle();
      expect(calls, ['dark', 'light', 'system']);
      await tester.pumpWidget(const SizedBox.shrink());
      preferences.setTheme(ThemeMode.dark);
      await tester.pumpAndSettle();
      expect(calls, ['dark', 'light', 'system']);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Windows updates native caption colors when the library skin changes',
    (tester) async {
      final titlebarUpdates = <Object?>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'setTitlebarColors') {
          titlebarUpdates.add(call.arguments);
        }
        return null;
      });
      final preferences = AppPreferencesStore();
      addTearDown(preferences.dispose);
      await tester.pumpWidget(
        ComicNotesApp(
          catalog: MemoryLibraryCatalog(),
          appPreferences: preferences,
        ),
      );
      await tester.pumpAndSettle();
      expect(titlebarUpdates, hasLength(1));

      preferences.setSkin(CNSkin.paper);
      await tester.pumpAndSettle();
      final light = CNPalette.forSkin(CNSkin.paper, dark: false);
      final dark = CNPalette.forSkin(CNSkin.paper, dark: true);
      int rgb(Color color) => color.toARGB32() & 0xFFFFFF;
      expect(titlebarUpdates, hasLength(2));
      expect(titlebarUpdates.last, {
        'lightCaption': rgb(light.canvas),
        'lightText': rgb(light.textPrimary),
        'darkCaption': rgb(dark.canvas),
        'darkText': rgb(dark.textPrimary),
      });

      preferences.setTheme(ThemeMode.dark);
      await tester.pumpAndSettle();
      expect(titlebarUpdates, hasLength(2));
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'app startup and preference edits update the Liquid Glass scope and bridge',
    (tester) async {
      const glassChannel = MethodChannel('comicnotes/native-glass');
      final previousCapability = CNNativeGlass.available;
      CNNativeGlass.available = true;
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(glassChannel, (call) async {
        calls.add(call);
        return null;
      });
      addTearDown(() {
        CNNativeGlass.available = previousCapability;
        messenger.setMockMethodCallHandler(glassChannel, null);
      });
      final preferences = AppPreferencesStore()..setLiquidGlass(true);
      addTearDown(preferences.dispose);
      await tester.pumpWidget(
        ComicNotesApp(
          catalog: MemoryLibraryCatalog(),
          appPreferences: preferences,
        ),
      );
      await tester.pumpAndSettle();
      final scope = find.byType(CNLiquidGlassScope);
      expect(tester.widget<CNLiquidGlassScope>(scope).enabled, isTrue);
      preferences.setTheme(ThemeMode.light);
      preferences.setLiquidGlass(false);
      await tester.pumpAndSettle();
      expect(tester.widget<CNLiquidGlassScope>(scope).enabled, isFalse);
      expect(calls.map((call) => call.method), everyElement('setEnabled'));
      expect(calls.map((call) => call.arguments), [true, false]);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'failed preference persistence does not change native appearance',
    (tester) async {
      final calls = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.arguments as String);
        return null;
      });
      final directory = Directory.systemTemp.createTempSync(
        'native-appearance-',
      );
      addTearDown(() => directory.deleteSync(recursive: true));
      final file = File('${directory.path}/app-preferences.json');
      final preferences = AppPreferencesStore(file: file)
        ..setTheme(ThemeMode.dark);
      addTearDown(preferences.dispose);
      await tester.pumpWidget(
        ComicNotesApp(
          catalog: MemoryLibraryCatalog(),
          appPreferences: preferences,
        ),
      );
      await tester.pumpAndSettle();
      file.deleteSync();
      Directory(file.path).createSync();
      expect(
        () => preferences.setTheme(ThemeMode.light),
        throwsA(isA<FileSystemException>()),
      );
      await tester.pumpAndSettle();
      expect(calls, ['dark']);
      expect(preferences.value.theme, ThemeMode.dark);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
