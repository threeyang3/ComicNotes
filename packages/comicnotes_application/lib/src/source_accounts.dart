import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'source_registry.dart';

class AccountRuntime {
  AccountRuntime(this.source, this.dispose, {this.onRegister});
  final StorageSource source;
  final void Function() dispose;

  /// Publish in-memory provider state only when the account is committed.
  final void Function()? onRegister;
}

typedef AccountRuntimeFactory =
    AccountRuntime Function(
      SourceAccount account,
      CredentialBundle bundle,
      SourceSession session,
      Future<void> Function(CredentialBundle) save,
      Future<void> Function() markRepair,
    );

/// Coordinates SQLite intent and Keychain effects, with no provider protocol.
class SourceAccounts {
  SourceAccounts({
    required this.records,
    required this.credentials,
    required this.registry,
    required this.factory,
    this.providerAvailable,
  });
  final SourceAccountStore records;
  final CredentialStore credentials;
  final SourceRegistry registry;
  final AccountRuntimeFactory factory;
  final bool Function(String provider)? providerAvailable;
  final Map<SourceId, int> _epochs = {};
  final CommitQueue _commits = CommitQueue();
  final Map<SourceId, SourceSession> _sessions = {};
  final Map<SourceId, AccountRuntime> _runtimes = {};
  final Map<SourceId, AccountProblem> problems = {};
  static final _quarkLoginKeyPattern = RegExp(r'^[0-9a-f]{64}$');

  SourceAccount _record(SourceId id) =>
      records.all().firstWhere((r) => r.id == id);
  void _revoke(SourceId id) {
    _sessions.remove(id)?.revoke();
    registry.unregister(id);
    _runtimes.remove(id)?.dispose();
  }

  Future<SourceAccount> connect({
    required String provider,
    required String name,
    required CredentialBundle bundle,
    required CancellationToken operation,
    SourceId? reconnect,
    bool replaceVerifiedBaiduProfile = false,
    String? quarkLoginKey,
    String? quarkPinVerifier,
  }) {
    final epochs = Map<SourceId, int>.of(_epochs);
    return _commits.run(() async {
      operation.throwIfCancelled();
      if ((quarkLoginKey != null || quarkPinVerifier != null) &&
          (provider != 'quark' ||
              bundle.authProfileId != quarkLocalAuthProfileId ||
              !bundle.accountId.startsWith('local:') ||
              bundle.accountId.length == 'local:'.length ||
              (quarkLoginKey != null &&
                  (quarkLoginKey.length != 64 ||
                      !_quarkLoginKeyPattern.hasMatch(quarkLoginKey))) ||
              (quarkPinVerifier != null &&
                  !isPortableQuarkPinVerifier(quarkPinVerifier)))) {
        throw const AccountException(AccountProblem.corrupt);
      }
      final rows = records.all();
      SourceAccount? existing;
      for (final row in rows) {
        if (row.provider == provider &&
            row.accountId == bundle.accountId &&
            row.authProfileId == bundle.authProfileId)
          existing = row;
      }
      if (replaceVerifiedBaiduProfile &&
          provider == 'baidu' &&
          reconnect != null &&
          existing == null) {
        final prior = rows.where((row) => row.id == reconnect).firstOrNull;
        if (prior == null ||
            prior.provider != provider ||
            prior.accountId != bundle.accountId) {
          throw const AccountException(AccountProblem.accountMismatch);
        }
        return _replaceAuthorization(
          prior,
          bundle,
          name,
          operation,
          epochs[prior.id] ?? 0,
        );
      }
      final enrolledKey = existing?.quarkLoginKey;
      final enrolledVerifier = existing?.quarkPinVerifier;
      if ((reconnect != null && existing?.id != reconnect) ||
          (enrolledKey != null && enrolledKey != quarkLoginKey) ||
          (enrolledVerifier == quarkLegacyPinVerifier && enrolledKey == null) ||
          (enrolledVerifier != null &&
              enrolledVerifier != quarkLegacyPinVerifier &&
              enrolledVerifier != quarkPinVerifier) ||
          (quarkLoginKey != null &&
              rows.any(
                (row) =>
                    row.id != existing?.id &&
                    row.quarkLoginKey == quarkLoginKey,
              ))) {
        throw const AccountException(AccountProblem.accountMismatch);
      }
      final now = DateTime.now().toUtc();
      final id = existing?.id ?? SourceId(generateUuidV4());
      final epoch = epochs[id] ?? 0;
      _checkEpoch(id, epoch);
      final pending =
          existing?.change(
            displayName: name,
            lifecycle: SourceLifecycle.pending,
            enabled: false,
            generation: existing.generation + 1,
          ) ??
          SourceAccount(
            id: id,
            provider: provider,
            accountId: bundle.accountId,
            authProfileId: bundle.authProfileId,
            displayName: name,
            credentialRef:
                'comicnotes/$provider/${Uri.encodeComponent(bundle.authProfileId)}/${Uri.encodeComponent(bundle.accountId)}/${id.value}',
            createdAt: now,
            updatedAt: now,
          );
      CredentialBundle? original;
      if (existing?.lifecycle == SourceLifecycle.configured) {
        try {
          original = await credentials.read(existing!.credentialRef);
        } on AccountException catch (error) {
          // Corrupt data cannot serve as a rollback snapshot. A verified new
          // authorization may replace it; locked/denied must still stop writes.
          if (error.problem != AccountProblem.corrupt) rethrow;
        }
      }
      // Cancellation before confirmation leaves the old binding intact.
      operation.throwIfCancelled();
      _checkEpoch(id, epoch);
      if (existing != null &&
          (provider == 'baidu' || provider == '115') &&
          (existing.lifecycle == SourceLifecycle.configured ||
              existing.lifecycle == SourceLifecycle.repairRequired)) {
        return _replaceAuthorization(existing, bundle, name, operation, epoch);
      }
      records.save(pending);
      _revoke(id);
      var credentialWritten = false;
      try {
        await credentials.write(pending.credentialRef, bundle);
        credentialWritten = true;
        operation.throwIfCancelled();
        _checkEpoch(id, epoch);
        final configured = pending.change(
          lifecycle: SourceLifecycle.configured,
          enabled: true,
          quarkLoginKey: quarkLoginKey,
          quarkPinVerifier: quarkPinVerifier,
        );
        records.save(configured);
        _register(configured, bundle);
        return configured;
      } catch (_) {
        if ((_epochs[id] ?? 0) == epoch &&
            existing != null &&
            original != null) {
          // A failed or cancelled reauthorization restores the usable binding.
          // A concurrent disconnect wins instead and queues deletion below.
          try {
            if (credentialWritten) {
              await credentials.write(existing.credentialRef, original);
            }
            if ((_epochs[id] ?? 0) == epoch) {
              final restored = existing.change(generation: pending.generation);
              records.save(restored);
              _register(restored, original);
            }
          } catch (_) {
            records.save(
              pending.change(lifecycle: SourceLifecycle.repairRequired),
            );
            problems[id] = AccountProblem.writeFailed;
          }
        } else if (operation.isCancelled || (_epochs[id] ?? 0) != epoch) {
          records.save(
            pending.change(
              lifecycle: SourceLifecycle.disconnecting,
              enabled: false,
            ),
          );
          try {
            await credentials.delete(pending.credentialRef);
            records.save(
              pending.change(
                lifecycle: SourceLifecycle.disconnected,
                enabled: false,
              ),
            );
          } catch (_) {
            problems[id] = AccountProblem.deleteFailed;
          }
        }
        rethrow;
      }
    });
  }

