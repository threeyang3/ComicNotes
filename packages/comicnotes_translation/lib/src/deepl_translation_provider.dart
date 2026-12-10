import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:comicnotes_l10n/comicnotes_l10n.dart';

import 'chat_completions_provider.dart';
import 'japanese_lookup.dart';
import 'models.dart';
import 'translation_provider.dart';

/// Official DeepL text translation, deliberately separate from AI explanation.
/// Construction does not contact the service. Only source text and the fixed
/// language pair are sent; region IDs remain local and are matched by order.
final class DeepLTranslationProvider implements TranslationProvider {
  DeepLTranslationProvider({
    required this.endpoint,
    required String apiKey,
    this.timeout = const Duration(seconds: 40),
    TranslationHttpTransport? transport,
  }) : _apiKey = apiKey.trim(),
       _transport = transport ?? IoTranslationHttpTransport() {
    validateEndpoint(endpoint);
    if (!RegExp(r'^[\x21-\x7e]{1,4096}$').hasMatch(_apiKey) ||
        timeout <= Duration.zero ||
        timeout > const Duration(minutes: 2)) {
      throw TranslationFailure('configuration', tr('请填写有效的 DeepL API 密钥。'));
    }
  }

  static const apiEndpoint = 'https://api.deepl.com/v2/translate';
  static const freeApiEndpoint = 'https://api-free.deepl.com/v2/translate';
  static const protocolVersion = 'deepl-ja-zh-hans-v1';
  static const maximumPageItems = 256;
  static const maximumPageCharacters = 64000;
  static const maximumItemCharacters =
      JapaneseLookupRequest.maximumTranslationCharacters;
  static const maximumTranslatedItemCharacters = 16000;
  static const maximumBatchItems = 24;
  static const maximumBatchCharacters = 12000;
  static const maximumRequestBytes = 128 * 1024;

  final Uri endpoint;
  final Duration timeout;
  final String _apiKey;
  final TranslationHttpTransport _transport;
  TranslationCancellation? _active;
  bool _closed = false;

  static void validateEndpoint(Uri endpoint) {
    if (endpoint.scheme != 'https' ||
        !const {
          'api.deepl.com',
          'api-free.deepl.com',
        }.contains(endpoint.host) ||
        endpoint.port != 443 ||
        endpoint.path != '/v2/translate' ||
        endpoint.userInfo.isNotEmpty ||
        endpoint.hasQuery ||
        endpoint.hasFragment) {
      throw TranslationFailure(
        'configuration',
        tr('请选择 DeepL 官方标准 API 或 API Free 地址。'),
      );
    }
  }

  static TranslationEngine engineFor({required Uri endpoint}) {
    validateEndpoint(endpoint);
    return TranslationEngine(
      id: 'deepl:${translationDigest(endpoint.toString())}',
      model: 'default',
      promptVersion: protocolVersion,
    );
  }

  @override
  TranslationEngine get engine => engineFor(endpoint: endpoint);

  @override
  Future<Map<String, String>> translate(
    List<TranslationText> items, {
    required TranslationCancellation cancellation,
  }) async {
    cancellation.throwIfCancelled();
    if (_closed) throw TranslationCancelled();
    if (_active != null) {
      throw TranslationFailure('busy', tr('请等待当前 DeepL 翻译完成，或先取消。'));
    }
    if (items.length > maximumPageItems) {
      throw TranslationFailure('input', tr('当前页文字过多，请改用框选翻译。'));
    }
    // Validate and snapshot every item before the first billed call. A caller
    // changing its list during I/O cannot change a later batch or its mapping.
    final input = List<TranslationText>.unmodifiable(items);
    final ids = <String>{};
    var characters = 0;
    for (final item in input) {
      characters += item.text.length;
      if (!RegExp(r'^[A-Za-z0-9_-]{1,128}$').hasMatch(item.id) ||
          !ids.add(item.id) ||
          item.text.trim().isEmpty ||
          item.text.length > maximumItemCharacters) {
        throw TranslationFailure('input', tr('翻译条目为空、过长或编号无效，请缩小选区。'));
      }
    }
    if (characters > maximumPageCharacters) {
      throw TranslationFailure('input', tr('当前页文字过多，请改用框选翻译。'));
    }
    if (input.isEmpty) return const {};
    final batches = <({List<TranslationText> items, String body})>[];
    var batch = <TranslationText>[];
    var batchCharacters = 0;
    void finishBatch() {
      if (batch.isEmpty) return;
      final body = jsonEncode({
        'text': [for (final item in batch) item.text],
        'source_lang': 'JA',
        'target_lang': 'ZH-HANS',
      });
      if (utf8.encode(body).length > maximumRequestBytes) {
        throw TranslationFailure('input', tr('DeepL 翻译请求过大，请缩小选区。'));
      }
      batches.add((items: batch, body: body));
      batch = [];
      batchCharacters = 0;
    }

    for (final item in input) {
      if (batch.isNotEmpty &&
          (batch.length >= maximumBatchItems ||
              batchCharacters + item.text.length > maximumBatchCharacters)) {
        finishBatch();
      }
      batch.add(item);
      batchCharacters += item.text.length;
    }
    finishBatch();

    _active = cancellation;
    try {
      final result = <String, String>{};
      for (final batch in batches) {
        cancellation.throwIfCancelled();
        final response = await _send(batch.body, cancellation);
        cancellation.throwIfCancelled();
        result.addAll(decodeResponse(response, batch.items));
      }
      cancellation.throwIfCancelled();
      return Map.unmodifiable(result);
    } finally {
      _active = null;
    }
  }

