import 'package:comicnotes_sources/comicnotes_sources.dart';

abstract interface class BaiduCredentialProvider {
  Future<String> accessToken({CancellationToken? cancellation});

  Future<void> invalidate();
}

final class StaticBaiduCredentialProvider implements BaiduCredentialProvider {
  StaticBaiduCredentialProvider(this._token);

  String _token;

  @override
  Future<String> accessToken({CancellationToken? cancellation}) async {
    cancellation?.throwIfCancelled();
    if (_token.isEmpty) {
      throw const SourceException(
        kind: SourceErrorKind.unauthorized,
        message: 'Baidu access token is empty',
        retryable: false,
      );
    }
    return _token;
  }

  @override
  Future<void> invalidate() async => _token = '';
}
