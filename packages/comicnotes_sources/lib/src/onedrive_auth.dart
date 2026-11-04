import 'dart:async';

import 'cancellation.dart';
import 'onedrive_http.dart';
import 'source_account.dart';
import 'source_exception.dart';

final class OneDriveDeviceChallenge {
  const OneDriveDeviceChallenge._(
    this._owner,
    this._deviceCode,
    this.userCode,
    this.verificationUri,
    this.expiresAt,
    this._interval,
  );

  final OneDriveAuth _owner;
  final String _deviceCode;
  final String userCode;
  final Uri verificationUri;
  final DateTime expiresAt;
  final Duration _interval;
}

/// Microsoft identity platform public client using the device authorization
/// grant. It requests read-only access and refresh tokens from Microsoft.
final class OneDriveAuth {
  OneDriveAuth({required String clientId, int? loopbackPort})
    : clientId = clientId.trim().toLowerCase(),
      _http = OneDriveHttp(loopbackPort: loopbackPort);

  final String clientId;
  final OneDriveHttp _http;

  static final _clientIdPattern = RegExp(
    r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
  );
  static const _scope = 'https://graph.microsoft.com/Files.Read offline_access';

  static bool validClientId(String value) =>
      _clientIdPattern.hasMatch(value.trim());

  static bool isVerificationUri(Uri uri) =>
      uri.scheme == 'https' &&
      uri.port == 443 &&
      uri.userInfo.isEmpty &&
      !uri.hasFragment &&
      !uri.hasQuery &&
      switch (uri.host) {
        'microsoft.com' || 'www.microsoft.com' =>
          uri.path == '/devicelogin' || uri.path == '/link',
        'login.microsoftonline.com' => uri.path == '/common/oauth2/deviceauth',
        _ => false,
      };

  Future<OneDriveDeviceChallenge> begin({
    CancellationToken? cancellation,
  }) async {
    final response = await _post('devicecode', {'scope': _scope}, cancellation);
    final json = _oauthJson(response);
    if (response.status != 200) _reject(json);
    final verification = Uri.tryParse(_required(json, 'verification_uri'));
    final userCode = _required(json, 'user_code');
    final expiresIn = _seconds(json['expires_in']);
    final interval = _seconds(json['interval']);
    if (verification == null ||
        !isVerificationUri(verification) ||
        !RegExp(r'^[A-Za-z0-9-]{4,32}$').hasMatch(userCode)) {
      throw const AccountException(AccountProblem.protocol);
    }
    return OneDriveDeviceChallenge._(
      this,
      _required(json, 'device_code'),
      userCode,
      verification,
      DateTime.now().toUtc().add(expiresIn),
      interval,
    );
  }

  Future<CredentialBundle> complete(
    OneDriveDeviceChallenge challenge, {
    CancellationToken? cancellation,
  }) async {
    if (!identical(challenge._owner, this)) {
      throw const AccountException(AccountProblem.protocol);
    }
    var interval = challenge._interval;
    while (true) {
      final remaining = challenge.expiresAt.difference(DateTime.now().toUtc());
      if (remaining <= interval) {
        throw const AccountException(AccountProblem.timeout);
      }
      await _delay(interval, cancellation);
      final response = await _post('token', {
        'grant_type': 'urn:ietf:params:oauth:grant-type:device_code',
        'device_code': challenge._deviceCode,
      }, cancellation);
      final json = _oauthJson(response);
      if (response.status == 200) {
        final receivedAt = DateTime.now().toUtc();
        final tokens = _tokens(json, receivedAt);
        final driveId = await _driveId(tokens.accessToken, cancellation);
        return CredentialBundle(
          accessToken: tokens.accessToken,
          refreshToken: tokens.refreshToken,
          receivedAt: tokens.receivedAt,
          expiresAt: tokens.expiresAt,
          scope: tokens.scope,
          accountId: driveId,
          authProfileId: clientId,
          revision: 1,
        );
      }
      switch (json['error']) {
        case 'authorization_pending':
          continue;
        case 'slow_down':
          interval += const Duration(seconds: 5);
          continue;
        default:
          _reject(json);
      }
    }
  }

  Future<CredentialBundle> refresh(
    CredentialBundle previous, {
    CancellationToken? cancellation,
  }) async {
    if (previous.authProfileId != clientId) {
      throw const AccountException(AccountProblem.accountMismatch);
    }
    final response = await _post('token', {
      'grant_type': 'refresh_token',
      'refresh_token': previous.refreshToken,
      'scope': _scope,
    }, cancellation);
    final json = _oauthJson(response);
    if (response.status != 200) _reject(json);
    final tokens = _tokens(
      json,
      DateTime.now().toUtc(),
      previousRefresh: previous.refreshToken,
    );
    return CredentialBundle(
      accessToken: tokens.accessToken,
      refreshToken: tokens.refreshToken,
      receivedAt: tokens.receivedAt,
      expiresAt: tokens.expiresAt,
      scope: tokens.scope,
      accountId: previous.accountId,
      authProfileId: clientId,
      revision: previous.revision + 1,
    );
  }

