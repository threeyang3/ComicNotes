import 'dart:async';
import 'dart:developer' as developer;
import 'dart:io';

import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_editorial_native/comicnotes_editorial_native.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:comicnotes_translation/comicnotes_translation.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../platform/keychain_credential_store.dart';
import 'translation_geometry.dart';
import 'translation_settings.dart';

enum ReaderTranslationStage {
  checking,
  recognizing,
  translating,
  preparing,
  ready,
  empty,
  cancelled,
  unavailable,
  unconfigured,
  failed,
}

/// A single explicit reader operation. It owns neither the document nor the
/// database, and cannot read the next page or create a background library job.
class ReaderTranslationSession extends ChangeNotifier {
  ReaderTranslationSession({
    required this.request,
    required this.store,
    required this.settings,
    NativeEditorial? ocr,
    NativeTranslation? apple,
    this.credentials = const KeychainCredentialStore(),
    this.onlineFactory = _online,
  }) : ocr = ocr ?? NativeEditorial(),
       apple = apple ?? NativeTranslation();

  final ReaderTranslationRequest request;
  final SqliteTranslationStore store;
  final TranslationSettingsStore settings;
  final NativeEditorial ocr;
  final NativeTranslation apple;
  final KeychainCredentialStore credentials;
  final TranslationProvider Function(TranslationSettings, String) onlineFactory;
  TranslationSettings get config => settings.value;

  List<TranslationEntry> entries = const [];
  ReaderTranslationStage stage = ReaderTranslationStage.checking;
  String? message;
  String? progress;
  NativeTranslationAvailability? appleAvailability;
  bool ocrCacheHit = false;
  bool busy = false;
  bool _disposed = false;
  bool _historicalResults = false;
  int _generation = 0;
  TranslationOcrKey? _key;
  TranslationCancellation? _cancellation;
  TranslationProvider? _provider;

  static TranslationProvider _online(TranslationSettings value, String key) =>
      ChatCompletionsTranslationProvider(
        endpoint: Uri.parse(value.endpoint),
        model: value.model,
        apiKey: key,
      );

  bool _valid(int generation) =>
      !_disposed &&
      generation == _generation &&
      request.isCurrent() &&
      !(_cancellation?.isCancelled ?? false);

