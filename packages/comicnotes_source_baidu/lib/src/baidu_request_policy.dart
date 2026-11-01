import 'package:comicnotes_sources/comicnotes_sources.dart';

class BaiduRequestPolicy {
  const BaiduRequestPolicy() : loopbackPort = null;

  /// Explicit dependency injection for tests only, never environment-controlled.
  const BaiduRequestPolicy.loopback(this.loopbackPort);
  final int? loopbackPort;
  void check(Uri uri, {required bool cdn}) {
    if (uri.userInfo.isNotEmpty || uri.hasFragment) _reject();
    if (loopbackPort != null &&
        uri.scheme == 'http' &&
        uri.host == '127.0.0.1' &&
        uri.port == loopbackPort)
      return;
    if (uri.scheme != 'https' || uri.port != 443) _reject();
    final host = uri.host.toLowerCase();
    final allowed = cdn
        ? host == 'd.pcs.baidu.com' ||
              host == 'pcs.baidu.com' ||
              host == 'baidupcs.com' ||
              host.endsWith('.baidupcs.com')
        : host == 'openapi.baidu.com' || host == 'pan.baidu.com';
    if (!allowed) _reject();
  }

  static void browser(Uri uri) {
    if (uri.scheme != 'https' ||
        uri.port != 443 ||
        uri.userInfo.isNotEmpty ||
        uri.hasFragment ||
        uri.host != 'openapi.baidu.com' ||
        !{'/device', '/oauth/2.0/device'}.contains(uri.path) ||
        uri.hasQuery)
      _reject();
  }

  static Never _reject() => throw const SourceException(
    kind: SourceErrorKind.protocol,
    message: 'Untrusted credential destination',
    retryable: false,
  );
}