  void _checkEpoch(SourceId id, int epoch) {
    if ((_epochs[id] ?? 0) != epoch) {
      throw const AccountException(AccountProblem.cancelled);
    }
  }

  /// Stage the verified credential separately so interruption before updating
  /// SQLite preserves the old binding and any in-flight renewal intent.
  Future<SourceAccount> _replaceAuthorization(
    SourceAccount prior,
    CredentialBundle bundle,
    String name,
    CancellationToken operation,
    int epoch,
  ) async {
    final id = prior.id;
    final next = SourceAccount(
      id: id,
      provider: prior.provider,
      accountId: prior.accountId,
      authProfileId: bundle.authProfileId,
      displayName: name,
      credentialRef:
          'comicnotes/${prior.provider}/${id.value}/${generateUuidV4()}',
      createdAt: prior.createdAt,
      updatedAt: DateTime.now().toUtc(),
      generation: prior.generation + 1,
      lifecycle: SourceLifecycle.configured,
      enabled: true,
    );
    operation.throwIfCancelled();
    _checkEpoch(id, epoch);
    late final ({SourceSession session, AccountRuntime runtime}) prepared;
    try {
      await credentials.write(next.credentialRef, bundle);
      operation.throwIfCancelled();
      _checkEpoch(id, epoch);
      prepared = _prepareRuntime(next, bundle);
      try {
        operation.throwIfCancelled();
        _checkEpoch(id, epoch);
        records.save(next);
      } catch (_) {
        prepared.session.revoke();
        prepared.runtime.dispose();
        rethrow;
      }
    } catch (_) {
      try {
        await credentials.delete(next.credentialRef);
      } catch (_) {
        throw const AccountException(AccountProblem.deleteFailed);
      }
      rethrow;
    }
    _installRuntime(id, prepared.session, prepared.runtime);
    try {
      await credentials.delete(prior.credentialRef);
    } catch (_) {
      problems[id] = AccountProblem.deleteFailed;
    }
    return next;
  }

