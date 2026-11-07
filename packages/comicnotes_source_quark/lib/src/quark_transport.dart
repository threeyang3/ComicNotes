part of '../comicnotes_source_quark.dart';

/// One HTTP hop with redirects disabled. The caller owns the returned response.
abstract interface class QuarkTransport {
  Future<QuarkResponse> send(
    String method,
    Uri uri, {
    required Map<String, String> headers,
    String? body,
    required CancellationToken cancellation,
  });

  void close();
}

final class QuarkResponse {
  QuarkResponse({
    required this.statusCode,
    required this.body,
    Map<String, List<String>> headers = const {},
    Future<void> Function()? onClose,
  }) : _headers = {
         for (final entry in headers.entries)
           entry.key.toLowerCase(): entry.value,
       },
       _onClose = onClose;

  final int statusCode;
  final Stream<List<int>> body;
  final Map<String, List<String>> _headers;
  final Future<void> Function()? _onClose;
  bool _closed = false;

  List<String> values(String name) => _headers[name.toLowerCase()] ?? const [];

  String? header(String name) {
    final matches = values(name);
    return matches.length == 1 ? matches.single : null;
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _onClose?.call();
  }
}

final class HttpQuarkTransport implements QuarkTransport {
  HttpQuarkTransport()
    : _client = HttpClient()
        ..autoUncompress = false
        ..connectionTimeout = _timeout
        ..userAgent = _userAgent;

  static const _timeout = Duration(seconds: 30);
  final HttpClient _client;

  @override
  Future<QuarkResponse> send(
    String method,
    Uri uri, {
    required Map<String, String> headers,
    String? body,
    required CancellationToken cancellation,
  }) async {
    cancellation.throwIfCancelled();
    HttpClientRequest? request;
    var stopped = false;
    void abort() {
      stopped = true;
      request?.abort();
    }

    final remove = cancellation.onCancel(abort);
    try {
      final opened = await cancellation.wait(
        _client
            .openUrl(method, uri)
            .then((value) {
              request = value;
              if (stopped) value.abort();
              return value;
            })
            .timeout(_timeout),
      );
      opened.followRedirects = false;
      headers.forEach(opened.headers.set);
      if (body != null) {
        final bytes = utf8.encode(body);
        opened.contentLength = bytes.length;
        opened.add(bytes);
      }
      final response = await cancellation.wait(
        opened
            .close()
            .then((value) {
              if (stopped) _discard(value);
              return value;
            })
            .timeout(_timeout),
      );
      final responseHeaders = <String, List<String>>{};
      response.headers.forEach((key, value) => responseHeaders[key] = value);
      var started = false;
      final iterator = StreamIterator<List<int>>(response);
      Stream<List<int>> stream() async* {
        started = true;
        try {
          while (await cancellation.wait(
            iterator.moveNext().timeout(_timeout),
          )) {
            cancellation.throwIfCancelled();
            yield iterator.current;
          }
        } catch (error) {
          cancellation.throwIfCancelled();
          throw _networkError(error);
        } finally {
          await _cancelBody(iterator);
        }
      }

      return QuarkResponse(
        statusCode: response.statusCode,
        headers: responseHeaders,
        body: stream(),
        onClose: () async {
          remove();
          if (started) {
            await _cancelBody(iterator);
          } else {
            _discard(response);
          }
        },
      );
    } catch (error) {
      remove();
      abort();
      cancellation.throwIfCancelled();
      throw _networkError(error);
    }
  }

  @override
  void close() => _client.close(force: true);

  static void _discard(HttpClientResponse response) {
    unawaited(
      response
          .listen(null, onError: (Object _) {})
          .cancel()
          .catchError((Object _) {}),
    );
  }

  static Future<void> _cancelBody(StreamIterator<List<int>> iterator) async {
    try {
      await iterator.cancel();
    } on Exception {
      // A socket may already have been aborted.
    }
  }
}

SourceException _networkError(Object error) => switch (error) {
  SourceException() => error,
  TimeoutException() => const SourceException(
    kind: SourceErrorKind.timeout,
    message: '夸克网盘响应超时，请重试。',
    retryable: true,
  ),
  SocketException() => const SourceException(
    kind: SourceErrorKind.offline,
    message: '无法连接夸克网盘，请检查网络。',
    retryable: true,
  ),
  _ => _badResponse,
};

Future<Uint8List> _readBounded(
  QuarkResponse response,
  int limit,
  CancellationToken cancellation,
) async {
  final bytes = BytesBuilder(copy: false);
  final iterator = StreamIterator(response.body);
  try {
    while (await cancellation.wait(iterator.moveNext())) {
      final chunk = iterator.current;
      if (chunk.length > limit - bytes.length) throw _badResponse;
      bytes.add(chunk);
    }
    cancellation.throwIfCancelled();
    return bytes.takeBytes();
  } catch (error) {
    cancellation.throwIfCancelled();
    throw _networkError(error);
  } finally {
    await HttpQuarkTransport._cancelBody(iterator);
  }
}
