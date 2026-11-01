import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'baidu_auth.dart';
import 'baidu_credentials.dart';
import 'baidu_read_budget.dart';

class CredentialLease {
  const CredentialLease(this.token, this.revision);
  final String token;
  final int revision;
  @override
  String toString() => 'CredentialLease(redacted)';
}

abstract interface class RevisionBaiduCredentialProvider
    implements BaiduCredentialProvider {
  Future<CredentialLease> lease({CancellationToken? cancellation});
  Future<void> rejectRevision(int revision, {CancellationToken? cancellation});
}

class RefreshingBaiduCredentialProvider
    implements RevisionBaiduCredentialProvider {
  RefreshingBaiduCredentialProvider({
    required CredentialBundle initial,
    required this.exchange,
    required this.session,
    required this.save,
    required this.markRepair,
    AuthClock? clock,
    this.safetyWindow = const Duration(minutes: 2),
  }) : _current = initial,
       clock = clock ?? DateTime.now;
  final BaiduTokenExchange exchange;
  final SourceSession session;
  final Future<void> Function(CredentialBundle) save;
  final Future<void> Function() markRepair;
  final AuthClock clock;
  final Duration safetyWindow;
  CredentialBundle _current;
  CredentialBundle? _pendingSave;
  Future<void>? _flight;
  AccountProblem? problem;
  bool get refreshing => _flight != null;
  bool _uncertain = false;
  int? _rejected;
  @override
  Future<String> accessToken({CancellationToken? cancellation}) async =>
      (await lease(cancellation: cancellation)).token;
  @override
  Future<CredentialLease> lease({CancellationToken? cancellation}) async {
    session.check();
    cancellation?.throwIfCancelled();
    if (_uncertain)
      throw AccountException(problem ?? AccountProblem.repairRequired);
    final ttl = _current.expiresAt.difference(_current.receivedAt);
    final window = Duration(
      microseconds: safetyWindow.inMicroseconds.clamp(
        0,
        ttl.inMicroseconds ~/ 4,
      ),
    );
    if (_pendingSave != null ||
        _rejected == _current.revision ||
        !clock().isBefore(_current.expiresAt.subtract(window))) {
      await _shared(cancellation);
    }
    session.check();
    cancellation?.throwIfCancelled();
    return CredentialLease(_current.accessToken, _current.revision);
  }

  Future<void> _shared(CancellationToken? cancellation) async {
    session.check();
    cancellation?.throwIfCancelled();
    // Every refresh entry (including late API rejections) passes this gate.
    if (_uncertain) {
      throw AccountException(problem ?? AccountProblem.repairRequired);
    }
    final future = _flight ??= _refresh().whenComplete(() => _flight = null);
    if (cancellation == null) {
      await future;
    } else {
      await cancellation.wait(future);
    }
  }

  Future<void> _refresh() async {
    session.check();
    if (_pendingSave == null) {
      if (!exchange.configured ||
          exchange.profileId != _current.authProfileId) {
        problem = AccountProblem.configurationRequired;
        throw AccountException(problem!);
      }
      // Write-ahead repair intent precedes the network exchange. A crash or
      // ambiguous response must not cause replay of the old refresh token.
      BaiduReadBudget.current?.refresh();
      await markRepair();
      session.check();
      try {
        final result = await session.protect(
          () => exchange.refresh(_current.refreshToken, session.cancellation),
        );
        _pendingSave = result.bind(
          _current.accountId,
          _current.authProfileId,
          _current.revision + 1,
        );
      } on AccountException catch (e) {
        problem = e.problem;
        if (e.problem == AccountProblem.configurationRequired) {
          // Explicit invalid_client means no rotation; preserve original bundle.
          await save(_current);
        } else {
          _uncertain = true; // At most one attempt after an ambiguous exchange.
        }
        rethrow;
      } catch (_) {
        _uncertain = true;
        problem = AccountProblem.repairRequired;
        rethrow;
      }
    }
    session.check();
    try {
      await save(_pendingSave!);
      session.check();
      _current = _pendingSave!;
      _pendingSave = null;
      _rejected = null;
      problem = null;
    } on AccountException catch (e) {
      problem = e.problem;
      rethrow; // Keep rotated bundle in memory; next call retries ONLY save.
    }
  }

  @override
  Future<void> rejectRevision(
    int revision, {
    CancellationToken? cancellation,
  }) async {
    session.check();
    if (revision != _current.revision) return;
    _rejected = revision;
    await _shared(cancellation);
  }

  void dispose() {
    session.revoke();
    _pendingSave = null;
    _uncertain = true;
    problem = AccountProblem.cancelled;
    _current = CredentialBundle(
      accessToken: '',
      refreshToken: '',
      scope: '',
      receivedAt: DateTime.utc(1970),
      expiresAt: DateTime.utc(1970),
      accountId: '',
      authProfileId: '',
      revision: 0,
    );
  }

  @override
  Future<void> invalidate() async {
    _rejected = _current.revision;
  }
}
