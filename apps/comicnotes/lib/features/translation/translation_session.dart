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
import 'translation_configuration.dart';
import 'translation_geometry.dart';
import 'translation_settings.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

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
    this.deeplFactory = _deepl,
    this.vocabulary,
    this.onRecognized,
  }) : ocr = ocr ?? NativeEditorial(),
       apple = apple ?? NativeTranslation() {
    _dataChanges = store.personalData?.changes.listen(_personalDataChanged);
  }

  final ReaderTranslationRequest request;
  final SqliteTranslationStore store;
  final SqliteVocabularyStore? vocabulary;

  /// Observes only the source text already recognized for the current page.
  /// A local index may opt in without requesting another page or translation.
  final void Function(TranslationOcrKey, List<TranslationBlock>)? onRecognized;
  final TranslationSettingsStore settings;
  final NativeEditorial ocr;
  final NativeTranslation apple;
  final KeychainCredentialStore credentials;
  final TranslationProvider Function(TranslationSettings, String) onlineFactory;
  final TranslationProvider Function(TranslationSettings, String) deeplFactory;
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
  StreamSubscription<PersonalDataChange>? _dataChanges;
  String? get pageDigest => _key?.pageDigest;

  static TranslationProvider _online(TranslationSettings value, String key) =>
      ChatCompletionsTranslationProvider(
        endpoint: Uri.parse(value.endpoint),
        model: value.model,
        apiKey: key,
        translationPrompt: value.translationPrompt,
        explanationPrompt: value.explanationPrompt,
      );

  static TranslationProvider _deepl(TranslationSettings value, String key) =>
      DeepLTranslationProvider(
        endpoint: Uri.parse(value.deeplEndpoint),
        apiKey: key,
      );

  bool _valid(int generation) =>
      !_disposed &&
      generation == _generation &&
      request.isCurrent() &&
      !(_cancellation?.isCancelled ?? false);

  void _check(int generation) {
    if (!_valid(generation)) throw TranslationCancelled();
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
        token.whenCancelled.then<T>((_) => throw TranslationCancelled()),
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

  bool _configuring = false;

  ReaderTranslationStage _stageForCurrentState() {
    if (_historicalResults) return ReaderTranslationStage.unavailable;
    if (_key == null) return ReaderTranslationStage.unconfigured;
    if (entries.isEmpty) return ReaderTranslationStage.empty;
    if (config.provider == ReadingTranslationProvider.online &&
        !config.onlineConfigured) {
      return ReaderTranslationStage.unconfigured;
    }
    return ReaderTranslationStage.ready;
  }

  Future<void> _run(Future<void> Function(int) work) async {
    if (_disposed || busy || _configuring) return;
    final generation = ++_generation;
    _cancellation = TranslationCancellation();
    busy = true;
    message = null;
    _notify();
    try {
      _check(generation);
      await work(generation);
    } on TranslationCancelled {
      if (!_disposed && generation == _generation) {
        stage = ReaderTranslationStage.cancelled;
        message = tr('已取消。已保存的结果和人工修订仍保留。');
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
    settings.reload();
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
      throw TranslationFailure(
        'image_size',
        tr('页面图片为空或超过 32 MiB，暂时无法识别。请使用较小的页面副本。'),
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
          '${capabilities.engine == 'apple-vision' ? 'vision' : capabilities.engine}'
          '-${capabilities.configurationVersion}'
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
        _refresh();
        stage = ReaderTranslationStage.unavailable;
        final windows = defaultTargetPlatform == TargetPlatform.windows;
        if (entries.isEmpty) {
          message = windows
              ? windowsJapaneseOcrHint
              : tr('当前系统的文字识别不支持日文，请在支持日文识别的系统上使用此功能。');
        } else {
          final history = tr('当前系统的文字识别不支持日文。以下为以前保存的结果，可复制和定位；重新识别后可继续修订和翻译。');
          message = windows ? '$history\n$windowsJapaneseOcrHint' : history;
        }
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
      if (result.engine != capabilities.engine ||
          result.revision != capabilities.revision ||
          result.configurationVersion != capabilities.configurationVersion) {
        throw FormatException(tr('文字识别配置已改变，请重试。'));
      }
      blocks = translationBlocksFromOcr(result);
      store.saveOcr(key, blocks);
    }
    _refresh();
    _reportRecognized();
    if (entries.isEmpty) {
      stage = ReaderTranslationStage.empty;
      message = tr('没有识别到日文。可放大后框选更小区域，或调整页面旋转后重试。');
      return;
    }
    // Online requests always require the visible Translate action, including
    // after opening a previously configured panel. Cached results still appear.
    switch (config.provider) {
      case ReadingTranslationProvider.online:
        stage = config.onlineConfigured
            ? ReaderTranslationStage.ready
            : ReaderTranslationStage.unconfigured;
        message = config.onlineConfigured
            ? tr('点击“翻译”将识别文字发送到所配置的 AI 服务。')
            : tr('请先配置 AI 文本翻译服务。');
        return;
      case ReadingTranslationProvider.deepl:
        stage = ReaderTranslationStage.ready;
        message = tr('点击“翻译”将识别文字发送到 DeepL；首次使用请先配置 API 密钥。');
        return;
      case ReadingTranslationProvider.apple:
        await _translate(generation, requested: config);
    }
  });

  Future<void> translate({String? blockId, bool force = false}) {
    final requested = config;
    return _run(
      (generation) => _translate(
        generation,
        requested: requested,
        blockId: blockId,
        force: force,
      ),
    );
  }

  Future<void> _translate(
    int generation, {
    required TranslationSettings requested,
    bool afterPreparation = false,
    String? blockId,
    bool force = false,
  }) async {
    final key = _key;
    if (_historicalResults) {
      stage = ReaderTranslationStage.unavailable;
      message = tr('当前显示以前保存的结果。需要重新识别成功后才能修订和翻译。');
      return;
    }
    if (key == null) {
      stage = ReaderTranslationStage.unconfigured;
      message = tr('请先识别当前页面。');
      return;
    }
    // Consent applies to the operation that started here. A different window
    // may have changed the file without updating our in-memory preferences.
    // Recheck before picking a cache, reading a key or sending any text.
    _check(generation);
    settings.reload();
    final value = config;
    final engine = value.engine;
    _refresh();
    if (settings.loadWarning case final warning?) {
      stage = ReaderTranslationStage.unconfigured;
      message = warning;
      return;
    }
    if (value.provider != requested.provider ||
        engine.cacheKey != requested.engine.cacheKey) {
      stage = ReaderTranslationStage.ready;
      message = afterPreparation
          ? tr('系统语言资源已准备。翻译服务已改变，请点击“翻译”继续。')
          : tr('翻译服务已改变，请确认后再点击“翻译”。');
      return;
    }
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
      message = entries.isEmpty ? tr('请先识别当前页面。') : tr('已显示保存的译文。');
      return;
    }
    stage = ReaderTranslationStage.checking;
    _notify();
    switch (value.provider) {
      case ReadingTranslationProvider.apple:
        appleAvailability = await _wait(
          apple.availability().timeout(const Duration(seconds: 20)),
          generation,
        );
        if (appleAvailability!.status != NativeTranslationStatus.installed) {
          stage = ReaderTranslationStage.unavailable;
          message = appleAvailability!.message;
          return;
        }
      case ReadingTranslationProvider.online:
        if (!value.onlineConfigured) {
          stage = ReaderTranslationStage.unconfigured;
          message = tr('请先填写 AI 服务地址、模型和密钥。');
          return;
        }
        final secret = await _wait(
          credentials.readSecret(value.credentialReference),
          generation,
        );
        if (secret == null || secret.trim().isEmpty) {
          stage = ReaderTranslationStage.unconfigured;
          message = tr('当前 AI 服务尚未保存密钥，请在翻译设置中填写。');
          return;
        }
        _provider = onlineFactory(value, secret);
      case ReadingTranslationProvider.deepl:
        final secret = await _wait(
          credentials.readSecret(value.deeplCredentialReference),
          generation,
        );
        if (secret == null || secret.trim().isEmpty) {
          stage = ReaderTranslationStage.unconfigured;
          message = tr('DeepL 尚未保存 API 密钥，请在 DeepL 设置中填写。');
          return;
        }
        _provider = deeplFactory(value, secret);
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
            ? apple
                  .translate(
                    items: {for (final item in items) item.id: item.text},
                  )
                  .timeout(const Duration(seconds: 60))
            : _provider!.translate(items, cancellation: _cancellation!),
        generation,
        timing: 'translation_batch',
      );
      _check(generation);
      final updates = <String, ({int expectedSourceRevision, String text})>{};
      for (final entry in batch) {
        final text = translated[entry.block.id];
        if (text == null) throw FormatException(tr('译文条目不完整，未采用。'));
        updates[entry.block.id] = (
          expectedSourceRevision: entry.sourceRevision,
          text: text,
        );
      }
      final accepted = store.saveTranslationBatch(
        key,
        engine: engine,
        translations: updates,
      );
      superseded += batch.length - accepted.length;
      completed += batch.length;
      _refresh();
      _notify();
    }
    stage = ReaderTranslationStage.ready;
    message = superseded == 0
        ? tr('翻译完成。文字顺序按位置整理，可框选小区域核对。')
        : trf('{superseded} 条原文在处理期间已改变，旧译文未采用。请核对后重新翻译。', {
            'superseded': superseded,
          });
  }

  Future<void> prepareApple() => _run((generation) async {
    final requested = config;
    if (requested.provider != ReadingTranslationProvider.apple) return;
    stage = ReaderTranslationStage.preparing;
    message = usesGoogleReadingTranslation
        ? tr('正在下载本机翻译语言包…')
        : tr('正在准备日文和中文语言资源。');
    _notify();
    await _wait(apple.prepare(), generation);
    await _translate(generation, requested: requested, afterPreparation: true);
  });

  void cancel() {
    _cancellation?.cancel();
    _provider?.close();
    unawaited(ocr.cancel().catchError((Object _) {}));
    unawaited(apple.cancel().catchError((Object _) {}));
  }

  void selectProvider(ReadingTranslationProvider provider) {
    if (busy || _configuring || _disposed) return;
    settings.reload();
    settings.save(config.copyWith(provider: provider));
    _refresh();
    stage = _stageForCurrentState();
    message = _historicalResults
        ? tr('当前显示以前保存的结果。需要重新识别成功后才能修订和翻译。')
        : switch (provider) {
            ReadingTranslationProvider.apple => tr('点击“翻译”检查系统语言资源并继续。'),
            ReadingTranslationProvider.online => tr('AI 服务只接收识别文字，点击“翻译”后发送。'),
            ReadingTranslationProvider.deepl => tr('DeepL 只接收识别文字，点击“翻译”后发送。'),
          };
    _notify();
  }

  void editSource(String blockId, String? text) {
    if (busy || _disposed || _key == null || _historicalResults) return;
    _saveSource(blockId, text);
  }

  void _saveSource(String blockId, String? text, {String? expectedToken}) {
    store.editSource(_key!, blockId, text, expectedToken: expectedToken);
    _refresh();
    _reportRecognized();
    message = tr('原文修订已保存；旧译文会标记为待更新。');
    _notify();
  }

  String? correctionToken(String blockId) {
    final key = _key;
    return key == null ? null : store.correctionToken(key, blockId);
  }

  bool correctionHasConflict(String blockId) {
    final key = _key;
    return key != null && store.correctionHasConflict(key, blockId);
  }

  /// Commits while the editor is still open. Rejecting a stale snapshot leaves
  /// its draft available for copying and comparison in the same dialog.
  void editCorrection(
    String blockId,
    String? text, {
    required bool source,
    String? expectedToken,
  }) {
    if (busy ||
        _disposed ||
        _key == null ||
        _historicalResults ||
        !request.isCurrent()) {
      throw TranslationFailure(
        'unavailable',
        tr('当前页面暂时不能保存修订，请重新打开后核对；草稿仍保留。'),
      );
    }
    if (expectedToken != null && correctionToken(blockId) != expectedToken) {
      throw PersonalDataConflictException();
    }
    if (source) {
      _saveSource(blockId, text, expectedToken: expectedToken);
    } else {
      _saveTranslation(blockId, text, expectedToken: expectedToken);
    }
  }

  void editTranslation(String blockId, String? text) {
    if (busy || _disposed || _key == null || _historicalResults) return;
    _saveTranslation(blockId, text);
  }

  void _saveTranslation(String blockId, String? text, {String? expectedToken}) {
    store.editTranslation(_key!, blockId, text, expectedToken: expectedToken);
    _refresh();
    message = text == null ? tr('已恢复显示机器译文。') : tr('人工译文已保存，重译不会覆盖。');
    _notify();
  }

  void clearMachineCaches() {
    if (busy || _disposed) return;
    store.clearMachineCaches();
    if (request.isCurrent()) request.onClearMachineOverlays?.call();
    ocrCacheHit = false;
    _refresh();
    stage = entries.isEmpty
        ? ReaderTranslationStage.empty
        : ReaderTranslationStage.ready;
    message = tr('本机识别与机器译文缓存已清理，人工修订仍保留。');
    _notify();
  }

  Future<bool> hasSavedOnlineKey() async =>
      hasTranslationCredential(config, credentials);

  Future<bool> hasSavedDeepLKey({String? endpoint}) async =>
      hasDeepLCredential(config.copyWith(deeplEndpoint: endpoint), credentials);

  Future<void> configureDeepL({
    required String endpoint,
    String? apiKey,
    bool deleteKey = false,
  }) async {
    if (busy || _configuring || _disposed) return;
    _configuring = true;
    try {
      await configureDeepLService(
        settings: settings,
        credentials: credentials,
        edit: DeepLTranslationConfiguration(
          endpoint: endpoint,
          apiKey: apiKey,
          deleteKey: deleteKey,
        ),
        isCurrent: () => !_disposed && request.isCurrent(),
      );
      if (_disposed || busy || !request.isCurrent()) return;
      if (deleteKey) {
        message = tr('所选 DeepL 服务的密钥已删除。');
        _notify();
        return;
      }
      _refresh();
      stage = _stageForCurrentState();
      message = _historicalResults
          ? tr('设置已保存。当前显示历史结果，需要重新识别成功后才能翻译。')
          : switch (config.provider) {
              ReadingTranslationProvider.apple => tr('DeepL 设置已保存。页面仍使用系统翻译。'),
              ReadingTranslationProvider.online => tr(
                'DeepL 设置已保存。页面仍使用 AI 翻译。',
              ),
              ReadingTranslationProvider.deepl => tr(
                'DeepL 设置已保存。点击“翻译”将文字发送到 DeepL。',
              ),
            };
      _notify();
    } finally {
      _configuring = false;
    }
  }

  Future<void> configureOnline({
    required String endpoint,
    required String model,
    String? apiKey,
    bool deleteKey = false,
    String? translationPrompt,
    String? explanationPrompt,
  }) async {
    if (busy || _configuring || _disposed) return;
    _configuring = true;
    try {
      await configureTranslationService(
        settings: settings,
        credentials: credentials,
        edit: OnlineTranslationConfiguration(
          endpoint: endpoint,
          model: model,
          apiKey: apiKey,
          deleteKey: deleteKey,
          translationPrompt: translationPrompt ?? config.translationPrompt,
          explanationPrompt: explanationPrompt ?? config.explanationPrompt,
        ),
        isCurrent: () => !_disposed && request.isCurrent(),
      );
      if (_disposed || busy || !request.isCurrent()) return;
      if (deleteKey) {
        message = tr('所选服务的密钥已删除。');
        _notify();
        return;
      }
      _refresh();
      stage = _stageForCurrentState();
      message = _historicalResults
          ? tr('设置已保存。当前显示历史结果，需要重新识别成功后才能翻译。')
          : switch (config.provider) {
              ReadingTranslationProvider.apple => tr(
                'AI 设置已保存。页面仍使用系统翻译；可在词句查询中按需使用 AI 讲解。',
              ),
              ReadingTranslationProvider.online => tr(
                'AI 设置已保存。点击“翻译”将文字发送到此服务。',
              ),
              ReadingTranslationProvider.deepl => tr(
                'AI 设置已保存。页面仍使用 DeepL；可在词句查询中按需使用 AI 讲解。',
              ),
            };
      _notify();
    } finally {
      _configuring = false;
    }
  }

  void _refresh() {
    final key = _key;
    if (key != null) {
      entries = _historicalResults
          ? store.savedResults(key, engine: config.engine)
          : store.entries(key, engine: config.engine);
    }
  }

  void _personalDataChanged(PersonalDataChange change) {
    if (_disposed ||
        _key == null ||
        !request.isCurrent() ||
        !change.kinds.contains('translation-correction')) {
      return;
    }
    try {
      final before = entries;
      _refresh();
      final sourceChanged =
          before.length != entries.length ||
          Iterable<int>.generate(entries.length).any(
            (index) =>
                before[index].block.id != entries[index].block.id ||
                before[index].block.region != entries[index].block.region ||
                before[index].effectiveSource != entries[index].effectiveSource,
          );
      if (sourceChanged) _reportRecognized();
    } catch (_) {
      message = tr('修订已保存，但当前页面未能刷新，请重新打开查看。');
    }
    _notify();
  }

  void _reportRecognized() {
    final key = _key;
    final observer = onRecognized;
    if (key == null || observer == null || _disposed || _historicalResults) {
      return;
    }
    try {
      observer(key, [
        for (final entry in entries)
          TranslationBlock(
            id: entry.block.id,
            text: entry.effectiveSource,
            region: entry.block.region,
            confidence: entry.block.confidence,
          ),
      ]);
    } catch (_) {
      // Saving a human edit has already succeeded. An optional index failure
      // must not report that the user's correction failed to persist.
      developer.log(
        'Recognized-text observer failed',
        name: 'comicnotes.translation',
      );
    }
  }

  static String _errorMessage(Object error) {
    if (error is TranslationFailure) return error.message;
    if (error is FormatException) return error.message;
    if (error is TimeoutException) return tr('操作超时，请重试或缩小选区。');
    if (error is PlatformException) {
      return switch (error.code) {
        'cancelled' => tr('操作已取消。'),
        'resources_not_ready' => tr('系统语言资源尚未准备好，请先下载语言。'),
        'unsupported' => tr('当前系统不支持此翻译方式，可手动选择在线文本服务。'),
        'busy' => tr('上一次识别或翻译仍在结束，请稍后重试。'),
        _ => tr('系统文字服务未能完成操作，请重试。'),
      };
    }
    return tr('翻译未能完成，请检查本机存储、服务配置或网络后重试。');
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    unawaited(_dataChanges?.cancel());
    ++_generation;
    cancel();
    super.dispose();
  }
}
