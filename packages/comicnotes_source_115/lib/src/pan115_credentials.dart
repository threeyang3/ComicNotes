part of '../comicnotes_source_115.dart';

/// Holds one source session's credentials. A cancelled file operation leaves a
/// shared refresh alive; revoking the account cancels the refresh itself.
final class Pan115Credentials {
  Pan115Credentials({
    required CredentialBundle initial,
    required Pan115Api api,
    required SourceSession session,
    required Future<void> Function(CredentialBundle) persist,
    required Future<void> Function() markRepair,
    void Function()? onRepairRequired,
    DateTime Function()? clock,
  }) : _current = initial,
       _api = api,
       _session = session,
       _persist = persist,
       _markRepair = markRepair,
       _onRepairRequired = onRepairRequired,
       _clock = clock ?? DateTime.now {
    session.cancellation.onCancel(() => _current = null);
  }

  final Pan115Api _api;
  final SourceSession _session;
  final Future<void> Function(CredentialBundle) _persist;
  final Future<void> Function() _markRepair;
  final void Function()? _onRepairRequired;
  final DateTime Function() _clock;
  CredentialBundle? _current;
  Future<void>? _flight;
  int? _rejectedRevision;
  AccountProblem? _permanentProblem;
  AccountProblem? _temporaryProblem;
  DateTime? _retryAfter;

  Future<T> _withToken<T>(
    CancellationToken token,
    Future<T> Function(String accessToken) operation,
  ) async {
    try {
      final current = await _lease(token);
      try {
        return await operation(current.accessToken);
      } on SourceException catch (error) {
        if (error.kind != SourceErrorKind.unauthorized) rethrow;
        _session.check();
        token.throwIfCancelled();
        if (_current?.revision == current.revision) {
          _rejectedRevision = current.revision;
          await _waitForRefresh(token);
        }
        final next = await _lease(token);
        try {
          return await operation(next.accessToken);
        } on SourceException catch (retry) {
          if (retry.kind == SourceErrorKind.unauthorized &&
              _current?.revision == next.revision) {
            await _fail(AccountProblem.needsReauth);
          }
          rethrow;
        }
      }
    } on AccountException catch (error) {
      throw switch (error.problem) {
        AccountProblem.needsReauth => _unauthorized,
        AccountProblem.offline => _offline,
        AccountProblem.timeout => _timeout,
        AccountProblem.unavailable => _unavailable,
        AccountProblem.writeFailed when _permanentProblem == null =>
          const SourceException(
            kind: SourceErrorKind.unavailable,
            message: '暂时无法保存115续期状态，请重试。',
            retryable: true,
          ),
        AccountProblem.writeFailed => const SourceException(
          kind: SourceErrorKind.unauthorized,
          message: '115 登录信息未能保存，请更新授权。',
          retryable: false,
        ),
        AccountProblem.repairRequired => const SourceException(
          kind: SourceErrorKind.unauthorized,
          message: '无法确认115续期结果，请更新授权。',
          retryable: false,
        ),
        _ => _protocol,
      };
    }
  }

  Future<CredentialBundle> _lease(CancellationToken cancellation) async {
    _session.check();
    cancellation.throwIfCancelled();
    _checkPermanentProblem();
    final current = _current!;
    final expires = current.expiresAt;
    // A web callback can omit expiry. In that case the first explicit access
    // rejection triggers refresh and gives us a real expiry for the next pair.
    if (_rejectedRevision == current.revision ||
        (expires != null &&
            !_clock().isBefore(_refreshAt(current.receivedAt, expires)))) {
      await _waitForRefresh(cancellation);
    }
    _session.check();
    cancellation.throwIfCancelled();
    return _current!;
  }

  DateTime _refreshAt(DateTime received, DateTime expires) {
    final safetySeconds = math.min(
      120,
      expires.difference(received).inSeconds ~/ 4,
    );
    return expires.subtract(Duration(seconds: safetySeconds));
  }

  Future<void> _waitForRefresh(CancellationToken cancellation) {
    _session.check();
    cancellation.throwIfCancelled();
    _checkPermanentProblem();
    final retryAfter = _retryAfter;
    if (retryAfter != null && _clock().isBefore(retryAfter)) {
      throw AccountException(_temporaryProblem!);
    }
    final flight = _flight ??= _rotate().whenComplete(() => _flight = null);
    return cancellation.wait(flight);
  }

  Future<void> _rotate() async {
    final previous = _current!;
    if (previous.authProfileId != pan115OpenListAuthProfileId) {
      throw const AccountException(AccountProblem.configurationRequired);
    }
    final Pan115Tokens tokens;
    var intentSaved = false;
    try {
      tokens = await _api.refresh(
        previous.refreshToken,
        cancellation: _session.cancellation,
        beforeDispatch: () async {
          // If the process dies after sending the request, cold restore must
          // never replay the possibly rotated refresh token from Keychain.
          try {
            await _markRepair();
          } catch (_) {
            _session.check();
            throw const AccountException(AccountProblem.writeFailed);
          }
          intentSaved = true;
        },
      );
    } on _Pan115RefreshRejected catch (error) {
      // The provider explicitly rejected the refresh. Restore the original
      // binding before allowing retries, with the normal transient backoff.
      await _savePair(previous);
      _deferRefresh(error.problem);
      rethrow;
    } on AccountException catch (error) {
      _session.check();
      if (error.problem == AccountProblem.needsReauth ||
          error.problem == AccountProblem.repairRequired) {
        await _fail(error.problem, intentSaved: intentSaved);
        rethrow;
      }
      if (intentSaved) {
        await _fail(AccountProblem.repairRequired, intentSaved: true);
        throw const AccountException(AccountProblem.repairRequired);
      }
      _deferRefresh(error.problem);
      rethrow;
    }

    final next = tokens.bind(
      previous.accountId,
      previous.authProfileId,
      revision: previous.revision + 1,
      scope: previous.scope,
    );
    await _savePair(next);
    _session.check();
    _current = next;
    _rejectedRevision = null;
    _retryAfter = null;
    _temporaryProblem = null;
  }

  void _deferRefresh(AccountProblem problem) {
    _retryAfter = _clock().add(const Duration(seconds: 30));
    _temporaryProblem = problem;
  }

  Future<void> _savePair(CredentialBundle bundle) async {
    _session.check();
    try {
      await _persist(bundle);
    } catch (_) {
      _session.check();
      await _fail(AccountProblem.writeFailed, intentSaved: true);
      throw const AccountException(AccountProblem.writeFailed);
    }
    _session.check();
  }

  void _checkPermanentProblem() {
    if (_permanentProblem case final problem?) throw AccountException(problem);
  }

  Future<void> _fail(AccountProblem problem, {bool intentSaved = false}) async {
    _session.check();
    if (_permanentProblem != null) return;
    _permanentProblem = problem;
    _current = null;
    try {
      if (!intentSaved) await _markRepair();
      _onRepairRequired?.call();
    } catch (_) {
      // The runtime still blocks the old pair if the repair marker cannot be
      // saved. A sign-out concurrently deleting the bundle is also safe.
    }
  }
}
