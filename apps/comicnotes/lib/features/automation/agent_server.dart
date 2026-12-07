import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

typedef AgentToolHandler =
    Future<Map<String, Object?>> Function(
      String tool,
      Map<String, Object?> arguments,
    );

/// Business errors with messages and details safe to return to the client.
class AgentToolException implements Exception {
  const AgentToolException(
    this.code,
    this.message, {
    this.details = const {},
    this.statusCode = 400,
  });

  final String code, message;
  final Map<String, Object?> details;
  final int statusCode;
}

class AgentServer {
  AgentServer(this._handle, {this.port = defaultPort, this.onAuthenticated});

  static const defaultPort = 17383;
  static const _requestBytes = 1024 * 1024;
  static final _toolName = RegExp(r'^[a-z][a-z0-9_]{0,79}$');
  final int port;
  final AgentToolHandler _handle;
  final void Function()? onAuthenticated;
  HttpServer? _server;
  String? _token;
  DateTime? lastAuthenticatedAt;
  bool get listening => _server != null;
  Uri? get endpoint => _server == null
      ? null
      : Uri(scheme: 'http', host: '127.0.0.1', port: _server!.port);

  static const _maxConcurrentRequests = 16;
  int _inFlight = 0;

  Future<void> start(String token) async {
    if (_server != null) throw StateError('Agent server already started');
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
    _token = token;
    _server = server;
    server.idleTimeout = const Duration(seconds: 10);
    server.listen(
      (request) {
        if (_inFlight >= _maxConcurrentRequests) {
          request.response.statusCode = HttpStatus.serviceUnavailable;
          unawaited(request.response.close().catchError((Object _) {}));
          return;
        }
        _inFlight++;
        unawaited(
          _serve(request, server.port).whenComplete(() {
            _inFlight--;
          }),
        );
      },
      onError: (Object _, StackTrace _) {
        // Ignore transient local socket errors so the server stays alive.
      },
    );
  }

  void rotateToken(String token) {
    _token = token;
    lastAuthenticatedAt = null;
  }

  Future<void> close() async {
    final server = _server;
    _server = null;
    _token = null;
    lastAuthenticatedAt = null;
    await server?.close(force: true);
  }

  bool _authorized(String? header) {
    final token = _token;
    if (token == null || header == null) return false;
    final expected = 'Bearer $token';
    if (header.length != expected.length) return false;
    var difference = 0;
    for (var i = 0; i < expected.length; i++) {
      difference |= expected.codeUnitAt(i) ^ header.codeUnitAt(i);
    }
    return difference == 0;
  }

  Future<void> _serve(HttpRequest request, int port) async {
    final response = request.response;
    response.headers
      ..contentType = ContentType.json
      ..set(HttpHeaders.cacheControlHeader, 'no-store')
      ..set('X-Content-Type-Options', 'nosniff');
    try {
      final headers = request.headers;
      final host = headers[HttpHeaders.hostHeader];
      if (host?.length != 1 ||
          host!.single != '127.0.0.1:$port' ||
          headers['origin'] != null ||
          request.connectionInfo?.remoteAddress.isLoopback != true) {
        throw const AgentToolException(
          'local_only',
          'Only local non-browser clients can access the Manjian API.',
          statusCode: 403,
        );
      }
      final authorization = headers[HttpHeaders.authorizationHeader];
      final credential = authorization?.length == 1
          ? authorization!.single
          : null;
      if (!_authorized(credential)) throw _unauthorized;
      final path = request.uri.pathSegments;
      if (path.length != 3 ||
          path[0] != 'v1' ||
          path[1] != 'tools' ||
          !_toolName.hasMatch(path[2]) ||
          request.uri.hasQuery) {
        throw const AgentToolException(
          'route_not_found',
          'Use /v1/tools/<tool>.',
          statusCode: 404,
        );
      }
      if (request.method != 'POST') {
        response.headers.set(HttpHeaders.allowHeader, 'POST');
        throw const AgentToolException(
          'method_not_allowed',
          'Use POST with a JSON object.',
          statusCode: 405,
        );
      }
      if (headers.contentType?.mimeType != ContentType.json.mimeType) {
        throw const AgentToolException(
          'unsupported_media_type',
          'Use Content-Type: application/json.',
          statusCode: 415,
        );
      }
      final arguments = await _readArguments(request);
      if (!_authorized(credential)) throw _unauthorized;
      lastAuthenticatedAt = DateTime.now();
      onAuthenticated?.call();
      final result = await _handle(path[2], arguments);
      response.write(jsonEncode({'result': result}));
    } on AgentToolException catch (error) {
      _writeError(response, error);
    } on FormatException {
      _writeError(
        response,
        const AgentToolException(
          'invalid_arguments',
          'Invalid JSON arguments.',
        ),
      );
    } on TimeoutException {
      _writeError(
        response,
        const AgentToolException(
          'request_timeout',
          'The request body did not arrive in time.',
          statusCode: 408,
        ),
      );
    } catch (_) {
      _writeError(
        response,
        const AgentToolException(
          'internal_error',
          'Manjian could not complete the request.',
          statusCode: 500,
        ),
      );
    } finally {
      try {
        await response.close();
      } on IOException {
        // A client disconnect does not roll back a committed operation.
      }
    }
  }

  static const _unauthorized = AgentToolException(
    'unauthorized',
    'Copy the current Manjian Agent configuration and restart the MCP client.',
    statusCode: 401,
  );

  static const _bodyTooLarge = AgentToolException(
    'request_too_large',
    'The JSON request exceeds 1 MiB.',
    statusCode: 413,
  );

  Future<Map<String, Object?>> _readArguments(HttpRequest request) async {
    if (request.contentLength > _requestBytes) throw _bodyTooLarge;
    final bytes = BytesBuilder(copy: false);
    Future<void> collect() async {
      await for (final chunk in request) {
        if (chunk.length > _requestBytes - bytes.length) throw _bodyTooLarge;
        bytes.add(chunk);
      }
    }

    await collect().timeout(const Duration(seconds: 10));
    final decoded = jsonDecode(utf8.decode(bytes.takeBytes()));
    if (decoded is! Map<String, Object?>) {
      throw const FormatException('Expected a JSON object');
    }
    return decoded;
  }

  void _writeError(HttpResponse response, AgentToolException error) {
    response.statusCode = error.statusCode;
    response.write(
      jsonEncode({
        'error': {
          'code': error.code,
          'message': error.message,
          'details': error.details,
        },
      }),
    );
  }
}
