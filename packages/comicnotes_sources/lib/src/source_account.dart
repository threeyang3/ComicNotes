import 'dart:async';
import 'dart:convert';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'cancellation.dart';
import 'source_exception.dart';

// Public diagnostics contain only these codes, never provider response text.
enum AccountProblem {
  configurationRequired,
  needsReauth,
  missing,
  locked,
  denied,
  corrupt,
  writeFailed,
  deleteFailed,
  offline,
  timeout,
  unavailable,
  protocol,
  cancelled,
  accountMismatch,
  repairRequired,
}

class AccountException implements Exception {
  const AccountException(this.problem);
  final AccountProblem problem;
  @override
  String toString() => 'AccountException(${problem.name})';
}

enum SourceLifecycle {
  pending,
  configured,
  disconnecting,
  disconnected,
  repairRequired,
}

/// Quark cookie sources for which the service did not supply an account UID.
const quarkLocalAuthProfileId = 'quark-local-cookie-v1';
const quarkVerifiedAuthProfileId = 'quark-web-cookie-v1';

final _quarkLocalAccountId = RegExp(
  r'^local:[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
);

bool isQuarkLocalAccountId(String value) =>
    value.length == 42 && _quarkLocalAccountId.hasMatch(value);

/// Local account whose portable PIN must be set up on the original device.
const quarkLegacyPinVerifier = 'legacy';

final _portableQuarkPinVerifier = RegExp(
  r'^pbkdf2-sha256-v1:[0-9a-f]{32}:[0-9a-f]{64}$',
);

bool isPortableQuarkPinVerifier(String? value) =>
    value != null &&
    value.length == 114 &&
    _portableQuarkPinVerifier.hasMatch(value);

class SourceAccount {
  const SourceAccount({
    required this.id,
    required this.provider,
    required this.accountId,
    required this.authProfileId,
    required this.displayName,
    required this.credentialRef,
    required this.createdAt,
    required this.updatedAt,
    this.quarkLoginKey,
    this.quarkPinVerifier,
    this.generation = 0,
    this.lifecycle = SourceLifecycle.pending,
    this.enabled = false,
  });
  final SourceId id;
  final String provider, accountId, authProfileId, displayName, credentialRef;

  /// Device-local keyed digest of the Quark nickname and user-defined PIN.
  final String? quarkLoginKey;

  /// Portable salted PIN verifier, or [quarkLegacyPinVerifier] for older enrollments.
  final String? quarkPinVerifier;

  final DateTime createdAt, updatedAt;
  final int generation;
  final SourceLifecycle lifecycle;
  final bool enabled;
  SourceAccount change({
    String? displayName,
    SourceLifecycle? lifecycle,
    bool? enabled,
    int? generation,
    String? quarkLoginKey,
    String? quarkPinVerifier,
  }) => SourceAccount(
    id: id,
    provider: provider,
    accountId: accountId,
    authProfileId: authProfileId,
    displayName: displayName ?? this.displayName,
    credentialRef: credentialRef,
    quarkLoginKey: quarkLoginKey ?? this.quarkLoginKey,
    quarkPinVerifier: quarkPinVerifier ?? this.quarkPinVerifier,
    createdAt: createdAt,
    updatedAt: DateTime.now().toUtc(),
    generation: generation ?? this.generation,
    lifecycle: lifecycle ?? this.lifecycle,
    enabled: enabled ?? this.enabled,
  );
}

abstract interface class SourceAccountStore {
  List<SourceAccount> all();
  void save(SourceAccount account);
}

/// One versioned Keychain item, atomically replaced by the platform adapter.
class CredentialBundle {
  const CredentialBundle({
    required this.accessToken,
    required this.refreshToken,
    required this.receivedAt,
    required this.expiresAt,
    required this.scope,
    required this.accountId,
    required this.authProfileId,
    required this.revision,
  });
  final String accessToken, refreshToken, scope, accountId, authProfileId;
  final DateTime receivedAt;

  /// Null when the authorization service does not expose the lifetime. The
  /// provider's explicit rejection, rather than a guessed deadline, drives refresh.
  final DateTime? expiresAt;
  final int revision;
  String encode() => jsonEncode({
    'version': expiresAt == null ? 2 : 1,
    'accessToken': accessToken,
    'refreshToken': refreshToken,
    'receivedAt': receivedAt.toIso8601String(),
    'expiresAt': expiresAt?.toIso8601String(),
    'scope': scope,
    'accountId': accountId,
    'authProfileId': authProfileId,
    'revision': revision,
  });
  factory CredentialBundle.decode(String value) {
    try {
      final j = jsonDecode(value) as Map<String, dynamic>;
      final version = j['version'];
      if (version != 1 && version != 2) throw const FormatException();
      final expiry = j['expiresAt'];
      if (version == 1 && expiry is! String ||
          version == 2 && (!j.containsKey('expiresAt') || expiry != null)) {
        throw const FormatException();
      }
      final bundle = CredentialBundle(
        accessToken: j['accessToken'] as String,
        refreshToken: j['refreshToken'] as String,
        scope: j['scope'] as String,
        accountId: j['accountId'] as String,
        authProfileId: j['authProfileId'] as String,
        revision: j['revision'] as int,
        receivedAt: DateTime.parse(j['receivedAt'] as String),
        expiresAt: expiry is String ? DateTime.parse(expiry) : null,
      );
      if (bundle.accessToken.isEmpty ||
          bundle.refreshToken.isEmpty ||
          bundle.accountId.isEmpty ||
          bundle.authProfileId.isEmpty ||
          bundle.revision < 1 ||
          bundle.expiresAt?.isAfter(bundle.receivedAt) == false)
        throw const FormatException();
      return bundle;
    } catch (_) {
      throw const AccountException(AccountProblem.corrupt);
    }
  }
  @override
  String toString() => 'CredentialBundle(redacted)';
}

abstract interface class CredentialStore {
  Future<CredentialBundle?> read(String reference);
  Future<void> write(String reference, CredentialBundle bundle);
  Future<void> delete(String reference);
}

/// Serialize only storage commits, never network requests. Errors do not poison
/// the queue. Revocation is synchronous and checked again inside each commit.
class CommitQueue {
  Future<void> _tail = Future.value();
  Future<T> run<T>(Future<T> Function() action) {
    final next = _tail.then((_) => action());
    _tail = next.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return next;
  }
}

class SourceSession {
  final CancellationController _cancel = CancellationController();
  CancellationToken get cancellation => _cancel.token;
  bool get active => !cancellation.isCancelled;
  void check() {
    if (!active)
      throw const SourceException(
        kind: SourceErrorKind.cancelled,
        message: 'Source session disconnected',
        retryable: false,
      );
  }

  void revoke() => _cancel.cancel();
  Future<T> protect<T>(Future<T> Function() work) async {
    check();
    final result = await cancellation.wait(work());
    check();
    return result;
  }
}

abstract interface class SessionBoundSource {
  SourceSession get session;
}
