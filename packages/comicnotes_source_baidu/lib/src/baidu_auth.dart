import 'dart:async';
import 'dart:convert';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'baidu_error_mapper.dart';
import 'baidu_http_transport.dart';
import 'baidu_request_policy.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

typedef AuthClock = DateTime Function();
typedef AuthDelay = Future<void> Function(Duration, CancellationToken);
Future<void> authDelay(Duration duration, CancellationToken token) async {
  final done = Completer<void>();
  final timer = Timer(duration, done.complete);
  try {
    await token.wait(done.future);
  } finally {
    timer.cancel();
  }
}

class DeviceChallenge {
  DeviceChallenge({
    required this.code,
    required this.userCode,
    required this.url,
    required this.deadline,
    required this.interval,
    this.qrCodeUrl,
  });
  final Uri? qrCodeUrl;
  final String code, userCode;
  final Uri url;
  final DateTime deadline;
  final Duration interval;
  @override
  String toString() => 'DeviceChallenge(redacted)';
}

class AuthDisplay {
  const AuthDisplay(this.url, this.userCode, this.deadline, {this.qrCodeUrl});
  final Uri? qrCodeUrl;
  final Uri url;
  final String userCode;
  final DateTime deadline;
}

class TokenResult {
  const TokenResult(
    this.access,
    this.refresh,
    this.scope,
    this.received,
    this.expires,
  );
  final String access, refresh, scope;
  final DateTime received;
  final DateTime? expires;
  CredentialBundle bind(String account, String profile, int revision) =>
      CredentialBundle(
        accessToken: access,
        refreshToken: refresh,
        scope: scope,
        receivedAt: received,
        expiresAt: expires,
        accountId: account,
        authProfileId: profile,
        revision: revision,
      );
  @override
  String toString() => 'TokenResult(redacted)';
}

class ProviderIdentity {
  const ProviderIdentity(this.id, this.name, {this.avatarUrl});
  final Uri? avatarUrl;
  final String id, name;
}

class PollAgain implements Exception {
  const PollAgain({this.slow = false});
  final bool slow;
}

abstract interface class BaiduTokenRefresh {
  String get profileId;
  bool get configured;
  Future<TokenResult> refresh(String refreshToken, CancellationToken token);
}

abstract interface class BaiduTokenExchange implements BaiduTokenRefresh {
  Future<DeviceChallenge> begin(CancellationToken token);
  Future<TokenResult> poll(DeviceChallenge challenge, CancellationToken token);
  Future<ProviderIdentity> identity(
    String accessToken,
    CancellationToken token,
  );
}

/// Direct exchange for explicit development mode or an owner-provisioned Mac.
/// The latter reads the owner's app identity from Keychain; no shared Secret is
/// bundled. The legacy class/profile names remain stable for stored accounts.
class DevelopmentDirectTokenExchange implements BaiduTokenExchange {
  DevelopmentDirectTokenExchange({
    required this.clientId,
    required String secret,
    required this.scope,
    required this.transport,
    AuthClock? clock,
    this.oauthOrigin = 'https://openapi.baidu.com',
    this.apiOrigin = 'https://pan.baidu.com',
  }) : _secret = secret,
       clock = clock ?? DateTime.now;
  final String clientId, _secret, scope, oauthOrigin, apiOrigin;
  final HttpBaiduHttpTransport transport;
  final AuthClock clock;
  @override
  String get profileId => 'development:$clientId';
  @override
  bool get configured =>
      clientId.isNotEmpty && _secret.isNotEmpty && scope.isNotEmpty;
  void _check() {
    if (!configured)
      throw const AccountException(AccountProblem.configurationRequired);
  }

