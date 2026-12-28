import 'dart:async';
import 'dart:io';

import 'package:comicnotes/features/reader/reader_preferences_store.dart';
import 'package:comicnotes/features/settings/app_preferences.dart';
import 'package:comicnotes/features/settings/app_shortcuts.dart';
import 'package:comicnotes/features/settings/native_settings.dart';
import 'package:comicnotes/features/settings/settings_category.dart';
import 'package:comicnotes/features/settings/settings_status.dart';
import 'package:comicnotes_design/comicnotes_design.dart'
    show CNNativeGlass, CNSkin;
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('comicnotes/settings');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late List<MethodCall> calls;
  late Directory directory;
  late AppPreferencesStore app;
  late ReaderPreferencesStore reader;
  NativeSettingsController? controller;

  setUp(() {
    calls = [];
    directory = Directory.systemTemp.createTempSync('manjian-native-settings-');
    app = AppPreferencesStore(file: File('${directory.path}/app.json'));
    reader = ReaderPreferencesStore(
      file: File('${directory.path}/reader.json'),
    );
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return call.method == 'show' ? true : null;
    });
  });
  tearDown(() async {
    controller?.dispose();
    controller = null;
    await Future<void>.delayed(Duration.zero);
    app.dispose();
    reader.dispose();
    messenger.setMockMethodCallHandler(channel, null);
    directory.deleteSync(recursive: true);
  });

  Future<Object?> native(String method, [Object? args]) async {
    final result = Completer<Object?>();
    // ignore: deprecated_member_use
    messenger.handlePlatformMessage(
      'comicnotes/settings',
      const StandardMethodCodec().encodeMethodCall(MethodCall(method, args)),
      (bytes) {
        if (bytes == null) {
          result.completeError(MissingPluginException());
          return;
        }
        try {
          result.complete(const StandardMethodCodec().decodeEnvelope(bytes));
        } catch (error, stack) {
          result.completeError(error, stack);
        }
      },
    );
    return result.future;
  }

  Future<Map<dynamic, dynamic>> change(String key, Object value) async =>
      (await native('change', {'key': key, 'value': value})) as Map;

  test(
    'native settings keep the library sections independently visible',
    () async {
      controller = NativeSettingsController(
        appPreferences: app,
        readerPreferences: reader,
      );
      await controller!.show(category: SettingsCategory.general);
      final first = calls.single.arguments as Map;
      expect(first['showArtbookSection'], isTrue);
      expect(first['showLightNovelSection'], isTrue);

      final albumHidden = await change('showArtbookSection', false);
      expect(albumHidden['showArtbookSection'], isFalse);
      expect(albumHidden['showLightNovelSection'], isTrue);
      final novelHidden = await change('showLightNovelSection', false);
      expect(novelHidden['showArtbookSection'], isFalse);
      expect(novelHidden['showLightNovelSection'], isFalse);
    },
  );

  test(
    'native shortcut changes validate, persist and restore defaults',
    () async {
      controller = NativeSettingsController(
        appPreferences: app,
        readerPreferences: reader,
      );
      await controller!.show(category: SettingsCategory.shortcuts);
      final first = calls.single.arguments as Map;
      expect(first['initialCategory'], 'shortcuts');
      expect(first['shortcut.search'], '⇧⌘F');
      expect(first['shortcut.nextPage'], contains('Page Down'));

      final changed = await change('shortcut.nextPage', 'shift+j');
      expect(changed['shortcut.nextPage'], '⇧J');
      await expectLater(
        change('shortcut.previousPage', 'shift+j'),
        throwsA(
          isA<PlatformException>().having(
            (e) => e.code,
            'code',
            'invalid_setting',
          ),
        ),
      );
      final disabled = await change('shortcut.search', 'disabled');
      expect(disabled['shortcut.search'], '未设定');
      final loaded = AppPreferencesStore(
        file: File('${directory.path}/app.json'),
      );
      addTearDown(loaded.dispose);
      expect(loaded.value.shortcuts, {
        AppShortcut.nextPage: 'shift+j',
        AppShortcut.search: 'disabled',
      });
      final menu = AppShortcut.nativeMenu(loaded.value.shortcuts);
      expect(menu['search'], containsPair('key', ''));
      expect(menu['settings'], containsPair('key', ','));
      final restored = await change('shortcut.nextPage', 'default');
      expect(restored['shortcut.nextPage'], contains('Page Down'));
    },
  );

  test('native snapshot and action dispatch expose service settings', () async {
    final opened = <String>[];
    controller = NativeSettingsController(
      appPreferences: app,
      readerPreferences: reader,
      onDeepLSettings: () => opened.add('deeplSettings'),
      onAiTranslationSettings: () => opened.add('aiTranslationSettings'),
      onOpdsConnections: () => opened.add('opdsConnections'),
      onThirdPartyLicenses: () => opened.add('thirdPartyLicenses'),
    );
    expect(await controller!.show(), isTrue);
    final snapshot = calls.single.arguments as Map;
    final sections = (snapshot['sections'] as List).cast<Map>();
    for (final (id, category, search) in [
      ('deeplSettings', 'reading', 'DeepL'),
      ('aiTranslationSettings', 'reading', 'DeepSeek'),
      ('opdsConnections', 'accounts', 'OPDS'),
      ('thirdPartyLicenses', 'general', '第三方许可'),
    ]) {
      expect(snapshot['actions'], containsPair(id, true));
      final items = sections
          .where((section) => section['category'] == category)
          .expand((section) => (section['items'] as List).cast<Map>());
      final item = items.singleWhere((item) => item['id'] == id);
      expect(item['opensLibraryDialog'], isTrue);
      expect('${item['title']} ${item['detail']}', contains(search));
      await native('action', {'id': id});
    }
    expect(opened, [
      'deeplSettings',
      'aiTranslationSettings',
      'opdsConnections',
      'thirdPartyLicenses',
    ]);
  });

  test('native presentation and reopen use current saved snapshots', () async {
    controller = NativeSettingsController(
      appPreferences: app,
      readerPreferences: reader,
      onNotes: () {},
    );
    expect(await controller!.show(), isTrue);
    final first = calls.single.arguments as Map;
    expect(first['appearance'], 'system');
    expect(first['skin'], 'classic');
    expect(first['liquidGlass'], isFalse);
    expect(first['volumeReadingStyle'], 'buttons');
    expect(first['startupPage'], 'home');
    expect(first['communityTagVisibility'], 'automatic');
    expect(first['communityTagLimit'], 'five');
    expect(first['seriesReadingStatusSource'], 'local');
    expect(first['showPublicationStatusOnCovers'], isTrue);
    expect(first['libraryCoverWidth'], 160);
    expect(first['homeLayout'], 'coverShelves');
    expect(first['seriesDetailStyle'], 'classic');
    expect(first['seriesVolumesPerPage'], 10);
    expect(first['seriesVolumeLayout'], 'adaptive');
    final seriesSettings = (first['sections'] as List).cast<Map>().singleWhere(
      (section) => section['id'] == 'series',
    );
    final volumeLayout = (seriesSettings['items'] as List)
        .cast<Map>()
        .singleWhere((item) => item['id'] == 'seriesVolumeLayout');
    final adaptiveOption = (volumeLayout['options'] as List)
        .cast<Map>()
        .singleWhere((option) => option['value'] == 'adaptive');
    expect(adaptiveOption['label'], '自适应卡片');
    expect(first['seriesDescriptionPosition'], 'aboveVolumes');
    expect(first['seriesResourceOverviewPosition'], 'aboveVolumes');
    expect((first['reader'] as Map)['fit'], 'page');
    expect((first['reader'] as Map)['direction'], 'document');
    expect(first['actions'], {
      'accounts': false,
      'bangumi': false,
      'backup': false,
      'notes': true,
      'nutstoreSyncNow': false,
      'appVersion': true,
      'appUpdate': true,
    });
    await change('appearance', 'dark');
    await change('startupPage', 'lastRead');
    await change('communityTagVisibility', 'alwaysHide');
    await change('communityTagLimit', 'all');
    await change('seriesReadingStatusSource', 'bangumi');
    await change('showPublicationStatusOnCovers', false);
    expect(await controller!.show(), isTrue);
    expect((calls.last.arguments as Map)['appearance'], 'dark');
    expect((calls.last.arguments as Map)['startupPage'], 'lastRead');
    final snapshot = await native('getSnapshot') as Map;
    expect(snapshot['appearance'], 'dark');
    expect(snapshot['startupPage'], 'lastRead');
    expect(snapshot['communityTagVisibility'], 'alwaysHide');
    expect(snapshot['communityTagLimit'], 'all');
    expect(snapshot['seriesReadingStatusSource'], 'bangumi');
    expect(snapshot['showPublicationStatusOnCovers'], isFalse);
    final reopened = AppPreferencesStore(file: app.file);
    addTearDown(reopened.dispose);
    expect(reopened.value.startupPage, AppStartupPage.lastRead);
    expect(reopened.value.communityTagLimit, CommunityTagLimit.all);
    expect(reopened.value.showPublicationStatusOnCovers, isFalse);
    expect(
      reopened.value.seriesReadingStatusSource,
      SeriesReadingStatusSource.bangumi,
    );
  });

  test(
    'native reading settings expose and persist annotation display modes',
    () async {
      controller = NativeSettingsController(
        appPreferences: app,
        readerPreferences: reader,
      );
      await controller!.show(category: SettingsCategory.reading);
      final snapshot = calls.single.arguments as Map;
      expect((snapshot['reader'] as Map)['annotationDisplay'], 'filled');
      final item = (snapshot['sections'] as List)
          .expand((section) => section['items'] as List)
          .singleWhere((item) => item['id'] == 'reader.annotationDisplay');
      expect(item['title'], '笔记标注显示');
      expect(item['options'], [
        {'value': 'hidden', 'label': '隐藏'},
        {'value': 'outline', 'label': '仅边框'},
        {'value': 'filled', 'label': '半透明填色'},
      ]);

      final changed = await change('reader.annotationDisplay', 'hidden');
      expect((changed['reader'] as Map)['annotationDisplay'], 'hidden');
      final restored = ReaderPreferencesStore(file: reader.file);
      addTearDown(restored.dispose);
      expect(
        restored.defaults.annotationDisplay,
        ReaderAnnotationDisplay.hidden,
      );
    },
  );

  test(
    'native toggle is capability gated and returns its persisted value',
    () async {
      final originalCapability = CNNativeGlass.available;
      addTearDown(() => CNNativeGlass.available = originalCapability);
      CNNativeGlass.available = false;
      controller = NativeSettingsController(
        appPreferences: app,
        readerPreferences: reader,
      );
      List<Object?> ids(Map<dynamic, dynamic> snapshot) =>
          (snapshot['sections'] as List)
              .expand((section) => section['items'] as List)
              .map((item) => item['id'] as Object?)
              .toList();
      expect(await controller!.show(), isTrue);
      const glassSettings = ['liquidGlass', 'liquidGlassBackground'];
      for (final key in glassSettings) {
        expect(ids(calls.last.arguments as Map), isNot(contains(key)));
        await expectLater(
          change(key, true),
          throwsA(
            isA<PlatformException>().having(
              (error) => error.code,
              'code',
              'invalid_setting',
            ),
          ),
        );
      }
      CNNativeGlass.available = true;
      expect(await controller!.show(), isTrue);
      expect(ids(calls.last.arguments as Map), containsAll(glassSettings));
      final background = await change('liquidGlassBackground', true);
      expect(background['liquidGlassBackground'], isTrue);
      expect(background['liquidGlass'], isFalse);
      final enabled = await change('liquidGlass', true);
      expect(enabled['liquidGlass'], isTrue);
      expect(enabled['liquidGlassBackground'], isTrue);
      final restored = AppPreferencesStore(file: app.file);
      addTearDown(restored.dispose);
      expect(restored.value.liquidGlass, isTrue);
      expect(restored.value.liquidGlassBackground, isTrue);
      final disabled = await change('liquidGlass', false);
      expect(disabled['liquidGlass'], isFalse);
      expect(disabled['liquidGlassBackground'], isTrue);
    },
  );

  test('native library display choices survive reopening', () async {
    controller = NativeSettingsController(
      appPreferences: app,
      readerPreferences: reader,
    );
    // AppKit numeric popups retain numeric representedObject values, while
    // named layout/placement options use their shared serialized enum names.
    await change('libraryCoverWidth', 240);
    await change('homeLayout', 'compactList');
    await change('homeCoverWidth', 128);
    await change('showHomeComicTitles', false);
    await change('sidebarIconsOnly', true);
    await change('readerControlsAutoHideSeconds', '5');
    await change('homeProgressStyle', 'percentage');
    await change('seriesVolumeCountMode', 'largestEdition');
    await change('seriesDetailStyle', 'cinematic');
    await change('seriesVolumesPerPage', 50);
    await change('seriesVolumeLayout', 'galleryLarge');
    await change('skin', 'lagoon');
    await change('volumeReadingStyle', 'tinted');
    app.setShelfIcon('mystery', ShelfGlyph.moon);
    app.setShelfIcon('finished', ShelfGlyph.star);
    app.setShelfIcon('finished', ShelfGlyph.list);
    app.setVisibleLibraryColumns(singleBooks: true, columns: {'title'});
    await change('seriesDescriptionPosition', 'belowVolumes');
    final saved = await change('seriesResourceOverviewPosition', 'hidden');
    expect(saved['libraryCoverWidth'], 240);
    expect(saved['homeLayout'], 'compactList');
    expect(saved['homeCoverWidth'], 128);
    expect(saved['showHomeComicTitles'], isFalse);
    expect(saved['sidebarIconsOnly'], isTrue);
    expect(saved['readerControlsAutoHideSeconds'], 5);
    expect(saved['homeProgressStyle'], 'percentage');
    expect(saved['seriesVolumeCountMode'], 'largestEdition');
    expect(saved['seriesDetailStyle'], 'cinematic');
    expect(saved['seriesVolumesPerPage'], 50);
    expect(saved['seriesVolumeLayout'], 'galleryLarge');
    expect(saved['skin'], 'lagoon');
    final options =
        (saved['sections'] as List)
                .expand((section) => section['items'] as List)
                .singleWhere((item) => item['id'] == 'skin')['options']
            as List;
    final lagoon = options.singleWhere((item) => item['value'] == 'lagoon');
    expect(lagoon['label'], '青瓷');
    expect(lagoon['lightCanvas'], 'eef7f6');
    expect(lagoon['darkCanvas'], '122124');
    final librarySection = (saved['sections'] as List).singleWhere(
      (section) => section['id'] == 'library',
    );
    final homeLayout = (librarySection['items'] as List).singleWhere(
      (item) => item['id'] == 'homeLayout',
    );
    expect(homeLayout['title'], '主页布局');
    expect(homeLayout['options'], [
      {'value': 'coverShelves', 'label': '封面书架'},
      {'value': 'readingFocus', 'label': '续读优先'},
      {'value': 'compactList', 'label': '紧凑列表'},
    ]);
    final seriesSection = (saved['sections'] as List).singleWhere(
      (section) => section['id'] == 'series',
    );
    final detailStyle = (seriesSection['items'] as List).singleWhere(
      (item) => item['id'] == 'seriesDetailStyle',
    );
    expect(detailStyle['title'], '详情样式');
    expect(detailStyle['options'], [
      {'value': 'classic', 'label': '经典详情'},
      {'value': 'cinematic', 'label': '沉浸详情'},
    ]);
    expect(saved['volumeReadingStyle'], 'tinted');
    expect(saved['seriesDescriptionPosition'], 'belowVolumes');
    expect(saved['seriesResourceOverviewPosition'], 'hidden');
    final restored = AppPreferencesStore(file: app.file);
    addTearDown(restored.dispose);
    expect(restored.value.libraryCoverWidth, 240);
    expect(restored.value.homeLayout, HomeLayout.compactList);
    expect(restored.value.homeCoverWidth, 128);
    expect(restored.value.showHomeComicTitles, isFalse);
    expect(restored.value.sidebarIconsOnly, isTrue);
    expect(restored.value.readerControlsAutoHideSeconds, 5);
    expect(restored.value.homeProgressStyle, HomeProgressStyle.percentage);
    expect(
      restored.value.seriesVolumeCountMode,
      SeriesVolumeCountMode.largestEdition,
    );
    expect(restored.value.seriesDetailStyle, SeriesDetailStyle.cinematic);
    expect(restored.value.seriesVolumesPerPage, 50);
    expect(restored.value.seriesVolumeLayout, SeriesVolumeLayout.galleryLarge);
    expect(restored.value.skin, CNSkin.lagoon);
    expect(restored.value.theme, ThemeMode.system);
    expect(restored.value.volumeReadingStyle, VolumeReadingStyle.tinted);
    expect(restored.value.shelfIcons, {'mystery': ShelfGlyph.moon});
    expect(
      restored.value.seriesDescriptionPosition,
      SeriesInfoPosition.belowVolumes,
    );
    expect(
      restored.value.seriesResourceOverviewPosition,
      SeriesInfoPosition.hidden,
    );
    expect(restored.value.startupPage, AppStartupPage.home);
  });

  test(
    'an open native window receives changed account and sync status',
    () async {
      final activity = ValueNotifier(false);
      addTearDown(activity.dispose);
      controller = NativeSettingsController(
        appPreferences: app,
        readerPreferences: reader,
        statusChanges: activity,
        readStatuses: () => {
          'accounts': [
            SettingsStatus(
              label: '夸克网盘',
              providerId: 'quark',
              text: activity.value ? '已连接' : '正在恢复',
              tone: activity.value
                  ? SettingsStatusTone.good
                  : SettingsStatusTone.busy,
            ),
          ],
          if (activity.value)
            'nutstoreSync': [
              const SettingsStatus(
                label: '已启用',
                text: '已就绪',
                tone: SettingsStatusTone.good,
                details: ['上次成功：2026-11-08 09:41'],
              ),
            ],
        },
      );
      expect(
        await controller!.show(category: SettingsCategory.accounts),
        isTrue,
      );
      final initial = (calls.single.arguments as Map)['statuses'] as Map;
      expect((initial['accounts'] as List).single['text'], '正在恢复');
      activity.value = true;
      await Future<void>.delayed(Duration.zero);
      expect(calls.last.method, 'update');
      final changed = (calls.last.arguments as Map)['statuses'] as Map;
      expect((changed['accounts'] as List).single, {
        'text': '已连接',
        'tone': 'good',
        'label': '夸克网盘',
        'providerId': 'quark',
      });
      expect((changed['nutstoreSync'] as List).single['details'], [
        '上次成功：2026-11-08 09:41',
      ]);
      expect(
        (calls.last.arguments as Map).containsKey('initialCategory'),
        isFalse,
      );
      controller!.dispose();
      await Future<void>.delayed(Duration.zero);
      activity.value = false;
      expect(calls.last.method, 'close');
    },
  );

  test(
    'native changes persist and retain separate series reading preferences',
    () async {
      reader.save(
        'specific-series',
        const ReaderPreferences(
          fit: 'height',
          direction: 'rightToLeft',
          brightness: .8,
        ),
      );
      controller = NativeSettingsController(
        appPreferences: app,
        readerPreferences: reader,
      );
      final appearance = await change('appearance', 'light');
      expect(appearance['appearance'], 'light');
      await change('startupPage', 'notes');
      await change('communityTagVisibility', 'alwaysShow');
      await change('reader.fit', 'width');
      await change('reader.layout', 'continuous');
      await change('reader.turnEffect', 'curl');
      await change('reader.direction', 'leftToRight');
      await change('reader.doublePage', true);
      await change('reader.coverAlone', false);
      await change('reader.splitWide', true);
      await change('reader.swapSplitHalves', true);
      final saved = await change('reader.brightness', .45);
      expect((saved['reader'] as Map)['brightness'], .45);
      final restoredApp = AppPreferencesStore(file: app.file);
      addTearDown(restoredApp.dispose);
      expect(restoredApp.value.theme, ThemeMode.light);
      expect(restoredApp.value.startupPage, AppStartupPage.notes);
      expect(
        restoredApp.value.communityTagVisibility,
        CommunityTagVisibility.alwaysShow,
      );
      final restored = ReaderPreferencesStore(file: reader.file);
      addTearDown(restored.dispose);
      expect(restored.defaults.fit, 'width');
      expect(restored.defaults.layout, 'continuous');
      expect(restored.defaults.turnEffect, 'curl');
      expect(restored.defaults.direction, 'leftToRight');
      expect(restored.defaults.doublePage, isTrue);
      expect(restored.defaults.coverAlone, isFalse);
      expect(restored.defaults.splitWide, isTrue);
      expect(restored.defaults.swapSplitHalves, isTrue);
      expect(restored.defaults.brightness, .45);
      expect(restored.forSeries('specific-series').fit, 'height');
      expect(restored.forSeries('specific-series').direction, 'rightToLeft');
      expect(restored.forSeries('specific-series').brightness, .8);
      expect(restored.forSeries('specific-series').turnEffect, 'slide');
      final followsDocument = await change('reader.direction', 'document');
      expect(reader.defaults.direction, isNull);
      expect((followsDocument['reader'] as Map)['direction'], 'document');
    },
  );

  test('app write failure returns an error and retains saved values', () async {
    app.setTheme(ThemeMode.light);
    app.file!.deleteSync();
    Directory(app.file!.path).createSync();
    controller = NativeSettingsController(
      appPreferences: app,
      readerPreferences: reader,
    );
    await expectLater(
      change('appearance', 'dark'),
      throwsA(
        isA<PlatformException>().having((e) => e.code, 'code', 'save_failed'),
      ),
    );
    expect(app.value.theme, ThemeMode.light);
    expect((await native('getSnapshot') as Map)['appearance'], 'light');
  });

  test(
    'reader write failure does not drift defaults or overwrite a series override',
    () async {
      reader.setDefaults(const ReaderPreferences(fit: 'height'));
      reader.save('series', const ReaderPreferences(fit: 'width'));
      await reader.flush();
      final blocked = await Directory('${reader.file!.path}.tmp').create();
      controller = NativeSettingsController(
        appPreferences: app,
        readerPreferences: reader,
      );
      await expectLater(
        change('reader.fit', 'page'),
        throwsA(
          isA<PlatformException>().having((e) => e.code, 'code', 'save_failed'),
        ),
      );
      expect(reader.defaults.fit, 'height');
      expect(reader.forSeries('series').fit, 'width');
      expect(calls.where((call) => call.method == 'update'), isEmpty);
      expect(
        ((await native('getSnapshot') as Map)['reader'] as Map)['fit'],
        'height',
      );
      await blocked.delete();
      await reader.flush();
    },
  );

  test('unsupported or malformed values never become saved settings', () async {
    controller = NativeSettingsController(
      appPreferences: app,
      readerPreferences: reader,
    );
    final original = controller!.snapshot;
    for (final (key, value) in <(String, Object)>[
      ('appearance', 'sepia'),
      ('startupPage', 'unknown'),
      ('communityTagVisibility', false),
      ('seriesReadingStatusSource', 'unknown'),
      ('showPublicationStatusOnCovers', 'false'),
      ('libraryCoverWidth', 100),
      ('libraryCoverWidth', double.nan),
      ('seriesVolumesPerPage', 0),
      ('seriesVolumesPerPage', 20.0),
      ('seriesDetailStyle', 'unknown'),
      ('seriesDetailStyle', false),
      ('seriesVolumeLayout', 'unknown'),
      ('seriesDescriptionPosition', false),
      ('seriesResourceOverviewPosition', 'unknown'),
      ('reader.fit', 'stretch'),
      ('reader.layout', 'unknown'),
      ('reader.turnEffect', 'unknown'),
      ('reader.direction', 'unknown'),
      ('reader.doublePage', 1),
      ('reader.brightness', .1),
      ('reader.brightness', 2),
      ('reader.unknown', true),
      ('unknown', true),
    ]) {
      await expectLater(
        change(key, value),
        throwsA(
          isA<PlatformException>().having(
            (e) => e.code,
            'code',
            'invalid_setting',
          ),
        ),
      );
      expect(controller!.snapshot, original);
    }
  });

  test('only enabled native data actions execute', () async {
    var manjian = 0;
    var accounts = 0, bangumi = 0, notes = 0, automation = 0, syncNow = 0;
    controller = NativeSettingsController(
      appPreferences: app,
      readerPreferences: reader,
      onAccounts: () => accounts++,
      onManjianAccount: () => manjian++,
      onBangumi: () => bangumi++,
      onNotes: () => notes++,
      onAgentSettings: () => automation++,
      onNutstoreSyncNow: () => syncNow++,
    );
    expect((controller!.snapshot['actions'] as Map)['agentSettings'], isTrue);
    expect((controller!.snapshot['actions'] as Map)['manjianAccount'], isTrue);
    expect((controller!.snapshot['actions'] as Map)['nutstoreSyncNow'], isTrue);
    await native('action', {'id': 'accounts'});
    await native('action', {'id': 'manjianAccount'});
    await native('action', {'id': 'bangumi'});
    await native('action', {'id': 'notes'});
    await native('action', {'id': 'agentSettings'});
    await native('action', {'id': 'nutstoreSyncNow'});
    expect(accounts, 1);
    expect(manjian, 1);
    expect(bangumi, 1);
    expect(notes, 1);
    expect(automation, 1);
    expect(syncNow, 1);
    for (final id in ['backup', 'unknown']) {
      await expectLater(
        native('action', {'id': id}),
        throwsA(
          isA<PlatformException>().having((e) => e.code, 'code', 'unavailable'),
        ),
      );
    }
    expect(accounts, 1);
    expect(notes, 1);
  });

  test('native data settings reveal hidden works after setup', () async {
    final configured = ValueNotifier(false);
    addTearDown(configured.dispose);
    var opened = 0;
    controller = NativeSettingsController(
      appPreferences: app,
      readerPreferences: reader,
      statusChanges: configured,
      onPrivacySpace: () => opened++,
      canOpenPrivacySpace: () => configured.value,
    );
    await controller!.show(category: SettingsCategory.data);
    expect(
      (calls.single.arguments as Map)['actions'],
      isNot(contains('privacySpace')),
    );
    await expectLater(
      native('action', {'id': 'privacySpace'}),
      throwsA(isA<PlatformException>()),
    );
    expect(opened, 0);

    configured.value = true;
    await Future<void>.delayed(Duration.zero);
    expect(calls.last.method, 'update');
    expect(
      (calls.last.arguments as Map)['actions'],
      containsPair('privacySpace', true),
    );
    await native('action', {'id': 'privacySpace'});
    expect(opened, 1);
  });

  test('account and data shortcuts request their tabs for that show', () async {
    controller = NativeSettingsController(
      appPreferences: app,
      readerPreferences: reader,
    );
    for (final category in [SettingsCategory.accounts, SettingsCategory.data]) {
      expect(await controller!.show(category: category), isTrue);
      expect(calls.last.method, 'show');
      expect((calls.last.arguments as Map)['initialCategory'], category.name);
    }
    expect(
      (await native('getSnapshot') as Map),
      isNot(contains('initialCategory')),
    );
    expect(await controller!.show(), isTrue);
    expect(calls.last.arguments as Map, isNot(contains('initialCategory')));
  });

  test(
    'unavailable native presentation permits the compatibility page',
    () async {
      messenger.setMockMethodCallHandler(
        channel,
        (call) async => throw MissingPluginException(),
      );
      controller = NativeSettingsController(
        appPreferences: app,
        readerPreferences: reader,
      );
      expect(await controller!.show(), isFalse);
    },
  );

  test(
    'store updates reach native controls and disposal removes listeners',
    () async {
      controller = NativeSettingsController(
        appPreferences: app,
        readerPreferences: reader,
      );
      app.setTheme(ThemeMode.dark);
      await Future<void>.delayed(Duration.zero);
      expect(calls.last.method, 'update');
      expect((calls.last.arguments as Map)['appearance'], 'dark');
      reader.setDefaults(const ReaderPreferences(turnEffect: 'curl'));
      await Future<void>.delayed(Duration.zero);
      expect(calls.last.method, 'update');
      expect(
        ((calls.last.arguments as Map)['reader'] as Map)['turnEffect'],
        'curl',
      );
      controller!.dispose();
      await Future<void>.delayed(Duration.zero);
      final count = calls.length;
      expect(calls.last.method, 'close');
      app.setTheme(ThemeMode.light);
      reader.setDefaults(const ReaderPreferences(turnEffect: 'fade'));
      await Future<void>.delayed(Duration.zero);
      expect(calls.length, count);
      expect(await controller!.show(), isFalse);
    },
  );
}
