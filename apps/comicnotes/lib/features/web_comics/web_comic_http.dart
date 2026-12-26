import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:comicnotes_sources/comicnotes_sources.dart'
    show CancellationController, CancellationToken;
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

const _maxAddressLength = 8192;

bool _allowed(Uri uri) =>
    uri.scheme == 'https' &&
    uri.host.isNotEmpty &&
    uri.userInfo.isEmpty &&
    uri.toString().length <= _maxAddressLength;

/// Use the same address rules for imports, covers and page requests.
Uri? parseWebSourceUri(Object? address) {
  if (address is! String || address.length > _maxAddressLength) return null;
  final uri = Uri.tryParse(address);
  return uri != null && _allowed(uri) ? uri : null;
}

typedef WebComicResponse = ({
  Uint8List bytes,
  int status,
  Map<String, String> headers,
});

const _perOrigin = 2, _maxTransfers = 6;
typedef _ImageRequest = ({String origin, Completer<void> ready});

/// Keep excess work outside HttpClient.openUrl, which has no cancellation
/// handle while waiting for a socket. An idle CDN can serve a page even when
/// an earlier request is waiting for a different, saturated origin.
final class _ImageQueue {
  final _running = <_ImageRequest>{};
  final _waiting = <_ImageRequest>[];

  bool _available(_ImageRequest request) =>
      _running.length < _maxTransfers &&
      _running.where((r) => r.origin == request.origin).length < _perOrigin;

  _ImageRequest enter(String origin) {
    final request = (origin: origin, ready: Completer<void>());
    if (_available(request)) {
      _start(request);
    } else if (_waiting.length < _maxTransfers) {
      _waiting.add(request);
    } else {
      throw StateError(tr('书源请求已结束或过于频繁。'));
    }
    return request;
  }

  void _start(_ImageRequest request) {
    _running.add(request);
    request.ready.complete();
  }

  void leave(_ImageRequest request) {
    if (_waiting.remove(request)) {
      // Wake the cancelled caller to let it observe its stop signal.
      request.ready.complete();
      return;
    }
    if (!_running.remove(request)) return;
    final next = _waiting.indexWhere(_available);
    if (next >= 0) _start(_waiting.removeAt(next));
  }
}

/// Each source session owns its sockets. No browser cookies or app credentials.
class WebComicHttp {
  WebComicHttp({
    bool imageOnly = false,
    Duration imageIdleTimeout = const Duration(seconds: 7),
  }) : _imageOnly = imageOnly,
       _imageIdleTimeout = imageIdleTimeout,
       _queue = null;

  /// A reader-scoped connection pool for the official sites. Keep the
  /// connection idle between page turns without sending keep-alive traffic.
  WebComicHttp.websiteImages()
    : _imageOnly = true,
      _queue = _ImageQueue(),
      _imageIdleTimeout = const Duration(seconds: 7) {
    _client.idleTimeout = const Duration(seconds: 45);
  }

  static const requestTimeout = Duration(seconds: 22);
  final Duration _imageIdleTimeout;
  final _ImageQueue? _queue;