  Future<Map<String, dynamic>> _request(
    String path,
    Map<String, String> fields,
    CancellationToken token,
  ) async {
    _check();
    try {
      final uri = Uri.parse(
        '$oauthOrigin$path',
      ).replace(queryParameters: fields);
      if (oauthOrigin != 'https://openapi.baidu.com' &&
          oauthOrigin != 'http://127.0.0.1:${transport.policy.loopbackPort}') {
        throw const AccountException(AccountProblem.configurationRequired);
      }
      // Baidu's official SDK specifies GET and provider-specific parameters.
      // Never log this URI; transport rejects redirects and sanitizes errors.
      final response = await transport.getJson(uri, cancellation: token);
      final payload = _json(response.body);
      switch (payload['error']) {
        case null:
          break;
        case 'temporarily_unavailable':
        case 'server_error':
          throw const AccountException(AccountProblem.unavailable);
        case 'authorization_pending':
          throw const PollAgain();
        case 'slow_down':
          throw const PollAgain(slow: true);
        case 'invalid_client':
        case 'unauthorized_client':
        case 'invalid_scope':
          throw const AccountException(AccountProblem.configurationRequired);
        case 'authorization_declined':
        case 'access_denied':
          throw const AccountException(AccountProblem.denied);
        case 'expired_token':
        case 'invalid_grant':
          throw const AccountException(AccountProblem.needsReauth);
        default:
          throw const AccountException(AccountProblem.protocol);
      }
      if (response.statusCode >= 500 || response.statusCode == 429) {
        throw const AccountException(AccountProblem.unavailable);
      }
      if (response.statusCode != 200)
        throw const AccountException(AccountProblem.protocol);
      return payload;
    } on SourceException catch (e) {
      throw accountNetworkError(e);
    }
  }

  @override
  Future<DeviceChallenge> begin(CancellationToken token) async {
    final j = await _request('/oauth/2.0/device/code', {
      'response_type': 'device_code',
      'client_id': clientId,
      'scope': scope,
    }, token);
    final received = clock();
    final url = Uri.tryParse(_string(j, 'verification_url'));
    if (url == null) throw const AccountException(AccountProblem.protocol);
    BaiduRequestPolicy.browser(url);
    return DeviceChallenge(
      qrCodeUrl: BaiduRequestPolicy.qrCode(j['qrcode_url']),
      code: _string(j, 'device_code'),
      userCode: _string(j, 'user_code'),
      url: url,
      deadline: received.add(Duration(seconds: _positive(j, 'expires_in'))),
      interval: Duration(seconds: _positive(j, 'interval')),
    );
  }

  @override
  Future<TokenResult> poll(
    DeviceChallenge challenge,
    CancellationToken token,
  ) async => _token(
    await _request('/oauth/2.0/token', {
      'grant_type': 'device_token',
      'code': challenge.code,
      'client_id': clientId,
      'client_secret': _secret,
    }, token),
  );
  @override
  Future<TokenResult> refresh(
    String refreshToken,
    CancellationToken token,
  ) async => _token(
    await _request('/oauth/2.0/token', {
      'grant_type': 'refresh_token',
      'refresh_token': refreshToken,
      'client_id': clientId,
      'client_secret': _secret,
    }, token),
  );
  TokenResult _token(Map<String, dynamic> j) {
    final now = clock();
    // Baidu documents refresh_token on all token responses. Missing is a
    // protocol failure, never silently reuse a possibly rotated old token.
    return TokenResult(
      _string(j, 'access_token'),
      _string(j, 'refresh_token'),
      _string(j, 'scope'),
      now,
      now.add(Duration(seconds: _positive(j, 'expires_in'))),
    );
  }

  @override
  Future<ProviderIdentity> identity(
    String accessToken,
    CancellationToken token,
  ) => queryBaiduIdentity(transport, Uri.parse(apiOrigin), accessToken, token);
}

Future<ProviderIdentity> queryBaiduIdentity(
  BaiduHttpTransport transport,
  Uri apiBase,
  String accessToken,
  CancellationToken token,
) async {
  try {
    final response = await transport.getJson(
      apiBase.replace(
        path: '/rest/2.0/xpan/nas',
        queryParameters: {'method': 'uinfo', 'access_token': accessToken},
      ),
      cancellation: token,
    );
    if (response.statusCode != 200) {
      throw BaiduErrorMapper.fromStatus(response.statusCode, 'account check');
    }
    final j = _json(response.body);
    if (j['errno'] != 0) {
      throw BaiduErrorMapper.fromBaiduError(j['errno'], null, 'account check');
    }
    final uk = j['uk'];
    if (uk is! int && uk is! String)
      throw const AccountException(AccountProblem.protocol);
    final id = '$uk';
    if (!RegExp(r'^[1-9][0-9]*$').hasMatch(id))
      throw const AccountException(AccountProblem.protocol);
    final names = [j['netdisk_name'], j['baidu_name']]
        .whereType<String>()
        .map((name) => name.trim())
        .where((name) => name.isNotEmpty);
    final avatar = j['avatar_url'] is String
        ? Uri.tryParse(j['avatar_url'] as String)
        : null;
    return ProviderIdentity(
      id,
      names.isEmpty ? trf('百度账号 {id}', {'id': id}) : names.first,
      avatarUrl:
          avatar?.scheme == 'https' &&
              avatar!.host.isNotEmpty &&
              avatar.userInfo.isEmpty
          ? avatar
          : null,
    );
  } on SourceException catch (e) {
    throw accountNetworkError(e);
  }
}

