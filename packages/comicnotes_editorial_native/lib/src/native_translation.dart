import 'dart:async';
import 'dart:io';

import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:flutter/services.dart';

enum NativeTranslationStatus { installed, supported, unsupported }

/// `supported` means the system can prepare the language pair. It does not
/// authorize a download or a fallback to a network translation provider.
final class NativeTranslationAvailability {
  const NativeTranslationAvailability({
    required this.status,
    required String message,
  }) : _message = message,
       _android = false,
       _reason = null;

  const NativeTranslationAvailability.onDevice({
    required this.status,
    required bool android,
    String? reason,
  }) : _message = null,
       _android = android,
       _reason = reason;

  final NativeTranslationStatus status;
  final String? _message;
  final bool _android;
  final String? _reason;

  // The status can outlive an interface-language switch. Keep the translated
  // copy in Dart so neither the native host nor a cache fixes its language.
  String get message =>
      _message ??
      switch ((_android, status)) {
        (true, NativeTranslationStatus.installed) => tr('由 Google 提供本机翻译。'),
        (true, NativeTranslationStatus.supported) => tr(
          '请先通过 Wi-Fi 下载 Google 本机翻译语言包。',
        ),
        (true, NativeTranslationStatus.unsupported) =>
          _reason == 'missing_plugin'
              ? tr('设备上的本机翻译服务不可用。')
              : tr('本机翻译目前支持日语到简体中文。'),
        (false, NativeTranslationStatus.installed) => tr('语言资源已就绪，在本机翻译。'),
        (false, NativeTranslationStatus.supported) => tr('请先准备系统语言资源，下载由系统确认。'),
        (false, NativeTranslationStatus.unsupported) =>
          _reason == 'system_version' || _reason == 'missing_plugin'
              ? tr('系统翻译需要 macOS 15、iOS 18 或 iPadOS 18 及以上版本，模拟器不可用。')
              : tr('此设备的系统翻译不支持所选语言组合。'),
      };
  bool get available => status != NativeTranslationStatus.unsupported;
  bool get ready => status == NativeTranslationStatus.installed;
}

/// On-demand, text-only access to the host's on-device translator.
class NativeTranslation {
  NativeTranslation({
    MethodChannel channel = const MethodChannel('comicnotes/translation'),
    this.requestTimeout = const Duration(minutes: 2),
    this.preparationTimeout = const Duration(minutes: 10),
  }) : _channel = channel;

  static const maximumItems = 128;
  static const maximumTextLength = 32768;
  static const maximumItemLength = 8192;
  static String get engineId =>
      Platform.isAndroid ? 'ml-kit-translation' : 'apple-translation';
  static int _sequence = 0;
  final MethodChannel _channel;
  final Duration requestTimeout;
  final Duration preparationTimeout;
  String? _activeRequestId;
  String? _cancelledRequestId;

  String? get activeRequestId => _activeRequestId;
  bool get busy => _activeRequestId != null;

  Future<NativeTranslationAvailability> availability({
    String sourceLanguage = 'ja',
    String targetLanguage = 'zh-Hans',
  }) async {
    final pair = _pair(sourceLanguage, targetLanguage);
    try {
      final value = _map(
        await _channel
            .invokeMethod<Object?>('availability', pair)
            .timeout(const Duration(seconds: 20)),
      );
      _checkEnvelope(value, sourceLanguage, targetLanguage);
      final status = switch (value['status']) {
        'installed' => NativeTranslationStatus.installed,
        'supported' => NativeTranslationStatus.supported,
        'unsupported' => NativeTranslationStatus.unsupported,
        _ => throw FormatException(tr('系统翻译能力信息无效。')),
      };
      // Older hosts supply a localized message instead of a reason code.
      final message = value['message'];
      if (message != null && (message is! String || message.length > 1024)) {
        throw FormatException(tr('系统翻译能力说明无效。'));
      }
      return NativeTranslationAvailability.onDevice(
        status: status,
        android: Platform.isAndroid,
        reason: value['reason'] == 'system_version' ? 'system_version' : null,
      );
    } on MissingPluginException {
      return NativeTranslationAvailability.onDevice(
        status: NativeTranslationStatus.unsupported,
        android: Platform.isAndroid,
        reason: 'missing_plugin',
      );
    }
  }

  /// Only call after an explicit user action to prepare language resources.
  Future<void> prepare({
    String sourceLanguage = 'ja',
    String targetLanguage = 'zh-Hans',
    String? requestId,
  }) async {
    await _task(
      'prepare',
      _pair(sourceLanguage, targetLanguage),
      sourceLanguage: sourceLanguage,
      targetLanguage: targetLanguage,
      requestId: requestId,
      timeout: preparationTimeout,
    );
  }

