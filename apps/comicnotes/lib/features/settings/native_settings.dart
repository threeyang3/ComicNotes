import 'dart:async';
import 'dart:convert';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../reader/reader_preferences_store.dart';
import 'app_preferences.dart';
import 'settings_catalog.dart';
import 'settings_category.dart';
import 'settings_status.dart';

/// AppKit and Flutter are presenters; neither owns a second preference store.
class NativeSettingsController with WidgetsBindingObserver {
  NativeSettingsController({
    required this.appPreferences,
    required this.readerPreferences,
    this.onAccounts,
    this.onBangumi,
    this.onKindle,
    this.onReadingSync,
    this.onBaiduUpload,
    this.onNutstoreSync,
    this.onNutstoreSyncNow,
    this.onAgentSettings,
    this.onLocalStorage,
    this.onFileAssociations,
    this.onBackup,
    this.onNotes,
    this.readStatuses,
    this.statusChanges,
    MethodChannel channel = const MethodChannel('comicnotes/settings'),
  }) : _channel = channel {
    _channel.setMethodCallHandler(_handle);
    appPreferences.addListener(_scheduleRefresh);
    readerPreferences.addListener(_scheduleRefresh);
    statusChanges?.addListener(_scheduleRefresh);
    WidgetsBinding.instance.addObserver(this);
  }

  final AppPreferencesStore appPreferences;
  final ReaderPreferencesStore readerPreferences;
  final FutureOr<void> Function()? onAccounts, onBangumi, onKindle;
  final VoidCallback? onBackup, onNotes, onReadingSync;
  final VoidCallback? onBaiduUpload,
      onNutstoreSync,
      onNutstoreSyncNow,
      onAgentSettings,
      onLocalStorage;
  final VoidCallback? onFileAssociations;
  final ReadSettingsStatuses? readStatuses;
  final Listenable? statusChanges;
  final MethodChannel _channel;
  final String _bridgeId = generateUuidV4();
  int _revision = 0;
  bool _closed = false, _scheduled = false;
  String? _sent;
  Map<String, Object?>? _currentSnapshot;

  Map<String, VoidCallback?> get _actions => {
    'accounts': onAccounts,
    'bangumi': onBangumi,
    'kindle': onKindle,
    'backup': onBackup,
    'notes': onNotes,
    'readingSync': onReadingSync,
    'baiduUpload': onBaiduUpload,
    'nutstoreSync': onNutstoreSync,
    'nutstoreSyncNow': onNutstoreSyncNow,
    'agentSettings': onAgentSettings,
    'localStorage': onLocalStorage,
    'fileAssociations': onFileAssociations,
  };

  Map<String, Object?> _values() {
    final dispatcher = WidgetsBinding.instance.platformDispatcher;
    final access = dispatcher.accessibilityFeatures;
    return {
      'appearance': appPreferences.value.theme.name,
      'skin': appPreferences.value.skin.name,
      'liquidGlass': appPreferences.value.liquidGlass,
      'sidebarIconsOnly': appPreferences.value.sidebarIconsOnly,
      'readerControlsAutoHideSeconds':
          appPreferences.value.readerControlsAutoHideSeconds,
      'volumeReadingStyle': appPreferences.value.volumeReadingStyle.name,
      'startupPage': appPreferences.value.startupPage.name,
      'communityTagVisibility':
          appPreferences.value.communityTagVisibility.name,
      'communityTagLimit': appPreferences.value.communityTagLimit.name,
      'libraryCoverWidth': appPreferences.value.libraryCoverWidth,
      'homeCoverWidth': appPreferences.value.homeCoverWidth,
      'showHomeComicTitles': appPreferences.value.showHomeComicTitles,
      'homeProgressStyle': appPreferences.value.homeProgressStyle.name,
      'seriesVolumeCountMode': appPreferences.value.seriesVolumeCountMode.name,
      'seriesVolumesPerPage': appPreferences.value.seriesVolumesPerPage,
      'seriesVolumeLayout': appPreferences.value.seriesVolumeLayout.name,
      'seriesDescriptionPosition':
          appPreferences.value.seriesDescriptionPosition.name,
      'seriesResourceOverviewPosition':
          appPreferences.value.seriesResourceOverviewPosition.name,
      'seriesReadingStatusSource':
          appPreferences.value.seriesReadingStatusSource.name,
      'showPublicationStatusOnCovers':
          appPreferences.value.showPublicationStatusOnCovers,
      'reader': {
        ...readerPreferences.defaults.toJson(),
        'direction': readerPreferences.defaults.direction ?? 'document',
      },
      'actions': {
        for (final entry in _actions.entries)
          if (entry.value != null ||
              const {
                'accounts',
                'bangumi',
                'backup',
                'notes',
                'nutstoreSyncNow',
              }.contains(entry.key))
            entry.key: entry.value != null,
      },
      'sections': settingsSections
          .map((section) => section.toMessage())
          .toList(),
      'system': {
        'brightness': dispatcher.platformBrightness.name,
        'disableAnimations': access.disableAnimations,
        'highContrast': access.highContrast,
      },
      if (readStatuses case final read?)
        'statuses': {
          for (final entry in read().entries)
            entry.key: [for (final status in entry.value) status.toMessage()],
        },
    };
  }

