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

/// Quark's device-local cookie sources have no portable account identity.
const quarkLocalAuthProfileId = 'quark-local-cookie-v1';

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
    this.generation = 0,
    this.lifecycle = SourceLifecycle.pending,
    this.enabled = false,
  });
  final SourceId id;
  final String provider, accountId, authProfileId, displayName, credentialRef;
  final DateTime createdAt, updatedAt;
  final int generation;
  final SourceLifecycle lifecycle;
  final bool enabled;
  SourceAccount change({
    String? displayName,
    SourceLifecycle? lifecycle,
    bool? enabled,
    int? generation,
  }) => SourceAccount(
    id: id,
    provider: provider,
    accountId: accountId,
    authProfileId: authProfileId,
    displayName: displayName ?? this.displayName,
    credentialRef: credentialRef,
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
  final DateTime receivedAt, expiresAt;
  final int revision;
  String encode() => jsonEncode({
    'version': 1,
    'accessToken': accessToken,
    'refreshToken': refreshToken,
    'receivedAt': receivedAt.toIso8601String(),
    'expiresAt': expiresAt.toIso8601String(),
    'scope': scope,
    'accountId': accountId,
    'authProfileId': authProfileId,
    'revision': revision,
  });
  factory CredentialBundle.decode(String value) {
    try {
      final j = jsonDecode(value) as Map<String, dynamic>;
      if (j['version'] != 1) throw const FormatException();
      final bundle = CredentialBundle(
        accessToken: j['accessToken'] as String,
        refreshToken: j['refreshToken'] as String,
        scope: j['scope'] as String,
        accountId: j['accountId'] as String,
        authProfileId: j['authProfileId'] as String,
        revision: j['revision'] as int,
        receivedAt: DateTime.parse(j['receivedAt'] as String),
        expiresAt: DateTime.parse(j['expiresAt'] as String),
      );
      if (bundle.accessToken.isEmpty ||
          bundle.refreshToken.isEmpty ||
          bundle.accountId.isEmpty ||
          bundle.authProfileId.isEmpty ||
          bundle.revision < 1 ||
          !bundle.expiresAt.isAfter(bundle.receivedAt))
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
