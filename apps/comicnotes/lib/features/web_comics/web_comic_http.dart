import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:comicnotes_sources/comicnotes_sources.dart'
    show CancellationController, CancellationToken;
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

/// Each source session owns its sockets. No browser cookies or app credentials.
class WebComicHttp {
  final _client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 12)
    ..idleTimeout = const Duration(seconds: 10)
    ..maxConnectionsPerHost = 2
    ..userAgent = 'Manjian/1.0 (web comic reader)';
  final _lifetime = CancellationController();
  bool _closed = false;
  int _active = 0;

  Future<({Uint8List bytes, int status, Map<String, String> headers})> read(
    String address, {
    required int limit,
    String method = 'GET',
    Map headers = const {},
    Object? data,
    CancellationToken? cancellation,
  }) async {
    if (_closed || _active >= 6) throw StateError(tr('书源请求已结束或过于频繁。'));
    if (!const {'GET', 'POST'}.contains(method)) {
      throw FormatException(tr('不支持此请求方式。'));
    }
    var uri = Uri.parse(address);
    HttpClientRequest? request;
    StreamIterator<List<int>>? bodyStream;
    final stopped = Completer<Never>();
    void stop([Object? cause]) {
      request?.abort();
      final stream = bodyStream;
      if (stream != null) unawaited(stream.cancel());
      if (!stopped.isCompleted) {
        stopped.completeError(cause ?? StateError(tr('请求已取消。')));
      }
    }

    final timer = Timer(
      const Duration(seconds: 22),
      () => stop(TimeoutException(tr('网站响应超时。'))),
    );
    final unsubscribe = cancellation?.onCancel(stop);
    final release = _lifetime.token.onCancel(stop);
    Future<({Uint8List bytes, int status, Map<String, String> headers})>
    run() async {
      for (var redirects = 0; redirects < 5; redirects++) {
        if (uri.scheme != 'https' ||
            uri.host.isEmpty ||
            uri.userInfo.isNotEmpty ||
            uri.toString().length > 8192) {
          throw FormatException(tr('仅支持 HTTPS 书源地址。'));
        }
        final req = request = await _client.openUrl(method, uri);
        if (_closed || stopped.isCompleted) {
          req.abort();
          throw StateError(tr('请求已取消。'));
        }
        req.followRedirects = false;
        for (final entry in headers.entries) {
          final key = entry.key.toString().toLowerCase();
          if (const {
            'accept',
            'accept-language',
            'content-type',
            'referer',
            'origin',
            'user-agent',
          }.contains(key)) {
            req.headers.set(key, entry.value.toString());
          }
        }
        if (method == 'POST' && data != null) {
          if (data is! String && req.headers.contentType == null) {
            req.headers.contentType = ContentType.json;
          }
          final body = data;
          req.add(utf8.encode(body is String ? body : jsonEncode(body)));
        }
        final response = await req.close();
        if (stopped.isCompleted) {
          await response.listen(null).cancel();
          throw StateError(tr('请求已取消。'));
        }
        final location = response.headers.value('location');
        if (response.isRedirect && location != null) {
          await response.listen(null).cancel();
          uri = uri.resolve(location);
          req.abort();
          headers = const {};
          if (response.statusCode == 303) {
            method = 'GET';
            data = null;
          }
          if (method != 'GET') throw FormatException(tr('不支持重定向此请求。'));
          continue;
        }
        final bytes = BytesBuilder(copy: false);
        if (response.contentLength > limit) {
          await response.listen(null).cancel();
          throw FormatException(tr('网站响应超过大小限制。'));
        }
        final stream = bodyStream = StreamIterator<List<int>>(response);
        while (await stream.moveNext()) {
          final part = stream.current;
          if (part.length > limit - bytes.length) {
            throw FormatException(tr('网站响应超过大小限制。'));
          }
          bytes.add(part);
        }
        final fields = <String, String>{};
        response.headers.forEach((key, value) {
          if (key != 'set-cookie') fields[key] = value.join(', ');
        });
        return (
          bytes: bytes.takeBytes(),
          status: response.statusCode,
          headers: fields,
        );
      }
      throw FormatException(tr('网站重定向次数过多。'));
    }

    _active++;
    try {
      return await Future.any([run(), stopped.future]);
    } catch (_) {
      request?.abort();
      rethrow;
    } finally {
      _active--;
      timer.cancel();
      release();
      await bodyStream?.cancel();
      unsubscribe?.call();
    }
  }

  void close() {
    _closed = true;
    _lifetime.cancel();
    _client.close(force: true);
  }
}