  // API and script sessions need error bodies. Page requests only need the
  // status, so don't download a site's HTML error page before showing Retry.
  final bool _imageOnly;
  final _client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 12)
    ..idleTimeout = const Duration(seconds: 10)
    ..maxConnectionsPerHost = _perOrigin
    ..userAgent = 'Manjian/1.0 (web comic reader)';
  final _lifetime = CancellationController();
  bool _closed = false;
  int _active = 0;

  Future<WebComicResponse> read(
    String address, {
    required int limit,
    String method = 'GET',
    Map headers = const {},
    Object? data,
    CancellationToken? cancellation,
    bool firstImageAttempt = false,
  }) async {
    cancellation?.throwIfCancelled();
    if (_closed || (_queue == null && _active >= _maxTransfers)) {
      throw StateError(tr('书源请求已结束或过于频繁。'));
    }
    if (!const {'GET', 'POST'}.contains(method)) {
      throw FormatException(tr('不支持此请求方式。'));
    }
    final initial = parseWebSourceUri(address);
    if (initial == null) throw FormatException(tr('仅支持 HTTPS 书源地址。'));
    _ImageRequest? slot;
    void releaseSlot() {
      if (slot case final current?) {
        _queue!.leave(current);
        slot = null;
      }
    }

    HttpClientRequest? request;
    StreamSubscription<List<int>>? bodyStream;
    Future<void>? cancelling;
    Future<void>? cancelBody() => cancelling ??= bodyStream?.cancel();
    final stopped = Completer<Never>();
    void stop([Object? cause]) {
      if (stopped.isCompleted) return;
      stopped.completeError(cause ?? StateError(tr('请求已取消。')));
      request?.abort();
      unawaited(cancelBody());
    }

    void timeout() => stop(TimeoutException(tr('网站响应超时。')));
    // A long wait for response headers can be normal on a cold CDN.
    // Detect a stalled body only after the server accepts the transfer.
    // The retry gets the rest of the page budget, without a second watchdog.
    final idle = firstImageAttempt ? Stopwatch() : null;
    Timer? watchdog;
    void checkProgress() {
      final remaining = _imageIdleTimeout - idle!.elapsed;
      if (remaining > Duration.zero) {
        watchdog = Timer(remaining, checkProgress);
      } else {
        timeout();
      }
    }

    final timer = Timer(WebComicHttp.requestTimeout, timeout);
    final unsubscribe = cancellation?.onCancel(stop);
    final release = _lifetime.token.onCancel(stop);
    Future<WebComicResponse> run() async {
      var uri = initial;
      late final visited = <(String, Uri)>{};
      for (var redirects = 0; redirects < 5; redirects++) {
        if (_closed || stopped.isCompleted) throw StateError(tr('请求已取消。'));
        if (_queue case final queue?) {
          final ticket = slot = queue.enter(uri.origin);
          if (!ticket.ready.isCompleted) await ticket.ready.future;
          if (_closed || stopped.isCompleted) throw StateError(tr('请求已取消。'));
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
          releaseSlot();
          // Fragments never reach the server. A 303 can change the method
          // while legitimately keeping the URL.
          visited.add((method, uri.removeFragment()));
          uri = uri.resolve(location);
          if (!_allowed(uri)) throw FormatException(tr('仅支持 HTTPS 书源地址。'));
          req.abort();
          headers = const {};
          if (response.statusCode == 303) {
            method = 'GET';
            data = null;
          }
          if (method != 'GET') throw FormatException(tr('不支持重定向此请求。'));
          if (visited.contains((method, uri.removeFragment()))) {
            throw FormatException(tr('网站重定向次数过多。'));
          }
          continue;
        }
        if (_imageOnly && response.statusCode != HttpStatus.ok) {
          await response.listen(null).cancel();
          return (
            bytes: Uint8List(0),
            status: response.statusCode,
            headers: {
              if (response.headers[HttpHeaders.retryAfterHeader]
                  case final values?)
                HttpHeaders.retryAfterHeader: values.join(', '),
            },
          );
        }
        final bytes = BytesBuilder(copy: false);
        if (response.contentLength > limit) {
          await response.listen(null).cancel();
          throw FormatException(tr('网站响应超过大小限制。'));
        }
        if (idle != null && response.statusCode == HttpStatus.ok) {
          idle.start();
          watchdog = Timer(_imageIdleTimeout, checkProgress);
        }
        // A StreamIterator pauses the HTTP socket between chunks. Keep one
        // subscription flowing and enforce the bound before retaining a chunk.
        final received = Completer<void>();
        bodyStream = response.listen(
          (part) {
            if (received.isCompleted || stopped.isCompleted) return;
            if (part.length > limit - bytes.length) {
              received.completeError(FormatException(tr('网站响应超过大小限制。')));
              unawaited(cancelBody());
              return;
            }
            idle?.reset();
            bytes.add(part);
          },
          onError: (Object error, StackTrace trace) {
            if (!received.isCompleted) received.completeError(error, trace);
          },
          onDone: () {
            if (!received.isCompleted) received.complete();
          },
          cancelOnError: true,
        );
        // Cancelling a subscription does not invoke its onDone callback.
        await Future.any<void>([received.future, stopped.future]);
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
      cancellation?.throwIfCancelled();
      rethrow;
    } finally {
      _active--;
      timer.cancel();
      watchdog?.cancel();
      release();
      unsubscribe?.call();
      try {
        await cancelBody();
      } finally {
        releaseSlot();
      }
    }
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _lifetime.cancel();
    _client.close(force: true);
  }
}
