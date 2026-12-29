import 'dart:io' show Platform;

import 'package:comicnotes/features/reader/reader_preferences_store.dart';
import 'package:comicnotes/features/settings/app_preferences.dart';
import 'package:comicnotes/features/settings/file_associations.dart';
import 'package:comicnotes/features/settings/native_settings.dart';
import 'package:comicnotes/features/settings/settings_catalog.dart';
import 'package:comicnotes/features/settings/settings_category.dart';
import 'package:comicnotes/features/settings/settings_page.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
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
    () async {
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
      await settings.change('reader.fit', 'width');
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

  testWidgets('iPhone settings open categories and update reading defaults', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(375, 667));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final app = AppPreferencesStore();
    final reader = ReaderPreferencesStore(defaultSplitWide: true);
    addTearDown(app.dispose);
    addTearDown(reader.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: CNTheme.light().copyWith(platform: TargetPlatform.iOS),
        home: Scaffold(
          body: SettingsPage(
            appPreferences: app,
            readerPreferences: reader,
            phone: true,
          ),
        ),
      ),
    );
    final search = find.byKey(const ValueKey('settings-search'));
    expect(find.byType(TabBar), findsNothing);
    expect(search, findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('phone-settings-reading')));
    await tester.pumpAndSettle();
    expect(search, findsNothing);
    final back = find.byKey(const ValueKey('phone-settings-back'));
    expect(
      find.ancestor(of: back, matching: find.byType(CNGlassCapsule)),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('setting-fit')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('适合宽度'));
    await tester.pumpAndSettle();
    expect(reader.defaults.fit, 'width');
    final doublePage = find.byKey(const ValueKey('setting-double-page'));
    final splitWide = find.byKey(const ValueKey('setting-split-wide'));
    expect(tester.widget<Switch>(doublePage).value, isFalse);
    expect(tester.widget<Switch>(splitWide).value, isTrue);
    await tester.ensureVisible(doublePage);
    await tester.tap(doublePage);
    await tester.pumpAndSettle();
    expect(reader.defaults.doublePage, isTrue);
    await tester.tap(back);
    await tester.pumpAndSettle();
    expect(search, findsOneWidget);
    await tester.enterText(search, '页面适应');
    await tester.pumpAndSettle();
    expect(find.text('适合宽度'), findsOneWidget);
    await tester.tap(find.byTooltip('清除设置搜索'));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('phone-settings-reading')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'iPhone settings allow category links and show iPhone Files help',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(375, 667));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final app = AppPreferencesStore();
      final reader = ReaderPreferencesStore();
      addTearDown(app.dispose);
      addTearDown(reader.dispose);
      var accountActions = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: CNTheme.dark().copyWith(platform: TargetPlatform.iOS),
          home: Scaffold(
            body: Builder(
              builder: (context) => SettingsPage(
                appPreferences: app,
                readerPreferences: reader,
                phone: true,
                initialCategory: SettingsCategory.accounts,
                onAccounts: () => accountActions++,
                onFileAssociations: () =>
                    showFileAssociations(context, phone: true),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('网盘账号'));
      expect(accountActions, 1);
      await tester.tap(find.byKey(const ValueKey('phone-settings-back')));
      await tester.pumpAndSettle();
      final search = find.byKey(const ValueKey('settings-search'));
      await tester.enterText(search, 'iPhone');
      await tester.pumpAndSettle();
      await tester.tap(find.text('在 iPhone 上打开漫画'));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byType(CNDialog),
          matching: find.text('在 iPhone 上打开漫画'),
        ),
        findsOneWidget,
      );
      expect(find.textContaining('共享 → 漫笺'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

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
      expect(
        find.textContaining('不改变 Mac 屏幕亮度'),
        Platform.isMacOS ? findsOneWidget : findsNothing,
      );
      expect(
        find.textContaining('不改变设备屏幕亮度'),
        Platform.isMacOS ? findsNothing : findsOneWidget,
      );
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
