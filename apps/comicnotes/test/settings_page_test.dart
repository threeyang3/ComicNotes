import 'dart:async';
import 'dart:io';

import 'package:comicnotes/app/comicnotes_app.dart';
import 'package:comicnotes/features/automation/agent_settings.dart';
import 'package:comicnotes/features/backup/backup_sheet.dart';
import 'package:comicnotes/features/library/library_screen.dart';
import 'package:comicnotes/features/manjian_cloud/cloud_account.dart';
import 'package:comicnotes/features/reader/reader_preferences_store.dart';
import 'package:comicnotes/features/settings/app_preferences.dart';
import 'package:comicnotes/features/settings/app_shortcuts.dart';
import 'package:comicnotes/features/settings/local_storage_panel.dart';
import 'package:comicnotes/features/settings/local_storage_service.dart';
import 'package:comicnotes/features/settings/settings_category.dart';
import 'package:comicnotes/features/settings/settings_page.dart';
import 'package:comicnotes/features/settings/settings_status.dart';
import 'package:comicnotes/features/sync/icloud_drive_sync.dart';
import 'package:comicnotes/features/sync/epub_study_sync_data.dart';
import 'package:comicnotes/features/sync/personal_data_sync_data.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('Reading settings can turn off local volume continuation', (
    tester,
  ) async {
    _viewport(tester, const Size(900, 780));
    final app = AppPreferencesStore();
    final reader = ReaderPreferencesStore();
    addTearDown(app.dispose);
    addTearDown(reader.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SettingsPage(
            appPreferences: app,
            readerPreferences: reader,
            initialCategory: SettingsCategory.reading,
          ),
        ),
      ),
    );
    final toggle = find.byKey(
      const ValueKey('setting-continueOnLocalVolumeEndTurn'),
    );
    await tester.ensureVisible(toggle);
    expect(tester.widget<Switch>(toggle).value, isTrue);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(app.value.continueOnLocalVolumeEndTurn, isFalse);
    expect(tester.widget<Switch>(toggle).value, isFalse);
  });

  testWidgets('settings records and uses a replacement search shortcut', (
    tester,
  ) async {
    _viewport(tester, const Size(1120, 780));
    final app = AppPreferencesStore();
    addTearDown(app.dispose);
    await tester.pumpWidget(
      ComicNotesApp(catalog: MemoryLibraryCatalog(), appPreferences: app),
    );
    await tester.pumpAndSettle();

    Future<void> command(LogicalKeyboardKey key) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyEvent(key);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pumpAndSettle();
    }

    await command(LogicalKeyboardKey.comma);
    await tester.tap(find.text('快捷键').last);
    await tester.pumpAndSettle();
    final searchShortcut = find.byKey(
      const ValueKey('setting-shortcut.search'),
    );
    expect(
      tester.getSemantics(searchShortcut).label,
      contains(AppShortcut.search.label),
    );
    await tester.tap(searchShortcut);
    await tester.pumpAndSettle();
    await command(LogicalKeyboardKey.keyK);
    await tester.tap(find.widgetWithText(FilledButton, '保存'));
    await tester.pumpAndSettle();
    expect(app.value.shortcuts[AppShortcut.search], 'meta+k');
    await command(LogicalKeyboardKey.keyF);
    expect(find.byType(SettingsPage), findsOneWidget);
    await command(LogicalKeyboardKey.keyK);
    expect(find.byKey(const ValueKey('global-search-field')), findsWidgets);
    expect(find.byType(SettingsPage), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('native data and file actions attach their sheets to Settings', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    try {
      _viewport(tester, const Size(1120, 780));
      const settings = MethodChannel('comicnotes/settings');
      const panel = MethodChannel('comicnotes/panel');
      const codec = StandardMethodCodec();
      final messenger = tester.binding.defaultBinaryMessenger;
      final calls = <MethodCall>[];
      final sync = _ICloudPanelModel();
      final account = _ManjianAccount();
      final preferences = AppPreferencesStore();
      final directory = Directory.systemTemp.createTempSync(
        'settings-ownership-',
      );
      addTearDown(() => directory.deleteSync(recursive: true));
      final agent = AgentSettings(
        handle: (_, _) async => const {},
        flag: File('${directory.path}/agent-enabled'),
        readToken: () async => null,
        saveToken: (_) async {},
      );
      addTearDown(sync.dispose);
      addTearDown(preferences.dispose);
      messenger.setMockMethodCallHandler(settings, (call) async {
        calls.add(call);
        return call.method == 'show' ? true : null;
      });
      messenger.setMockMethodCallHandler(panel, (call) async {
        calls.add(call);
        return null;
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(settings, null);
        messenger.setMockMethodCallHandler(panel, null);
      });
      await tester.pumpWidget(
        ComicNotesApp(
          catalog: MemoryLibraryCatalog(),
          appPreferences: preferences,
          documentsDirectory: '${directory.path}/documents',
          localStorage: _StoragePanelFixture(preferences),
          icloudDriveSync: sync,
          manjianAccount: account,
          agentSettings: agent,
        ),
      );
      await tester.pumpAndSettle();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.comma);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pumpAndSettle();
      final snapshot =
          calls.singleWhere((call) => call.method == 'show').arguments as Map;
      final actions = snapshot['actions'] as Map;
      expect((snapshot['actions'] as Map).containsKey('readingSync'), isFalse);

      for (final (id, title) in [
        ('manjianAccount', '漫笺账号'),
        ('icloudDriveSync', 'iCloud Drive 同步'),
        ('localStorage', '本机存储'),
        ('backup', '备份与恢复'),
        ('fileAssociations', '漫画文件的默认打开方式'),
        ('agentSettings', 'Agent 接入'),
      ]) {
        expect(actions[id], isTrue);
        final reply = Completer<Object?>();
        // ignore: deprecated_member_use
        unawaited(
          messenger.handlePlatformMessage(
            settings.name,
            codec.encodeMethodCall(MethodCall('action', {'id': id})),
            (bytes) => reply.complete(codec.decodeEnvelope(bytes!)),
          ),
        );
        await tester.pumpAndSettle();
        expect(await reply.future, isNull);
        final sheet = calls.lastWhere((call) => call.method == 'show');
        expect(sheet.arguments, containsPair('title', title));
        expect(sheet.arguments, containsPair('parentSettings', true));
      }
      await tester.pumpWidget(const SizedBox.shrink());
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('storage settings can set and remove the automatic cache cap', (
    tester,
  ) async {
    _viewport(tester, const Size(820, 740));
    final preferences = AppPreferencesStore();
    final reader = ReaderPreferencesStore();
    addTearDown(preferences.dispose);
    addTearDown(reader.dispose);
    final storage = _StoragePanelFixture(preferences);
    await tester.pumpWidget(
      MaterialApp(
        theme: CNTheme.light().copyWith(platform: TargetPlatform.macOS),
        home: Scaffold(
          body: Builder(
            builder: (context) => SettingsPage(
              appPreferences: preferences,
              readerPreferences: reader,
              initialCategory: SettingsCategory.data,
              onLocalStorage: () => showLocalStoragePanel(context, storage),
            ),
          ),
        ),
      ),
    );

    final manageStorage = find.text('管理存储…');
    await tester.ensureVisible(manageStorage);
    await tester.tap(manageStorage);
    await tester.pumpAndSettle();
    final limit = find.byKey(const ValueKey('automatic-cache-limit'));
    expect(find.text('不限总量'), findsOneWidget);
    await tester.tap(limit);
    await tester.pumpAndSettle();
    await tester.tap(find.text('2 GiB'));
    await tester.pumpAndSettle();
    expect(preferences.value.automaticCacheLimitMiB, 2048);
    expect(find.text('2 GiB'), findsOneWidget);
    await tester.tap(limit);
    await tester.pumpAndSettle();
    await tester.tap(find.text('不限总量'));
    await tester.pumpAndSettle();
    expect(preferences.value.automaticCacheLimitMiB, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Liquid Glass setting is available on supported Macs and iPads', (
    tester,
  ) async {
    final previousCapability = CNNativeGlass.available;
    addTearDown(() => CNNativeGlass.available = previousCapability);
    _viewport(tester, const Size(720, 660));
    final app = AppPreferencesStore();
    final reader = ReaderPreferencesStore();
    addTearDown(app.dispose);
    addTearDown(reader.dispose);
    Widget settingsFor(TargetPlatform platform) => MaterialApp(
      key: ValueKey(platform),
      theme: CNTheme.light().copyWith(platform: platform),
      home: Scaffold(
        body: SettingsPage(appPreferences: app, readerPreferences: reader),
      ),
    );
    final toggle = find.byKey(const ValueKey('setting-liquidGlass'));
    final background = find.byKey(
      const ValueKey('setting-liquidGlassBackground'),
    );
    CNNativeGlass.available = false;
    await tester.pumpWidget(settingsFor(TargetPlatform.macOS));
    expect(toggle, findsNothing);
    expect(background, findsNothing);
    await tester.pumpWidget(settingsFor(TargetPlatform.iOS));
    expect(toggle, findsNothing);
    expect(background, findsNothing);
    CNNativeGlass.available = true;
    await tester.pumpWidget(settingsFor(TargetPlatform.macOS));
    expect(toggle, findsOneWidget);
    expect(background, findsOneWidget);
    expect(find.text('液态玻璃背景'), findsOneWidget);
    expect(tester.widget<Switch>(background).value, isFalse);
    await tester.ensureVisible(background);
    await tester.pumpAndSettle();
    await tester.tap(background);
    await tester.pumpAndSettle();
    expect(app.value.liquidGlassBackground, isTrue);
    expect(app.value.liquidGlass, isFalse);
    await tester.pumpWidget(settingsFor(TargetPlatform.iOS));
    await tester.pumpAndSettle();
    expect(background, findsNothing);
    await tester.ensureVisible(toggle);
    await tester.pumpAndSettle();
    expect(find.text('液态玻璃'), findsOneWidget);
    expect(tester.widget<Switch>(toggle).value, isFalse);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(tester.widget<Switch>(toggle).value, isTrue);
    expect(app.value.liquidGlass, isTrue);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(app.value.liquidGlass, isFalse);
  });

  testWidgets('narrow settings show live summaries without opening a panel', (
    tester,
  ) async {
    _viewport(tester, const Size(380, 620));
    final app = AppPreferencesStore();
    final connected = ValueNotifier(false);
    addTearDown(app.dispose);
    addTearDown(connected.dispose);
    var opened = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: CNTheme.dark(),
        home: Scaffold(
          body: SettingsPage(
            appPreferences: app,
            readerPreferences: ReaderPreferencesStore(),
            initialCategory: SettingsCategory.accounts,
            onAccounts: () => opened++,
            onBangumi: () {},
            onNutstoreSync: () {},
            statusChanges: connected,
            readStatuses: () => {
              'accounts': [
                SettingsStatus(
                  label: '百度网盘',
                  providerId: 'baidu',
                  text: connected.value ? '已连接' : '正在恢复',
                  tone: connected.value
                      ? SettingsStatusTone.good
                      : SettingsStatusTone.busy,
                  accountNames: const ['Reader One', 'Reader Two'],
                ),
                const SettingsStatus(
                  label: '坚果云',
                  providerId: 'nutstore',
                  text: '连接需处理',
                  tone: SettingsStatusTone.caution,
                  accountNames: ['long-account-for-library@example.test'],
                ),
                const SettingsStatus(
                  label: '夸克网盘',
                  providerId: 'quark',
                  text: '连接需处理',
                  tone: SettingsStatusTone.caution,
                ),
              ],
              'bangumi': const [
                SettingsStatus(
                  text: '未连接',
                  tone: SettingsStatusTone.neutral,
                  accountNames: ['@bangumi-reader'],
                ),
              ],
              'nutstoreSync': const [
                SettingsStatus(
                  label: '已启用',
                  text: '等待连接',
                  tone: SettingsStatusTone.caution,
                  details: ['上次成功：2026-11-08 09:41'],
                ),
              ],
            },
          ),
        ),
      ),
    );
    expect(find.text('正在恢复').hitTestable(), findsOneWidget);
    expect(find.text('夸克网盘').hitTestable(), findsOneWidget);
    final names = find.text('Reader One\nReader Two');
    final cloudName = find.text('百度网盘');
    final bangumi = find.text('@bangumi-reader');
    expect(names.hitTestable(), findsOneWidget);
    expect(
      find.text('long-account-for-library@example.test').hitTestable(),
      findsOneWidget,
    );
    await tester.ensureVisible(bangumi);
    expect(find.text('未连接').hitTestable(), findsOneWidget);
    expect(bangumi.hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
    tester.view.physicalSize = const Size(1000, 620);
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(names).dx,
      greaterThan(tester.getTopRight(cloudName).dx),
    );
    expect(
      tester.getTopLeft(bangumi).dx,
      greaterThan(tester.getTopRight(find.text('Bangumi 账号')).dx),
    );
    connected.value = true;
    await tester.pump();
    expect(find.text('正在恢复'), findsNothing);
    expect(find.text('已连接').hitTestable(), findsOneWidget);
    expect(opened, 0);
    await tester.tap(find.widgetWithText(ListTile, '网盘账号'));
    expect(opened, 1);
    await _tab(tester, '数据');
    expect(find.text('已启用').hitTestable(), findsOneWidget);
    expect(find.text('等待连接').hitTestable(), findsOneWidget);
    expect(find.text('上次成功：2026-11-08 09:41').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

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
        isNot(contains(anyOf('网盘账号', '备份与恢复'))),
      );
      await tester.tap(
        find.byWidgetPredicate(
          (widget) => widget is CNSidebarItem && widget.label == '设置',
        ),
      );
      await tester.pumpAndSettle();

      await _tab(tester, '账号');
      final accounts = find.widgetWithText(ListTile, '网盘账号');
      await tester.ensureVisible(accounts);
      await tester.tap(accounts);
      expect(accountOpens, 1);

      await _tab(tester, '数据');
      expect(find.text('漫笺账号'), findsNothing);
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

  testWidgets(
    'account status updates without exposing credentials or service errors',
    (tester) async {
      _viewport(tester, const Size(1200, 900));
      final account = _ManjianAccount();
      await tester.pumpWidget(
        ComicNotesApp(catalog: MemoryLibraryCatalog(), manjianAccount: account),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(CNSidebarItem, '设置'));
      await tester.pumpAndSettle();
      await _tab(tester, '数据');
      expect(find.text('漫笺账号'), findsOneWidget);
      expect(find.text('未登录'), findsOneWidget);
      expect(find.textContaining('不上传书名'), findsOneWidget);
      account.update();
      await tester.pumpAndSettle();
      expect(find.text('已登录'), findsOneWidget);
      expect(find.text('手动同步'), findsOneWidget);
      expect(find.text(account.username), findsNothing);
      account.update(auto: true);
      await tester.pumpAndSettle();
      expect(find.text('自动同步'), findsOneWidget);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      expect(account.paused, isTrue);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      expect(account.paused, isFalse);
      account.update(error: 'private-diagnostic');
      await tester.pumpAndSettle();
      expect(find.text('同步需查看'), findsOneWidget);
      expect(find.textContaining('private-diagnostic'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(account.closed, isTrue);
    },
  );

  testWidgets(
    'data shortcut opens data tools and keeps accounts in their tab',
    (tester) async {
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
              initialCategory: SettingsCategory.data,
              onManjianAccount: () => opened.add('manjian'),
              onNutstoreSync: () => opened.add('sync'),
              onNutstoreSyncNow: () => opened.add('syncNow'),
              onICloudDriveSync: () => opened.add('icloud'),
              onAccounts: () => opened.add('accounts'),
              onBangumi: () => opened.add('bangumi'),
              onBaiduUpload: () => opened.add('upload'),
              onLocalStorage: () => opened.add('storage'),
              onBackup: () => opened.add('backup'),
              onNotes: () => opened.add('notes'),
              onAgentSettings: () => opened.add('agent'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final groups = ['同步与迁移', '文件与存储', '备份与恢复', '自动化'].map(find.text).toList();
      expect(groups.first.hitTestable(), findsOneWidget);
      expect(find.text('iCloud 旧版同步'), findsNothing);
      expect(find.text('管理网盘账号'), findsNothing);
      expect(
        tester.getTopLeft(find.text('漫笺账号')).dy,
        lessThan(tester.getTopLeft(find.text('iCloud Drive 同步')).dy),
      );
      for (var index = 1; index < groups.length; index++) {
        expect(
          tester.getTopLeft(groups[index - 1]).dy,
          lessThan(tester.getTopLeft(groups[index]).dy),
        );
      }
      const dataActions = {
        '管理漫笺账号…': 'manjian',
        '管理坚果云同步…': 'sync',
        '立刻同步': 'syncNow',
        '管理 iCloud Drive 同步…': 'icloud',
        '管理上传…': 'upload',
        '管理存储…': 'storage',
        '备份与恢复…': 'backup',
        '前往笔记…': 'notes',
        '管理 Agent 接入…': 'agent',
      };
      for (final label in dataActions.keys) {
        final button = find.text(label);
        await tester.ensureVisible(button);
        await tester.pumpAndSettle();
        await tester.tap(button);
        await tester.pumpAndSettle();
      }
      await _tab(tester, '账号');
      expect(find.text('同步与迁移'), findsNothing);
      await tester.tap(find.text('管理网盘账号'));
      await tester.tap(find.text('管理 Bangumi'));
      expect(opened, [...dataActions.values, 'accounts', 'bangumi']);
      expect(tester.takeException(), isNull);
    },
  );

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
      await _choose(tester, 'startup', '上次阅读');
      expect(app.value.startupPage, AppStartupPage.lastRead);
      expect(find.byType(SettingsPage), findsOneWidget);
      await _choose(tester, 'startup', '搜索');
      expect(app.value.startupPage, AppStartupPage.search);
      await _choose(tester, 'community-tag-visibility', '始终隐藏');
      expect(
        app.value.communityTagVisibility,
        CommunityTagVisibility.alwaysHide,
      );
      await _choose(tester, 'community-tag-limit', '15 个');
      expect(app.value.communityTagLimit, CommunityTagLimit.fifteen);
      await _choose(tester, 'series-reading-status-source', 'Bangumi 收藏');
      expect(
        app.value.seriesReadingStatusSource,
        SeriesReadingStatusSource.bangumi,
      );
      final coverStatus = find.byKey(
        const ValueKey('setting-cover-publication-status'),
      );
      await tester.ensureVisible(coverStatus);
      await tester.tap(coverStatus);
      await tester.pumpAndSettle();
      expect(app.value.showPublicationStatusOnCovers, isFalse);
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
      expect(selected.label, '主页');
      final search = tester.widget<TextField>(
        find.byKey(const ValueKey('global-search-field')),
      );
      expect(search.focusNode!.hasFocus, isTrue);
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
        app.setSeriesVolumesPerPage(20);
        await tester.pumpAndSettle();
        final pageSize = find.byKey(const ValueKey('setting-series-page-size'));
        await tester.ensureVisible(pageSize);
        expect(
          find.descendant(of: pageSize, matching: find.text('20 卷')),
          findsOneWidget,
        );
        await _choose(tester, 'library-cover-width', '大');
        await _choose(tester, 'homeLayout', '续读优先');
        await _choose(tester, 'series-volume-layout', '单列卡片');
        await _choose(tester, 'series-resource-overview-position', '隐藏');
        expect(app.value.libraryCoverWidth, 200);
        expect(app.value.homeLayout, HomeLayout.readingFocus);
        expect(app.value.seriesVolumeLayout, SeriesVolumeLayout.comfortable);
        expect(
          app.value.seriesResourceOverviewPosition,
          SeriesInfoPosition.hidden,
        );
        await _tab(tester, '阅读');
        reader.setDefaults(const ReaderPreferences(turnEffect: 'curl'));
        await tester.pumpAndSettle();
        final effect = find.byKey(const ValueKey('setting-turn-effect'));
        expect(
          find.descendant(of: effect, matching: find.text('仿真翻页')),
          findsOneWidget,
        );
        await _choose(tester, 'turn-effect', '滑动');
        expect(reader.defaults.turnEffect, 'slide');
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
        await _tab(tester, '账号');
        final account = tester.widget<ListTile>(
          find.widgetWithText(ListTile, '网盘账号'),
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
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('setting-appearance')),
          matching: find.text('跟随系统'),
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}

class _StoragePanelFixture extends LocalStorageService {
  _StoragePanelFixture(AppPreferencesStore preferences)
    : super(
        supportDirectory: Directory.systemTemp,
        activities: const {},
        readCacheLimitMiB: () => preferences.value.automaticCacheLimitMiB,
        writeCacheLimitMiB: preferences.setAutomaticCacheLimitMiB,
      );

  @override
  Future<LocalStorageUsage> measure() async => LocalStorageUsage(
    installationBytes: null,
    libraryBytes: 0,
    importedBytes: 0,
    offlineBytes: 0,
    notesBytes: 0,
    cacheBytes: const {},
    incomplete: false,
  );
}

void _viewport(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<void> _tab(WidgetTester tester, String title) async {
  await tester.tap(find.text(title));
  await tester.pumpAndSettle();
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

class _ManjianAccount extends ChangeNotifier implements CloudAccount {
  bool closed = false;
  bool paused = false;
  @override
  Future<void> loadOptions() async {}
  @override
  bool get emailEnabled => false;
  @override
  bool get inviteRequired => true;
  @override
  bool get canRetryRestore => false;
  @override
  bool signedIn = false;
  @override
  bool autoSync = false;
  @override
  String? error;
  @override
  bool get busy => false;
  @override
  String get username => 'fixture-owner';
  @override
  DateTime? get lastSync => null;
  @override
  int get revision => 0;

  void update({bool auto = false, String? error}) {
    signedIn = true;
    autoSync = auto;
    this.error = error;
    notifyListeners();
  }

  @override
  void setPollingPaused(bool paused) => this.paused = paused;

  @override
  void dispose() {
    closed = true;
    super.dispose();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _ICloudPanelModel extends ChangeNotifier
    implements ICloudDriveSyncController {
  @override
  EpubStudySyncData? get readingData => null;
  @override
  PersonalDataSyncData? get personalData => null;
  @override
  int get libraryRevision => 0;
  @override
  int get notesRevision => 0;
  @override
  bool get syncing => false;
  @override
  bool get busy => false;
  @override
  bool get enabled => false;
  @override
  bool get blockedByNutstore => false;
  @override
  bool get canChooseFolder => true;
  @override
  String? get folderName => null;
  @override
  String? get message => null;
  @override
  DateTime? get lastSuccessfulSyncAt => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