Map<String, dynamic> _json(List<int> bytes) {
  try {
    return jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
  } catch (_) {
    throw const AccountException(AccountProblem.protocol);
  }
}

String _string(Map<String, dynamic> j, String key) {
  final value = j[key];
  if (value is! String || value.isEmpty)
    throw const AccountException(AccountProblem.protocol);
  return value;
}

int _positive(Map<String, dynamic> j, String key) {
  final value = j[key];
  if (value is! int || value <= 0 || value > 315360000)
    throw const AccountException(AccountProblem.protocol);
  return value;
}

final class BaiduRequestNotSent extends AccountException {
  const BaiduRequestNotSent(super.problem);
}

AccountException accountNetworkError(SourceException e) {
  final problem = switch (e.kind) {
    SourceErrorKind.offline => AccountProblem.offline,
    SourceErrorKind.timeout => AccountProblem.timeout,
    SourceErrorKind.cancelled => AccountProblem.cancelled,
    SourceErrorKind.unauthorized => AccountProblem.needsReauth,
    SourceErrorKind.forbidden => AccountProblem.denied,
    SourceErrorKind.protocol => AccountProblem.protocol,
    _ => AccountProblem.unavailable,
  };
  return baiduRequestWasNotSent(e)
      ? BaiduRequestNotSent(problem)
      : AccountException(problem);
}

class BaiduAuthorization {
  BaiduAuthorization(this.exchange, {AuthClock? clock, this.delay = authDelay})
    : clock = clock ?? DateTime.now;
  final BaiduTokenExchange exchange;
  final AuthClock clock;
  final AuthDelay delay;
  CancellationController? _operation;
  Future<void>? _running;
  bool get running => _running != null;
  void cancel() {
    _operation?.cancel();
  }

  Future<void> start({
    required void Function(AuthDisplay) display,
    required Future<void> Function(
      ProviderIdentity,
      CredentialBundle,
      CancellationToken,
    )
    commit,
  }) {
    if (_running != null) return _running!;
    final operation = CancellationController();
    _operation = operation;
    final future = _authorize(operation.token, display, commit);
    _running = future.whenComplete(() {
      _running = null;
      _operation = null;
    });
    return _running!;
  }

  Future<void> _authorize(
    CancellationToken token,
    void Function(AuthDisplay) display,
    Future<void> Function(ProviderIdentity, CredentialBundle, CancellationToken)
    commit,
  ) async {
    final device = await token.wait(exchange.begin(token));
    token.throwIfCancelled();
    display(
      AuthDisplay(
        device.url,
        device.userCode,
        device.deadline,
        qrCodeUrl: device.qrCodeUrl,
      ),
    );
    var interval = device.interval;
    while (clock().isBefore(device.deadline)) {
      final remaining = device.deadline.difference(clock());
      await delay(interval < remaining ? interval : remaining, token);
      token.throwIfCancelled();
      if (!clock().isBefore(device.deadline)) break;
      try {
        final result = await token.wait(exchange.poll(device, token));
        token.throwIfCancelled();
        if (!clock().isBefore(device.deadline)) break;
        final account = await token.wait(
          exchange.identity(result.access, token),
        );
        token.throwIfCancelled();
        await commit(
          account,
          result.bind(account.id, exchange.profileId, 1),
          token,
        );
        return;
      } on PollAgain catch (e) {
        if (e.slow) interval += const Duration(seconds: 5);
      }
    }
    throw const AccountException(AccountProblem.needsReauth);
  }
}