  Map<String, Object?> _stamp(Map<String, Object?> values) => {
    ...values,
    'bridgeId': _bridgeId,
    'snapshotRevision': ++_revision,
  };
  Map<String, Object?> get snapshot => _currentSnapshot ??= _stamp(_values());

  Future<bool> show({SettingsCategory? category}) async {
    if (_closed) return false;
    try {
      final values = _values();
      _sent = jsonEncode(values);
      _currentSnapshot = _stamp(values);
      return await _channel.invokeMethod<bool>('show', {
            ..._currentSnapshot!,
            if (category != null) 'initialCategory': category.name,
          }) ??
          false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false; // The caller can open the same store-backed Flutter page.
    }
  }

  void _scheduleRefresh() {
    if (_closed || _scheduled) return;
    _scheduled = true;
    scheduleMicrotask(() {
      _scheduled = false;
      if (_closed) return;
      final values = _values();
      final signature = jsonEncode(values);
      if (signature == _sent) return;
      _sent = signature;
      _currentSnapshot = _stamp(values);
      unawaited(
        _channel
            .invokeMethod<void>('update', _currentSnapshot!)
            .catchError((Object _) {}),
      );
    });
  }

  @override
  void didChangePlatformBrightness() => _scheduleRefresh();
  @override
  void didChangeAccessibilityFeatures() => _scheduleRefresh();
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _sent = null;
      _scheduleRefresh();
    }
  }

  Future<Object?> _handle(MethodCall call) async {
    if (_closed) throw PlatformException(code: 'closed', message: '设置窗口已关闭');
    if (call.method == 'getSnapshot') return snapshot;
    if (call.method == 'action') {
      final args = call.arguments;
      final callback = args is Map ? _actions[args['id']] : null;
      if (callback == null) {
        throw PlatformException(code: 'unavailable', message: '此操作当前不可用');
      }
      switch (args['id']) {
        case 'accounts':
          await onAccounts?.call();
        case 'bangumi':
          await onBangumi?.call();
        case 'kindle':
          await onKindle?.call();
        default:
          callback();
      }
      return null;
    }
    if (call.method != 'change') throw MissingPluginException();
    try {
      final args = call.arguments;
      if (args is! Map || args['key'] is! String) {
        throw const FormatException('设置参数无效');
      }
      SettingsMutations(
        appPreferences,
        readerPreferences,
      ).change(args['key'] as String, args['value']);
      final values = _values();
      _sent = jsonEncode(values);
      _currentSnapshot = _stamp(values);
      return _currentSnapshot;
    } on FormatException catch (error) {
      throw PlatformException(code: 'invalid_setting', message: error.message);
    } catch (_) {
      throw PlatformException(
        code: 'save_failed',
        message: '设置未能保存，请检查本机存储权限后重试。',
      );
    }
  }

  void dispose() {
    if (_closed) return;
    _closed = true;
    WidgetsBinding.instance.removeObserver(this);
    appPreferences.removeListener(_scheduleRefresh);
    readerPreferences.removeListener(_scheduleRefresh);
    statusChanges?.removeListener(_scheduleRefresh);
    _channel.setMethodCallHandler(null);
    unawaited(_channel.invokeMethod<void>('close').catchError((Object _) {}));
  }
}