  void _register(SourceAccount account, CredentialBundle bundle) {
    final prepared = _prepareRuntime(account, bundle);
    _installRuntime(account.id, prepared.session, prepared.runtime);
  }

  ({SourceSession session, AccountRuntime runtime}) _prepareRuntime(
    SourceAccount account,
    CredentialBundle bundle,
  ) {
    if (bundle.accountId != account.accountId ||
        bundle.authProfileId != account.authProfileId) {
      throw const AccountException(AccountProblem.corrupt);
    }
    final session = SourceSession();
    try {
      final runtime = factory(
        account,
        bundle,
        session,
        (next) => _commits.run(() async {
          session.check();
          if (next.accountId != account.accountId ||
              next.authProfileId != account.authProfileId) {
            throw const AccountException(AccountProblem.corrupt);
          }
          await credentials.write(account.credentialRef, next);
          session.check();
          records.save(
            _record(
              account.id,
            ).change(lifecycle: SourceLifecycle.configured, enabled: true),
          );
          problems.remove(account.id);
        }),
        () => _commits.run(() async {
          session.check();
          records.save(
            _record(
              account.id,
            ).change(lifecycle: SourceLifecycle.repairRequired),
          );
        }),
      );
      return (session: session, runtime: runtime);
    } catch (_) {
      session.revoke();
      rethrow;
    }
  }

  void _installRuntime(
    SourceId id,
    SourceSession session,
    AccountRuntime runtime,
  ) {
    _revoke(id);
    _sessions[id] = session;
    _runtimes[id] = runtime;
    runtime.onRegister?.call();
    registry.register(runtime.source);
    problems.remove(id);
  }

  void dispose() {
    for (final id in {..._runtimes.keys, ..._sessions.keys}) {
      _revoke(id);
    }
  }

  Future<void> disconnect(SourceId id) {
    _epochs[id] = (_epochs[id] ?? 0) + 1;
    // Revocation cannot wait behind a pending Keychain write. The queued delete
    // runs after that write, so no old write can resurrect the deleted item.
    _revoke(id);
    return _commits.run(() async {
      _revoke(id);
      final row = _record(id).change(
        lifecycle: SourceLifecycle.disconnecting,
        enabled: false,
        generation: _record(id).generation + 1,
      );
      records.save(row);
      try {
        await credentials.delete(row.credentialRef);
        records.save(row.change(lifecycle: SourceLifecycle.disconnected));
        problems.remove(id);
      } catch (_) {
        problems[id] = AccountProblem.deleteFailed;
        throw const AccountException(AccountProblem.deleteFailed);
      }
    });
  }

  /// No network or browser work. Failures are per source; Local remains ready.
  Future<void> restore({SourceId? sourceId}) {
    // Capture revocation epochs at invocation, before waiting for the commit
    // queue. Disconnect must invalidate both queued and running restores.
    final epochs = Map<SourceId, int>.of(_epochs);
    return _commits.run(() async {
      final rows = records.all();
      for (final row in rows) {
        if (providerAvailable?.call(row.provider) == false) continue;
        if (sourceId != null && row.id != sourceId) continue;
        final epoch = epochs[row.id] ?? 0;
        if ((_epochs[row.id] ?? 0) != epoch) continue;
        _revoke(row.id);
        try {
          if (row.lifecycle == SourceLifecycle.disconnecting ||
              row.lifecycle == SourceLifecycle.disconnected) {
            await credentials.delete(row.credentialRef);
            records.save(
              row.change(
                lifecycle: SourceLifecycle.disconnected,
                enabled: false,
              ),
            );
            continue;
          }
          if (row.lifecycle == SourceLifecycle.repairRequired) {
            problems[row.id] = AccountProblem.repairRequired;
            continue; // Never replay an uncertain, possibly rotated refresh token.
          }
          final bundle = await credentials.read(row.credentialRef);
          if ((_epochs[row.id] ?? 0) != epoch) continue;
          if (bundle == null) {
            problems[row.id] = AccountProblem.missing;
            continue;
          }
          if (bundle.accountId != row.accountId ||
              bundle.authProfileId != row.authProfileId) {
            throw const AccountException(AccountProblem.corrupt);
          }
          final configured = row.change(
            lifecycle: SourceLifecycle.configured,
            enabled: true,
          );
          records.save(configured);
          _register(configured, bundle);
        } on AccountException catch (error) {
          problems[row.id] = error.problem;
        } catch (_) {
          problems[row.id] = AccountProblem.unavailable;
        }
      }
    });
  }
}
