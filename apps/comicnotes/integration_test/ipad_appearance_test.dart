import 'dart:io';

import 'package:comicnotes/app/comicnotes_app.dart';
import 'package:comicnotes/features/library/library_sidebar.dart';
import 'package:comicnotes/features/settings/app_preferences.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('iPad settings switch the native material behind working tools', (
    tester,
  ) async {
    expect(Platform.isIOS, isTrue);
    await CNNativeGlass.initialize();
    expect(CNNativeGlass.available, isTrue);
    expect(CNNativeGlass.systemAllowsGlass.value, isTrue);

    final run = Directory.systemTemp.createTempSync('manjian-ipad-appearance.');
    addTearDown(() => run.deleteSync(recursive: true));
    final preferenceFile = File('${run.path}/preferences.json');
    final preferences = AppPreferencesStore(file: preferenceFile);
    addTearDown(preferences.dispose);
    await tester.pumpWidget(
      ComicNotesApp(
        catalog: MemoryLibraryCatalog(),
        appPreferences: preferences,
      ),
    );
    await tester.pumpAndSettle();

    final glass = find.byWidgetPredicate(
      (widget) =>
          widget is UiKitView &&
          widget.viewType == 'comicnotes/ipad-native-glass',
    );
    final search = find.byKey(const ValueKey('library-search-button'));
    final field = find.byKey(const ValueKey('global-search-field'));
    final import = find.byKey(const ValueKey('library-import-menu'));
    final toggle = find.byKey(const ValueKey('setting-liquidGlass'));
    Finder section(String name) => find.descendant(
      of: find.byType(LibrarySidebar),
      matching: find.text(name),
    );

    expect(glass, findsNothing);
    expect(tester.getCenter(search).dx, lessThan(tester.getCenter(import).dx));
    await tester.tap(section('设置'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(toggle);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(preferences.value.liquidGlass, isTrue);
    final reloaded = AppPreferencesStore(file: preferenceFile);
    addTearDown(reloaded.dispose);
    expect(reloaded.value.liquidGlass, isTrue);

    await tester.tap(section('主页'));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('library-page-toolbar')),
        matching: glass,
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: find.byType(LibrarySidebar), matching: glass),
      findsOneWidget,
    );
    await tester.tap(search);
    await tester.pumpAndSettle();
    expect(field, findsOneWidget);
    await tester.enterText(field, '漫笺');
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('清除搜索'));
    await tester.pumpAndSettle();
    await tester.tap(import);
    await tester.pumpAndSettle();
    expect(find.text('导入本地文件…'), findsOneWidget);
    Navigator.of(tester.element(find.text('导入本地文件…'))).pop();
    await tester.pumpAndSettle();

    await tester.tap(section('设置'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(toggle);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    await tester.tap(section('主页'));
    await tester.pumpAndSettle();
    expect(preferences.value.liquidGlass, isFalse);
    expect(glass, findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
