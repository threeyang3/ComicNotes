import 'package:comicnotes/features/reader/reader_preferences_store.dart';
import 'package:comicnotes/features/settings/app_preferences.dart';
import 'package:comicnotes/features/settings/native_settings.dart';
import 'package:comicnotes/features/settings/settings_catalog.dart';
import 'package:comicnotes/features/settings/settings_page.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('comicnotes/settings');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  test(
    'catalogue contains unique keys and both presenters use the same validation',
    () {
      final keys = settingsSections
          .expand((section) => section.items)
          .map((item) => item.id)
          .toList();
      expect(keys.toSet().length, keys.length);
      final app = AppPreferencesStore();
      final reader = ReaderPreferencesStore();
      addTearDown(app.dispose);
      addTearDown(reader.dispose);
      final settings = SettingsMutations(app, reader);
      reader.save('special', const ReaderPreferences(fit: 'height'));
      settings.change('appearance', 'dark');
      settings.change('reader.fit', 'width');
      expect(app.value.theme, ThemeMode.dark);
      expect(reader.defaults.fit, 'width');
      expect(reader.forSeries('special').fit, 'height');
      expect(
        () => settings.change('reader.fit', 'wrong'),
        throwsFormatException,
      );
      expect(
        () => settings.change('reader.brightness', double.nan),
        throwsFormatException,
      );
      expect(
        () => settings.change('reader.doublePage', 'true'),
        throwsFormatException,
      );
      expect(
        () => settings.change('system.globalAppearance', 'dark'),
        throwsFormatException,
      );
      expect(() => settings.change('accounts', true), throwsFormatException);
    },
  );

  test(
    'external reader edits coalesce into a current, monotonic native snapshot',
    () async {
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return call.method == 'show' ? true : null;
      });
      final app = AppPreferencesStore();
      final reader = ReaderPreferencesStore();
      final bridge = NativeSettingsController(
        appPreferences: app,
        readerPreferences: reader,
      );
      addTearDown(() async {
        bridge.dispose();
        await Future<void>.delayed(Duration.zero);
        app.dispose();
        reader.dispose();
        messenger.setMockMethodCallHandler(channel, null);
      });
      await bridge.show();
      final first = calls.single.arguments as Map;
      calls.clear();
      reader.setDefaults(const ReaderPreferences(fit: 'height'));
      reader.setDefaults(const ReaderPreferences(fit: 'width'));
      await Future<void>.delayed(Duration.zero);
      expect(calls, hasLength(1));
      expect(calls.single.method, 'update');
      final next = calls.single.arguments as Map;
      expect((next['reader'] as Map)['fit'], 'width');
      expect(
        next['snapshotRevision'],
        greaterThan(first['snapshotRevision'] as int),
      );
      expect(next['bridgeId'], first['bridgeId']);
      expect(next['sections'], isNotEmpty);
      expect(next['system'], contains('brightness'));
      bridge.dispose();
      await Future<void>.delayed(Duration.zero);
      final closedCount = calls.length;
      reader.setDefaults(const ReaderPreferences(fit: 'page'));
      app.setTheme(ThemeMode.dark);
      await Future<void>.delayed(Duration.zero);
      expect(calls.length, closedCount);
    },
  );

  testWidgets('iPad settings search opens the annotation display choices', (
    tester,
  ) async {
    final app = AppPreferencesStore();
    final reader = ReaderPreferencesStore();
    addTearDown(app.dispose);
    addTearDown(reader.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(platform: TargetPlatform.iOS),
        home: Scaffold(
          body: SettingsPage(appPreferences: app, readerPreferences: reader),
        ),
      ),
    );
    await tester.enterText(
      find.byKey(const ValueKey('settings-search')),
      '笔记标注显示',
    );
    await tester.pumpAndSettle();
    final control = find.byKey(const ValueKey('setting-annotationDisplay'));
    expect(control, findsOneWidget);
    expect(
      find.descendant(of: control, matching: find.text('半透明填色')),
      findsOneWidget,
    );
    await tester.tap(control);
    await tester.pumpAndSettle();
    await tester.tap(find.text('仅边框'));
    await tester.pumpAndSettle();
    expect(reader.defaults.annotationDisplay, ReaderAnnotationDisplay.outline);
    expect(
      find.descendant(of: control, matching: find.text('仅边框')),
      findsOneWidget,
    );
  });

  for (final width in [390.0, 1000.0]) {
    testWidgets('settings search and external changes fit ${width.toInt()}px', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(Size(width, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final app = AppPreferencesStore();
      final reader = ReaderPreferencesStore();
      addTearDown(app.dispose);
      addTearDown(reader.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SettingsPage(appPreferences: app, readerPreferences: reader),
          ),
        ),
      );
      final appearance = find.byKey(const ValueKey('setting-appearance'));
      Finder appearanceValue(String label) =>
          find.descendant(of: appearance, matching: find.text(label));
      expect(appearanceValue('跟随系统'), findsOneWidget);
      app.setTheme(ThemeMode.dark);
      await tester.pumpAndSettle();
      expect(appearanceValue('深色'), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('settings-search')),
        '亮度',
      );
      await tester.pumpAndSettle();
      expect(find.text('画面亮度'), findsOneWidget);
      expect(find.textContaining('不改变 Mac 屏幕亮度'), findsOneWidget);
      reader.setDefaults(const ReaderPreferences(brightness: .5));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<Slider>(find.byKey(const ValueKey('setting-brightness')))
            .value,
        .5,
      );
      expect(tester.takeException(), isNull);
      await tester.enterText(
        find.byKey(const ValueKey('settings-search')),
        'not-a-setting',
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('没有匹配的设置'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