  void _check(int generation) {
    if (!_valid(generation)) throw const TranslationCancelled();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  Future<T> _wait<T>(Future<T> work, int generation, {String? timing}) async {
    final token = _cancellation!;
    final clock = timing == null ? null : (Stopwatch()..start());
    try {
      final result = await Future.any([
        work,
        token.whenCancelled.then<T>((_) => throw const TranslationCancelled()),
      ]);
      _check(generation);
      return result;
    } finally {
      if (clock != null) {
        developer.log(
          '$timing elapsed_ms=${clock.elapsedMilliseconds}',
          name: 'comicnotes.translation',
        );
      }
    }
  }

  Future<void> _run(Future<void> Function(int) work) async {
    if (_disposed || busy) return;
    final generation = ++_generation;
    _cancellation = TranslationCancellation();
    busy = true;
    message = null;
    _notify();
    try {
      _check(generation);
      await work(generation);
    } on TranslationCancelled {
      if (!_disposed) {
        stage = ReaderTranslationStage.cancelled;
        message = '已取消。已保存的结果和人工修订仍保留。';
      }
    } on Object catch (error) {
      if (error is TimeoutException) {
        unawaited(ocr.cancel().catchError((Object _) {}));
        unawaited(apple.cancel().catchError((Object _) {}));
      }
      if (!_disposed && generation == _generation) {
        stage = ReaderTranslationStage.failed;
        message = _errorMessage(error);
      }
    } finally {
      _provider?.close();
      _provider = null;
      busy = false;
      progress = null;
      _notify();
    }
  }

  Future<void> start({bool forceOcr = false}) => _run((generation) async {
    stage = ReaderTranslationStage.checking;
    _notify();
    final capabilities = await _wait(
      ocr.capabilities().timeout(const Duration(seconds: 20)),
      generation,
      timing: 'capabilities',
    );
    final bytes = await _wait(
      request.readPage(),
      generation,
      timing: 'page_read',
    );
    if (bytes.isEmpty || bytes.length > capabilities.maximumInputBytes) {
      throw const TranslationFailure(
        'image_size',
        '页面图片为空或超过 32 MiB，暂时无法识别。请使用较小的页面副本。',
      );
    }
    final japanese = capabilities.languages
        .where((language) => language == 'ja' || language.startsWith('ja-'))
        .firstOrNull;
    final key = TranslationOcrKey(
      documentId: request.documentId,
      pageId: request.pageId,
      pageDigest: sha256.convert(bytes).toString(),
      region: request.region,
      language: japanese ?? 'ja-JP',
      engineVersion:
          '${capabilities.revision}:${Platform.operatingSystemVersion}',
      settingsVersion:
          'vision-${capabilities.configurationVersion}'
          '-${capabilities.maximumEdge}-${capabilities.maximumRegionEdge}'
          '-turns${request.quarterTurns}-columns1',
    );
    _key = key;
    var blocks = forceOcr ? null : store.readOcr(key);
    ocrCacheHit = blocks != null;
    developer.log('ocr_cache_hit=$ocrCacheHit', name: 'comicnotes.translation');
    _historicalResults = false;
    if (blocks == null) {
      if (!capabilities.available || japanese == null) {
        _historicalResults = true;
        entries = store.savedResults(key, engine: config.engine);
        stage = ReaderTranslationStage.unavailable;
        message = entries.isEmpty
            ? '当前系统的文字识别不支持日文，请在支持日文识别的系统上使用此功能。'
            : '当前系统的文字识别不支持日文。以下为以前保存的结果，可复制和定位；重新识别后可继续修订和翻译。';
        return;
      }
      stage = ReaderTranslationStage.recognizing;
      _notify();
      final result = await _wait(
        ocr
            .recognize(
              bytes: bytes,
              language: japanese,
              quarterTurns: request.quarterTurns,
              region: translationVisionRegion(
                request.region,
                request.quarterTurns,
              ),
            )
            .timeout(const Duration(seconds: 60)),
        generation,
        timing: 'ocr',
      );
      _check(generation);
      if (result.revision != capabilities.revision ||
          result.configurationVersion != capabilities.configurationVersion) {
        throw const FormatException('文字识别配置已改变，请重试。');
      }
      blocks = translationBlocksFromOcr(result);
      store.saveOcr(key, blocks);
    }
    _refresh();
    if (entries.isEmpty) {
      stage = ReaderTranslationStage.empty;
      message = '没有识别到日文。可放大后框选更小区域，或调整页面旋转后重试。';
      return;
    }
    // Online requests always require the visible Translate action, including
    // after opening a previously configured panel. Cached results still appear.
    if (config.provider == ReadingTranslationProvider.online) {
      stage = config.onlineConfigured
          ? ReaderTranslationStage.ready
          : ReaderTranslationStage.unconfigured;
      message = config.onlineConfigured
          ? '点击“翻译”将识别文字发送到所配置的服务。'
          : '请先配置在线文本翻译服务。';
      return;
    }
    await _translate(generation);
  });

  Future<void> translate({String? blockId, bool force = false}) => _run(
    (generation) => _translate(generation, blockId: blockId, force: force),
  );

  Future<void> _translate(
    int generation, {
    String? blockId,
    bool force = false,
  }) async {
    final key = _key;
    if (_historicalResults) {
      stage = ReaderTranslationStage.unavailable;
      message = '当前显示以前保存的结果。需要重新识别成功后才能修订和翻译。';
      return;
    }
    if (key == null) {
      stage = ReaderTranslationStage.unconfigured;
      message = '请先识别当前页面。';
      return;
    }
    _refresh();
    final pending = entries
        .where(
          (entry) =>
              (blockId == null || entry.block.id == blockId) &&
              entry.effectiveSource.trim().isNotEmpty &&
              (force ||
                  (entry.translationCorrection == null &&
                      !entry.machineTranslationIsCurrent)),
        )
        .toList();
    if (pending.isEmpty) {
      stage = entries.isEmpty
          ? ReaderTranslationStage.empty
          : ReaderTranslationStage.ready;
      message = entries.isEmpty ? '请先识别当前页面。' : '已显示保存的译文。';
      return;
    }
    final value = config;
    final engine = value.engine;
    stage = ReaderTranslationStage.checking;
    _notify();
    if (value.provider == ReadingTranslationProvider.apple) {
      appleAvailability = await _wait(apple.availability(), generation);
      if (appleAvailability!.status != NativeTranslationStatus.installed) {
        stage = ReaderTranslationStage.unavailable;
        message = appleAvailability!.message;
        return;
      }
    } else {
      if (!value.onlineConfigured) {
        stage = ReaderTranslationStage.unconfigured;
        message = '请先填写服务地址、模型和密钥。';
        return;
      }
      final secret = await _wait(
        credentials.readSecret(value.credentialReference),
        generation,
      );
      if (secret == null || secret.trim().isEmpty) {
        stage = ReaderTranslationStage.unconfigured;
        message = '当前服务尚未保存密钥，请在翻译设置中填写。';
        return;
      }
      _provider = onlineFactory(value, secret);
    }
    stage = ReaderTranslationStage.translating;
    var completed = 0;
    var superseded = 0;
    while (completed < pending.length) {
      _check(generation);
      final batch = <TranslationEntry>[];
      var characters = 0;
      for (var i = completed; i < pending.length && batch.length < 24; i++) {
        final entry = pending[i];
        if (batch.isNotEmpty &&
            characters + entry.effectiveSource.length > 12000) {
          break;
        }
        batch.add(entry);
        characters += entry.effectiveSource.length;
      }
      progress =
          '${completed + 1}–${completed + batch.length} / ${pending.length}';
      _notify();
      final items = [
        for (final entry in batch)
          TranslationText(entry.block.id, entry.effectiveSource),
      ];
      final translated = await _wait(
        value.provider == ReadingTranslationProvider.apple
            ? apple.translate(
                items: {for (final item in items) item.id: item.text},
              )
            : _provider!.translate(items, cancellation: _cancellation!),
        generation,
        timing: 'translation_batch',
      );
      _check(generation);
      for (final entry in batch) {
        final text = translated[entry.block.id];
        if (text == null) throw const FormatException('译文条目不完整，未采用。');
        final accepted = store.saveTranslation(
          key,
          entry.block.id,
          expectedSourceRevision: entry.sourceRevision,
          engine: engine,
          text: text,
        );
        if (!accepted) superseded++;
      }
      completed += batch.length;
      _refresh();
      _notify();
    }
    stage = ReaderTranslationStage.ready;
    message = superseded == 0
        ? '翻译完成。文字顺序按位置整理，可框选小区域核对。'
        : '$superseded 条原文在处理期间已改变，旧译文未采用。请核对后重新翻译。';
  }

  Future<void> prepareApple() => _run((generation) async {
    stage = ReaderTranslationStage.preparing;
    message = '请在系统提示中准备日文和中文语言资源。';
    _notify();
    await _wait(apple.prepare(), generation);
    await _translate(generation);
  });

  void cancel() {
    _cancellation?.cancel();
    _provider?.close();
    unawaited(ocr.cancel().catchError((Object _) {}));
    unawaited(apple.cancel().catchError((Object _) {}));
  }

  void selectProvider(ReadingTranslationProvider provider) {
    if (busy || _disposed) return;
    settings.save(config.copyWith(provider: provider));
    _refresh();
    stage = _historicalResults
        ? ReaderTranslationStage.unavailable
        : ReaderTranslationStage.ready;
    message = _historicalResults
        ? '当前显示以前保存的结果。需要重新识别成功后才能修订和翻译。'
        : provider == ReadingTranslationProvider.online
        ? '在线服务只接收识别文字，点击“翻译”后发送。'
        : '点击“翻译”检查系统语言资源并继续。';
    _notify();
  }

  void editSource(String blockId, String? text) {
    if (busy || _disposed || _key == null || _historicalResults) return;
    store.editSource(_key!, blockId, text);
    _refresh();
    message = '原文修订已保存；旧译文会标记为待更新。';
    _notify();
  }

  void editTranslation(String blockId, String? text) {
    if (busy || _disposed || _key == null || _historicalResults) return;
    store.editTranslation(_key!, blockId, text);
    _refresh();
    message = text == null ? '已恢复显示机器译文。' : '人工译文已保存，重译不会覆盖。';
    _notify();
  }

  void clearMachineCaches() {
    if (busy || _disposed) return;
    store.clearMachineCaches();
    ocrCacheHit = false;
    _refresh();
    stage = entries.isEmpty
        ? ReaderTranslationStage.empty
        : ReaderTranslationStage.ready;
    message = '本机识别与机器译文缓存已清理，人工修订仍保留。';
    _notify();
  }

  Future<bool> hasSavedOnlineKey() async =>
      config.endpoint.isNotEmpty &&
      (await credentials.readSecret(config.credentialReference))?.isNotEmpty ==
          true;

  Future<void> configureOnline({
    required String endpoint,
    required String model,
    String? apiKey,
    bool deleteKey = false,
  }) async {
    if (busy || _disposed) return;
    if (deleteKey) {
      if (config.endpoint.isNotEmpty) {
        await credentials.delete(config.credentialReference);
      }
      message = '当前服务的密钥已删除。';
      _notify();
      return;
    }
    final uri = Uri.tryParse(endpoint.trim());
    if (uri == null) throw const TranslationFailure('configuration', '服务地址无效。');
    ChatCompletionsTranslationProvider.validateEndpoint(uri);
    final next = TranslationSettings(
      provider: ReadingTranslationProvider.online,
      endpoint: uri.toString(),
      model: model.trim(),
    );
    if (next.model.isEmpty || next.model.length > 256) {
      throw const TranslationFailure('configuration', '请填写有效的模型名称。');
    }
    final secret = apiKey?.trim();
    if (secret != null && secret.isNotEmpty) {
      if (secret.length > 16384 ||
          secret.contains('\r') ||
          secret.contains('\n')) {
        throw const TranslationFailure('configuration', '服务密钥格式无效。');
      }
      await credentials.writeSecret(next.credentialReference, secret);
    } else if ((await credentials.readSecret(
          next.credentialReference,
        ))?.isNotEmpty !=
        true) {
      throw const TranslationFailure('configuration', '此服务尚未保存密钥，请填写。');
    }
    if (_disposed) return;
    settings.save(next);
    _refresh();
    stage = _historicalResults
        ? ReaderTranslationStage.unavailable
        : ReaderTranslationStage.ready;
    message = _historicalResults
        ? '设置已保存。当前显示历史结果，需要重新识别成功后才能翻译。'
        : '设置已保存。点击“翻译”将文字发送到此服务。';
    _notify();
  }

  void _refresh() {
    final key = _key;
    if (key != null) {
      entries = _historicalResults
          ? store.savedResults(key, engine: config.engine)
          : store.entries(key, engine: config.engine);
    }
  }

  static String _errorMessage(Object error) {
    if (error is TranslationFailure) return error.message;
    if (error is FormatException) return error.message;
    if (error is TimeoutException) return '操作超时，请重试或缩小选区。';
    if (error is PlatformException) {
      return switch (error.code) {
        'cancelled' => '操作已取消。',
        'resources_not_ready' => '系统语言资源尚未准备好，请先下载语言。',
        'unsupported' => '当前系统不支持此翻译方式，可手动选择在线文本服务。',
        'busy' => '上一次识别或翻译仍在结束，请稍后重试。',
        _ => '系统文字服务未能完成操作，请重试。',
      };
    }
    return '翻译未能完成，请检查本机存储、服务配置或网络后重试。';
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    ++_generation;
    cancel();
    super.dispose();
  }
}
