import 'dart:io';

import 'package:comicnotes/app/comicnotes_app.dart';
import 'package:comicnotes/features/automation/agent_settings.dart';
import 'package:comicnotes/features/backup/backup_sheet.dart';
import 'package:comicnotes/features/library/library_screen.dart';
import 'package:comicnotes/features/reader/reader_preferences_store.dart';
import 'package:comicnotes/features/settings/app_preferences.dart';
import 'package:comicnotes/features/settings/settings_page.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'sidebar routes accounts, backups and automation through settings',
    (tester) async {
      _viewport(tester, const Size(1200, 900));
      final directory = Directory.systemTemp.createTempSync('settings-entry-');
      addTearDown(() => directory.deleteSync(recursive: true));
      final documents = Directory('${directory.path}/documents')..createSync();
      final agent = AgentSettings(
        handle: (_, _) async => {},
        flag: File('${directory.path}/agent-enabled'),
        readToken: () async => null,
        saveToken: (_) async {},
      );
      addTearDown(agent.dispose);
      var accountOpens = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: CNTheme.light(),
          home: LibraryScreen(
            catalog: MemoryLibraryCatalog(),
            documentsDirectory: documents.path,
            openDocument: (_) async =>
                throw StateError('Unexpected document open'),
            onAccounts: () => accountOpens++,
            agentSettings: agent,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final sidebarItems = tester.widgetList<CNSidebarItem>(
        find.byType(CNSidebarItem),
      );
      expect(sidebarItems.last.label, '设置');
      expect(
        sidebarItems.map((item) => item.label),
        isNot(contains(anyOf('来源账号', '备份与恢复'))),
      );
      await tester.tap(
        find.byWidgetPredicate(
          (widget) => widget is CNSidebarItem && widget.label == '设置',
        ),
      );
      await tester.pumpAndSettle();

      final accounts = find.widgetWithText(ListTile, '来源账号');
      await tester.ensureVisible(accounts);
      await tester.tap(accounts);
      expect(accountOpens, 1);

      final backup = find.widgetWithText(ListTile, '完整资料库');
      await tester.ensureVisible(backup);
      await tester.tap(backup);
      await tester.pumpAndSettle();
      expect(find.byType(BackupSheet), findsOneWidget);
      await tester.tap(find.widgetWithText(TextButton, '关闭'));
      await tester.pumpAndSettle();
      expect(find.byType(SettingsPage), findsOneWidget);

      final automation = find.text('管理 Agent 接入…');
      await tester.ensureVisible(automation);
      await tester.tap(automation);
      await tester.pumpAndSettle();
      expect(find.text('接入已关闭'), findsOneWidget);
      final copy = find.widgetWithText(FilledButton, '复制 Codex 配置');
      expect(tester.widget<FilledButton>(copy).onPressed, isNull);
      await tester.tap(find.widgetWithText(TextButton, '完成'));
      await tester.pumpAndSettle();
      expect(find.byType(SettingsPage), findsOneWidget);
    },
  );

  testWidgets('data shortcut reveals four ordered groups and their actions', (
    tester,
  ) async {
    _viewport(tester, const Size(620, 440));
    final app = AppPreferencesStore();
    addTearDown(app.dispose);
    final opened = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: CNTheme.light(),
        home: Scaffold(
          body: SettingsPage(
            appPreferences: app,
            readerPreferences: ReaderPreferencesStore(),
            showData: true,
            onNutstoreSync: () => opened.add('sync'),
            onReadingSync: () => opened.add('migration'),
            onAccounts: () => opened.add('accounts'),
            onBangumi: () => opened.add('bangumi'),
            onBaiduUpload: () => opened.add('upload'),
            onBackup: () => opened.add('backup'),
            onNotes: () => opened.add('notes'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final groups = ['跨设备同步', '账号连接', '漫画文件', '备份与恢复'].map(find.text).toList();
    expect(groups.first.hitTestable(), findsOneWidget);
    for (var index = 1; index < groups.length; index++) {
      expect(
        tester.getTopLeft(groups[index - 1]).dy,
        lessThan(tester.getTopLeft(groups[index]).dy),
      );
    }
    const actions = {
      '管理坚果云同步…': 'sync',
      '查看 iCloud 旧记录…': 'migration',
      '管理网盘账号…': 'accounts',
      '管理 Bangumi…': 'bangumi',
      '管理上传…': 'upload',
      '备份与恢复…': 'backup',
      '前往笔记…': 'notes',
    };
    for (final label in actions.keys) {
      final button = find.text(label);
      await tester.ensureVisible(button);
      await tester.pumpAndSettle();
      await tester.tap(button);
      await tester.pumpAndSettle();
    }
    expect(opened, actions.values);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'appearance updates the app immediately while startup selection waits for restart',
    (tester) async {
      _viewport(tester, const Size(1200, 900));
      final app = AppPreferencesStore();
      addTearDown(app.dispose);
      final reader = ReaderPreferencesStore();
      final catalog = MemoryLibraryCatalog();
      await tester.pumpWidget(
        ComicNotesApp(
          catalog: catalog,
          appPreferences: app,
          readerPreferences: reader,
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byWidgetPredicate(
          (widget) => widget is CNSidebarItem && widget.label == '设置',
        ),
      );
      await tester.pumpAndSettle();
      await _choose(tester, 'appearance', '深色');
      expect(
        tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
        ThemeMode.dark,
      );
      expect(
        Theme.of(tester.element(find.byType(SettingsPage))).brightness,
        Brightness.dark,
      );
      await _choose(tester, 'startup', '搜索');
      expect(app.value.startupPage, AppStartupPage.search);
      await _choose(tester, 'community-tag-visibility', '始终隐藏');
      expect(
        app.value.communityTagVisibility,
        CommunityTagVisibility.alwaysHide,
      );
      await _choose(tester, 'series-reading-status-source', 'Bangumi 收藏');
      expect(
        app.value.seriesReadingStatusSource,
        SeriesReadingStatusSource.bangumi,
      );
      expect(find.byType(SettingsPage), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(
        ComicNotesApp(
          catalog: catalog,
          appPreferences: app,
          readerPreferences: reader,
        ),
      );
      await tester.pumpAndSettle();
      final selected = tester
          .widgetList<CNSidebarItem>(find.byType(CNSidebarItem))
          .where((item) => item.selected)
          .single;
      expect(selected.label, '搜索');
      expect(find.byType(SettingsPage), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  for (final dark in [false, true]) {
    testWidgets(
      'settings groups work in a narrow ${dark ? 'dark' : 'light'} page and retain series overrides',
      (tester) async {
        _viewport(tester, const Size(360, 680));
        final app = AppPreferencesStore();
        addTearDown(app.dispose);
        final reader = ReaderPreferencesStore();
        reader.save(
          'custom',
          const ReaderPreferences(direction: 'rightToLeft', doublePage: true),
        );
        await tester.pumpWidget(
          MaterialApp(
            theme: dark ? CNTheme.dark() : CNTheme.light(),
            home: Scaffold(
              body: SettingsPage(
                appPreferences: app,
                readerPreferences: reader,
              ),
            ),
          ),
        );
        await _choose(tester, 'layout', '连续滚动');
        expect(reader.defaults.layout, 'continuous');
        expect(reader.forSeries('custom').layout, 'horizontal');
        expect(reader.forSeries('custom').direction, 'rightToLeft');
        await tester.ensureVisible(
          find.byKey(const ValueKey('setting-double-page')),
        );
        await tester.tap(find.byKey(const ValueKey('setting-double-page')));
        await tester.pumpAndSettle();
        expect(reader.defaults.doublePage, isTrue);
        await tester.ensureVisible(find.text('来源账号'));
        await tester.pumpAndSettle();
        final account = tester.widget<ListTile>(
          find.ancestor(of: find.text('来源账号'), matching: find.byType(ListTile)),
        );
        expect(account.enabled, isFalse);
        expect(account.onTap, isNull);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets(
    'preference write failure reports an error without pretending the selection changed',
    (tester) async {
      _viewport(tester, const Size(900, 650));
      final directory = Directory.systemTemp.createTempSync(
        'settings-failure-',
      );
      addTearDown(() => directory.deleteSync(recursive: true));
      final target = Directory('${directory.path}/blocked')..createSync();
      final app = AppPreferencesStore(file: File(target.path));
      addTearDown(app.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: CNTheme.light(),
          home: Scaffold(
            body: SettingsPage(
              appPreferences: app,
              readerPreferences: ReaderPreferencesStore(),
            ),
          ),
        ),
      );
      await _choose(tester, 'appearance', '深色');
      expect(find.textContaining('设置未能保存'), findsOneWidget);
      expect(app.value.theme, ThemeMode.system);
      expect(find.text('跟随系统'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}

void _viewport(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<void> _choose(WidgetTester tester, String id, String value) async {
  final control = find.byKey(ValueKey('setting-$id'));
  await tester.ensureVisible(control);
  await tester.pumpAndSettle();
  await tester.tap(control);
  await tester.pumpAndSettle();
  await tester.tap(find.text(value).last);
  await tester.pumpAndSettle();
}
