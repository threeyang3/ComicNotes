import 'dart:convert';

import 'package:comicnotes_sources/comicnotes_sources.dart';

import 'baidu_api_client.dart';
import 'baidu_auth.dart';
import 'baidu_credentials.dart';
import 'baidu_http_transport.dart';

/// Credentials issued with OpenList's registered Baidu application are renewed
/// by OpenList APIPages. All account and file requests still go to Baidu.
final class BaiduOpenListTokenExchange implements BaiduTokenRefresh {
  BaiduOpenListTokenExchange({
    required this.transport,
    required this.configured,
    AuthClock? clock,
  }) : _clock = clock ?? DateTime.now;

  static const authProfileId = 'openlist:baiduyun_go';
  final BaiduHttpTransport transport;
  final AuthClock _clock;

  @override
  final bool configured;

  @override
  String get profileId => authProfileId;

  Future<ProviderIdentity> verify(
    String accessToken,
    CancellationToken token,
  ) async {
    _checkConfigured();
    final identity = await identityFor(accessToken, token);
    try {
      await BaiduApiClient(
        credentials: StaticBaiduCredentialProvider(accessToken),
        transport: transport,
      ).checkDirectory('/', cancellation: token);
      token.throwIfCancelled();
      return identity;
    } on SourceException catch (error) {
      throw accountNetworkError(error);
    }
  }

  Future<ProviderIdentity> identityFor(
    String accessToken,
    CancellationToken token,
  ) => queryBaiduIdentity(
    transport,
    Uri.https('pan.baidu.com'),
    accessToken,
    token,
  );

  @override
  Future<TokenResult> refresh(
    String refreshToken,
    CancellationToken token,
  ) async {
    _checkConfigured();
    try {
      final response = await transport.getJson(
        Uri.https('api.oplist.org', '/baiduyun/renewapi', {
          'refresh_ui': refreshToken,
          'server_use': 'true',
          'driver_txt': 'baiduyun_go',
        }),
        cancellation: token,
      );
      final Map<String, dynamic> payload;
      try {
        payload =
            jsonDecode(utf8.decode(response.body)) as Map<String, dynamic>;
      } catch (_) {
        throw AccountException(
          response.statusCode >= 500
              ? AccountProblem.unavailable
              : AccountProblem.protocol,
        );
      }
      if (response.statusCode != 200) {
        final failure = payload['text'];
        // The broker maps provider failures to HTTP 500 and drops structured
        // OAuth codes. Recognize only explicit revocation diagnostics.
        if (failure is String &&
            const {
              'invalid_grant',
              'expired_token',
              'invalid refresh token',
              'refresh token has been used',
              'refresh token has expired',
            }.contains(failure.toLowerCase().trim())) {
          throw const AccountException(AccountProblem.needsReauth);
        }
        throw const AccountException(AccountProblem.unavailable);
      }
      final received = _clock().toUtc();
      final ttl = payload['expires_in'];
      if (ttl != null && (ttl is! int || ttl <= 0 || ttl > 315360000)) {
        throw const AccountException(AccountProblem.protocol);
      }
      return TokenResult(
        _token(payload['access_token']),
        _token(payload['refresh_token']),
        '',
        received,
        ttl == null ? null : received.add(Duration(seconds: ttl as int)),
      );
    } on SourceException catch (error) {
      throw accountNetworkError(error);
    }
  }

  void _checkConfigured() {
    if (!configured) {
      throw const AccountException(AccountProblem.configurationRequired);
    }
  }

  String _token(Object? value) {
    if (value is! String ||
        value.isEmpty ||
        value.length > 4096 ||
        value.codeUnits.any((unit) => unit <= 32 || unit >= 127)) {
      throw const AccountException(AccountProblem.protocol);
    }
    return value;
  }
}
