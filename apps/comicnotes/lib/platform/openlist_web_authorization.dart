import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/services.dart';

enum OpenListProvider {
  baidu('baidu', 'baiduyun_go'),
  cloud115('115', '115cloud_go');

  const OpenListProvider(this.provider, this.driver);
  final String provider;
  final String driver;
  String get profileId => 'openlist:$driver';
}

enum OpenListAuthorizationStage { start, login, callback, exchange }

final class OpenListAuthorizationException extends AccountException {
  const OpenListAuthorizationException(super.problem, this.stage);

  final OpenListAuthorizationStage stage;
}

final class OpenListAuthorizationResult {
  const OpenListAuthorizationResult({
    required this.accessToken,
    required this.refreshToken,
    required this.receivedAt,
    required this.expiresAt,
  });

  final String accessToken;
  final String refreshToken;
  final DateTime receivedAt;
  final DateTime? expiresAt;

  @override
  String toString() => 'OpenListAuthorizationResult(redacted)';
}

/// Each invocation is tied to one ephemeral WebKit session. The native
/// presenter verifies the provider's OAuth state before returning the fragment.
final class OpenListWebAuthorization {
  const OpenListWebAuthorization() : _macInstall = false;
  const OpenListWebAuthorization._forMacInstall() : _macInstall = true;

  static const enabled = bool.fromEnvironment('MANJIAN_CLOUD_AUTH_PREVIEW');
  static const localInstallEnabled =
      kDebugMode && bool.fromEnvironment('MANJIAN_CLOUD_AUTH_LOCAL_INSTALL');
  static const _channel = MethodChannel('comicnotes/web-authorization');
  static const _timeout = Duration(minutes: 5);
  final bool _macInstall;

  static Future<OpenListWebAuthorization?> forMacInstall() async {
    if (!Platform.isMacOS) return null;
    return await _fromMacCapability('cloudAuthBetaAvailable') ??
        await forLocalInstall();
  }

  static Future<OpenListWebAuthorization?> forLocalInstall() async {
    if (!localInstallEnabled || !Platform.isMacOS) return null;
    return _fromMacCapability('cloudAuthLocalInstallAvailable');
  }

  static Future<OpenListWebAuthorization?> _fromMacCapability(
    String method,
  ) async {
    try {
      final available = await const MethodChannel(
        'comicnotes/platform',
      ).invokeMethod<bool>(method);
      if (available == true) {
        return const OpenListWebAuthorization._forMacInstall();
      }
    } on PlatformException {
      // A failed capability check must leave the app usable.
    } on MissingPluginException {
      // Older native bundles do not expose this capability.
    }
    return null;
  }

  bool get available =>
      _macInstall || (enabled && (Platform.isMacOS || Platform.isIOS));

  Future<OpenListAuthorizationResult> authorize(
    OpenListProvider provider,
    CancellationToken cancellation,
  ) async {
    if (!available) {
      throw const AccountException(AccountProblem.configurationRequired);
    }
    cancellation.throwIfCancelled();
    final sessionId = generateUuidV4();
    final pending = _channel.invokeMethod<String>('start', {
      'provider': provider.provider,
      'sessionId': sessionId,
    });
    try {
      final raw = await cancellation.wait(pending).timeout(_timeout);
      cancellation.throwIfCancelled();
      if (raw == null) {
        throw const AccountException(AccountProblem.cancelled);
      }
      return parseCallback(raw, provider, receivedAt: DateTime.now().toUtc());
    } on TimeoutException {
      throw const AccountException(AccountProblem.timeout);
    } on PlatformException catch (error) {
      throw switch (error.code) {
        'denied' => const AccountException(AccountProblem.denied),
        'timeout' => const AccountException(AccountProblem.timeout),
        'callback_invalid' => const OpenListAuthorizationException(
          AccountProblem.protocol,
          OpenListAuthorizationStage.callback,
        ),
        'callback_unavailable' => const OpenListAuthorizationException(
          AccountProblem.unavailable,
          OpenListAuthorizationStage.callback,
        ),
        'login_unavailable' => const OpenListAuthorizationException(
          AccountProblem.unavailable,
          OpenListAuthorizationStage.login,
        ),
        _ => const OpenListAuthorizationException(
          AccountProblem.unavailable,
          OpenListAuthorizationStage.start,
        ),
      };
    } on MissingPluginException {
      throw const OpenListAuthorizationException(
        AccountProblem.unavailable,
        OpenListAuthorizationStage.start,
      );
    } finally {
      unawaited(_close(sessionId));
    }
  }

  static Future<void> _close(String sessionId) async {
    try {
      await _channel.invokeMethod<void>('cancel', {'sessionId': sessionId});
    } catch (_) {
      // Cancellation is best effort. Native also enforces a session deadline.
    }
  }

  static OpenListAuthorizationResult parseCallback(
    String raw,
    OpenListProvider provider, {
    required DateTime receivedAt,
  }) {
    const invalid = OpenListAuthorizationException(
      AccountProblem.protocol,
      OpenListAuthorizationStage.callback,
    );
    final uri = Uri.tryParse(raw);
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host != 'api.oplist.org' ||
        uri.port != 443 ||
        uri.userInfo.isNotEmpty ||
        uri.path != '/' ||
        uri.hasQuery ||
        uri.fragment.isEmpty ||
        uri.fragment.length > 32768) {
      throw invalid;
    }
    final Map<String, dynamic> body;
    try {
      final base64 = Uri.decodeComponent(uri.fragment);
      body =
          jsonDecode(utf8.decode(base64Decode(base64))) as Map<String, dynamic>;
    } catch (_) {
      throw invalid;
    }
    if (body['message_err'] != null) {
      // The broker forwards unstructured provider errors. Do not surface them.
      throw const OpenListAuthorizationException(
        AccountProblem.unavailable,
        OpenListAuthorizationStage.exchange,
      );
    }
    if (body['driver_txt'] != provider.driver ||
        (body['server_use'] != null &&
            body['server_use'] != 'true' &&
            body['server_use'] != true) ||
        [
          'client_uid',
          'client_key',
          'secret_key',
        ].any((key) => body[key] != null && body[key] != '')) {
      throw invalid;
    }

    final access = body['access_token'];
    final refresh = body['refresh_token'];
    if (!_validToken(access) || !_validToken(refresh)) throw invalid;
    final seconds = body['expires_in'];
    if (seconds != null &&
        (seconds is! int || seconds <= 0 || seconds > 315360000)) {
      throw invalid;
    }
    return OpenListAuthorizationResult(
      accessToken: access as String,
      refreshToken: refresh as String,
      receivedAt: receivedAt,
      expiresAt: seconds == null
          ? null
          : receivedAt.add(Duration(seconds: seconds as int)),
    );
  }

  static bool _validToken(Object? value) =>
      value is String &&
      value.isNotEmpty &&
      value.length <= 4096 &&
      !value.codeUnits.any((unit) => unit <= 32 || unit >= 127);
}