  /// Each item is associated using its ID, never by its response position.
  /// Missing resources return `resources_not_ready`; this method does not
  /// silently switch services or start a model download.
  Future<Map<String, String>> translate({
    required Map<String, String> items,
    String sourceLanguage = 'ja',
    String targetLanguage = 'zh-Hans',
    String? requestId,
  }) async {
    if (items.isEmpty ||
        items.length > maximumItems ||
        items.entries.any(
          (entry) =>
              !_validId(entry.key) ||
              entry.value.trim().isEmpty ||
              entry.value.length > maximumItemLength,
        ) ||
        items.values.fold<int>(0, (sum, text) => sum + text.length) >
            maximumTextLength) {
      throw FormatException(tr('系统翻译文字或条目数量超出限制。'));
    }
    // Copy before yielding: callers may edit their source map while translating.
    final submitted = Map<String, String>.unmodifiable(items);
    final value = await _task(
      'translate',
      {
        ..._pair(sourceLanguage, targetLanguage),
        'items': [
          for (final entry in submitted.entries)
            {'id': entry.key, 'text': entry.value},
        ],
      },
      sourceLanguage: sourceLanguage,
      targetLanguage: targetLanguage,
      requestId: requestId,
      timeout: requestTimeout,
    );
    final raw = value['items'];
    if (raw is! List || raw.length != submitted.length) {
      throw FormatException(tr('系统翻译未返回所有条目。'));
    }
    final translations = <String, String>{};
    var totalLength = 0;
    for (final item in raw) {
      final row = _map(item);
      final id = row['id'], text = row['text'];
      if (id is! String ||
          !submitted.containsKey(id) ||
          translations.containsKey(id) ||
          text is! String ||
          text.trim().isEmpty ||
          text.length > maximumTextLength) {
        throw FormatException(tr('系统翻译条目缺失、重复或格式无效。'));
      }
      totalLength += text.length;
      if (totalLength > maximumTextLength * 4) {
        throw FormatException(tr('系统译文超出限制。'));
      }
      translations[id] = text;
    }
    return Map<String, String>.unmodifiable(translations);
  }

  /// Cancellation intent is synchronous, so a reply already crossing the
  /// platform channel cannot become visible after the panel has closed.
  Future<void> cancel([String? requestId]) async {
    final id = requestId ?? _activeRequestId;
    if (id == null || id != _activeRequestId) return;
    _cancelledRequestId = id;
    await _channel
        .invokeMethod<void>('cancel', {'requestId': id})
        .timeout(const Duration(seconds: 5));
  }

  Future<Map<String, Object?>> _task(
    String method,
    Map<String, Object?> arguments, {
    required String sourceLanguage,
    required String targetLanguage,
    required Duration timeout,
    String? requestId,
  }) async {
    if (busy) {
      throw PlatformException(code: 'busy', message: tr('请先取消或完成当前系统翻译。'));
    }
    final id =
        requestId ??
        'translation-${DateTime.now().microsecondsSinceEpoch}-${_sequence++}';
    if (!_validId(id)) throw FormatException(tr('系统翻译请求标识无效。'));
    _activeRequestId = id;
    _cancelledRequestId = null;
    try {
      final raw = await _channel
          .invokeMethod<Object?>(method, {...arguments, 'requestId': id})
          .timeout(timeout);
      if (_cancelledRequestId == id) {
        throw PlatformException(code: 'cancelled', message: tr('系统翻译已取消。'));
      }
      final value = _map(raw);
      _checkEnvelope(value, sourceLanguage, targetLanguage);
      if (value['requestId'] != id) {
        throw FormatException(tr('系统翻译结果与当前请求不一致，未采用。'));
      }
      return value;
    } on TimeoutException {
      // Keep the timeout bounded even if the platform is not responding. The
      // late result is ignored and its host is asked to release the session.
      unawaited(cancel(id).catchError((Object _) {}));
      throw PlatformException(code: 'timeout', message: tr('系统翻译超时，请重试。'));
    } finally {
      if (_activeRequestId == id) _activeRequestId = null;
    }
  }
}

bool _validId(String value) =>
    value.isNotEmpty && value.length <= 128 && !value.contains('\u0000');

Map<String, Object?> _pair(String source, String target) {
  final identifier = RegExp(r'^[A-Za-z]{2,3}(?:-[A-Za-z0-9]{2,8}){0,3}$');
  if (!identifier.hasMatch(source) || !identifier.hasMatch(target)) {
    throw FormatException(tr('系统翻译语言标识无效。'));
  }
  return {'sourceLanguage': source, 'targetLanguage': target};
}

Map<String, Object?> _map(Object? value) {
  if (value is! Map || value.keys.any((key) => key is! String)) {
    throw FormatException(tr('系统翻译返回的结构无效。'));
  }
  return Map<String, Object?>.from(value);
}

void _checkEnvelope(
  Map<String, Object?> value,
  String sourceLanguage,
  String targetLanguage,
) {
  if (value['version'] != 1 ||
      value['engine'] != NativeTranslation.engineId ||
      value['sourceLanguage'] != sourceLanguage ||
      value['targetLanguage'] != targetLanguage) {
    throw FormatException(tr('系统翻译协议或语言与请求不一致。'));
  }
}