  Future<String> _send(
    String body,
    TranslationCancellation cancellation,
  ) async {
    final TranslationHttpResponse response;
    final attemptCancellation = TranslationCancellation();
    final unlink = cancellation.onCancel(attemptCancellation.cancel);
    try {
      response = await Future.any([
        _transport.post(
          endpoint,
          headers: {
            HttpHeaders.authorizationHeader: 'DeepL-Auth-Key $_apiKey',
            HttpHeaders.contentTypeHeader: 'application/json; charset=utf-8',
          },
          body: body,
          timeout: timeout,
          cancellation: attemptCancellation,
        ),
        attemptCancellation.whenCancelled.then<TranslationHttpResponse>(
          (_) => throw TranslationCancelled(),
        ),
      ]).timeout(timeout);
    } on TimeoutException {
      // Stop only this attempt's I/O without signalling user cancellation or
      // permanently closing the provider so subsequent retries still work.
      attemptCancellation.cancel();
      throw TranslationFailure(
        'timeout',
        tr('DeepL 翻译请求超时，请手动重试。'),
        retryable: true,
      );
    } on TranslationFailure {
      rethrow;
    } on Object {
      cancellation.throwIfCancelled();
      throw TranslationFailure(
        'network',
        tr('无法连接 DeepL，请检查网络后重试。'),
        retryable: true,
      );
    } finally {
      unlink();
    }
    cancellation.throwIfCancelled();
    if (response.statusCode == 200) return response.body;
    // Never automatically repeat a potentially billed request, and never put
    // the server's body (which may echo text or credentials) into an error.
    throw TranslationFailure(
      'http_${response.statusCode}',
      switch (response.statusCode) {
        301 || 302 || 307 || 308 => tr('DeepL 返回了重定向，为保护密钥已中止，请检查接口地址。'),
        401 || 403 => tr('DeepL 拒绝访问，请检查 API 密钥及其对应的标准 API / API Free 地址。'),
        413 => tr('DeepL 翻译请求过大，请缩小选区。'),
        429 => tr('DeepL 请求过快，请稍后手动重试。'),
        456 => tr('DeepL 字符额度或费用上限已用尽，请检查账户额度。'),
        529 => tr('DeepL 服务当前繁忙，请稍后手动重试。'),
        >= 500 => tr('DeepL 暂时不可用，请稍后手动重试。'),
        _ => tr('DeepL 未接受请求，请检查 API 设置。'),
      },
      retryable: response.statusCode == 429 || response.statusCode >= 500,
    );
  }

  /// DeepL returns translations in input order. Reject the entire response if
  /// the number or shape differs; never shift a shorter reply onto other boxes.
  static Map<String, String> decodeResponse(
    String response,
    List<TranslationText> items,
  ) {
    try {
      if (utf8.encode(response).length >
          IoTranslationHttpTransport.maximumResponseBytes) {
        throw const FormatException();
      }
      final decoded = jsonDecode(response);
      if (decoded is! Map || decoded['translations'] is! List) {
        throw const FormatException();
      }
      final values = decoded['translations'] as List;
      if (values.length != items.length) throw const FormatException();
      final result = <String, String>{};
      for (var index = 0; index < items.length; index++) {
        final value = values[index];
        if (value is! Map || value['text'] is! String) {
          throw const FormatException();
        }
        final text = (value['text'] as String).trim();
        if (text.isEmpty || text.length > maximumTranslatedItemCharacters) {
          throw const FormatException();
        }
        result[items[index].id] = text;
      }
      return result;
    } on Object {
      throw TranslationFailure('protocol', tr('DeepL 译文条目不完整、格式不正确或过长，未采用。'));
    }
  }

  @override
  void close() {
    if (_closed) return;
    _closed = true;
    _active?.cancel();
    _transport.close();
  }
}