  void dispose() => _http.dispose();

  Future<OneDriveResponse> _post(
    String action,
    Map<String, String> fields,
    CancellationToken? cancellation,
  ) async {
    if (!validClientId(clientId)) {
      throw const AccountException(AccountProblem.configurationRequired);
    }
    try {
      return await _http.request(
        _http.identityOrigin.replace(path: '/common/oauth2/v2.0/$action'),
        form: {'client_id': clientId, ...fields},
        readStatuses: const {200, 400, 401, 403},
        maxBytes: 256 * 1024,
        cancellation: cancellation,
      );
    } on SourceException catch (error) {
      throw _accountError(error);
    }
  }

  Future<String> _driveId(
    String accessToken,
    CancellationToken? cancellation,
  ) async {
    try {
      final response = await _http.graphGet(
        _http.graphOrigin.replace(
          path: '/v1.0/me/drive',
          queryParameters: {r'$select': 'id'},
        ),
        accessToken,
        cancellation: cancellation,
      );
      if (response.status != 200) throw oneDriveStatus(response.status);
      return _required(response.jsonObject(), 'id');
    } on SourceException catch (error) {
      throw _accountError(error);
    }
  }

  static Map<String, Object?> _oauthJson(OneDriveResponse response) {
    if (!const {200, 400, 401, 403}.contains(response.status)) {
      throw _accountError(oneDriveStatus(response.status));
    }
    try {
      return response.jsonObject();
    } on SourceException catch (error) {
      throw _accountError(error);
    }
  }

  static Future<void> _delay(
    Duration interval,
    CancellationToken? cancellation,
  ) async {
    final tick = Completer<void>();
    final timer = Timer(interval, tick.complete);
    try {
      await (cancellation?.wait(tick.future) ?? tick.future);
    } on SourceException catch (error) {
      throw _accountError(error);
    } finally {
      timer.cancel();
    }
  }

  static String _required(Map<String, Object?> json, String field) {
    final value = json[field];
    if (value is String && value.isNotEmpty) return value;
    throw const AccountException(AccountProblem.protocol);
  }

  static Duration _seconds(Object? value) {
    final seconds = value is int ? value : int.tryParse(value.toString());
    if (seconds == null || seconds <= 0 || seconds > 86400) {
      throw const AccountException(AccountProblem.protocol);
    }
    return Duration(seconds: seconds);
  }

  static _OneDriveTokens _tokens(
    Map<String, Object?> json,
    DateTime receivedAt, {
    String? previousRefresh,
  }) {
    if (_required(json, 'token_type').toLowerCase() != 'bearer') {
      throw const AccountException(AccountProblem.protocol);
    }
    return _OneDriveTokens(
      _required(json, 'access_token'),
      json['refresh_token'] == null && previousRefresh != null
          ? previousRefresh
          : _required(json, 'refresh_token'),
      json['scope'] is String ? json['scope'] as String : _scope,
      receivedAt,
      receivedAt.add(_seconds(json['expires_in'])),
    );
  }

  static Never _reject(Map<String, Object?> json) {
    throw AccountException(switch (json['error']) {
      'authorization_declined' || 'access_denied' => AccountProblem.denied,
      'expired_token' => AccountProblem.timeout,
      'invalid_grant' ||
      'interaction_required' ||
      'invalid_token' => AccountProblem.needsReauth,
      'invalid_client' ||
      'invalid_scope' ||
      'unauthorized_client' => AccountProblem.configurationRequired,
      'temporarily_unavailable' || 'server_error' => AccountProblem.unavailable,
      _ => AccountProblem.protocol,
    });
  }

  static AccountException _accountError(SourceException error) =>
      AccountException(switch (error.kind) {
        SourceErrorKind.cancelled => AccountProblem.cancelled,
        SourceErrorKind.offline => AccountProblem.offline,
        SourceErrorKind.timeout => AccountProblem.timeout,
        SourceErrorKind.unauthorized => AccountProblem.needsReauth,
        SourceErrorKind.forbidden => AccountProblem.denied,
        SourceErrorKind.unavailable ||
        SourceErrorKind.notFound => AccountProblem.unavailable,
        _ => AccountProblem.protocol,
      });
}

final class _OneDriveTokens {
  const _OneDriveTokens(
    this.accessToken,
    this.refreshToken,
    this.scope,
    this.receivedAt,
    this.expiresAt,
  );

  final String accessToken, refreshToken, scope;
  final DateTime receivedAt, expiresAt;
}
