import 'package:comicnotes_sources/comicnotes_sources.dart';

class BaiduRequestPolicy {
  const BaiduRequestPolicy() : loopbackPort = null;

  /// Explicit dependency injection for tests only, never environment-controlled.
  const BaiduRequestPolicy.loopback(this.loopbackPort);
  final int? loopbackPort;

  void checkUpload(Uri uri, {required bool slice}) {
    check(uri, cdn: slice);
    final valid = slice
        ? uri.path == '/rest/2.0/pcs/superfile2' &&
              uri.queryParameters['method'] == 'upload' &&
              (uri.host == 'd.pcs.baidu.com' || _isTestLoopback(uri))
        : uri.path == '/rest/2.0/xpan/file' &&
              {'precreate', 'create'}.contains(uri.queryParameters['method']) &&
              (uri.host == 'pan.baidu.com' || _isTestLoopback(uri));
    if (!valid) _reject();
  }

  bool _isTestLoopback(Uri uri) =>
      loopbackPort != null &&
      uri.scheme == 'http' &&
      uri.host == '127.0.0.1' &&
      uri.port == loopbackPort;

  void check(Uri uri, {required bool cdn}) {
    if (uri.userInfo.isNotEmpty || uri.hasFragment) _reject();
    if (_isTestLoopback(uri)) return;
    if (uri.scheme != 'https' || uri.port != 443) _reject();
    final host = uri.host.toLowerCase();
    final allowed = cdn
        ? host == 'd.pcs.baidu.com' ||
              host == 'pcs.baidu.com' ||
              host == 'baidupcs.com' ||
              host.endsWith('.baidupcs.com')
        : host == 'openapi.baidu.com' ||
              host == 'pan.baidu.com' ||
              (host == 'api.oplist.org' &&
                  uri.path == '/baiduyun/renewapi' &&
                  uri.queryParameters['driver_txt'] == 'baiduyun_go' &&
                  uri.queryParameters['server_use'] == 'true' &&
                  uri.queryParameters['refresh_ui']?.isNotEmpty == true);
    if (!allowed) _reject();
  }

  /// Legacy device responses sometimes use HTTP for the official QR image.
  /// Upgrade that exact origin to HTTPS; invalid images fall back to web login.
  static Uri? qrCode(Object? value) {
    if (value is! String) return null;
    final uri = Uri.tryParse(value);
    if (uri == null ||
        !{'http', 'https'}.contains(uri.scheme) ||
        uri.host != 'openapi.baidu.com' ||
        uri.hasPort ||
        uri.userInfo.isNotEmpty ||
        uri.hasFragment ||
        uri.hasQuery ||
        !RegExp(
          r'^/device/qrcode/[A-Za-z0-9_-]+/[A-Za-z0-9_-]+$',
        ).hasMatch(uri.path))
      return null;
    return uri.replace(scheme: 'https');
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
