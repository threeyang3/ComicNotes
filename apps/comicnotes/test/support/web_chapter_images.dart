import 'dart:io';
import 'package:flutter_test/flutter_test.dart';

// Serve chapter pixels locally while exercising the real HTTPS page resolver.
class ChapterImageFixture extends HttpOverrides {
  ChapterImageFixture(this.port, {this.host = "test.mangafunb.fun"});
  final String host;
  final int port;
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      _ChapterImageClient(super.createHttpClient(context), port, host);
}

class _ChapterImageClient extends Fake implements HttpClient {
  _ChapterImageClient(this.client, this.port, this.host);
  final String host;
  final HttpClient client;
  final int port;
  @override
  Duration? connectionTimeout;
  @override
  Duration idleTimeout = Duration.zero;
  @override
  int? maxConnectionsPerHost;
  @override
  String? userAgent;
  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) {
    if (url.host != host) {
      throw StateError('Unexpected test image host');
    }
    return client.openUrl(
      method,
      url.replace(scheme: 'http', host: '127.0.0.1', port: port),
    );
  }

  @override
  void close({bool force = false}) => client.close(force: force);
}
