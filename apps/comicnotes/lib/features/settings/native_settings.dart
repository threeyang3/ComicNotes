import 'dart:convert';

import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../reader/reader_preferences_store.dart';
import 'app_preferences.dart';
import 'settings_category.dart';
import 'settings_status.dart';

/// AppKit owns presentation; these same stores remain authoritative everywhere.
class NativeSettingsController {
  NativeSettingsController({
    required this.appPreferences,
    required this.readerPreferences,
    this.onAccounts,
    this.onBangumi,
    this.onReadingSync,
    this.onBaiduUpload,
    this.onNutstoreSync,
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
    appPreferences.addListener(_refresh);
    readerPreferences.addListener(_refresh);
    statusChanges?.addListener(_refreshStatus);
  }

  final AppPreferencesStore appPreferences;
  final ReaderPreferencesStore readerPreferences;
  final VoidCallback? onAccounts, onBangumi, onBackup, onNotes, onReadingSync;
  final VoidCallback? onBaiduUpload, onNutstoreSync, onAgentSettings;
  final VoidCallback? onLocalStorage;
  final VoidCallback? onFileAssociations;
  final ReadSettingsStatuses? readStatuses;
  final Listenable? statusChanges;
  final MethodChannel _channel;
  bool _closed = false;
  String? _sentStatuses;

  Map<String, Object?> get snapshot => {
    'appearance': appPreferences.value.theme.name,
    'startupPage': appPreferences.value.startupPage.name,
    'communityTagVisibility': appPreferences.value.communityTagVisibility.name,
    'seriesReadingStatusSource':
        appPreferences.value.seriesReadingStatusSource.name,
    'showPublicationStatusOnCovers':
        appPreferences.value.showPublicationStatusOnCovers,
    'libraryCoverWidth': appPreferences.value.libraryCoverWidth,
    'seriesVolumesPerPage': appPreferences.value.seriesVolumesPerPage,
    'seriesVolumeLayout': appPreferences.value.seriesVolumeLayout.name,
    'seriesDescriptionPosition':
        appPreferences.value.seriesDescriptionPosition.name,
    'seriesResourceOverviewPosition':
        appPreferences.value.seriesResourceOverviewPosition.name,
    'reader': {
      ...readerPreferences.defaults.toJson(),
      'direction': readerPreferences.defaults.direction ?? 'document',
    },
    'actions': {
      if (onFileAssociations != null) 'fileAssociations': true,
      'accounts': onAccounts != null,
      'bangumi': onBangumi != null,
      if (onReadingSync != null) 'readingSync': true,
      if (onBaiduUpload != null) 'baiduUpload': true,
      if (onNutstoreSync != null) 'nutstoreSync': true,
      if (onAgentSettings != null) 'agentSettings': true,
      if (onLocalStorage != null) 'localStorage': true,
      'backup': onBackup != null,
      'notes': onNotes != null,
    },
    if (readStatuses case final read?)
      'statuses': {
        for (final entry in read().entries)
          entry.key: [for (final status in entry.value) status.toMessage()],
      },
  };

  Future<bool> show({SettingsCategory? category}) async {
    if (_closed) return false;
    try {
      final values = snapshot;
      _sentStatuses = jsonEncode(values['statuses']);
      return await _channel.invokeMethod<bool>('show', {
            ...values,
            if (category != null) 'initialCategory': category.name,
          }) ??
          false;
    } on MissingPluginException {
      return false;
    }
  }

  void _refresh() {
    if (_closed) return;
    final values = snapshot;
    _sentStatuses = jsonEncode(values['statuses']);
    _sendUpdate(values);
  }

  void _refreshStatus() {
    if (_closed) return;
    final values = snapshot;
    final signature = jsonEncode(values['statuses']);
    if (signature == _sentStatuses) return;
    _sentStatuses = signature;
    _sendUpdate(values);
  }

  void _sendUpdate(Map<String, Object?> values) {
    _channel.invokeMethod<void>('update', values).catchError((Object _) {});
  }

  Future<Object?> _handle(MethodCall call) async {
    if (_closed) throw PlatformException(code: 'closed', message: '设置窗口已关闭');
    if (call.method == 'getSnapshot') return snapshot;
    if (call.method == 'action') {
      final arguments = call.arguments;
      final id = arguments is Map ? arguments['id'] : null;
      final callback = switch (id) {
        'fileAssociations' => onFileAssociations,
        'accounts' => onAccounts,
        'bangumi' => onBangumi,
        'readingSync' => onReadingSync,
        'baiduUpload' => onBaiduUpload,
        'nutstoreSync' => onNutstoreSync,
        'agentSettings' => onAgentSettings,
        'localStorage' => onLocalStorage,
        'backup' => onBackup,
        'notes' => onNotes,
        _ => null,
      };
      if (callback == null) {
        throw PlatformException(code: 'unavailable', message: '此操作当前不可用');
      }
      callback();
      return null;
    }
    if (call.method != 'change') throw MissingPluginException();
    try {
      final arguments = call.arguments;
      if (arguments is! Map || arguments['key'] is! String) {
        throw const FormatException('设置参数无效');
      }
      final key = arguments['key'] as String;
      final value = arguments['value'];
      if (key == 'appearance') {
        appPreferences.setTheme(_enum(ThemeMode.values, value));
      } else if (key == 'startupPage') {
        appPreferences.setStartupPage(_enum(AppStartupPage.values, value));
      } else if (key == 'communityTagVisibility') {
        appPreferences.setCommunityTagVisibility(
          _enum(CommunityTagVisibility.values, value),
        );
      } else if (key == 'seriesReadingStatusSource') {
        appPreferences.setSeriesReadingStatusSource(
          _enum(SeriesReadingStatusSource.values, value),
        );
      } else if (key == 'showPublicationStatusOnCovers') {
        if (value is! bool) throw const FormatException('设置值无效');
        appPreferences.setShowPublicationStatusOnCovers(value);
      } else if (key == 'libraryCoverWidth') {
        if (value is! num ||
            !AppPreferences.libraryCoverWidths.contains(value)) {
          throw const FormatException('封面尺寸无效');
        }
        appPreferences.setLibraryCoverWidth(value.toDouble());
      } else if (key == 'seriesVolumesPerPage') {
        if (value is! int || !AppPreferences.seriesPageSizes.contains(value)) {
          throw const FormatException('每页卷册数无效');
        }
        appPreferences.setSeriesVolumesPerPage(value);
      } else if (key == 'seriesVolumeLayout') {
        appPreferences.setSeriesVolumeLayout(
          _enum(SeriesVolumeLayout.values, value),
        );
      } else if (key == 'seriesDescriptionPosition') {
        appPreferences.setSeriesDescriptionPosition(
          _enum(SeriesInfoPosition.values, value),
        );
      } else if (key == 'seriesResourceOverviewPosition') {
        appPreferences.setSeriesResourceOverviewPosition(
          _enum(SeriesInfoPosition.values, value),
        );
      } else if (key.startsWith('reader.')) {
        final field = key.substring('reader.'.length);
        Object? validated;
        switch (field) {
          case 'fit':
            validated = _choice(value, const ['page', 'height', 'width']);
          case 'layout':
            validated = _choice(value, const [
              'horizontal',
              'vertical',
              'continuous',
            ]);
          case 'turnEffect':
            validated = _choice(value, const ['none', 'slide', 'fade', 'curl']);
          case 'direction':
            validated = _choice(value, const [
              'document',
              'leftToRight',
              'rightToLeft',
            ]);
            if (validated == 'document') validated = null;
          case 'doublePage' || 'splitWide' || 'swapSplitHalves' || 'coverAlone':
            if (value is! bool) throw const FormatException('设置值无效');
            validated = value;
          case 'brightness':
            if (value is! num || !value.isFinite || value < .2 || value > 1) {
              throw const FormatException('亮度值无效');
            }
            validated = value.toDouble();
          default:
            throw const FormatException('无法识别的阅读设置');
        }
        readerPreferences.setDefaults(
          ReaderPreferences.fromJson({
            ...readerPreferences.defaults.toJson(),
            field: validated,
          }),
        );
      } else {
        throw const FormatException('无法识别的设置');
      }
      return snapshot;
    } on FormatException catch (error) {
      throw PlatformException(code: 'invalid_setting', message: error.message);
    } catch (_) {
      throw PlatformException(
        code: 'save_failed',
        message: '设置未能保存，请检查本机存储权限后重试。',
      );
    }
  }

  static T _enum<T extends Enum>(List<T> values, Object? value) =>
      values.where((item) => item.name == value).firstOrNull ??
      (throw const FormatException('设置值无效'));

  static String _choice(Object? value, List<String> choices) =>
      value is String && choices.contains(value)
      ? value
      : throw const FormatException('设置值无效');

  void dispose() {
    if (_closed) return;
    _closed = true;
    appPreferences.removeListener(_refresh);
    readerPreferences.removeListener(_refresh);
    statusChanges?.removeListener(_refreshStatus);
    _channel.setMethodCallHandler(null);
    _channel.invokeMethod<void>('close').catchError((Object _) {});
  }
}
